#include "SurfaceVideoSession.h"

#include "SurfaceCodec.h"

#include <algorithm>
#include <limits>
#include <new>
#include <utility>

namespace hyplayer::systemdemux {
namespace {

using Clock = std::chrono::steady_clock;
using TimePoint = Clock::time_point;
using Microseconds = std::chrono::microseconds;
using namespace std::chrono_literals;

constexpr int64_t QueryWaitUs = 5'000;
constexpr auto RetryDelay = 2ms;

struct Output {
    uint32_t index;
    OH_AVCodecBufferAttr attrs;
};

struct ClockAnchor {
    TimePoint wall;
    int64_t ptsUs;
};

} // namespace

struct SurfaceVideoSession::Impl {
    std::unique_ptr<SystemDemuxer> demux;
    detail::SurfaceCodec decoder;
    uint32_t trackId = 0;
    VideoTimeouts timeouts;
    VideoTiming timing = VideoTiming::Standalone;
    VideoState state = VideoState::Paused;
    VideoProgress progress;
    Status failure;
    Sample input;
    bool inputPending = false;
    std::optional<Output> output;
    std::optional<ClockAnchor> anchor;
    std::optional<int64_t> lastPresentedPtsUs;
    std::optional<int64_t> targetPtsUs;
    bool pausedSeekPending = false;
    TimePoint pausedAt = Clock::now();
    TimePoint startedAt = pausedAt;
    TimePoint progressAt = pausedAt;

    Status ReleaseOutput()
    {
        const auto held = std::exchange(output, std::nullopt);
        if (!held) {
            return {};
        }
        const auto released = NativeStatus(OH_VideoDecoder_FreeOutputBuffer(decoder.get(), held->index),
                                            "OH_VideoDecoder_FreeOutputBuffer");
        if (released) {
            progressAt = Clock::now();
        }
        return released;
    }

    Status Fail(Status status)
    {
        ReleaseOutput();
        decoder.reset();
        demux.reset();
        inputPending = false;
        input.bytes.clear();
        pausedSeekPending = false;
        failure = status;
        state = VideoState::Failed;
        return status;
    }

    Status CheckWait(TimePoint now)
    {
        const auto elapsed = [](TimePoint begin, TimePoint end) {
            return std::chrono::duration_cast<std::chrono::milliseconds>(end - begin);
        };
        if (progress.presentedFrames == 0) {
            if (elapsed(startedAt, now) >= timeouts.startup) {
                const char *operation = pausedSeekPending ? "wait for video seek frame" : "wait for first video frame";
                return Fail({Error::Timeout, operation});
            }
        } else if (progress.submittedEos) {
            if (elapsed(progressAt, now) >= timeouts.drain) {
                return Fail({Error::Timeout, "drain video decoder"});
            }
        } else if (elapsed(progressAt, now) >= timeouts.progress) {
            return Fail({Error::Timeout, "wait for next video frame"});
        }
        return {};
    }

    Status Feed()
    {
        if (progress.submittedEos) {
            return {};
        }
        if (!inputPending) {
            const auto read = demux->Read(trackId, input);
            if (read.error == Error::TryAgain) {
                return {};
            }
            if (!read) {
                return Fail(read);
            }
            if (input.generation != progress.generation) {
                return Fail({Error::InvalidState, "video sample generation"});
            }
            inputPending = true;
        }

        uint32_t index = 0;
        const auto available = NativeStatus(OH_VideoDecoder_QueryInputBuffer(decoder.get(), &index, 0),
                                            "OH_VideoDecoder_QueryInputBuffer");
        if (detail::PollUnavailable(available)) {
            return {};
        }
        if (!available) {
            return Fail(available);
        }
        const auto submitted = detail::SubmitSample(decoder.get(), index, input);
        if (!submitted) {
            return Fail(submitted);
        }

        inputPending = false;
        ++progress.queuedSamples;
        if ((input.flags & AVCODEC_BUFFER_FLAGS_SYNC_FRAME) != 0 && !input.bytes.empty() &&
            !progress.firstSyncInputPtsUs) {
            progress.firstSyncInputPtsUs = input.ptsUs;
        }
        if (input.EndOfStream()) {
            progress.submittedEos = true;
            progressAt = Clock::now();
        }
        return {};
    }

    Status Query(int64_t waitUs)
    {
        uint32_t index = 0;
        auto status = NativeStatus(OH_VideoDecoder_QueryOutputBuffer(decoder.get(), &index, waitUs),
                                   "OH_VideoDecoder_QueryOutputBuffer");
        if (detail::PollUnavailable(status) || status.error == Error::StreamChanged) {
            return {};
        }
        if (!status) {
            return Fail(status);
        }
        output = Output{index, {}};
        auto *buffer = OH_VideoDecoder_GetOutputBuffer(decoder.get(), index);
        if (buffer == nullptr) {
            return Fail({Error::NativeFailure, "OH_VideoDecoder_GetOutputBuffer"});
        }
        status = NativeStatus(OH_AVBuffer_GetBufferAttr(buffer, &output->attrs), "decoder output attributes");
        return status ? status : Fail(status);
    }

