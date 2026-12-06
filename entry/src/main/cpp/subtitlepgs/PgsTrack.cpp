#include "PgsTrack.h"
#include "ReadOnlyAvio.h"

#include <algorithm>
#include <cerrno>
#include <chrono>
#include <cstring>
#include <fcntl.h>
#include <mutex>
#include <sys/stat.h>
#include <unistd.h>

extern "C" {
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/intreadwrite.h>
}

namespace hyplayer::subtitlepgs {
namespace {
using namespace std::chrono_literals;
using networkdemux::ByteSource;
using networkdemux::ReadCancellation;
using networkdemux::ReadOnlyAvio;

constexpr int64_t MAX_FILE_BYTES = 128 * 1024 * 1024;
constexpr int64_t MAX_EPOCH_BYTES = 16 * 1024 * 1024;
constexpr size_t MAX_FRAME_BYTES = 8 * 1024 * 1024;
constexpr size_t MAX_EVENTS = 20000;
constexpr int64_t END_OF_TIMELINE_MS = 9000000000000LL;
constexpr int MAX_WIDTH = 4096;
constexpr int MAX_HEIGHT = 2304;

struct Event {
    int64_t ptsMs;
    int64_t epoch;
    int64_t end;
    bool picture;
};

class FdRange final : public ByteSource {
public:
    FdRange(int fd, int64_t offset, int64_t size) : fd_(fd), offset_(offset), size_(size) {}
    int64_t Size() const noexcept override { return size_; }

    int ReadAt(int64_t offset, uint8_t *destination, int length, const std::atomic_bool &cancel,
               std::chrono::steady_clock::time_point deadline) noexcept override
    {
        if (offset < 0 || length <= 0 || offset > size_ - length) {
            return AVERROR(EINVAL);
        }
        while (!cancel.load() && ReadOnlyAvio::Clock::now() < deadline) {
            auto count = pread(fd_, destination, length, offset_ + offset);
            if (count >= 0) {
                return static_cast<int>(count);
            }
            if (errno != EINTR) {
                return AVERROR(errno);
            }
        }
        return cancel.load() ? AVERROR_EXIT : AVERROR(ETIMEDOUT);
    }

private:
    int fd_;
    int64_t offset_;
    int64_t size_;
};

class Reader {
public:
    Reader(int fd, int64_t offset, int64_t length, const std::shared_ptr<ReadCancellation> &cancel)
        : io(std::make_unique<FdRange>(fd, offset, length), cancel), length_(length) {}
    ~Reader()
    {
        avformat_close_input(&format);
        av_packet_free(&packet);
    }

    int Open(ReadOnlyAvio::Clock::duration duration)
    {
        const AVInputFormat *sup = av_find_input_format("sup");
        if (!sup) {
            return AVERROR_DEMUXER_NOT_FOUND;
        }
        int status = io.Init();
        if (status < 0) {
            return status;
        }
        io.BeginOperation(length_, 2s, duration);
        format = avformat_alloc_context();
        packet = av_packet_alloc();
        if (!format || !packet) {
            return AVERROR(ENOMEM);
        }
        format->pb = io.Context();
        format->flags |= AVFMT_FLAG_CUSTOM_IO;
        format->interrupt_callback = {ReadOnlyAvio::Interrupt, &io};
        status = avformat_open_input(&format, nullptr, sup, nullptr);
        if (status < 0) {
            return status;
        }
        return format->nb_streams == 1 && format->streams[0]->codecpar->codec_id == AV_CODEC_ID_HDMV_PGS_SUBTITLE ?
            0 : AVERROR_INVALIDDATA;
    }

    int Read()
    {
        av_packet_unref(packet);
        return io.Finish(av_read_frame(format, packet));
    }

