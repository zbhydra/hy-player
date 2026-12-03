#include "SurfaceVideoSession.h"

#include <multimedia/player_framework/native_avbuffer.h>
#include <multimedia/player_framework/native_avcodec_videodecoder.h>

#include <array>
#include <cassert>
#include <deque>
#include <iostream>
#include <thread>

using namespace hyplayer::systemdemux;
using namespace std::chrono_literals;

struct NativeWindow {};
struct OH_AVFormat {};
struct OH_AVBuffer {
    OH_AVCodecBufferAttr attrs{};
    std::array<uint8_t, 16> bytes{};
};
struct OH_AVCodec {
    std::deque<OH_AVCodecBufferAttr> ready;
    OH_AVBuffer input;
    OH_AVBuffer output;
    bool held = false;
    bool running = false;
    bool eosQueued = false;
    unsigned rendered = 0;
};

namespace {

constexpr int64_t FrameTickUs = 60'000;
constexpr int FramesPerClip = 12;
enum class Stall { None, Startup, Progress, Drain };
Stall stall = Stall::None;
bool deferLastFrameUntilEos = false;
bool needFlushBeforeStart = false;
int flushCount = 0;
int outputFreed = 0;
int activeCodecs = 0;

} // namespace

namespace hyplayer::systemdemux {

struct SystemDemuxer::State {
    int cursor = 0;
    uint64_t generation = 0;
    bool selected = false;
};

SystemDemuxer::SystemDemuxer() : state_(std::make_unique<State>()) {}
SystemDemuxer::~SystemDemuxer() = default;

Status SystemDemuxer::Open(FdRange, Protection, std::unique_ptr<SystemDemuxer> &out, int32_t)
{
    out.reset(new SystemDemuxer());
    out->info_.durationUs = FramesPerClip * FrameTickUs;
    out->info_.tracks.push_back({0, TrackKind::Video, "video/avc", 320, 180});
    return {};
}

Status SystemDemuxer::CopyTrackFormat(uint32_t id, Format &format)
{
    assert(id == 0);
    format.reset(new OH_AVFormat());
    return {};
}

void FormatDeleter::operator()(OH_AVFormat *format) const noexcept { delete format; }

Status SystemDemuxer::Select(uint32_t id)
{
    assert(id == 0);
    state_->selected = true;
    return {};
}

Status SystemDemuxer::Seek(int64_t milliseconds, SeekMode mode)
{
    assert(state_->selected && milliseconds == 400 && mode == SeekMode::PreviousSync);
    state_->cursor = 4;
    ++state_->generation;
    needFlushBeforeStart = true;
    return {};
}

Status SystemDemuxer::Read(uint32_t id, Sample &sample)
{
    assert(id == 0 && state_->selected);
    sample = {};
    sample.generation = state_->generation;
    if (state_->cursor == FramesPerClip) {
        sample.flags = AVCODEC_BUFFER_FLAGS_EOS;
        return {};
    }
    sample.ptsUs = state_->cursor * FrameTickUs;
    if (state_->cursor % 4 == 0) {
        sample.flags = AVCODEC_BUFFER_FLAGS_SYNC_FRAME | AVCODEC_BUFFER_FLAGS_CODEC_DATA;
    }
    sample.bytes = {0, 0, 1, 0x65};
    ++state_->cursor;
    return {};
}

bool Sample::EndOfStream() const noexcept
{
    return (flags & AVCODEC_BUFFER_FLAGS_EOS) != 0;
}

Status NativeStatus(int32_t code, const char *operation) noexcept
{
    switch (code) {
        case AV_ERR_OK: return {};
        case AV_ERR_TRY_AGAIN_LATER: return {Error::TryAgain, operation, code};
        case AV_ERR_TIMEOUT: return {Error::Timeout, operation, code};
        default: return {Error::NativeFailure, operation, code};
    }
}

} // namespace hyplayer::systemdemux

extern "C" {
const char *OH_AVCODEC_MIMETYPE_VIDEO_AVC = "video/avc";
const char *OH_MD_KEY_CODEC_CONFIG = "codec-config";
const char *OH_MD_KEY_ENABLE_SYNC_MODE = "sync-mode";
}

