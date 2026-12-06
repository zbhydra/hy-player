#include "VobSubPair.h"

#include <algorithm>
#include <array>
#include <cerrno>
#include <charconv>
#include <cstring>
#include <fcntl.h>
#include <string_view>
#include <sys/stat.h>
#include <unistd.h>

extern "C" {
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/intreadwrite.h>
}

namespace hyplayer::vobsub {
namespace {
using networkdemux::ReadCancellation;
using subtitlepgs::Bitmap;
using subtitlepgs::Frame;

constexpr char INDEX_NAME[] = "pair.idx";
constexpr char DATA_NAME[] = "pair.sub";
constexpr int64_t MAX_WINDOW_BYTES = 256 * 1024;
constexpr int64_t OPEN_END_MS = 9000000000000LL;
constexpr size_t MAX_CUES = 20000;
constexpr size_t MAX_LINE = 1023;
constexpr size_t COPY_CHUNK = 64 * 1024;

class Descriptor {
public:
    explicit Descriptor(int fd) : fd_(fd) {}
    ~Descriptor() { Close(); }
    Descriptor(const Descriptor &) = delete;
    Descriptor &operator=(const Descriptor &) = delete;
    int Get() const { return fd_; }
    int Close() noexcept
    {
        const int fd = fd_;
        fd_ = -1;
        return fd >= 0 && close(fd) < 0 ? AVERROR(errno) : 0;
    }

private:
    int fd_;
};

struct PrivateFiles {
    std::string folder;
    int directoryFd = -1;

    ~PrivateFiles()
    {
        Remove();
        if (directoryFd >= 0) {
            close(directoryFd);
        }
    }

    int Create(const std::string &privateRoot)
    {
        if (privateRoot.empty() || privateRoot.front() != '/' || privateRoot.find('\0') != std::string::npos) {
            return AVERROR(EINVAL);
        }
        std::string pattern = privateRoot + "/hyplayer-vobsub-XXXXXX";
        if (!mkdtemp(pattern.data())) {
            return AVERROR(errno);
        }
        folder = std::move(pattern);
        directoryFd = open(folder.c_str(), O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW);
        if (directoryFd < 0) {
            const int error = AVERROR(errno);
            rmdir(folder.c_str());
            folder.clear();
            return error;
        }
        return 0;
    }

