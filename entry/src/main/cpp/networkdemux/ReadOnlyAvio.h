#ifndef HYPLAYER_READ_ONLY_AVIO_H
#define HYPLAYER_READ_ONLY_AVIO_H

#include "NetworkDemuxer.h"

#include <chrono>

struct AVIOContext;

namespace hyplayer::networkdemux {
class ReadOnlyAvio {
public:
    using Clock = std::chrono::steady_clock;

    ReadOnlyAvio(std::unique_ptr<ByteSource> source, std::shared_ptr<ReadCancellation> cancellation);
    ReadOnlyAvio(const ReadOnlyAvio &) = delete;
    ReadOnlyAvio &operator=(const ReadOnlyAvio &) = delete;
    ~ReadOnlyAvio();

    int Init();
    AVIOContext *Context() const { return context_; }
    void BeginOperation(int64_t bytes, Clock::duration stall, Clock::duration duration);
    int Status();
    int Finish(int result);

    static int Interrupt(void *opaque);

private:
    static int ReadCallback(void *opaque, uint8_t *buffer, int length);
    static int64_t SeekCallback(void *opaque, int64_t offset, int whence);
    int Read(uint8_t *buffer, int length);
    int64_t Seek(int64_t offset, int whence);
    int Fail(int error);

    std::unique_ptr<ByteSource> source_;
    std::shared_ptr<ReadCancellation> cancellation_;
    AVIOContext *context_ = nullptr;
    int64_t size_ = 0;
    int64_t position_ = 0;
    int64_t remaining_ = 0;
    int error_ = 0;
    Clock::time_point deadline_;
    Clock::time_point lastProgress_;
    Clock::duration stall_ {};
};
} // namespace hyplayer::networkdemux

#endif