    Status Present(VideoPoll &result, TimePoint now, std::optional<int64_t> mediaTimeUs)
    {
        if (!output) {
            result.retryAfter = RetryDelay;
            return {};
        }

        const auto attrs = output->attrs;
        if ((attrs.flags & AVCODEC_BUFFER_FLAGS_EOS) != 0) {
            if (!progress.submittedEos) {
                return Fail({Error::InvalidState, "decoder EOS before input EOS"});
            }
            const auto released = ReleaseOutput();
            if (!released) {
                return Fail(released);
            }
            if (pausedSeekPending) {
                return Fail({Error::InvalidData, "video seek reached EOS before target frame"});
            }
            state = VideoState::Drained;
            return {};
        }
        if ((attrs.flags & (AVCODEC_BUFFER_FLAGS_CODEC_DATA | AVCODEC_BUFFER_FLAGS_DISCARD)) != 0) {
            const auto released = ReleaseOutput();
            return released ? released : Fail(released);
        }
        if (attrs.pts == std::numeric_limits<int64_t>::min()) {
            return Fail({Error::InvalidData, "video presentation timestamp"});
        }
        if (targetPtsUs && attrs.pts < *targetPtsUs) {
            ++progress.discardedBeforeTarget;
            const auto released = ReleaseOutput();
            return released ? released : Fail(released);
        }
        if (lastPresentedPtsUs && attrs.pts < *lastPresentedPtsUs) {
            const auto released = ReleaseOutput();
            return released ? released : Fail(released);
        }

        if (timing == VideoTiming::ExternalMediaTime) {
            if (!mediaTimeUs || attrs.pts > *mediaTimeUs) {
                result.pendingPresentation = SurfaceFrame{attrs.pts, attrs.flags, progress.generation};
                result.retryAfter = RetryDelay;
                return {};
            }
        } else if (!anchor) {
            anchor = ClockAnchor{now, attrs.pts};
        } else {
            const auto elapsedUs = std::chrono::duration_cast<Microseconds>(now - anchor->wall).count();
            const uint64_t deltaUs = static_cast<uint64_t>(attrs.pts) - static_cast<uint64_t>(anchor->ptsUs);
            const auto playedUs = static_cast<uint64_t>(std::max<int64_t>(0, elapsedUs));
            if (deltaUs > playedUs) {
                result.retryAfter = Microseconds(std::min<uint64_t>(deltaUs - playedUs, QueryWaitUs));
                return {};
            }
        }
        const uint32_t index = output->index;
        output.reset();
        const auto rendered = NativeStatus(OH_VideoDecoder_RenderOutputBuffer(decoder.get(), index),
                                           "OH_VideoDecoder_RenderOutputBuffer");
        if (!rendered) {
            return Fail(rendered);
        }

        progressAt = Clock::now();
        if (pausedSeekPending) {
            // The resumed timeline starts when the SDK accepts the seek frame.
            anchor = ClockAnchor{progressAt, attrs.pts};
            pausedAt = progressAt;
            pausedSeekPending = false;
        }
        lastPresentedPtsUs = attrs.pts;
        ++progress.presentedFrames;
        result.frame = SurfaceFrame{attrs.pts, attrs.flags, progress.generation};
        return {};
    }

    Status PollDecoder(VideoPoll &result, std::optional<int64_t> mediaTimeUs)
    {
        if (output) {
            return Present(result, Clock::now(), mediaTimeUs);
        }

        auto status = CheckWait(Clock::now());
        if (!status) {
            return status;
        }

        status = Query(0);
        if (!status) {
            return status;
        }
        if (!output) {
            status = Feed();
            if (!status) {
                return status;
            }
            status = CheckWait(Clock::now());
            if (!status) {
                return status;
            }
            status = Query(QueryWaitUs);
            if (!status) {
                return status;
            }
        }

        const auto now = Clock::now();
        if (!output || pausedSeekPending) {
            status = CheckWait(now);
            if (!status) {
                return status;
            }
        }
        return Present(result, now, mediaTimeUs);
    }

