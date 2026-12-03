#ifndef HYPLAYER_PGS_TRACK_H
#define HYPLAYER_PGS_TRACK_H

#include <cstdint>
#include <memory>
#include <vector>

namespace hyplayer::subtitlepgs {
struct Bitmap {
    int x = 0;
    int y = 0;
    int width = 0;
    int height = 0;
    std::vector<uint8_t> rgba;
};

struct Frame {
    int64_t startMs = 0;
    int64_t endMs = 0;
    int canvasWidth = 0;
    int canvasHeight = 0;
    std::vector<Bitmap> bitmaps;
};

class PgsTrack {
public:
    static std::shared_ptr<PgsTrack> FromFd(int fd);
    ~PgsTrack();
    PgsTrack(const PgsTrack &) = delete;
    PgsTrack &operator=(const PgsTrack &) = delete;
    int FrameAt(int64_t timeMs, Frame &result);
    void Cancel() noexcept;

private:
    struct State;
    explicit PgsTrack(int fd);
    std::unique_ptr<State> state_;
};
}

#endif
