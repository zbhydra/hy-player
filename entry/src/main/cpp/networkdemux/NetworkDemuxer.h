#ifndef HYPLAYER_NETWORK_DEMUXER_H
#define HYPLAYER_NETWORK_DEMUXER_H

#include <atomic>
#include <chrono>
#include <cstdint>
#include <memory>

extern "C" {
#include <libavcodec/codec_par.h>
#include <libavutil/rational.h>
}

struct AVPacket;

namespace hyplayer::networkdemux {
class ReadCancellation {
public:
    void Cancel() noexcept { canceled_.store(true); }
    const std::atomic_bool &Flag() const noexcept { return canceled_; }

private:
    std::atomic_bool canceled_ {false};
};

class ByteSource {
public:
    virtual ~ByteSource() = default;
    virtual int64_t Size() const noexcept = 0;
    // Returns a byte count or a negative FFmpeg error. The source must observe cancellation and the deadline.
    virtual int ReadAt(int64_t offset, uint8_t *destination, int length,
                       const std::atomic_bool &cancel, std::chrono::steady_clock::time_point deadline) noexcept = 0;
};

struct StreamInfo {
    const AVCodecParameters *parameters = nullptr;
    AVRational timeBase {0, 1};
    int64_t startTime = 0;
    int64_t duration = 0;
};

// Keep one format context on one worker. Cancellation can be signaled from another thread.
class NetworkDemuxer {
public:
    static int Open(std::unique_ptr<ByteSource> source, std::shared_ptr<ReadCancellation> cancellation,
                    std::unique_ptr<NetworkDemuxer> &result);

    NetworkDemuxer(const NetworkDemuxer &) = delete;
    NetworkDemuxer &operator=(const NetworkDemuxer &) = delete;
    ~NetworkDemuxer();

    int StreamCount() const;
    // The codec parameters are borrowed until the demuxer is destroyed.
    StreamInfo Stream(int index) const;
    int SelectStream(int index);
    // On success the caller owns the packet reference. All error returns empty the packet.
    int Read(AVPacket *packet);
    // Timestamp is in the selected stream's time base. The next packet reports the landed timestamp.
    int Seek(int64_t timestamp);

private:
    struct State;
    explicit NetworkDemuxer(std::unique_ptr<State> state);
    std::unique_ptr<State> state_;
};
} // namespace hyplayer::networkdemux

#endif
