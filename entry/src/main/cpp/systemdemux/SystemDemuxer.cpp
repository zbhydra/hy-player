#include "SystemDemuxer.h"

#include <multimedia/player_framework/native_avbuffer.h>
#include <multimedia/player_framework/native_avcodec_base.h>
#include <multimedia/player_framework/native_avdemuxer.h>
#include <multimedia/player_framework/native_avsource.h>

#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

#include <algorithm>
#include <cerrno>
#include <cstring>
#include <limits>
#include <mutex>
#include <new>
#include <optional>

namespace hyplayer::systemdemux {
namespace {

constexpr size_t MaxMimeLength = 127;

class OwnedFd {
public:
    ~OwnedFd() { Reset(); }

    int Get() const noexcept { return fd_; }

    void Reset(int fd = -1) noexcept
    {
        if (fd_ >= 0) {
            close(fd_);
        }
        fd_ = fd;
    }

    OwnedFd() = default;
    OwnedFd(const OwnedFd &) = delete;
    OwnedFd &operator=(const OwnedFd &) = delete;

private:
    int fd_ = -1;
};

struct TrackState {
    bool selected = false;
    std::optional<OH_AVCodecBufferAttr> eos;
    Status readFailure;
};

Status PosixStatus(const char *operation, int error)
{
    switch (error) {
        case EBADF:
            return {Error::InvalidArgument, operation, 0, error};
        case EACCES:
        case EPERM:
            return {Error::PermissionDenied, operation, 0, error};
        case ENOMEM:
            return {Error::NoMemory, operation, 0, error};
        default:
            return {Error::Io, operation, 0, error};
    }
}

Status OpenRange(FdRange range, OwnedFd &owned)
{
    if (range.fd < 0 || range.offset < 0 || range.length <= 0) {
        return {Error::InvalidArgument, "file range"};
    }

    int fd;
    do {
        fd = fcntl(range.fd, F_DUPFD_CLOEXEC, 0);
    } while (fd < 0 && errno == EINTR);
    if (fd < 0) {
        return PosixStatus("fcntl(F_DUPFD_CLOEXEC)", errno);
    }
    owned.Reset(fd);

    const int flags = fcntl(fd, F_GETFL);
    if (flags < 0) {
        return PosixStatus("fcntl(F_GETFL)", errno);
    }
    if ((flags & O_ACCMODE) == O_WRONLY) {
        return {Error::PermissionDenied, "file descriptor access"};
    }
#ifdef O_PATH
    if ((flags & O_PATH) != 0) {
        return {Error::InvalidArgument, "file descriptor access"};
    }
#endif

    struct stat fileStat {};
    if (fstat(fd, &fileStat) != 0) {
        return PosixStatus("fstat", errno);
    }
    if (!S_ISREG(fileStat.st_mode)) {
        return {Error::Unsupported, "file descriptor type"};
    }
    if (fileStat.st_size <= 0 || range.offset >= fileStat.st_size ||
        range.length > fileStat.st_size - range.offset) {
        return {Error::InvalidArgument, "file range"};
    }
    return {};
}

TrackKind KindOf(int32_t type)
{
    switch (type) {
        case MEDIA_TYPE_AUD:
            return TrackKind::Audio;
        case MEDIA_TYPE_VID:
            return TrackKind::Video;
        case MEDIA_TYPE_SUBTITLE:
            return TrackKind::Subtitle;
        default:
            return TrackKind::Other;
    }
}

int32_t ReadPositiveInt(OH_AVFormat *format, const char *key)
{
    int32_t value = 0;
    return OH_AVFormat_GetIntValue(format, key, &value) && value > 0 ? value : 0;
}

Status ReadSourceInfo(OH_AVSource *source, SourceInfo &info)
{
    const Format format(OH_AVSource_GetSourceFormat(source));
    if (!format) {
        return {Error::Unsupported, "OH_AVSource_GetSourceFormat"};
    }
    int32_t trackCount = 0;
    if (!OH_AVFormat_GetIntValue(format.get(), OH_MD_KEY_TRACK_COUNT, &trackCount) ||
        trackCount <= 0 || trackCount > SystemDemuxer::MaxTrackCount) {
        return {Error::InvalidData, "source track count"};
    }
    int64_t durationUs = -1;
    if (OH_AVFormat_GetLongValue(format.get(), OH_MD_KEY_DURATION, &durationUs) && durationUs > 0) {
        info.durationUs = durationUs;
    }

    info.tracks.reserve(static_cast<size_t>(trackCount));
    for (uint32_t id = 0; id < static_cast<uint32_t>(trackCount); ++id) {
        const Format trackFormat(OH_AVSource_GetTrackFormat(source, id));
        if (!trackFormat) {
            return {Error::InvalidData, "OH_AVSource_GetTrackFormat"};
        }
        TrackInfo track;
        track.id = id;
        int32_t type = 0;
        if (OH_AVFormat_GetIntValue(trackFormat.get(), OH_MD_KEY_TRACK_TYPE, &type)) {
            track.kind = KindOf(type);
        }
        const char *mime = nullptr;
        if (OH_AVFormat_GetStringValue(trackFormat.get(), OH_MD_KEY_CODEC_MIME, &mime) && mime != nullptr) {
            const size_t length = strnlen(mime, MaxMimeLength + 1);
            if (length > MaxMimeLength) {
                return {Error::InvalidData, "track MIME length"};
            }
            track.mime.assign(mime, length);
        }
        if (track.kind == TrackKind::Video) {
            track.width = ReadPositiveInt(trackFormat.get(), OH_MD_KEY_WIDTH);
            track.height = ReadPositiveInt(trackFormat.get(), OH_MD_KEY_HEIGHT);
        } else if (track.kind == TrackKind::Audio) {
            track.channelCount = ReadPositiveInt(trackFormat.get(), OH_MD_KEY_AUD_CHANNEL_COUNT);
            track.sampleRate = ReadPositiveInt(trackFormat.get(), OH_MD_KEY_AUD_SAMPLE_RATE);
        }
        info.tracks.push_back(std::move(track));
    }
    return {};
}

std::optional<OH_AVSeekMode> NativeSeekMode(SeekMode mode)
{
    switch (mode) {
        case SeekMode::PreviousSync:
            return SEEK_MODE_PREVIOUS_SYNC;
        case SeekMode::NextSync:
            return SEEK_MODE_NEXT_SYNC;
        case SeekMode::ClosestSync:
            return SEEK_MODE_CLOSEST_SYNC;
    }
    return std::nullopt;
}

Status ReadPayload(OH_AVBuffer *buffer, int32_t sampleCapacity, OH_AVCodecBufferAttr &attr, Sample &out)
{
    const auto getAttr = NativeStatus(OH_AVBuffer_GetBufferAttr(buffer, &attr), "OH_AVBuffer_GetBufferAttr");
    if (!getAttr) {
        return getAttr;
    }

    const int32_t capacity = std::min(sampleCapacity, OH_AVBuffer_GetCapacity(buffer));
    if ((attr.flags & AVCODEC_BUFFER_FLAGS_INCOMPLETE_FRAME) != 0) {
        return {Error::SampleTooLarge, "incomplete sample"};
    }
    if (capacity < 0 || attr.offset < 0 || attr.offset > capacity || attr.size < 0 ||
        attr.size > capacity - attr.offset) {
        return {Error::InvalidData, "sample buffer bounds"};
    }
    if ((attr.flags & AVCODEC_BUFFER_FLAGS_EOS) != 0 && attr.size != 0) {
        return {Error::InvalidData, "end-of-stream sample"};
    }
    if (attr.size > 0) {
        const uint8_t *data = OH_AVBuffer_GetAddr(buffer);
        if (data == nullptr) {
            return {Error::InvalidData, "OH_AVBuffer_GetAddr"};
        }
        try {
            const uint8_t *begin = data + attr.offset;
            out.bytes.assign(begin, begin + attr.size);
        } catch (const std::bad_alloc &) {
            return {Error::NoMemory, "copy sample"};
        }
    }
    return {};
}

} // namespace

struct SystemDemuxer::State {
    std::mutex mutex;
    OwnedFd fd;
    std::unique_ptr<OH_AVSource, decltype(&OH_AVSource_Destroy)> source{nullptr, OH_AVSource_Destroy};
    std::unique_ptr<OH_AVDemuxer, decltype(&OH_AVDemuxer_Destroy)> demuxer{nullptr, OH_AVDemuxer_Destroy};
    std::unique_ptr<OH_AVBuffer, decltype(&OH_AVBuffer_Destroy)> sampleBuffer{nullptr, OH_AVBuffer_Destroy};
    int32_t sampleCapacity = 0;
    uint64_t generation = 0;
    Status seekFailure;
    Status protectionFailure;
    std::vector<TrackState> tracks;
};

const char *ErrorName(Error error) noexcept
{
    switch (error) {
        case Error::Ok: return "ok";
        case Error::InvalidArgument: return "invalid_argument";
        case Error::Closed: return "closed";
        case Error::InvalidState: return "invalid_state";
        case Error::Unsupported: return "unsupported";
        case Error::ProtectedContent: return "protected_content";
        case Error::PermissionDenied: return "permission_denied";
        case Error::Io: return "io";
        case Error::NoMemory: return "no_memory";
        case Error::SampleTooLarge: return "sample_too_large";
        case Error::InvalidData: return "invalid_data";
        case Error::Timeout: return "timeout";
        case Error::TryAgain: return "try_again";
        case Error::ServiceDied: return "service_died";
        case Error::StreamChanged: return "stream_changed";
        default: return "native_failure";
    }
}

Status NativeStatus(int32_t code, const char *operation) noexcept
{
    Error error;
    switch (code) {
        case AV_ERR_OK: return {};
        case AV_ERR_INVALID_VAL: error = Error::InvalidArgument; break;
        case AV_ERR_OPERATE_NOT_PERMIT:
        case AV_ERR_INVALID_STATE: error = Error::InvalidState; break;
        case AV_ERR_UNSUPPORT:
        case AV_ERR_UNSUPPORTED_FORMAT: error = Error::Unsupported; break;
        case AV_ERR_NO_MEMORY: error = Error::NoMemory; break;
        case AV_ERR_INPUT_DATA_ERROR: error = Error::InvalidData; break;
        case AV_ERR_IO: error = Error::Io; break;
        case AV_ERR_TIMEOUT: error = Error::Timeout; break;
        case AV_ERR_TRY_AGAIN_LATER: error = Error::TryAgain; break;
        case AV_ERR_SERVICE_DIED: error = Error::ServiceDied; break;
        case AV_ERR_STREAM_CHANGED: error = Error::StreamChanged; break;
        case AV_ERR_DRM_BASE:
        case AV_ERR_DRM_DECRYPT_FAILED: error = Error::ProtectedContent; break;
        default: error = Error::NativeFailure; break;
    }
    return {error, operation, code};
}

bool Sample::EndOfStream() const noexcept
{
    return (flags & AVCODEC_BUFFER_FLAGS_EOS) != 0;
}

void FormatDeleter::operator()(OH_AVFormat *format) const noexcept
{
    OH_AVFormat_Destroy(format);
}

SystemDemuxer::SystemDemuxer() : state_(std::make_unique<State>()) {}
SystemDemuxer::~SystemDemuxer() = default;

Status SystemDemuxer::Open(FdRange range, Protection protection, std::unique_ptr<SystemDemuxer> &out,
                           int32_t sampleCapacity)
{
    if (protection == Protection::Protected) {
        return {Error::ProtectedContent, "source protection"};
    }
    if (protection != Protection::Clear) {
        return {Error::Unsupported, "source protection unknown"};
    }
    if (sampleCapacity <= 0 || sampleCapacity > MaxSampleCapacity) {
        return {Error::InvalidArgument, "sample capacity"};
    }

    try {
        auto candidate = std::unique_ptr<SystemDemuxer>(new SystemDemuxer());
        auto &state = *candidate->state_;
        const auto fdStatus = OpenRange(range, state.fd);
        if (!fdStatus) {
            return fdStatus;
        }
        state.source.reset(OH_AVSource_CreateWithFD(state.fd.Get(), range.offset, range.length));
        if (!state.source) {
            return {Error::Unsupported, "OH_AVSource_CreateWithFD"};
        }

        const auto metadata = ReadSourceInfo(state.source.get(), candidate->info_);
        if (!metadata) {
            return metadata;
        }
        state.demuxer.reset(OH_AVDemuxer_CreateWithSource(state.source.get()));
        if (!state.demuxer) {
            return {Error::Unsupported, "OH_AVDemuxer_CreateWithSource"};
        }
        state.sampleBuffer.reset(OH_AVBuffer_Create(sampleCapacity));
        if (!state.sampleBuffer) {
            return {Error::NoMemory, "OH_AVBuffer_Create"};
        }
        state.sampleCapacity = sampleCapacity;
        state.tracks.resize(candidate->info_.tracks.size());
        out = std::move(candidate);
        return {};
    } catch (const std::bad_alloc &) {
        return {Error::NoMemory, "open demuxer"};
    }
}

Status SystemDemuxer::CopyTrackFormat(uint32_t trackId, Format &format)
{
    std::lock_guard lock(state_->mutex);
    format.reset();
    if (!state_->source) {
        return {Error::Closed, "track format"};
    }
    if (trackId >= state_->tracks.size()) {
        return {Error::InvalidArgument, "track index"};
    }
    format.reset(OH_AVSource_GetTrackFormat(state_->source.get(), trackId));
    return format ? Status{} : Status{Error::InvalidData, "OH_AVSource_GetTrackFormat"};
}

Status SystemDemuxer::Select(uint32_t trackId)
{
    return SetSelected(trackId, true);
}

Status SystemDemuxer::Unselect(uint32_t trackId)
{
    return SetSelected(trackId, false);
}

Status SystemDemuxer::SetSelected(uint32_t trackId, bool selected)
{
    std::lock_guard lock(state_->mutex);
    if (!state_->demuxer) {
        return {Error::Closed, "track selection"};
    }
    if (trackId >= state_->tracks.size()) {
        return {Error::InvalidArgument, "track index"};
    }
    auto &track = state_->tracks[trackId];
    if (track.selected == selected) {
        return {};
    }
    const auto status = selected
        ? NativeStatus(OH_AVDemuxer_SelectTrackByID(state_->demuxer.get(), trackId), "OH_AVDemuxer_SelectTrackByID")
        : NativeStatus(OH_AVDemuxer_UnselectTrackByID(state_->demuxer.get(), trackId), "OH_AVDemuxer_UnselectTrackByID");
    if (status) {
        track.selected = selected;
    }
    return status;
}

Status SystemDemuxer::Read(uint32_t trackId, Sample &sample)
{
    std::lock_guard lock(state_->mutex);
    sample.bytes.clear();
    sample.ptsUs = 0;
    sample.flags = 0;
    sample.generation = state_->generation;
    if (!state_->demuxer) {
        return {Error::Closed, "read sample"};
    }
    if (!state_->protectionFailure) {
        return state_->protectionFailure;
    }
    if (trackId >= state_->tracks.size()) {
        return {Error::InvalidArgument, "track index"};
    }
    auto &track = state_->tracks[trackId];
    if (!track.selected) {
        return {Error::InvalidState, "track selection"};
    }
    if (!state_->seekFailure) {
        return state_->seekFailure;
    }
    if (!track.readFailure) {
        return track.readFailure;
    }
    if (track.eos) {
        sample.ptsUs = track.eos->pts;
        sample.flags = track.eos->flags;
        return {};
    }

    auto *buffer = state_->sampleBuffer.get();
    const auto readCode = OH_AVDemuxer_ReadSampleBuffer(state_->demuxer.get(), trackId, buffer);
    if (readCode == AV_ERR_TRY_AGAIN_LATER) {
        return NativeStatus(readCode, "OH_AVDemuxer_ReadSampleBuffer");
    }
    if (readCode != AV_ERR_OK) {
        track.readFailure = readCode == AV_ERR_NO_MEMORY
            ? Status{Error::SampleTooLarge, "OH_AVDemuxer_ReadSampleBuffer", readCode}
            : NativeStatus(readCode, "OH_AVDemuxer_ReadSampleBuffer");
        if (track.readFailure.error == Error::ProtectedContent) {
            state_->protectionFailure = track.readFailure;
        }
        return track.readFailure;
    }

    OH_AVCodecBufferAttr attr{};
    const auto payload = ReadPayload(buffer, state_->sampleCapacity, attr, sample);
    if (!payload) {
        track.readFailure = payload;
        return payload;
    }
    sample.ptsUs = attr.pts;
    sample.flags = attr.flags;
    if (sample.EndOfStream()) {
        track.eos = attr;
    }
    return {};
}

Status SystemDemuxer::Seek(int64_t milliseconds, SeekMode mode)
{
    std::lock_guard lock(state_->mutex);
    if (!state_->demuxer) {
        return {Error::Closed, "seek"};
    }
    if (!state_->protectionFailure) {
        return state_->protectionFailure;
    }
    const auto nativeMode = NativeSeekMode(mode);
    if (!nativeMode || milliseconds < 0 || milliseconds > std::numeric_limits<int64_t>::max() / 1000 ||
        (info_.durationUs >= 0 && milliseconds > info_.durationUs / 1000)) {
        return {Error::InvalidArgument, "seek range or mode"};
    }
    if (std::none_of(state_->tracks.begin(), state_->tracks.end(), [](const TrackState &track) {
        return track.selected;
    })) {
        return {Error::InvalidState, "seek track selection"};
    }

    // A failed seek cannot establish a new cursor. Keep reads paused until the next successful seek.
    state_->seekFailure = NativeStatus(OH_AVDemuxer_SeekToTime(state_->demuxer.get(), milliseconds, *nativeMode),
                                       "OH_AVDemuxer_SeekToTime");
    if (!state_->seekFailure) {
        return state_->seekFailure;
    }
    ++state_->generation;
    for (auto &track : state_->tracks) {
        if (track.selected) {
            track.eos.reset();
            track.readFailure = {};
        }
    }
    return {};
}

void SystemDemuxer::Close()
{
    std::lock_guard lock(state_->mutex);
    state_->sampleBuffer.reset();
    state_->demuxer.reset();
    state_->source.reset();
    state_->fd.Reset();
}

} // namespace hyplayer::systemdemux
