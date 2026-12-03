#include "SystemDemuxer.h"

#include <multimedia/player_framework/native_avbuffer.h>
#include <multimedia/player_framework/native_avcodec_base.h>
#include <multimedia/player_framework/native_avdemuxer.h>
#include <multimedia/player_framework/native_avsource.h>

#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

#include <array>
#include <atomic>
#include <cassert>
#include <chrono>
#include <cstring>
#include <future>
#include <iostream>
#include <limits>
#include <utility>

using namespace hyplayer::systemdemux;
using namespace std::chrono_literals;

struct OH_AVSource {
    int fd;
};

struct OH_AVDemuxer {
    OH_AVSource *source;
    std::array<bool, 2> selected{};
    std::array<unsigned int, 2> cursor{};
};

struct OH_AVFormat {
    int track;
};

struct OH_AVBuffer {
    int capacity;
    OH_AVCodecBufferAttr attrs{};
    std::array<uint8_t, 6> data{{0, 0, 1, 2, 3, 0}};
};

namespace {

enum class Fault { None, TryAgain, Incomplete, Offset, EosData, Protected };
Fault fault = Fault::None;
int formatTrackCount = 2;
int sourceCalls = 0;
int lastOwnedFd = -1;
int selectCalls = 0;
int seekCalls = 0;
int readCalls = 0;
bool rejectSeek = false;
bool rejectSelect = false;
bool rejectBuffer = false;
bool demuxAlive = false;
std::atomic<int> activeReads{0};
std::promise<void> *readEntered = nullptr;
std::shared_future<void> resumeRead;

} // namespace

extern "C" {
const char *OH_MD_KEY_TRACK_COUNT = "track_count";
const char *OH_MD_KEY_DURATION = "duration";
const char *OH_MD_KEY_TRACK_TYPE = "track_type";
const char *OH_MD_KEY_CODEC_MIME = "codec_mime";
const char *OH_MD_KEY_WIDTH = "width";
const char *OH_MD_KEY_HEIGHT = "height";
const char *OH_MD_KEY_AUD_CHANNEL_COUNT = "audio_channels";
const char *OH_MD_KEY_AUD_SAMPLE_RATE = "audio_sample_rate";
}

OH_AVSource *OH_AVSource_CreateWithFD(int32_t fd, int64_t offset, int64_t size)
{
    ++sourceCalls;
    lastOwnedFd = fd;
    assert((fcntl(fd, F_GETFD) & FD_CLOEXEC) != 0);
    assert(offset == 1024 && size > 1024);
    std::array<char, 8> bytes{};
    assert(lseek(fd, offset, SEEK_SET) == offset);
    assert(read(fd, bytes.data(), bytes.size()) == static_cast<ssize_t>(bytes.size()));
    assert(std::memcmp(bytes.data() + 4, "ftyp", 4) == 0);
    return new OH_AVSource{fd};
}

OH_AVErrCode OH_AVSource_Destroy(OH_AVSource *source)
{
    assert(!demuxAlive && fcntl(source->fd, F_GETFD) >= 0);
    delete source;
    return AV_ERR_OK;
}

OH_AVFormat *OH_AVSource_GetSourceFormat(OH_AVSource *)
{
    return new OH_AVFormat{-1};
}

OH_AVFormat *OH_AVSource_GetTrackFormat(OH_AVSource *, uint32_t track)
{
    assert(track < 2);
    return new OH_AVFormat{static_cast<int>(track)};
}

void OH_AVFormat_Destroy(OH_AVFormat *format)
{
    delete format;
}

bool OH_AVFormat_GetIntValue(OH_AVFormat *format, const char *key, int32_t *out)
{
    if (key == OH_MD_KEY_TRACK_COUNT && format->track < 0) {
        *out = formatTrackCount;
    } else if (key == OH_MD_KEY_TRACK_TYPE) {
        *out = format->track == 0 ? MEDIA_TYPE_VID : MEDIA_TYPE_AUD;
    } else if (key == OH_MD_KEY_WIDTH) {
        *out = 320;
    } else if (key == OH_MD_KEY_HEIGHT) {
        *out = 180;
    } else if (key == OH_MD_KEY_AUD_CHANNEL_COUNT) {
        *out = 1;
    } else if (key == OH_MD_KEY_AUD_SAMPLE_RATE) {
        *out = 48'000;
    } else {
        return false;
    }
    return true;
}