OH_AVFormat *OH_AVFormat_CreateVideoFormat(const char *, int32_t, int32_t) { return new OH_AVFormat(); }
bool OH_AVFormat_GetBuffer(OH_AVFormat *, const char *, uint8_t **, size_t *) { return false; }
bool OH_AVFormat_SetBuffer(OH_AVFormat *, const char *, const uint8_t *, size_t) { return true; }
bool OH_AVFormat_SetIntValue(OH_AVFormat *, const char *, int32_t) { return true; }

OH_AVCodec *OH_VideoDecoder_CreateByMime(const char *)
{
    ++activeCodecs;
    return new OH_AVCodec();
}

OH_AVErrCode OH_VideoDecoder_Destroy(OH_AVCodec *codec)
{
    assert(activeCodecs > 0 && !codec->held);
    --activeCodecs;
    delete codec;
    return AV_ERR_OK;
}

OH_AVErrCode OH_VideoDecoder_Configure(OH_AVCodec *, OH_AVFormat *) { return AV_ERR_OK; }
OH_AVErrCode OH_VideoDecoder_SetSurface(OH_AVCodec *, NativeWindow *) { return AV_ERR_OK; }
OH_AVErrCode OH_VideoDecoder_Prepare(OH_AVCodec *) { return AV_ERR_OK; }

OH_AVErrCode OH_VideoDecoder_Start(OH_AVCodec *codec)
{
    assert(!needFlushBeforeStart && !codec->running);
    codec->running = true;
    return AV_ERR_OK;
}

OH_AVErrCode OH_VideoDecoder_Stop(OH_AVCodec *codec)
{
    assert(codec->running && !codec->held);
    codec->running = false;
    codec->ready.clear();
    return AV_ERR_OK;
}

OH_AVErrCode OH_VideoDecoder_Flush(OH_AVCodec *codec)
{
    assert(needFlushBeforeStart && codec->running && !codec->held);
    ++flushCount;
    codec->ready.clear();
    codec->eosQueued = false;
    codec->running = false;
    needFlushBeforeStart = false;
    return AV_ERR_OK;
}

OH_AVErrCode OH_VideoDecoder_QueryInputBuffer(OH_AVCodec *codec, uint32_t *index, int64_t timeoutUs)
{
    assert(codec->running && timeoutUs == 0);
    if (codec->ready.size() >= 2) {
        return AV_ERR_TRY_AGAIN_LATER;
    }
    *index = 0;
    return AV_ERR_OK;
}

OH_AVBuffer *OH_VideoDecoder_GetInputBuffer(OH_AVCodec *codec, uint32_t index)
{
    assert(index == 0);
    return &codec->input;
}

OH_AVErrCode OH_VideoDecoder_PushInputBuffer(OH_AVCodec *codec, uint32_t index)
{
    assert(index == 0 && !codec->held);
    auto output = codec->input.attrs;
    output.flags &= AVCODEC_BUFFER_FLAGS_EOS;
    codec->eosQueued = (output.flags & AVCODEC_BUFFER_FLAGS_EOS) != 0;
    codec->ready.push_back(output);
    return AV_ERR_OK;
}

