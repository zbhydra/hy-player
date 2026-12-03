#ifndef HYPLAYER_VOBSUB_PAIR_H
#define HYPLAYER_VOBSUB_PAIR_H

#include "NetworkDemuxer.h"
#include "PgsTrack.h"

#include <memory>
#include <string>

namespace hyplayer::vobsub {
struct Limits {
    int64_t indexBytes = 512 * 1024;
    int64_t combinedBytes = 96 * 1024 * 1024;
};

// Use a separate cancellation object per selection. Open, FrameAt and Close run on the owning worker.
class Pair {
public:
    static int Open(const std::string &privateRoot, int indexFd, int subFd,
                    const std::shared_ptr<networkdemux::ReadCancellation> &attempt,
                    std::unique_ptr<Pair> &out, Limits limits = {});

    ~Pair();
    Pair(const Pair &) = delete;
    Pair &operator=(const Pair &) = delete;
    int FrameAt(int64_t timeMs, subtitlepgs::Frame &out);
    int Close() noexcept;

private:
    struct State;
    explicit Pair(std::unique_ptr<State> state);
    std::unique_ptr<State> state_;
};
}

#endif