bool OH_AVFormat_GetLongValue(OH_AVFormat *, const char *key, int64_t *out)
{
    assert(key == OH_MD_KEY_DURATION);
    *out = 2'000'000;
    return true;
}

bool OH_AVFormat_GetStringValue(OH_AVFormat *format, const char *key, const char **out)
{
    assert(key == OH_MD_KEY_CODEC_MIME);
    *out = format->track == 0 ? "video/avc" : "audio/mp4a-latm";
    return true;
}

OH_AVDemuxer *OH_AVDemuxer_CreateWithSource(OH_AVSource *source)
{
    assert(!demuxAlive);
    demuxAlive = true;
    return new OH_AVDemuxer{source};
}

OH_AVErrCode OH_AVDemuxer_Destroy(OH_AVDemuxer *demuxer)
{
    assert(demuxAlive && activeReads == 0);
    assert(fcntl(demuxer->source->fd, F_GETFD) >= 0);
    demuxAlive = false;
    delete demuxer;
    return AV_ERR_OK;
}

OH_AVErrCode OH_AVDemuxer_SelectTrackByID(OH_AVDemuxer *demuxer, uint32_t id)
{
    ++selectCalls;
    assert(id < demuxer->selected.size() && activeReads == 0);
    if (rejectSelect) {
        return AV_ERR_OPERATE_NOT_PERMIT;
    }
    demuxer->selected[id] = true;
    return AV_ERR_OK;
}

OH_AVErrCode OH_AVDemuxer_UnselectTrackByID(OH_AVDemuxer *demuxer, uint32_t id)
{
    assert(id < demuxer->selected.size() && activeReads == 0);
    demuxer->selected[id] = false;
    return AV_ERR_OK;
}

OH_AVErrCode OH_AVDemuxer_SeekToTime(OH_AVDemuxer *demuxer, int64_t ms, OH_AVSeekMode mode)
{
    ++seekCalls;
    assert(activeReads == 0 && ms == 1000 && mode == SEEK_MODE_PREVIOUS_SYNC);
    if (rejectSeek) {
        return AV_ERR_IO;
    }
    for (size_t track = 0; track < demuxer->selected.size(); ++track) {
        if (demuxer->selected[track]) {
            demuxer->cursor[track] = 0;
        }
    }
    return AV_ERR_OK;
}

OH_AVBuffer *OH_AVBuffer_Create(int32_t capacity)
{
    return rejectBuffer ? nullptr : new OH_AVBuffer{capacity};
}

OH_AVErrCode OH_AVBuffer_Destroy(OH_AVBuffer *buffer)
{
    assert(activeReads == 0);
    delete buffer;
    return AV_ERR_OK;
}

OH_AVErrCode OH_AVBuffer_GetBufferAttr(OH_AVBuffer *buffer, OH_AVCodecBufferAttr *attrs)
{
    *attrs = buffer->attrs;
    return AV_ERR_OK;
}

int32_t OH_AVBuffer_GetCapacity(OH_AVBuffer *buffer)
{
    return buffer->capacity;
}

uint8_t *OH_AVBuffer_GetAddr(OH_AVBuffer *buffer)
{
    return buffer->data.data();
}