    ReadOnlyAvio io;
    AVFormatContext *format = nullptr;
    AVPacket *packet = nullptr;

private:
    int64_t length_;
};

int CheckPacket(const AVPacket &packet, int64_t offset, int64_t length)
{
    if (packet.stream_index != 0 || packet.pos != offset || packet.size < 3 ||
        packet.size != 3 + AV_RB16(packet.data + 1) || packet.size + 10 > length - offset) {
        return AVERROR_INVALIDDATA;
    }
    return 0;
}

bool ValidPresentation(const AVPacket &packet)
{
    const uint8_t *data = packet.data;
    return packet.size >= 14 && packet.pts >= 0 && AV_RB16(data + 3) > 0 && AV_RB16(data + 5) > 0 &&
        AV_RB16(data + 3) <= MAX_WIDTH && AV_RB16(data + 5) <= MAX_HEIGHT && data[13] <= 2;
}

int CheckObject(const AVPacket &packet, int64_t &rleBytes)
{
    const uint8_t *data = packet.data;
    if (packet.size < 7) {
        return AVERROR_INVALIDDATA;
    }
    if ((data[6] & 0x80) == 0) {
        return 0;
    }
    if (packet.size < 14 || AV_RB24(data + 7) < 4) {
        return AVERROR_INVALIDDATA;
    }
    const int width = AV_RB16(data + 10);
    const int height = AV_RB16(data + 12);
    if (width <= 0 || width > MAX_WIDTH || height <= 0 || height > MAX_HEIGHT ||
        static_cast<size_t>(width) * height > MAX_FRAME_BYTES / 4) {
        return AVERROR_INVALIDDATA;
    }
    rleBytes += AV_RB24(data + 7);
    return rleBytes <= MAX_EPOCH_BYTES ? 0 : AVERROR(ENOBUFS);
}

int Scan(int fd, int64_t bytes, const std::shared_ptr<ReadCancellation> &cancel, std::vector<Event> &events)
{
    Reader reader(fd, 0, bytes, cancel);
    int status = reader.Open(20s);
    if (status < 0) {
        return status;
    }
    int64_t offset = 0;
    int64_t epoch = -1;
    int64_t frameMs = 0;
    int64_t epochRleBytes = 0;
    bool frameOpen = false;
    bool picture = false;
    bool anyPicture = false;
    while ((status = reader.Read()) >= 0) {
        const auto &packet = *reader.packet;
        if (CheckPacket(packet, offset, bytes) < 0) {
            return AVERROR_INVALIDDATA;
        }
        const uint8_t *data = packet.data;
        const int64_t end = offset + packet.size + 10;
        if (data[0] == 0x16) {
            if (frameOpen || !ValidPresentation(packet)) {
                return AVERROR_INVALIDDATA;
            }
            if (epoch < 0 || (data[10] & 0xc0) != 0) {
                epoch = offset;
                epochRleBytes = 0;
            }
            frameMs = av_rescale_q(packet.pts, reader.format->streams[0]->time_base, {1, 1000});
            frameOpen = true;
            picture = data[13] != 0;
        } else if (!frameOpen) {
            return AVERROR_INVALIDDATA;
        } else if (data[0] == 0x15) {
            status = CheckObject(packet, epochRleBytes);
            if (status < 0) {
                return status;
            }
        } else if (data[0] == 0x80) {
            if (packet.size != 3 || (!events.empty() && frameMs < events.back().ptsMs)) {
                return AVERROR_INVALIDDATA;
            }
            if (events.size() == MAX_EVENTS || end - epoch > MAX_EPOCH_BYTES) {
                return AVERROR(ENOBUFS);
            }
            events.push_back({frameMs, epoch, end, picture});
            anyPicture |= picture;
            frameOpen = false;
        }
        offset = end;
    }
    if (status != AVERROR_EOF) {
        return status;
    }
    return !frameOpen && offset == bytes && anyPicture ? 0 : AVERROR_INVALIDDATA;
}

int CopyBitmaps(const AVSubtitle &subtitle, int width, int height, Frame &frame)
{
    if (subtitle.num_rects > 2 || (subtitle.num_rects && !subtitle.rects)) {
        return AVERROR_INVALIDDATA;
    }
    size_t bytes = 0;
    for (unsigned i = 0; i < subtitle.num_rects; ++i) {
        const AVSubtitleRect *rect = subtitle.rects[i];
        if (!rect || rect->type != SUBTITLE_BITMAP || rect->w <= 0 || rect->h <= 0 || rect->x < 0 || rect->y < 0 ||
            rect->x > width - rect->w || rect->y > height - rect->h || rect->linesize[0] < rect->w ||
            !rect->data[0] || !rect->data[1] || rect->nb_colors <= 0 || rect->nb_colors > 256) {
            return AVERROR_INVALIDDATA;
        }
        const size_t size = static_cast<size_t>(rect->w) * rect->h * 4;
        if (size > MAX_FRAME_BYTES - bytes) {
            return AVERROR(ENOBUFS);
        }
        bytes += size;
        Bitmap bitmap {rect->x, rect->y, rect->w, rect->h, std::vector<uint8_t>(size)};
        uint8_t palette[256][4];
        for (int c = 0; c < rect->nb_colors; ++c) {
            uint32_t argb;
            std::memcpy(&argb, rect->data[1] + static_cast<size_t>(c) * sizeof(argb), sizeof(argb));
            const unsigned alpha = argb >> 24;
            palette[c][0] = static_cast<uint8_t>((((argb >> 16) & 255) * alpha + 127) / 255);
            palette[c][1] = static_cast<uint8_t>((((argb >> 8) & 255) * alpha + 127) / 255);
            palette[c][2] = static_cast<uint8_t>(((argb & 255) * alpha + 127) / 255);
            palette[c][3] = static_cast<uint8_t>(alpha);
        }
        const unsigned nbColors = static_cast<unsigned>(rect->nb_colors);
        for (int row = 0; row < rect->h; ++row) {
            const uint8_t *src = rect->data[0] + static_cast<size_t>(row) * rect->linesize[0];
            uint8_t *dst = bitmap.rgba.data() + static_cast<size_t>(row) * rect->w * 4;
            for (int column = 0; column < rect->w; ++column) {
                const unsigned index = src[column];
                if (index >= nbColors) {
                    return AVERROR_INVALIDDATA;
                }
                std::memcpy(dst + static_cast<size_t>(column) * 4, palette[index], 4);
            }
        }
        frame.bitmaps.push_back(std::move(bitmap));
    }
    return 0;
}

void FreeCodec(AVCodecContext *codec)
{
    avcodec_free_context(&codec);
}

int Decode(int fd, const Event &event, const std::shared_ptr<ReadCancellation> &cancel, Frame &frame)
{
    const int64_t length = event.end - event.epoch;
    Reader reader(fd, event.epoch, length, cancel);
    int status = reader.Open(5s);
    if (status < 0) {
        return status;
    }
    const AVCodec *decoder = avcodec_find_decoder(AV_CODEC_ID_HDMV_PGS_SUBTITLE);
    if (!decoder) {
        return AVERROR_DECODER_NOT_FOUND;
    }
    std::unique_ptr<AVCodecContext, decltype(&FreeCodec)> codec(avcodec_alloc_context3(decoder), FreeCodec);
    if (!codec) {
        return AVERROR(ENOMEM);
    }
    codec->pkt_timebase = reader.format->streams[0]->time_base;
    codec->err_recognition = AV_EF_EXPLODE;
    codec->max_pixels = MAX_WIDTH * MAX_HEIGHT;
    status = avcodec_open2(codec.get(), decoder, nullptr);
    if (status < 0) {
        return status;
    }
    int64_t offset = 0;
    int64_t rleBytes = 0;
    while ((status = reader.Read()) >= 0) {
        const AVPacket &packet = *reader.packet;
        if (CheckPacket(packet, offset, length) < 0 || (packet.data[0] == 0x16 && !ValidPresentation(packet))) {
            return AVERROR_INVALIDDATA;
        }
        if (packet.data[0] == 0x15) {
            status = CheckObject(packet, rleBytes);
            if (status < 0) {
                return status;
            }
        }
        offset += packet.size + 10;
        AVSubtitle subtitle {};
        int ready = 0;
        status = avcodec_decode_subtitle2(codec.get(), &subtitle, &ready, &packet);
        if (status >= 0 && offset == length) {
            if (!ready || subtitle.pts == AV_NOPTS_VALUE || av_rescale_q(subtitle.pts, AV_TIME_BASE_Q, {1, 1000}) !=
                event.ptsMs || (subtitle.num_rects != 0) != event.picture) {
                status = AVERROR_INVALIDDATA;
            } else {
                frame.canvasWidth = codec->width;
                frame.canvasHeight = codec->height;
                status = CopyBitmaps(subtitle, codec->width, codec->height, frame);
            }
        }
        avsubtitle_free(&subtitle);
        if (status < 0 || offset == length) {
            return reader.io.Finish(status);
        }
    }
    return status == AVERROR_EOF ? AVERROR_INVALIDDATA : status;
}
}

struct PgsTrack::State {
    explicit State(int fd) : fd(fd) {}
    ~State() { close(fd); }
    const int fd;
    std::shared_ptr<ReadCancellation> cancel = std::make_shared<ReadCancellation>();
    std::mutex worker;
    std::vector<Event> events;
};

PgsTrack::PgsTrack(int fd) : state_(std::make_unique<State>(fd)) {}
PgsTrack::~PgsTrack() = default;

std::shared_ptr<PgsTrack> PgsTrack::FromFd(int fd)
{
    int fdCopy = fcntl(fd, F_DUPFD_CLOEXEC, 0);
    if (fdCopy < 0) {
        return nullptr;
    }
    std::unique_ptr<PgsTrack> track;
    try {
        track.reset(new PgsTrack(fdCopy));
    } catch (...) {
        close(fdCopy);
        throw;
    }
    return std::shared_ptr<PgsTrack>(std::move(track));
}

void PgsTrack::Cancel() noexcept
{
    state_->cancel->Cancel();
}

int PgsTrack::FrameAt(int64_t timeMs, Frame &result)
{
    result = {};
    std::unique_lock<std::mutex> guard(state_->worker, std::try_to_lock);
    if (!guard.owns_lock()) {
        return AVERROR(EBUSY);
    }
    if (state_->cancel->Flag().load()) {
        return AVERROR_EXIT;
    }
    if (timeMs < 0 || timeMs >= END_OF_TIMELINE_MS) {
        return AVERROR(EINVAL);
    }
    if (state_->events.empty()) {
        struct stat stat {};
        if (fstat(state_->fd, &stat) < 0) {
            return AVERROR(errno);
        }
        if (!S_ISREG(stat.st_mode) || stat.st_size <= 0 || stat.st_size > MAX_FILE_BYTES) {
            return AVERROR(EINVAL);
        }
        std::vector<Event> index;
        const int status = Scan(state_->fd, stat.st_size, state_->cancel, index);
        if (status < 0) {
            return status;
        }
        state_->events = std::move(index);
    }
    const auto &events = state_->events;
    auto after = std::upper_bound(events.begin(), events.end(), timeMs,
        [](int64_t value, const Event &entry) { return value < entry.ptsMs; });
    Frame frame;
    frame.endMs = after == events.end() ? END_OF_TIMELINE_MS : after->ptsMs;
    if (after != events.begin()) {
        const Event &event = *std::prev(after);
        frame.startMs = event.ptsMs;
        const int status = Decode(state_->fd, event, state_->cancel, frame);
        if (status < 0) {
            return status;
        }
    }
    result = std::move(frame);
    return 0;
}
}
