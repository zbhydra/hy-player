#include "ReadOnlyAvio.h"

#include <algorithm>
#include <cerrno>
#include <cstdio>
#include <utility>

extern "C" {
#include <libavformat/avio.h>
#include <libavutil/error.h>
#include <libavutil/mem.h>
}

namespace hyplayer::networkdemux {
namespace {
constexpr int BUFFER_SIZE = 64 * 1024;
}

ReadOnlyAvio::ReadOnlyAvio(std::unique_ptr<ByteSource> source, std::shared_ptr<ReadCancellation> cancellation)
    : source_(std::move(source)), cancellation_(std::move(cancellation))
{
}

ReadOnlyAvio::~ReadOnlyAvio()
{
    if (context_) {
        // FFmpeg can replace the original buffer during probing.
        av_freep(&context_->buffer);
        avio_context_free(&context_);
    }
}

int ReadOnlyAvio::Init()
{
    if (!source_ || !cancellation_ || (size_ = source_->Size()) <= 0) {
        return AVERROR(EINVAL);
    }
    auto *buffer = static_cast<uint8_t *>(av_malloc(BUFFER_SIZE));
    if (!buffer) {
        return AVERROR(ENOMEM);
    }
    context_ = avio_alloc_context(buffer, BUFFER_SIZE, 0, this, ReadCallback, nullptr, SeekCallback);
    if (!context_) {
        av_free(buffer);
        return AVERROR(ENOMEM);
    }
    return 0;
}

void ReadOnlyAvio::BeginOperation(int64_t bytes, Clock::duration stall, Clock::duration duration)
{
    remaining_ = bytes;
    stall_ = stall;
    lastProgress_ = Clock::now();
    deadline_ = lastProgress_ + duration;
}

int ReadOnlyAvio::Fail(int error)
{
    error_ = error;
    return error;
}

int ReadOnlyAvio::Status()
{
    if (error_ < 0) {
        return error_;
    }
    if (cancellation_->Flag().load()) {
        return Fail(AVERROR_EXIT);
    }
    auto now = Clock::now();
    if (now >= deadline_ || now - lastProgress_ >= stall_) {
        return Fail(AVERROR(ETIMEDOUT));
    }
    return 0;
}

int ReadOnlyAvio::Finish(int result)
{
    int error = Status();
    return error < 0 ? error : result;
}

int ReadOnlyAvio::Interrupt(void *opaque)
{
    return static_cast<ReadOnlyAvio *>(opaque)->Status() < 0;
}

int ReadOnlyAvio::ReadCallback(void *opaque, uint8_t *buffer, int length)
{
    return static_cast<ReadOnlyAvio *>(opaque)->Read(buffer, length);
}

int64_t ReadOnlyAvio::SeekCallback(void *opaque, int64_t offset, int whence)
{
    return static_cast<ReadOnlyAvio *>(opaque)->Seek(offset, whence);
}

int ReadOnlyAvio::Read(uint8_t *buffer, int length)
{
    if (int error = Status(); error < 0) {
        return error;
    }
    if (!buffer || length <= 0) {
        return AVERROR(EINVAL);
    }
    if (position_ == size_) {
        return AVERROR_EOF;
    }
    if (remaining_ <= 0) {
        return Fail(AVERROR(ENOBUFS));
    }
    const int request = static_cast<int>(std::min<int64_t>({length, BUFFER_SIZE, remaining_, size_ - position_}));
    const auto deadline = std::min(deadline_, lastProgress_ + stall_);
    const int count = source_->ReadAt(position_, buffer, request, cancellation_->Flag(), deadline);
    if (int error = Status(); error < 0) {
        return error;
    }
    if (count < 0 && count != AVERROR_EOF) {
        return Fail(count);
    }
    if (count <= 0 || count > request) {
        return Fail(AVERROR(EIO));
    }
    position_ += count;
    remaining_ -= count;
    lastProgress_ = Clock::now();
    return count;
}

int64_t ReadOnlyAvio::Seek(int64_t offset, int whence)
{
    if (int error = Status(); error < 0) {
        return error;
    }
    int64_t base = 0;
    switch (whence & ~AVSEEK_FORCE) {
        case AVSEEK_SIZE: return size_;
        case SEEK_SET: break;
        case SEEK_CUR: base = position_; break;
        case SEEK_END: base = size_; break;
        default: return AVERROR(EINVAL);
    }
    if (offset < -base || offset > size_ - base) {
        return AVERROR(EINVAL);
    }
    position_ = base + offset;
    return position_;
}
} // namespace hyplayer::networkdemux
