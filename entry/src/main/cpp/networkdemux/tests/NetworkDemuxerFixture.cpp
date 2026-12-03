#include "../NetworkDemuxer.h"
#include "../ReadOnlyAvio.h"

#include <algorithm>
#include <cassert>
#include <cerrno>
#include <chrono>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <future>
#include <iterator>
#include <limits>
#include <thread>
#include <vector>

extern "C" {
#include <libavcodec/packet.h>
#include <libavformat/avformat.h>
#include <libavutil/avutil.h>
#include <libavutil/error.h>
#include <libavutil/mathematics.h>
}

using namespace hyplayer::networkdemux;
using namespace std::chrono_literals;

void VerifySmbAdapter(const std::vector<uint8_t> &bytes);

namespace {
struct Reads {
    size_t calls = 0;
    size_t total = 0;
    int64_t offset = -1;
    bool destroyed = false;
    std::chrono::steady_clock::time_point deadline;
};

class MemorySource final : public ByteSource {
public:
    MemorySource(const std::vector<uint8_t> &bytes, Reads &reads) : bytes_(bytes), reads_(reads) {}
    ~MemorySource() override { reads_.destroyed = true; }

    int64_t Size() const noexcept override { return static_cast<int64_t>(bytes_.size()); }

    int ReadAt(int64_t offset, uint8_t *destination, int length,
               const std::atomic_bool &cancel, std::chrono::steady_clock::time_point) noexcept override
    {
        if (cancel.load()) {
            return AVERROR_EXIT;
        }
        assert(offset >= 0 && offset < Size() && length > 0);
        const int count = static_cast<int>(std::min<int64_t>({length, 211, Size() - offset}));
        std::memcpy(destination, bytes_.data() + offset, count);
        ++reads_.calls;
        reads_.total += count;
        reads_.offset = offset;
        return count;
    }

private:
    const std::vector<uint8_t> &bytes_;
    Reads &reads_;
};

class SparseSource final : public ByteSource {
public:
    explicit SparseSource(Reads &reads) : reads_(reads) {}

    int64_t Size() const noexcept override { return std::numeric_limits<int64_t>::max() - 4096; }

    int ReadAt(int64_t offset, uint8_t *destination, int length,
               const std::atomic_bool &, std::chrono::steady_clock::time_point deadline) noexcept override
    {
        assert(offset >= 0 && offset < Size() && length <= Size() - offset);
        reads_.offset = offset;
        reads_.deadline = deadline;
        const int count = std::min(7, length);
        std::memset(destination, 42, count);
        return count;
    }

private:
    Reads &reads_;
};

class EndedSource final : public ByteSource {
public:
    int64_t Size() const noexcept override { return 1024; }

    int ReadAt(int64_t, uint8_t *, int, const std::atomic_bool &,
               std::chrono::steady_clock::time_point) noexcept override
    {
        return AVERROR_EOF;
    }
};

class SlowSource final : public ByteSource {
public:
    int64_t Size() const noexcept override { return 1024; }

    int ReadAt(int64_t, uint8_t *data, int, const std::atomic_bool &,
               std::chrono::steady_clock::time_point) noexcept override
    {
        std::this_thread::sleep_for(20ms);
        data[0] = 0;
        return 1;
    }
};

class WaitingSource final : public ByteSource {
public:
    explicit WaitingSource(std::promise<void> &waiting) : waiting_(waiting) {}

    int64_t Size() const noexcept override { return 1024; }