OH_AVErrCode OH_VideoDecoder_QueryOutputBuffer(OH_AVCodec *codec, uint32_t *index, int64_t timeoutUs)
{
    assert(codec->running && !codec->held && timeoutUs >= 0 && timeoutUs <= 5'000);
    if (stall == Stall::Startup) {
        return AV_ERR_TIMEOUT;
    }
    if (codec->ready.empty() || (stall == Stall::Progress && codec->rendered > 0) ||
        (stall == Stall::Drain && (codec->ready.front().flags & AVCODEC_BUFFER_FLAGS_EOS) != 0)) {
        return AV_ERR_TRY_AGAIN_LATER;
    }
    if (deferLastFrameUntilEos && !codec->eosQueued && codec->ready.front().pts == (FramesPerClip - 1) * FrameTickUs) {
        return AV_ERR_TRY_AGAIN_LATER;
    }
    codec->output.attrs = codec->ready.front();
    codec->ready.pop_front();
    codec->held = true;
    *index = 1;
    return AV_ERR_OK;
}

OH_AVBuffer *OH_VideoDecoder_GetOutputBuffer(OH_AVCodec *codec, uint32_t index)
{
    assert(index == 1 && codec->held);
    return &codec->output;
}

OH_AVErrCode OH_VideoDecoder_RenderOutputBuffer(OH_AVCodec *codec, uint32_t index)
{
    assert(index == 1 && codec->held && (codec->output.attrs.flags & AVCODEC_BUFFER_FLAGS_EOS) == 0);
    codec->held = false;
    ++codec->rendered;
    return AV_ERR_OK;
}

OH_AVErrCode OH_VideoDecoder_FreeOutputBuffer(OH_AVCodec *codec, uint32_t index)
{
    assert(index == 1 && codec->held);
    ++outputFreed;
    codec->held = false;
    return AV_ERR_OK;
}

OH_AVErrCode OH_AVBuffer_GetBufferAttr(OH_AVBuffer *buffer, OH_AVCodecBufferAttr *attr)
{
    *attr = buffer->attrs;
    return AV_ERR_OK;
}

OH_AVErrCode OH_AVBuffer_SetBufferAttr(OH_AVBuffer *buffer, const OH_AVCodecBufferAttr *attr)
{
    buffer->attrs = *attr;
    return AV_ERR_OK;
}

uint8_t *OH_AVBuffer_GetAddr(OH_AVBuffer *buffer) { return buffer->bytes.data(); }
int32_t OH_AVBuffer_GetCapacity(OH_AVBuffer *buffer) { return static_cast<int32_t>(buffer->bytes.size()); }

namespace {

std::unique_ptr<SurfaceVideoSession> Start(NativeWindow &window, VideoTimeouts timeouts = {},
                                          VideoTiming timing = VideoTiming::Standalone)
{
    std::unique_ptr<SystemDemuxer> demux;
    assert(SystemDemuxer::Open({0, 0, 8}, Protection::Clear, demux));
    std::unique_ptr<SurfaceVideoSession> video;
    assert(SurfaceVideoSession::Open(std::move(demux), 0, window, timeouts, video, timing));
    assert(video->State() == VideoState::Paused && video->Play());
    return video;
}

SurfaceFrame NextFrame(SurfaceVideoSession &video)
{
    const auto deadline = std::chrono::steady_clock::now() + 2s;
    do {
        VideoPoll result;
        assert(video.Poll(result));
        if (result.frame) {
            return *result.frame;
        }
        std::this_thread::sleep_for(result.retryAfter);
    } while (std::chrono::steady_clock::now() < deadline);
    assert(false && "expected a video frame");
    return {};
}

void ExpectTimeout(SurfaceVideoSession &video, const char *operation)
{
    auto deadline = std::chrono::steady_clock::now() + 2s;
    do {
        VideoPoll result;
        const auto status = video.Poll(result);
        if (!status) {
            assert(status.error == Error::Timeout && std::string(status.operation) == operation);
            assert(result.state == VideoState::Failed && activeCodecs == 0);
            return;
        }
        std::this_thread::sleep_for(result.retryAfter);
    } while (std::chrono::steady_clock::now() < deadline);
    assert(false && "expected a video timeout");
}

} // namespace

int main()
{
    NativeWindow window;
    auto continuous = Start(window, {200ms, 180ms, 200ms});
    assert(NextFrame(*continuous).ptsUs == 0);
    const auto firstWall = std::chrono::steady_clock::now();
    VideoPoll ready;
    assert(continuous->Poll(ready) && !ready.frame && ready.retryAfter > 0us);
    assert(continuous->Pause());
    std::this_thread::sleep_for(260ms);
    VideoPoll paused;
    assert(continuous->Poll(paused) && paused.state == VideoState::Paused && !paused.frame);
    assert(continuous->Progress().presentedFrames == 1 && continuous->Play());
    const auto resumed = NextFrame(*continuous);
    assert(resumed.ptsUs == FrameTickUs && resumed.generation == 0);
    assert(std::chrono::steady_clock::now() - firstWall >= 260ms);

    VideoPoll held;
    assert(continuous->Poll(held) && !held.frame);
    const int previousFrees = outputFreed;
    assert(continuous->Seek(400) && flushCount == 1 && outputFreed == previousFrees + 1);
    const auto afterSeek = NextFrame(*continuous);
    assert(afterSeek.generation == 1 && afterSeek.ptsUs == 420'000);
    assert(continuous->Progress().discardedBeforeTarget == 3);
    assert(continuous->Progress().firstSyncInputPtsUs == 240'000);
    auto drainDeadline = std::chrono::steady_clock::now() + 2s;
    while (continuous->State() != VideoState::Drained) {
        assert(std::chrono::steady_clock::now() < drainDeadline);
        VideoPoll polled;
        assert(continuous->Poll(polled));
        std::this_thread::sleep_for(polled.retryAfter);
    }
    assert(continuous->Progress().submittedEos && continuous->Stop(VideoStop::Stop));
    assert(continuous->State() == VideoState::Drained && activeCodecs == 0);

    auto longFrameGap = Start(window, {100ms, 25ms, 100ms});
    assert(NextFrame(*longFrameGap).ptsUs == 0);
    VideoPoll scheduled;
    assert(longFrameGap->Poll(scheduled) && !scheduled.frame && scheduled.retryAfter > 0us);
    std::this_thread::sleep_for(30ms);
    assert(NextFrame(*longFrameGap).ptsUs == FrameTickUs);
    assert(longFrameGap->Stop(VideoStop::Stop));

    deferLastFrameUntilEos = true;
    auto scheduledDrain = Start(window, {200ms, 180ms, 25ms});
    for (int frame = 0; frame < FramesPerClip; ++frame) {
        assert(NextFrame(*scheduledDrain).ptsUs == frame * FrameTickUs);
    }
    assert(scheduledDrain->State() == VideoState::Draining);
    VideoPoll drained;
    assert(scheduledDrain->Poll(drained) && drained.state == VideoState::Drained);
    assert(scheduledDrain->Stop(VideoStop::Stop));
    deferLastFrameUntilEos = false;

    auto external = Start(window, {100ms, 25ms, 100ms}, VideoTiming::ExternalMediaTime);
    assert(external->Poll(scheduled) && !scheduled.frame && scheduled.retryAfter > 0us);
    assert(scheduled.pendingPresentation && scheduled.pendingPresentation->ptsUs == 0 &&
           scheduled.pendingPresentation->generation == 0);
    assert(external->Poll(scheduled, -1) && !scheduled.frame && scheduled.pendingPresentation);
    assert(external->Poll(scheduled, 0) && scheduled.frame && scheduled.frame->ptsUs == 0);
    assert(!scheduled.pendingPresentation);
    assert(external->Poll(scheduled, FrameTickUs - 1) && !scheduled.frame && scheduled.pendingPresentation &&
           scheduled.pendingPresentation->ptsUs == FrameTickUs);
    std::this_thread::sleep_for(30ms);
    assert(external->Poll(scheduled, FrameTickUs - 1) && !scheduled.frame);
    assert(external->Poll(scheduled, FrameTickUs) && scheduled.frame && scheduled.frame->ptsUs == FrameTickUs);
    assert(external->Poll(scheduled) && !scheduled.frame);
    const int freesBeforeExternalStop = outputFreed;
    assert(external->Stop(VideoStop::Cancel) && outputFreed == freesBeforeExternalStop + 1);

    auto abandoned = Start(window);
    assert(NextFrame(*abandoned).ptsUs == 0);
    assert(abandoned->Poll(scheduled) && !scheduled.frame && scheduled.retryAfter > 0us);
    const int freesBeforeDestroy = outputFreed;
    abandoned.reset();
    assert(outputFreed == freesBeforeDestroy + 1 && activeCodecs == 0);

    auto stopped = Start(window);
    assert(NextFrame(*stopped).ptsUs == 0 && stopped->Stop(VideoStop::Stop));
    assert(stopped->State() == VideoState::Stopped && !stopped->Progress().submittedEos);
    auto cancelled = Start(window);
    assert(NextFrame(*cancelled).ptsUs == 0);
    assert(cancelled->Poll(scheduled) && !scheduled.frame && scheduled.retryAfter > 0us);
    const int freesBeforeCancel = outputFreed;
    assert(cancelled->Pause() && cancelled->Stop(VideoStop::Cancel));
    assert(cancelled->State() == VideoState::Cancelled && !cancelled->Progress().submittedEos);
    assert(outputFreed == freesBeforeCancel + 1 && activeCodecs == 0);

    stall = Stall::Startup;
    auto startup = Start(window, {25ms, 100ms, 100ms});
    ExpectTimeout(*startup, "wait for first video frame");
    stall = Stall::Progress;
    auto progress = Start(window, {100ms, 25ms, 100ms});
    assert(NextFrame(*progress).ptsUs == 0);
    ExpectTimeout(*progress, "wait for next video frame");
    stall = Stall::Drain;
    auto drain = Start(window, {100ms, 100ms, 25ms});
    ExpectTimeout(*drain, "drain video decoder");
    assert(drain->Progress().submittedEos);
    std::cout << "K-15 Surface host checks passed\n";
    return 0;
}