    void ResetAfterSeek(int64_t targetUs)
    {
        const uint64_t generation = progress.generation + 1;
        progress = {};
        progress.generation = generation;
        input.bytes.clear();
        inputPending = false;
        anchor.reset();
        lastPresentedPtsUs.reset();
        targetPtsUs = targetUs;
        pausedSeekPending = state == VideoState::Paused && timing == VideoTiming::Standalone;
        startedAt = Clock::now();
        progressAt = startedAt;
        pausedAt = startedAt;
    }
};

SurfaceVideoSession::SurfaceVideoSession(std::unique_ptr<Impl> impl) : impl_(std::move(impl)) {}
SurfaceVideoSession::~SurfaceVideoSession()
{
    impl_->ReleaseOutput();
}

Status SurfaceVideoSession::Open(std::unique_ptr<SystemDemuxer> demux, uint32_t trackId, NativeWindow &window,
                                 VideoTimeouts timeouts, std::unique_ptr<SurfaceVideoSession> &out,
                                 VideoTiming timing)
{
    if (!demux || timeouts.startup <= 0ms || timeouts.progress <= 0ms || timeouts.drain <= 0ms) {
        return {Error::InvalidArgument, "video session options"};
    }
    try {
        auto impl = std::make_unique<Impl>();
        const auto status = detail::StartAvcSurface(*demux, trackId, window, impl->decoder);
        if (!status) {
            return status;
        }
        impl->demux = std::move(demux);
        impl->trackId = trackId;
        impl->timeouts = timeouts;
        impl->timing = timing;
        out.reset(new SurfaceVideoSession(std::move(impl)));
        return {};
    } catch (const std::bad_alloc &) {
        return {Error::NoMemory, "open surface video session"};
    }
}

Status SurfaceVideoSession::Play()
{
    if (impl_->state == VideoState::Playing) {
        return {};
    }
    if (impl_->state != VideoState::Paused) {
        return {Error::InvalidState, "play video"};
    }
    if (!impl_->pausedSeekPending) {
        const auto pausedFor = Clock::now() - impl_->pausedAt;
        if (impl_->anchor) {
            impl_->anchor->wall += pausedFor;
        }
        impl_->startedAt += pausedFor;
        impl_->progressAt += pausedFor;
    }
    impl_->state = VideoState::Playing;
    return {};
}

Status SurfaceVideoSession::Pause()
{
    if (impl_->state == VideoState::Paused) {
        return {};
    }
    if (impl_->state != VideoState::Playing) {
        return {Error::InvalidState, "pause video"};
    }
    impl_->pausedAt = Clock::now();
    impl_->state = VideoState::Paused;
    return {};
}

Status SurfaceVideoSession::Seek(int64_t milliseconds)
{
    if (!impl_->decoder || !impl_->demux) {
        return {Error::InvalidState, "seek video"};
    }
    const auto durationUs = impl_->demux->Info().durationUs;
    if (milliseconds < 0 || milliseconds > std::numeric_limits<int64_t>::max() / 1000 ||
        (durationUs >= 0 && milliseconds > durationUs / 1000)) {
        return {Error::InvalidArgument, "seek range"};
    }

    auto status = impl_->demux->Seek(milliseconds, SeekMode::PreviousSync);
    if (!status) {
        return impl_->Fail(status);
    }
    status = impl_->ReleaseOutput();
    if (!status) {
        return impl_->Fail(status);
    }
    status = NativeStatus(OH_VideoDecoder_Flush(impl_->decoder.get()), "OH_VideoDecoder_Flush");
    if (!status) {
        return impl_->Fail(status);
    }
    status = NativeStatus(OH_VideoDecoder_Start(impl_->decoder.get()), "OH_VideoDecoder_Start after flush");
    if (!status) {
        return impl_->Fail(status);
    }

    // The selected sync sample carries in-band AVC parameter sets when the SDK
    // marks it as codec data. Feed preserves that sample intact after restart.
    impl_->ResetAfterSeek(milliseconds * 1000);
    if (impl_->state == VideoState::Drained) {
        impl_->state = VideoState::Paused;
    }
    return {};
}

Status SurfaceVideoSession::Poll(VideoPoll &result, std::optional<int64_t> mediaTimeUs)
{
    result = {};
    Status status;
    if (impl_->state == VideoState::Playing || (impl_->state == VideoState::Paused && impl_->pausedSeekPending)) {
        status = impl_->PollDecoder(result, mediaTimeUs);
    } else if (impl_->state == VideoState::Failed) {
        status = impl_->failure;
    }
    result.state = State();
    return status;
}

Status SurfaceVideoSession::Stop(VideoStop reason)
{
    if (impl_->state == VideoState::Failed) {
        return impl_->failure;
    }
    if (!impl_->decoder) {
        return {};
    }
    const auto released = impl_->ReleaseOutput();
    const auto stopped = NativeStatus(OH_VideoDecoder_Stop(impl_->decoder.get()), "OH_VideoDecoder_Stop");
    impl_->decoder.reset();
    impl_->demux.reset();
    impl_->input.bytes.clear();
    impl_->inputPending = false;
    impl_->pausedSeekPending = false;
    if (!released || !stopped) {
        return impl_->Fail(!released ? released : stopped);
    }
    if (impl_->state != VideoState::Drained) {
        impl_->state = reason == VideoStop::Cancel ? VideoState::Cancelled : VideoState::Stopped;
    }
    return {};
}

VideoState SurfaceVideoSession::State() const noexcept
{
    if (impl_->state == VideoState::Playing && impl_->progress.submittedEos) {
        return VideoState::Draining;
    }
    return impl_->state;
}

const VideoProgress &SurfaceVideoSession::Progress() const noexcept
{
    return impl_->progress;
}

} // namespace hyplayer::systemdemux