    int Remove() noexcept
    {
        if (directoryFd < 0) {
            return 0;
        }
        int result = 0;
        for (const char *name : {INDEX_NAME, DATA_NAME}) {
            if (unlinkat(directoryFd, name, 0) < 0 && errno != ENOENT && result == 0) {
                result = AVERROR(errno);
            }
        }
        struct stat held {};
        struct stat named {};
        if (fstat(directoryFd, &held) < 0) {
            if (result == 0) {
                result = AVERROR(errno);
            }
        } else if (lstat(folder.c_str(), &named) < 0) {
            if (errno != ENOENT && result == 0) {
                result = AVERROR(errno);
            }
        } else if (!S_ISDIR(named.st_mode) || named.st_dev != held.st_dev || named.st_ino != held.st_ino) {
            if (result == 0) {
                result = AVERROR(ESTALE);
            }
        } else if (rmdir(folder.c_str()) < 0 && result == 0) {
            result = AVERROR(errno);
        }
        if (result == 0) {
            close(directoryFd);
            directoryFd = -1;
            folder.clear();
        }
        return result;
    }
};

struct Cue {
    int64_t ptsMs;
    int64_t offset;
};

struct Index {
    int width = 0;
    int height = 0;
    unsigned streamId = 0;
    std::vector<Cue> cues;
};

bool Current(const ReadCancellation &attempt)
{
    return !attempt.Flag().load();
}

int SourceInfo(int fd, struct stat &info)
{
    const int flags = fcntl(fd, F_GETFL);
    if (flags < 0 || fstat(fd, &info) < 0) {
        return AVERROR(errno);
    }
    return (flags & O_ACCMODE) == O_RDONLY && S_ISREG(info.st_mode) && info.st_size > 0 ? 0 : AVERROR(EINVAL);
}

bool Unchanged(const struct stat &before, const struct stat &after)
{
    return before.st_dev == after.st_dev && before.st_ino == after.st_ino && before.st_size == after.st_size &&
        before.st_mtim.tv_sec == after.st_mtim.tv_sec && before.st_mtim.tv_nsec == after.st_mtim.tv_nsec &&
        before.st_ctim.tv_sec == after.st_ctim.tv_sec && before.st_ctim.tv_nsec == after.st_ctim.tv_nsec;
}

int Copy(int source, const struct stat &expected, const PrivateFiles &files, const char *name,
         const ReadCancellation &attempt, std::string *capture = nullptr)
{
    Descriptor dest(openat(files.directoryFd, name, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0600));
    if (dest.Get() < 0) {
        return AVERROR(errno);
    }
    std::array<char, COPY_CHUNK> buffer;
    int64_t offset = 0;
    while (offset < expected.st_size) {
        if (!Current(attempt)) {
            return AVERROR_EXIT;
        }
        size_t ask = static_cast<size_t>(std::min<int64_t>(buffer.size(), expected.st_size - offset));
        auto count = pread(source, buffer.data(), ask, offset);
        if (count < 0 && errno == EINTR) {
            continue;
        }
        if (count <= 0) {
            return count < 0 ? AVERROR(errno) : AVERROR(ESTALE);
        }
        ssize_t written = 0;
        while (written < count) {
            if (!Current(attempt)) {
                return AVERROR_EXIT;
            }
            auto step = pwrite(dest.Get(), buffer.data() + written, count - written, offset + written);
            if (step < 0 && errno == EINTR) {
                continue;
            }
            if (step <= 0) {
                return step < 0 ? AVERROR(errno) : AVERROR(EIO);
            }
            written += step;
        }
        if (capture) {
            capture->append(buffer.data(), static_cast<size_t>(count));
        }
        offset += count;
    }
    ssize_t extra;
    do {
        if (!Current(attempt)) {
            return AVERROR_EXIT;
        }
        extra = pread(source, buffer.data(), 1, offset);
    } while (extra < 0 && errno == EINTR);
    if (extra != 0) {
        return extra < 0 ? AVERROR(errno) : AVERROR(ESTALE);
    }
    struct stat observed {};
    if (fstat(dest.Get(), &observed) < 0) {
        return AVERROR(errno);
    }
    if (observed.st_size != expected.st_size) {
        return AVERROR(EIO);
    }
    int synced;
    do {
        if (!Current(attempt)) {
            return AVERROR_EXIT;
        }
        synced = fsync(dest.Get());
    } while (synced < 0 && errno == EINTR);
    if (synced < 0) {
        return AVERROR(errno);
    }
    return Current(attempt) ? dest.Close() : AVERROR_EXIT;
}

std::string_view Trim(std::string_view text)
{
    auto first = text.find_first_not_of(" \t");
    if (first == text.npos) {
        return {};
    }
    return text.substr(first, text.find_last_not_of(" \t") + 1 - first);
}

bool Number(std::string_view text, unsigned &value, int base = 10)
{
    if (text.empty()) {
        return false;
    }
    const auto end = text.data() + text.size();
    auto parsed = std::from_chars(text.data(), end, value, base);
    return parsed.ec == std::errc() && parsed.ptr == end;
}

bool Palette(std::string_view text)
{
    for (unsigned i = 0; i < 16; ++i) {
        auto comma = text.find(',');
        auto rgb = Trim(text.substr(0, comma));
        unsigned value;
        if (rgb.size() != 6 || !Number(rgb, value, 16) || (comma == text.npos) != (i == 15)) {
            return false;
        }
        if (comma != text.npos) {
            text.remove_prefix(comma + 1);
        }
    }
    return true;
}

bool Stamp(std::string_view text, int64_t &timeMs)
{
    unsigned hours, minutes, seconds, millis;
    if (text.size() != 12 || text[2] != ':' || text[5] != ':' || text[8] != ':' ||
        !Number(text.substr(0, 2), hours) || !Number(text.substr(3, 2), minutes) || minutes >= 60 ||
        !Number(text.substr(6, 2), seconds) || seconds >= 60 || !Number(text.substr(9), millis)) {
        return false;
    }
    timeMs = ((hours * 60 + minutes) * 60 + seconds) * 1000 + millis;
    return true;
}

int ParseIndex(std::string_view text, int64_t subLength, const ReadCancellation &attempt, Index &index)
{
    constexpr std::string_view signature = "# VobSub index file, v7";
    if (text.substr(0, signature.size()) != signature || text.size() <= signature.size() ||
        (text[signature.size()] != ' ' && text[signature.size()] != '\r' && text[signature.size()] != '\n')) {
        return AVERROR_INVALIDDATA;
    }
    bool haveTrack = false;
    bool havePalette = false;
    while (!text.empty()) {
        if (!Current(attempt)) {
            return AVERROR_EXIT;
        }
        auto end = text.find('\n');
        auto line = text.substr(0, end);
        text.remove_prefix(end == text.npos ? text.size() : end + 1);
        if (!line.empty() && line.back() == '\r') {
            line.remove_suffix(1);
        }
        if (line.size() > MAX_LINE || line.find('\0') != line.npos || line.find('\r') != line.npos) {
            return AVERROR_INVALIDDATA;
        }
        if (Trim(line).empty() || line.front() == '#') {
            continue;
        }
        auto split = line.find(':');
        if (split == line.npos) {
            return AVERROR_INVALIDDATA;
        }
        auto key = line.substr(0, split);
        auto value = Trim(line.substr(split + 1));
        if (key == "size") {
            unsigned width, height;
            auto separator = value.find('x');
            if (haveTrack || index.width != 0 || separator == value.npos ||
                !Number(value.substr(0, separator), width) || !Number(value.substr(separator + 1), height) ||
                width == 0 || width > 720 || height == 0 || height > 576) {
                return AVERROR_INVALIDDATA;
            }
            index.width = width;
            index.height = height;
        } else if (key == "palette") {
            if (haveTrack || havePalette || !Palette(value)) {
                return AVERROR_INVALIDDATA;
            }
            havePalette = true;
        } else if (key == "langidx") {
            if (value != "0") {
                return AVERROR(ENOSYS);
            }
        } else if (key == "id") {
            constexpr std::string_view suffix = ", index:";
            auto splitId = value.find(suffix);
            if (haveTrack || splitId == value.npos || splitId < 2 || splitId > 8 ||
                value.substr(0, splitId).find_first_not_of("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ-") != value.npos ||
                !Number(Trim(value.substr(splitId + suffix.size())), index.streamId) || index.streamId > 31) {
                return AVERROR(ENOSYS);
            }
            haveTrack = true;
        } else if (key == "timestamp") {
            constexpr std::string_view separator = ", filepos:";
            Cue cue {};
            unsigned offset;
            if (!haveTrack || value.size() <= 12 || value.substr(12, separator.size()) != separator ||
                !Stamp(value.substr(0, 12), cue.ptsMs) ||
                !Number(Trim(value.substr(12 + separator.size())), offset, 16) || offset >= subLength ||
                index.cues.size() >= MAX_CUES) {
                return AVERROR_INVALIDDATA;
            }
            cue.offset = offset;
            if (!index.cues.empty() && (cue.ptsMs <= index.cues.back().ptsMs || cue.offset <= index.cues.back().offset ||
                cue.offset - index.cues.back().offset > MAX_WINDOW_BYTES)) {
                return AVERROR_INVALIDDATA;
            }
            index.cues.push_back(cue);
        } else if (key != "org" && key != "scale" && key != "alpha" && key != "smooth" && key != "fadein/out" &&
                   key != "align" && key != "time offset" && key != "forced subs" && key != "custom colors") {
            return AVERROR(ENOSYS);
        }
    }
    return haveTrack && havePalette && index.width > 0 && !index.cues.empty() &&
        subLength - index.cues.back().offset <= MAX_WINDOW_BYTES ? 0 : AVERROR_INVALIDDATA;
}

int CheckSubpicture(const AVPacket &packet, const Index &index)
{
    const uint8_t *data = packet.data;
    const int size = packet.size;
    if (!data || size < 10 || size > UINT16_MAX || AV_RB16(data) != size) {
        return AVERROR_INVALIDDATA;
    }
    const int first = AV_RB16(data + 2);
    int command = first;
    bool area = false;
    for (;;) {
        if (command < 4 || command > size - 5) {
            return AVERROR_INVALIDDATA;
        }
        const int following = AV_RB16(data + command + 2);
        const int end = following == command ? size : following;
        if (end <= command + 4 || end > size) {
            return AVERROR_INVALIDDATA;
        }
        int pos = command + 4;
        bool ended = false;
        while (pos < end) {
            const int kind = data[pos++];
            if (kind == 0xff) {
                ended = true;
                break;
            }
            if (kind > 6) {
                return AVERROR(ENOSYS);
            }
            constexpr int payload[] = {0, 0, 0, 2, 2, 6, 4};
            if (payload[kind] > end - pos) {
                return AVERROR_INVALIDDATA;
            }
            if (kind == 5) {
                int x1 = AV_RB16(data + pos) >> 4;
                int x2 = AV_RB16(data + pos + 1) & 0xfff;
                int y1 = AV_RB16(data + pos + 3) >> 4;
                int y2 = AV_RB16(data + pos + 4) & 0xfff;
                if (x1 > x2 || y1 >= y2 || x2 >= index.width || y2 >= index.height) {
                    return AVERROR_INVALIDDATA;
                }
                area = true;
            } else if (kind == 6) {
                int top = AV_RB16(data + pos);
                int bottom = AV_RB16(data + pos + 2);
                if (top < 4 || bottom < 4 || top >= first || bottom >= first) {
                    return AVERROR_INVALIDDATA;
                }
            }
            pos += payload[kind];
        }
        if (!ended) {
            return AVERROR_INVALIDDATA;
        }
        if (following == command) {
            return area ? 0 : AVERROR_INVALIDDATA;
        }
        command = following;
    }
}

int ToBitmap(const AVSubtitle &subtitle, const Index &index, Frame &frame)
{
    if (subtitle.num_rects != 1 || !subtitle.rects || !subtitle.rects[0]) {
        return AVERROR_INVALIDDATA;
    }
    const auto &rect = *subtitle.rects[0];
    if (rect.type != SUBTITLE_BITMAP || rect.x < 0 || rect.y < 0 || rect.w <= 0 || rect.h <= 0 ||
        rect.x > index.width - rect.w || rect.y > index.height - rect.h || rect.linesize[0] < rect.w ||
        rect.nb_colors < 1 || rect.nb_colors > 4 || !rect.data[0] || !rect.data[1]) {
        return AVERROR_INVALIDDATA;
    }
    const size_t width = static_cast<size_t>(rect.w);
    const size_t height = static_cast<size_t>(rect.h);
    const size_t stride = static_cast<size_t>(rect.linesize[0]);
    uint8_t palette[4][4] {};
    for (int p = 0; p < rect.nb_colors; ++p) {
        uint32_t argb = 0;
        std::memcpy(&argb, rect.data[1] + static_cast<size_t>(p) * sizeof(argb), sizeof(argb));
        const unsigned alpha = argb >> 24;
        palette[p][0] = static_cast<uint8_t>((((argb >> 16) & 255U) * alpha + 127U) / 255U);
        palette[p][1] = static_cast<uint8_t>((((argb >> 8) & 255U) * alpha + 127U) / 255U);
        palette[p][2] = static_cast<uint8_t>(((argb & 255U) * alpha + 127U) / 255U);
        palette[p][3] = static_cast<uint8_t>(alpha);
    }
    Bitmap bitmap {rect.x, rect.y, rect.w, rect.h, std::vector<uint8_t>(width * height * 4)};
    for (size_t row = 0; row < height; ++row) {
        const uint8_t *srcRow = rect.data[0] + row * stride;
        uint8_t *dstRow = bitmap.rgba.data() + row * width * 4;
        for (size_t column = 0; column < width; ++column) {
            const unsigned idx = srcRow[column];
            if (idx >= static_cast<unsigned>(rect.nb_colors)) {
                return AVERROR_INVALIDDATA;
            }
            std::memcpy(dstRow + column * 4, palette[idx], 4);
        }
    }
    frame.bitmaps.push_back(std::move(bitmap));
    return 0;
}
}

struct Pair::State {
    explicit State(std::shared_ptr<ReadCancellation> token) : attempt(std::move(token)) {}
    ~State() { Close(); }