OH_AVErrCode OH_AVDemuxer_ReadSampleBuffer(OH_AVDemuxer *demuxer, uint32_t id, OH_AVBuffer *buffer)
{
    ++readCalls;
    assert(id < demuxer->selected.size() && demuxer->selected[id]);
    assert(fcntl(demuxer->source->fd, F_GETFD) >= 0);
    if (readEntered != nullptr) {
        ++activeReads;
        readEntered->set_value();
        resumeRead.wait();
        --activeReads;
    }
    switch (std::exchange(fault, Fault::None)) {
        case Fault::TryAgain:
            return AV_ERR_TRY_AGAIN_LATER;
        case Fault::Incomplete:
            buffer->attrs = {0, 1, 0, AVCODEC_BUFFER_FLAGS_INCOMPLETE_FRAME};
            return AV_ERR_OK;
        case Fault::Offset:
            buffer->attrs = {0, 1, std::numeric_limits<int32_t>::max(), 0};
            return AV_ERR_OK;
        case Fault::EosData:
            buffer->attrs = {0, 1, 0, AVCODEC_BUFFER_FLAGS_EOS};
            return AV_ERR_OK;
        case Fault::Protected:
            return AV_ERR_DRM_DECRYPT_FAILED;
        case Fault::None:
            break;
    }
    if (demuxer->cursor[id]++ == 0) {
        buffer->attrs = {id == 0 ? 33'333 : -21'333, 3, 2, AVCODEC_BUFFER_FLAGS_SYNC_FRAME};
    } else {
        buffer->attrs = {2'000'000, 0, 0, AVCODEC_BUFFER_FLAGS_EOS | AVCODEC_BUFFER_FLAGS_DISCARD};
    }
    return AV_ERR_OK;
}

