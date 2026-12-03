#ifndef HYPLAYER_SURFACE_VIDEO_SESSION_H
#define HYPLAYER_SURFACE_VIDEO_SESSION_H

#include "SystemDemuxer.h"

#include <chrono>
#include <optional>

struct NativeWindow;

namespace hyplayer::systemdemux {

enum class VideoState { Paused, Playing, Draining, Drained, Stopped, Cancelled, Failed };
enum class VideoStop { Stop, Cancel };
enum class VideoTiming { Standalone, ExternalMediaTime };

struct VideoTimeouts {
    std::chrono::milliseconds startup{5000};
    std::chrono::milliseconds progress{3000};
    std::chrono::milliseconds drain{3000};
};

struct SurfaceFrame {
    int64_t ptsUs;
    uint32_t flags;
    uint64_t generation;
};

struct VideoPoll {
    std::optional<SurfaceFrame> frame;
    std::chrono::microseconds retryAfter{0};
    VideoState state = VideoState::Paused;
    std::optional<SurfaceFrame> pendingPresentation;
};

struct VideoProgress {
    uint64_t generation = 0;
    uint32_t queuedSamples = 0;
    uint32_t presentedFrames = 0;
    uint32_t discardedBeforeTarget = 0;
    std::optional<int64_t> firstSyncInputPtsUs;
    bool submittedEos = false;
};

class SurfaceVideoSession {
public:
    // A single playback worker owns the session and calls every operation.
    // The caller keeps the window alive until the session is destroyed.
    static Status Open(std::unique_ptr<SystemDemuxer> demux, uint32_t trackId, NativeWindow &window,
                       VideoTimeouts timeouts, std::unique_ptr<SurfaceVideoSession> &out,
                       VideoTiming timing = VideoTiming::Standalone);
    ~SurfaceVideoSession();

    Status Play();
    Status Pause();
    // A seek begun while paused with Standalone timing lets Poll render one frame
    // at or after the target. Its SurfaceFrame carries the new generation and PTS.
    // The session stays paused unless Play is called.
    Status Seek(int64_t milliseconds);
    // External timing uses the decoded PTS timeline. An empty time holds presentation
    // while the caller waits for the clock to become available. pendingPresentation
    // describes the frame held by the session until its time is reached.
    Status Poll(VideoPoll &result, std::optional<int64_t> mediaTimeUs = std::nullopt);
    Status Stop(VideoStop reason);

    VideoState State() const noexcept;
    const VideoProgress &Progress() const noexcept;

private:
    struct Impl;
    explicit SurfaceVideoSession(std::unique_ptr<Impl> impl);

    std::unique_ptr<Impl> impl_;
};

} // namespace hyplayer::systemdemux

#endif