    int Close() noexcept
    {
        av_packet_free(&packet);
        avcodec_free_context(&codec);
        avformat_close_input(&format);
        return files.Remove();
    }

    int Prepare()
    {
        const AVInputFormat *demuxer = av_find_input_format("vobsub");
        const AVCodec *decoder = avcodec_find_decoder(AV_CODEC_ID_DVD_SUBTITLE);
        if (!demuxer || !decoder) {
            return AVERROR(ENOSYS);
        }
        const std::string path = files.folder + '/' + INDEX_NAME;
        format = avformat_alloc_context();
        if (!format) {
            return AVERROR(ENOMEM);
        }
        format->interrupt_callback = {[](void *data) -> int {
            return !Current(*static_cast<const ReadCancellation *>(data));
        }, attempt.get()};
        AVDictionary *options = nullptr;
        int status = av_dict_set(&options, "protocol_whitelist", "file", 0);
        if (status >= 0) {
            status = av_dict_set(&options, "format_whitelist", "vobsub,mpeg", 0);
        }
        if (status >= 0) {
            status = avformat_open_input(&format, path.c_str(), demuxer, &options);
        }
        av_dict_free(&options);
        if (status < 0) {
            return status;
        }
        if (format->nb_streams != 1 || format->streams[0]->id != static_cast<int>(index.streamId) ||
            format->streams[0]->codecpar->codec_id != AV_CODEC_ID_DVD_SUBTITLE ||
            av_cmp_q(format->streams[0]->time_base, {1, 1000}) != 0) {
            return AVERROR_INVALIDDATA;
        }
        codec = avcodec_alloc_context3(decoder);
        packet = av_packet_alloc();
        if (!codec || !packet) {
            return AVERROR(ENOMEM);
        }
        status = avcodec_parameters_to_context(codec, format->streams[0]->codecpar);
        if (status < 0) {
            return status;
        }
        codec->pkt_timebase = format->streams[0]->time_base;
        codec->err_recognition = AV_EF_EXPLODE;
        return avcodec_open2(codec, decoder, nullptr);
    }