int main(int argc, char **argv)
{
    assert(argc == 2);
    const int fd = open(argv[1], O_RDONLY);
    assert(fd >= 0);
    struct stat file {};
    assert(fstat(fd, &file) == 0);
    const int64_t length = file.st_size - 1024 - 257;
    assert(length > 0);

    std::unique_ptr<SystemDemuxer> demux;
    for (const auto range : {FdRange{-1, 1024, length}, FdRange{fd, -1, length}, FdRange{fd, 1024, 0},
         FdRange{fd, 1024, file.st_size}, FdRange{fd, std::numeric_limits<int64_t>::max(), length}}) {
        assert(SystemDemuxer::Open(range, Protection::Clear, demux).error == Error::InvalidArgument);
    }
    const FdRange range{fd, 1024, length};
    assert(SystemDemuxer::Open(range, Protection::Protected, demux).error == Error::ProtectedContent);
    assert(SystemDemuxer::Open(range, Protection::Unknown, demux).error == Error::Unsupported);
    assert(SystemDemuxer::Open(range, Protection::Clear, demux, 0).error == Error::InvalidArgument);
    assert(sourceCalls == 0);
    int pipeEnds[2];
    assert(pipe(pipeEnds) == 0);
    assert(SystemDemuxer::Open({pipeEnds[0], 0, 1}, Protection::Clear, demux).error == Error::Unsupported);
    close(pipeEnds[0]);
    close(pipeEnds[1]);

    formatTrackCount = SystemDemuxer::MaxTrackCount + 1;
    assert(SystemDemuxer::Open(range, Protection::Clear, demux).error == Error::InvalidData);
    assert(fcntl(lastOwnedFd, F_GETFD) == -1);
    formatTrackCount = 2;
    rejectBuffer = true;
    assert(SystemDemuxer::Open(range, Protection::Clear, demux).error == Error::NoMemory);
    assert(!demuxAlive && fcntl(lastOwnedFd, F_GETFD) == -1);
    rejectBuffer = false;

    assert(SystemDemuxer::Open(range, Protection::Clear, demux, 6));
    assert(SystemDemuxer::Open({fd, 0, -1}, Protection::Clear, demux).error == Error::InvalidArgument && demux);
    close(fd);
    assert(fcntl(lastOwnedFd, F_GETFD) >= 0);
    assert(demux->Info().durationUs == 2'000'000);
    assert(demux->Info().tracks[0].width == 320 && demux->Info().tracks[1].sampleRate == 48'000);
    Format format;
    assert(demux->CopyTrackFormat(0, format) && format->track == 0);
    assert(demux->CopyTrackFormat(2, format).error == Error::InvalidArgument && !format);

    Sample sample;
    assert(demux->Read(0, sample).error == Error::InvalidState);
    assert(demux->Read(2, sample).error == Error::InvalidArgument);
    assert(demux->Seek(1000, SeekMode::PreviousSync).error == Error::InvalidState);
    rejectSelect = true;
    assert(demux->Select(0).error == Error::InvalidState);
    assert(demux->Read(0, sample).error == Error::InvalidState);
    rejectSelect = false;
    assert(demux->Select(0) && demux->Select(0) && demux->Select(1) && selectCalls == 3);
    fault = Fault::TryAgain;
    assert(demux->Read(0, sample).error == Error::TryAgain);
    assert(demux->Read(0, sample) && sample.ptsUs == 33'333 && sample.generation == 0);
    assert((sample.bytes == std::vector<uint8_t>{1, 2, 3}));
    assert(demux->Read(1, sample) && sample.ptsUs == -21'333);
    assert(demux->Read(0, sample) && sample.EndOfStream() && sample.bytes.empty());
    const int readsBeforeEos = readCalls;
    assert(demux->Read(0, sample) && sample.EndOfStream() && readCalls == readsBeforeEos);
    assert(demux->Read(1, sample) && sample.EndOfStream());

    for (const auto milliseconds : {int64_t{-1}, int64_t{2001}, std::numeric_limits<int64_t>::max()}) {
        assert(demux->Seek(milliseconds, SeekMode::PreviousSync).error == Error::InvalidArgument);
    }
    assert(seekCalls == 0);
    assert(demux->Unselect(1));
    rejectSeek = true;
    const auto failedSeek = demux->Seek(1000, SeekMode::PreviousSync);
    assert(failedSeek.error == Error::Io && failedSeek.nativeCode == AV_ERR_IO);
    assert(demux->Read(0, sample).error == Error::Io && !sample.EndOfStream() && sample.bytes.empty());
    rejectSeek = false;
    assert(demux->Seek(1000, SeekMode::PreviousSync));
    assert(demux->Read(0, sample) && !sample.EndOfStream() && sample.generation == 1);
    assert(demux->Read(1, sample).error == Error::InvalidState);
    assert(demux->Select(1));
    assert(demux->Read(1, sample) && sample.EndOfStream() && sample.generation == 1);
    assert(demux->Seek(1000, SeekMode::PreviousSync));
    assert(demux->Read(1, sample) && !sample.EndOfStream() && sample.generation == 2);

    for (const auto &scenario : {std::pair{Fault::Offset, Error::InvalidData},
         std::pair{Fault::Incomplete, Error::SampleTooLarge}, std::pair{Fault::EosData, Error::InvalidData}}) {
        fault = scenario.first;
        assert(demux->Read(0, sample).error == scenario.second && sample.bytes.empty() && !sample.EndOfStream());
        const int readsBeforeFailure = readCalls;
        assert(demux->Read(0, sample).error == scenario.second && readCalls == readsBeforeFailure);
        assert(demux->Seek(1000, SeekMode::PreviousSync));
    }

    const auto checkReadSerialization = [&](auto operation) {
        std::promise<void> entered;
        std::promise<void> resume;
        readEntered = &entered;
        resumeRead = resume.get_future().share();
        auto reader = std::async(std::launch::async, [&] { return demux->Read(0, sample); });
        assert(entered.get_future().wait_for(2s) == std::future_status::ready);
        auto control = std::async(std::launch::async, operation);
        assert(control.wait_for(20ms) == std::future_status::timeout);
        resume.set_value();
        assert(reader.get());
        control.get();
        readEntered = nullptr;
    };
    checkReadSerialization([&] { assert(demux->Seek(1000, SeekMode::PreviousSync)); });
    checkReadSerialization([&] { demux->Close(); });

    demux->Close();
    assert(fcntl(lastOwnedFd, F_GETFD) == -1 && !demuxAlive);
    assert(demux->Read(0, sample).error == Error::Closed && sample.bytes.empty());
    assert(demux->Select(0).error == Error::Closed);
    assert(demux->Seek(1000, SeekMode::PreviousSync).error == Error::Closed);

    const int reopenFd = open(argv[1], O_RDONLY);
    assert(reopenFd >= 0);
    assert(SystemDemuxer::Open({reopenFd, 1024, length}, Protection::Clear, demux, 6));
    close(reopenFd);
    assert(demux->Select(0) && demux->Select(1));
    fault = Fault::Protected;
    assert(demux->Read(0, sample).error == Error::ProtectedContent);
    assert(demux->Read(1, sample).error == Error::ProtectedContent);
    assert(demux->Seek(1000, SeekMode::PreviousSync).error == Error::ProtectedContent);
    std::cout << "S-04 host demux checks passed\n";
}
