#ifndef HYPLAYER_SURFACE_FIRST_FRAME_H
#define HYPLAYER_SURFACE_FIRST_FRAME_H

#include "SystemDemuxer.h"

struct NativeWindow;

namespace hyplayer::systemdemux {

struct FirstFrame {
    int64_t ptsUs = 0;
    uint32_t submittedSamples = 0;
};

// Staging only. The caller owns a live window and gives the probe exclusive use
// of a fresh demux session. The synchronous codec runs on the calling thread.
Status RenderFirstAvcFrame(SystemDemuxer &demux, uint32_t trackId, NativeWindow &window, FirstFrame &frame);

} // namespace hyplayer::systemdemux

#endif