    std::shared_ptr<ReadCancellation> attempt;
    PrivateFiles files;
    Index index;
    AVFormatContext *format = nullptr;
    AVCodecContext *codec = nullptr;
    AVPacket *packet = nullptr;
};

Pair::Pair(std::unique_ptr<State> state) : state_(std::move(state)) {}
Pair::~Pair() = default;

int Pair::Open(const std::string &privateRoot, int indexFd, int subFd,
               const std::shared_ptr<ReadCancellation> &attempt, std::unique_ptr<Pair> &out, Limits limits)
{
    if (!attempt || limits.indexBytes <= 0 || limits.indexBytes > Limits{}.indexBytes ||
        limits.combinedBytes <= 0 || limits.combinedBytes > Limits{}.combinedBytes) {
        return AVERROR(EINVAL);
    }
    if (!Current(*attempt)) {
        return AVERROR_EXIT;
    }
    Descriptor indexSource(fcntl(indexFd, F_DUPFD_CLOEXEC, 0));
    Descriptor subSource(fcntl(subFd, F_DUPFD_CLOEXEC, 0));
    struct stat indexInfo {}, subInfo {}, currentIndex {}, currentSub {};
    int status = SourceInfo(indexSource.Get(), indexInfo);
    if (status >= 0) {
        status = SourceInfo(subSource.Get(), subInfo);
    }
    if (status < 0) {
        return status;
    }
    if (indexInfo.st_size > limits.indexBytes || subInfo.st_size > limits.combinedBytes ||
        indexInfo.st_size > limits.combinedBytes - subInfo.st_size) {
        return AVERROR(EFBIG);
    }
    try {
        auto state = std::make_unique<State>(attempt);
        status = state->files.Create(privateRoot);
        if (status < 0) {
            return status;
        }
        auto fail = [&](int error) {
            const int cleanup = state->Close();
            return cleanup < 0 ? cleanup : error;
        };
        std::string indexBytes;
        indexBytes.reserve(indexInfo.st_size);
        status = Copy(indexSource.Get(), indexInfo, state->files, INDEX_NAME, *attempt, &indexBytes);
        if (status >= 0) {
            status = ParseIndex(indexBytes, subInfo.st_size, *attempt, state->index);
        }
        if (status >= 0) {
            status = Copy(subSource.Get(), subInfo, state->files, DATA_NAME, *attempt);
        }
        if (status < 0) {
            return fail(status);
        }
        if (fstat(indexSource.Get(), &currentIndex) < 0 || fstat(subSource.Get(), &currentSub) < 0) {
            return fail(AVERROR(errno));
        }
        if (!Unchanged(indexInfo, currentIndex) || !Unchanged(subInfo, currentSub)) {
            return fail(AVERROR(ESTALE));
        }
        if (!Current(*attempt)) {
            return fail(AVERROR_EXIT);
        }
        status = state->Prepare();
        if (status >= 0) {
            // VobSub reads and seeks through the descriptors opened by Prepare.
            status = state->files.Remove();
        }
        if (status < 0 || !Current(*attempt)) {
            return fail(Current(*attempt) ? status : AVERROR_EXIT);
        }
        out.reset(new Pair(std::move(state)));
        return 0;
    } catch (const std::bad_alloc &) {
        return AVERROR(ENOMEM);
    }
}

int Pair::FrameAt(int64_t timeMs, Frame &out)
{
    out = {};
    if (!state_ || !state_->format || timeMs < 0 || timeMs >= OPEN_END_MS) {
        return AVERROR(EINVAL);
    }
    auto &state = *state_;
    if (!Current(*state.attempt)) {
        return AVERROR_EXIT;
    }
    const auto &cues = state.index.cues;
    auto after = std::upper_bound(cues.begin(), cues.end(), timeMs,
        [](int64_t value, const Cue &cue) { return value < cue.ptsMs; });
    Frame frame;
    frame.canvasWidth = state.index.width;
    frame.canvasHeight = state.index.height;
    frame.endMs = after == cues.end() ? OPEN_END_MS : after->ptsMs;
    if (after == cues.begin()) {
        if (!Current(*state.attempt)) {
            return AVERROR_EXIT;
        }
        out = std::move(frame);
        return 0;
    }
    const auto cue = std::prev(after);
    const int64_t ordinal = std::distance(cues.begin(), cue);
    avcodec_flush_buffers(state.codec);
    int status = avformat_seek_file(state.format, 0, ordinal, ordinal, ordinal, AVSEEK_FLAG_FRAME);
    av_packet_unref(state.packet);
    if (status >= 0) {
        status = av_read_frame(state.format, state.packet);
    }
    if (!Current(*state.attempt)) {
        av_packet_unref(state.packet);
        return AVERROR_EXIT;
    }
    if (status >= 0) {
        status = state.packet->stream_index == 0 && state.packet->pts == cue->ptsMs && state.packet->pos == cue->offset ?
            CheckSubpicture(*state.packet, state.index) : AVERROR_INVALIDDATA;
    }
    AVSubtitle subtitle {};
    int ready = 0;
    if (status >= 0) {
        status = avcodec_decode_subtitle2(state.codec, &subtitle, &ready, state.packet);
    }
    av_packet_unref(state.packet);
    if (status >= 0) {
        if (!ready || subtitle.pts != cue->ptsMs * 1000 || subtitle.end_display_time <= subtitle.start_display_time) {
            status = AVERROR_INVALIDDATA;
        } else {
            const int64_t start = cue->ptsMs + subtitle.start_display_time;
            const int64_t end = std::min(frame.endMs, cue->ptsMs + subtitle.end_display_time);
            if (timeMs < start) {
                frame.startMs = cue->ptsMs;
                frame.endMs = std::min(frame.endMs, start);
            } else if (timeMs < end) {
                frame.startMs = start;
                frame.endMs = end;
                try {
                    status = ToBitmap(subtitle, state.index, frame);
                } catch (const std::bad_alloc &) {
                    status = AVERROR(ENOMEM);
                }
            } else {
                frame.startMs = end;
            }
        }
    }
    avsubtitle_free(&subtitle);
    if (!Current(*state.attempt)) {
        return AVERROR_EXIT;
    }
    if (status >= 0) {
        out = std::move(frame);
    }
    return status < 0 ? status : 0;
}

int Pair::Close() noexcept
{
    return state_ ? state_->Close() : 0;
}
}
