#include "SmbDemuxSource.h"

#include <cerrno>
#include <cstring>
#include <new>
#include <utility>

extern "C" {
#include <libavutil/error.h>
}

namespace hyplayer::networkdemux {
namespace {
int ReadError(smb::Error error)
{
    switch (error) {
        case smb::Error::Canceled: return AVERROR_EXIT;
        case smb::Error::Timeout: return AVERROR(ETIMEDOUT);
        case smb::Error::NotFound: return AVERROR(ENOENT);
        case smb::Error::Authentication:
        case smb::Error::AccessDenied:
        case smb::Error::SecurityPolicy: return AVERROR(EACCES);
        case smb::Error::InvalidArgument: return AVERROR(EINVAL);
        default: return AVERROR(EIO);
    }
}

class SmbDemuxSource final : public ByteSource {
public:
    explicit SmbDemuxSource(std::unique_ptr<smb::File> file) : file_(std::move(file)) {}

    int64_t Size() const noexcept override { return static_cast<int64_t>(file_->Size()); }

    int ReadAt(int64_t offset, uint8_t *destination, int length,
               const std::atomic_bool &cancel, std::chrono::steady_clock::time_point deadline) noexcept override
    {
        try {
            // A canceled demux session has no future reads. Stop the SMB wait and destroy its connection.
            auto result = file_->Read(static_cast<uint64_t>(offset), static_cast<uint32_t>(length), cancel, cancel,
                deadline);
            if (result.error != smb::Error::Ok) {
                return ReadError(result.error);
            }
            if (result.value.size() > static_cast<size_t>(length)) {
                return AVERROR(EIO);
            }
            if (!result.value.empty()) {
                std::memcpy(destination, result.value.data(), result.value.size());
            }
            return static_cast<int>(result.value.size());
        } catch (const std::bad_alloc &) {
            return AVERROR(ENOMEM);
        } catch (...) {
            return AVERROR(EIO);
        }
    }

private:
    std::unique_ptr<smb::File> file_;
};
} // namespace

int OpenSmbDemuxer(const smb::Endpoint &endpoint, smb::Credentials &credentials, const std::string &path,
                   std::shared_ptr<ReadCancellation> cancellation, std::unique_ptr<NetworkDemuxer> &result)
{
    result.reset();
    if (!cancellation) {
        return AVERROR(EINVAL);
    }
    try {
        auto opened = smb::File::Open(endpoint, credentials, path, cancellation->Flag());
        if (opened.error != smb::Error::Ok) {
            return ReadError(opened.error);
        }
        auto source = std::make_unique<SmbDemuxSource>(std::move(opened.value));
        return NetworkDemuxer::Open(std::move(source), std::move(cancellation), result);
    } catch (const std::bad_alloc &) {
        return AVERROR(ENOMEM);
    } catch (...) {
        return AVERROR(EIO);
    }
}
} // namespace hyplayer::networkdemux
