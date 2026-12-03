#ifndef HYPLAYER_SYSTEM_DEMUXER_H
#define HYPLAYER_SYSTEM_DEMUXER_H

#include <cstdint>
#include <memory>
#include <string>
#include <vector>

struct OH_AVFormat;

namespace hyplayer::systemdemux {

enum class Error {
    Ok,
    InvalidArgument,
    Closed,
    InvalidState,
    Unsupported,
    ProtectedContent,
    PermissionDenied,
    Io,
    NoMemory,
    SampleTooLarge,
    InvalidData,
    Timeout,
    TryAgain,
    ServiceDied,
    StreamChanged,
    NativeFailure,
};

struct Status {
    Error error = Error::Ok;
    const char *operation = "";
    int32_t nativeCode = 0;
    int systemError = 0;

    explicit operator bool() const noexcept { return error == Error::Ok; }
};

const char *ErrorName(Error error) noexcept;
Status NativeStatus(int32_t code, const char *operation) noexcept;

struct FdRange {
    int fd;
    int64_t offset;
    int64_t length;
};

enum class Protection { Unknown, Clear, Protected };
enum class TrackKind { Other, Audio, Video, Subtitle };
enum class SeekMode { PreviousSync, NextSync, ClosestSync };

struct TrackInfo {
    uint32_t id = 0;
    TrackKind kind = TrackKind::Other;
    std::string mime;
    int32_t width = 0;
    int32_t height = 0;
    int32_t channelCount = 0;
    int32_t sampleRate = 0;
};

struct SourceInfo {
    int64_t durationUs = -1;
    std::vector<TrackInfo> tracks;
};

struct Sample {
    int64_t ptsUs = 0;
    uint32_t flags = 0;
    uint64_t generation = 0;
    std::vector<uint8_t> bytes;

    bool EndOfStream() const noexcept;
};

struct FormatDeleter {
    void operator()(OH_AVFormat *format) const noexcept;
};

using Format = std::unique_ptr<OH_AVFormat, FormatDeleter>;

class SystemDemuxer {
public:
    static constexpr int32_t DefaultSampleCapacity = 4 * 1024 * 1024;
    static constexpr int32_t MaxSampleCapacity = 32 * 1024 * 1024;
    static constexpr int32_t MaxTrackCount = 256;

    // The caller owns the original FD and can close it when Open returns.
    // A trusted caller supplies the clear-media decision and a stable local file.
    static Status Open(FdRange range, Protection protection, std::unique_ptr<SystemDemuxer> &out,
                       int32_t sampleCapacity = DefaultSampleCapacity);
    ~SystemDemuxer();

    const SourceInfo &Info() const noexcept { return info_; }
    Status CopyTrackFormat(uint32_t trackId, Format &format);
    Status Select(uint32_t trackId);
    Status Unselect(uint32_t trackId);
    Status Read(uint32_t trackId, Sample &sample);
    Status Seek(int64_t milliseconds, SeekMode mode);
    void Close();

private:
    struct State;

    SystemDemuxer();
    Status SetSelected(uint32_t trackId, bool selected);

    std::unique_ptr<State> state_;
    SourceInfo info_;
};

} // namespace hyplayer::systemdemux

#endif