    int ReadAt(int64_t, uint8_t *, int, const std::atomic_bool &cancel,
               std::chrono::steady_clock::time_point deadline) noexcept override
    {
        waiting_.set_value();
        while (!cancel.load()) {
            if (std::chrono::steady_clock::now() >= deadline) {
                return AVERROR(ETIMEDOUT);
            }
            std::this_thread::sleep_for(1ms);
        }
        return AVERROR_EXIT;
    }

private:
    std::promise<void> &waiting_;
};

void VerifyAvio()
{
    auto cancellation = std::make_shared<ReadCancellation>();
    Reads reads;
    auto sparse = std::make_unique<SparseSource>(reads);
    const int64_t size = sparse->Size();
    ReadOnlyAvio input(std::move(sparse), cancellation);
    assert(input.Init() == 0);
    const auto progressStart = ReadOnlyAvio::Clock::now();
    input.BeginOperation(1024, 1s, 3s);
    const auto progressEnd = ReadOnlyAvio::Clock::now();
    AVIOContext *io = input.Context();
    const int64_t far = (INT64_C(1) << 32) + 37;
    uint8_t data[8] {};
    assert(avio_size(io) == size);
    assert(avio_seek(io, far, SEEK_SET) == far);
    assert(avio_read(io, data, 1) == 1 && data[0] == 42 && reads.offset == far);
    assert(reads.deadline >= progressStart + 1s && reads.deadline <= progressEnd + 1s);

    assert(io->seek(io->opaque, 0, AVSEEK_SIZE | AVSEEK_FORCE) == size);
    assert(io->seek(io->opaque, -2, SEEK_END | AVSEEK_FORCE) == size - 2);
    assert(io->seek(io->opaque, 1, SEEK_CUR) == size - 1);
    assert(io->seek(io->opaque, std::numeric_limits<int64_t>::max(), SEEK_CUR) == AVERROR(EINVAL));
    assert(io->seek(io->opaque, std::numeric_limits<int64_t>::min(), SEEK_CUR) == AVERROR(EINVAL));
    assert(io->seek(io->opaque, 1, SEEK_END) == AVERROR(EINVAL));
    assert(io->seek(io->opaque, -1, SEEK_SET) == AVERROR(EINVAL));
    assert(io->read_packet(io->opaque, data, sizeof(data)) == 1);
    assert(io->read_packet(io->opaque, data, sizeof(data)) == AVERROR_EOF);
    std::printf("AVIO range reached offset %lld and EOF at the declared end\n", static_cast<long long>(far));

    ReadOnlyAvio limited(std::make_unique<SparseSource>(reads), cancellation);
    assert(limited.Init() == 0);
    const auto operationStart = ReadOnlyAvio::Clock::now();
    limited.BeginOperation(2, 3s, 1s);
    const auto operationEnd = ReadOnlyAvio::Clock::now();
    auto *budget = limited.Context();
    assert(budget->read_packet(budget->opaque, data, sizeof(data)) == 2);
    assert(reads.deadline >= operationStart + 1s && reads.deadline <= operationEnd + 1s);
    assert(budget->read_packet(budget->opaque, data, sizeof(data)) == AVERROR(ENOBUFS));

    ReadOnlyAvio ended(std::make_unique<EndedSource>(), cancellation);
    assert(ended.Init() == 0);
    ended.BeginOperation(1024, 1s, 3s);
    assert(avio_read(ended.Context(), data, 1) == AVERROR(EIO));

    ReadOnlyAvio stalled(std::make_unique<SlowSource>(), cancellation);
    assert(stalled.Init() == 0);
    stalled.BeginOperation(1024, 1ms, 1s);
    assert(avio_read(stalled.Context(), data, 1) == AVERROR(ETIMEDOUT));

    std::promise<void> waiting;
    ReadOnlyAvio blocked(std::make_unique<WaitingSource>(waiting), cancellation);
    assert(blocked.Init() == 0);
    auto result = std::async(std::launch::async, [&] {
        blocked.BeginOperation(1024, 1s, 3s);
        return avio_read(blocked.Context(), data, 1);
    });
    assert(waiting.get_future().wait_for(1s) == std::future_status::ready);
    cancellation->Cancel();
    assert(result.wait_for(1s) == std::future_status::ready && result.get() == AVERROR_EXIT);
    std::puts("AVIO caps bytes, rejects premature EOF and returns distinct stall/cancel errors");
}

void VerifyDemux(const std::vector<uint8_t> &bytes)
{
    Reads reads;
    auto cancellation = std::make_shared<ReadCancellation>();
    std::unique_ptr<NetworkDemuxer> demux;
    const int opened = NetworkDemuxer::Open(std::make_unique<MemorySource>(bytes, reads), cancellation, demux);
    if (opened < 0) {
        char error[AV_ERROR_MAX_STRING_SIZE] {};
        av_strerror(opened, error, sizeof(error));
        std::fprintf(stderr, "Could not open the synthetic MP4: %s\n", error);
    }
    assert(opened == 0 && demux);
    assert(demux->StreamCount() == 2);
    const StreamInfo video = demux->Stream(0);
    const StreamInfo audio = demux->Stream(1);
    assert(video.parameters->codec_id == AV_CODEC_ID_MPEG4);
    assert(audio.parameters->codec_id == AV_CODEC_ID_AAC);

    AVPacket *packet = av_packet_alloc();
    assert(packet);
    assert(demux->Read(packet) == AVERROR(EINVAL) && !packet->buf);
    assert(demux->SelectStream(-1) == AVERROR(EINVAL));
    assert(demux->SelectStream(0) == 0);
    assert(demux->Read(packet) == 0 && packet->stream_index == 0 && packet->size > 0);
    const int64_t first = packet->pts;
    const int64_t target = av_rescale_q(1500, AVRational{1, 1000}, video.timeBase);
    assert(demux->Seek(target) == 0 && demux->Read(packet) == 0);
    assert(packet->stream_index == 0 && packet->pts > first && packet->pts <= target &&
           (packet->flags & AV_PKT_FLAG_KEY));
    std::printf("Video stream 0 first PTS %lld, seek target %lld, landed %lld, time base %d/%d\n",
                static_cast<long long>(first), static_cast<long long>(target), static_cast<long long>(packet->pts),
                video.timeBase.num, video.timeBase.den);

    int packets = 1;
    int read = 0;
    while (packets <= 36 && (read = demux->Read(packet)) == 0) {
        assert(packet->stream_index == 0);
        ++packets;
    }
    assert(read == AVERROR_EOF && !packet->buf && packets > 1);

    assert(demux->SelectStream(1) == 0);
    assert(demux->Seek(av_rescale_q(500, AVRational{1, 1000}, audio.timeBase)) == 0);
    assert(demux->Read(packet) == 0 && packet->stream_index == 1 && packet->size > 0);
    std::printf("After video EOF, audio stream 1 resumed at PTS %lld, time base %d/%d\n",
                static_cast<long long>(packet->pts), audio.timeBase.num, audio.timeBase.den);
    assert(reads.calls > 100 && reads.total > 0);
    std::printf("Custom I/O performed %zu short reads and supplied %zu bytes\n", reads.calls, reads.total);

    cancellation->Cancel();
    assert(demux->Read(packet) == AVERROR_EXIT && !packet->buf);
    av_packet_free(&packet);
    demux.reset();
    assert(reads.destroyed);
}

void VerifyFixedFormat()
{
    const char *lines = "ffconcat version 1.0\nfile fixture.mp4\n";
    std::vector<uint8_t> content(lines, lines + std::strlen(lines));
    Reads reads;
    std::unique_ptr<NetworkDemuxer> demux;
    const int result = NetworkDemuxer::Open(
        std::make_unique<MemorySource>(content, reads), std::make_shared<ReadCancellation>(), demux);
    assert(result < 0 && !demux && reads.destroyed);
    std::puts("Fixed MOV input rejected text recognized as a playlist");
}
} // namespace

int main(int argc, char **argv)
{
    assert(argc == 2);
    std::ifstream file(argv[1], std::ios::binary);
    assert(file);
    const std::vector<uint8_t> bytes{std::istreambuf_iterator<char>(file), std::istreambuf_iterator<char>()};
    assert(!bytes.empty());
    const unsigned version = avformat_version();
    std::printf("Linked FFmpeg %s, libavformat %u.%u.%u, synthetic input %zu bytes\n",
                av_version_info(), version >> 16, (version >> 8) & 255U, version & 255U, bytes.size());
    VerifyAvio();
    VerifyDemux(bytes);
    VerifyFixedFormat();
    VerifySmbAdapter(bytes);
    return 0;
}
