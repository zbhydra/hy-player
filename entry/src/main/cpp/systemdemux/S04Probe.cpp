#include "SurfaceFirstFrame.h"
#include "SystemDemuxer.h"

#include <multimedia/image_framework/image/image_native.h>
#include <multimedia/image_framework/image/image_receiver_native.h>
#include <multimedia/player_framework/native_avcodec_base.h>
#include <native_window/external_window.h>

#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

#include <charconv>
#include <chrono>
#include <cerrno>
#include <iostream>
#include <optional>
#include <string_view>
#include <thread>

namespace {

using namespace hyplayer::systemdemux;

constexpr int MaxFixtureSamples = 512;
constexpr int MaxLegacySamples = 16;

const char *TrackKindName(TrackKind kind)
{
    switch (kind) {
        case TrackKind::Video: return "video";
        case TrackKind::Audio: return "audio";
        case TrackKind::Subtitle: return "subtitle";
        default: return "other";
    }
}

int Exit(const Status &status)
{
    if (status) {
        return 0;
    }
    std::cerr << "error=" << ErrorName(status.error) << " operation=" << status.operation
              << " native_code=" << status.nativeCode << " errno=" << status.systemError << '\n';
    return 1;
}

bool ReadNumber(std::string_view text, int64_t &value)
{
    const auto result = std::from_chars(text.data(), text.data() + text.size(), value);
    return result.ec == std::errc{} && result.ptr == text.data() + text.size();
}

Status OpenInput(const char *path, bool wholeFile, FdRange range, std::unique_ptr<SystemDemuxer> &out)
{
    const int fd = open(path, O_RDONLY | O_CLOEXEC | O_NONBLOCK);
    if (fd < 0) {
        const int error = errno;
        return {error == EACCES || error == EPERM ? Error::PermissionDenied : Error::Io, "open input", 0, error};
    }

    if (wholeFile) {
        struct stat fileStat {};
        if (fstat(fd, &fileStat) != 0) {
            const int error = errno;
            close(fd);
            return {Error::Io, "fstat input", 0, error};
        }
        range.length = fileStat.st_size;
    }
    range.fd = fd;
    const auto status = SystemDemuxer::Open(range, Protection::Clear, out);
    close(fd);
    return status;
}

struct TrackProgress {
    int packets = 0;
    int64_t firstPtsUs = 0;
    int64_t lastPtsUs = 0;
    bool eos = false;
};

Status ReadNext(SystemDemuxer &demux, uint32_t trackId, TrackProgress &progress, Sample &sample, bool fixture)
{
    if (progress.eos) {
        return {};
    }
    const auto status = demux.Read(trackId, sample);
    if (!status) {
        return status;
    }

    progress.eos = sample.EndOfStream();
    if (!sample.bytes.empty() && (sample.flags & AVCODEC_BUFFER_FLAGS_CODEC_DATA) == 0) {
        if (progress.packets == 0) {
            progress.firstPtsUs = sample.ptsUs;
        } else if (fixture && sample.ptsUs < progress.lastPtsUs) {
            return {Error::InvalidData, "fixture sample timestamp order"};
        }
        progress.lastPtsUs = sample.ptsUs;
        ++progress.packets;
    }
    return {};
}

void PrintTrackProgress(uint32_t track, const TrackProgress &progress)
{
    std::cout << "track=" << track << " packets=" << progress.packets << " first_pts_us=" << progress.firstPtsUs
              << " last_pts_us=" << progress.lastPtsUs << " eos=" << progress.eos << '\n';
}

Status Inspect(SystemDemuxer &demux)
{
    Status firstFailure;
    std::optional<uint32_t> sampledTrack;
    for (const auto &track : demux.Info().tracks) {
        if (track.kind != TrackKind::Audio && track.kind != TrackKind::Video) {
            continue;
        }
        auto status = demux.Select(track.id);
        if (!status) {
            std::cerr << "track=" << track.id << ' ';
            Exit(status);
            if (firstFailure) {
                firstFailure = status;
            }
            continue;
        }
        TrackProgress progress;
        Sample sample;
        for (int n = 0; n < MaxLegacySamples && !progress.eos; ++n) {
            status = ReadNext(demux, track.id, progress, sample, false);
            if (!status) {
                std::cerr << "track=" << track.id << ' ';
                Exit(status);
                if (firstFailure) {
                    firstFailure = status;
                }
                break;
            }
        }
        PrintTrackProgress(track.id, progress);
        if (progress.packets > 0 && !sampledTrack) {
            sampledTrack = track.id;
        }

        status = demux.Unselect(track.id);
        if (!status) {
            return status;
        }
    }
    if (!sampledTrack) {
        return firstFailure ? Status{Error::InvalidData, "audio and video sample probe"} : firstFailure;
    }
    auto status = demux.Select(*sampledTrack);
    if (!status) {
        return status;
    }
    status = demux.Seek(0, SeekMode::PreviousSync);
    std::cout << "seek_track=" << *sampledTrack << " seek=" << ErrorName(status.error)
              << " native_code=" << status.nativeCode << '\n';
    return firstFailure;
}

Status VerifyFixture(SystemDemuxer &demux, const TrackInfo &video, const TrackInfo &audio)
{
    if (demux.Info().tracks.size() != 2 || video.width != 320 || video.height != 180 ||
        demux.Info().durationUs < 1'900'000 || demux.Info().durationUs > 2'100'000 ||
        audio.sampleRate != 48'000 || audio.channelCount != 1) {
        return {Error::InvalidData, "generated MP4 metadata"};
    }
    auto status = demux.Select(video.id);
    if (!status) {
        return status;
    }
    status = demux.Select(audio.id);
    if (!status) {
        return status;
    }

    TrackProgress videoProgress;
    TrackProgress audioProgress;
    Sample sample;
    for (int n = 0; n < MaxFixtureSamples && !(videoProgress.eos && audioProgress.eos); ++n) {
        status = ReadNext(demux, video.id, videoProgress, sample, true);
        if (!status) {
            return status;
        }
        status = ReadNext(demux, audio.id, audioProgress, sample, true);
        if (!status) {
            return status;
        }
    }

    PrintTrackProgress(video.id, videoProgress);
    PrintTrackProgress(audio.id, audioProgress);
    if (!videoProgress.eos || !audioProgress.eos || videoProgress.packets < 20 || audioProgress.packets < 80 ||
        videoProgress.firstPtsUs < 0 || videoProgress.firstPtsUs > 100'000 ||
        videoProgress.lastPtsUs < 1'800'000 || audioProgress.lastPtsUs < 1'800'000) {
        return {Error::InvalidData, "generated MP4 samples and EOS"};
    }

    status = demux.Seek(1'000, SeekMode::PreviousSync);
    if (!status) {
        return status;
    }
    for (const auto trackId : {video.id, audio.id}) {
        TrackProgress afterSeek;
        for (int n = 0; n < MaxLegacySamples && afterSeek.packets == 0 && !afterSeek.eos; ++n) {
            status = ReadNext(demux, trackId, afterSeek, sample, true);
            if (!status) {
                return status;
            }
        }
        if (sample.generation != 1 || afterSeek.packets == 0 || afterSeek.eos ||
            afterSeek.firstPtsUs < 0 || afterSeek.firstPtsUs > 1'100'000) {
            return {Error::InvalidData, "selected track after seek"};
        }
        std::cout << "seek_track=" << trackId << " generation=" << sample.generation
                  << " pts_us=" << afterSeek.firstPtsUs << '\n';
    }
    return {};
}

Status VerifySurface(SystemDemuxer &demux, const TrackInfo &video)
{
    if (video.width != 320 || video.height != 180) {
        return {Error::InvalidData, "generated MP4 video dimensions"};
    }
    OH_ImageReceiverOptions *rawOptions = nullptr;
    auto imageStatus = OH_ImageReceiverOptions_Create(&rawOptions);
    const std::unique_ptr<OH_ImageReceiverOptions, decltype(&OH_ImageReceiverOptions_Release)>
        options(rawOptions, OH_ImageReceiverOptions_Release);
    if (imageStatus != IMAGE_SUCCESS || !options) {
        return {Error::NativeFailure, "OH_ImageReceiverOptions_Create", imageStatus};
    }
    imageStatus = OH_ImageReceiverOptions_SetSize(options.get(), {320, 180});
    if (imageStatus != IMAGE_SUCCESS) {
        return {Error::NativeFailure, "OH_ImageReceiverOptions_SetSize", imageStatus};
    }
    imageStatus = OH_ImageReceiverOptions_SetCapacity(options.get(), 3);
    if (imageStatus != IMAGE_SUCCESS) {
        return {Error::NativeFailure, "OH_ImageReceiverOptions_SetCapacity", imageStatus};
    }

    OH_ImageReceiverNative *rawReceiver = nullptr;
    imageStatus = OH_ImageReceiverNative_Create(options.get(), &rawReceiver);
    const std::unique_ptr<OH_ImageReceiverNative, decltype(&OH_ImageReceiverNative_Release)>
        receiver(rawReceiver, OH_ImageReceiverNative_Release);
    if (imageStatus != IMAGE_SUCCESS || !receiver) {
        return {Error::Unsupported, "OH_ImageReceiverNative_Create", imageStatus};
    }
    uint64_t surfaceId = 0;
    imageStatus = OH_ImageReceiverNative_GetReceivingSurfaceId(receiver.get(), &surfaceId);
    if (imageStatus != IMAGE_SUCCESS) {
        return {Error::NativeFailure, "OH_ImageReceiverNative_GetReceivingSurfaceId", imageStatus};
    }

    OHNativeWindow *rawWindow = nullptr;
    const int32_t windowStatus = OH_NativeWindow_CreateNativeWindowFromSurfaceId(surfaceId, &rawWindow);
    const std::unique_ptr<OHNativeWindow, decltype(&OH_NativeWindow_DestroyNativeWindow)>
        window(rawWindow, OH_NativeWindow_DestroyNativeWindow);
    if (windowStatus != 0 || !window) {
        return {Error::NativeFailure, "OH_NativeWindow_CreateNativeWindowFromSurfaceId", windowStatus};
    }

    FirstFrame firstFrame;
    const auto rendered = RenderFirstAvcFrame(demux, video.id, *window, firstFrame);
    if (!rendered) {
        return rendered;
    }
    std::cout << "surface_submitted=1 pts_us=" << firstFrame.ptsUs
              << " submitted_samples=" << firstFrame.submittedSamples << '\n';
    for (int n = 0; n < 50; ++n) {
        OH_ImageNative *rawImage = nullptr;
        imageStatus = OH_ImageReceiverNative_ReadLatestImage(receiver.get(), &rawImage);
        const std::unique_ptr<OH_ImageNative, decltype(&OH_ImageNative_Release)>
            image(rawImage, OH_ImageNative_Release);
        if (imageStatus == IMAGE_SUCCESS && image) {
            std::cout << "surface_acquired=1\n";
            return {};
        }
        std::this_thread::sleep_for(std::chrono::milliseconds(10));
    }
    return {Error::Timeout, "acquire surface image", imageStatus};
}

} // namespace

int main(int argc, const char *argv[])
{
    if (argc != 3 && argc != 5) {
        std::cerr << "Usage: s04_systemdemux_probe <probe-clear|verify-mp4|surface-mp4> <path> [offset length]\n";
        return 2;
    }
    const std::string_view mode(argv[1]);
    if (mode != "probe-clear" && mode != "verify-mp4" && mode != "surface-mp4") {
        return Exit({Error::InvalidArgument, "probe mode"});
    }
    FdRange range{-1, 0, 0};
    if (argc == 5 && (!ReadNumber(argv[3], range.offset) || !ReadNumber(argv[4], range.length))) {
        return Exit({Error::InvalidArgument, "file range"});
    }
    std::unique_ptr<SystemDemuxer> demux;
    const auto status = OpenInput(argv[2], argc == 3, range, demux);
    if (!status) {
        return Exit(status);
    }

    const auto &info = demux->Info();
    std::cout << "duration_us=" << info.durationUs << " track_count=" << info.tracks.size() << '\n';
    const TrackInfo *avc = nullptr;
    const TrackInfo *aac = nullptr;
    for (const auto &track : info.tracks) {
        std::cout << "track=" << track.id << " kind=" << TrackKindName(track.kind) << " mime=" << track.mime
                  << " width=" << track.width << " height=" << track.height << " channels=" << track.channelCount
                  << " sample_rate=" << track.sampleRate << '\n';
        if (track.kind == TrackKind::Video && track.mime == OH_AVCODEC_MIMETYPE_VIDEO_AVC) {
            avc = &track;
        } else if (track.kind == TrackKind::Audio && track.mime == OH_AVCODEC_MIMETYPE_AUDIO_AAC) {
            aac = &track;
        }
    }

    if (mode == "probe-clear") {
        return Exit(Inspect(*demux));
    }
    if (avc == nullptr || aac == nullptr) {
        return Exit({Error::Unsupported, "H.264 and AAC fixture tracks"});
    }
    if (mode == "surface-mp4") {
        return Exit(VerifySurface(*demux, *avc));
    }
    return Exit(VerifyFixture(*demux, *avc, *aac));
}
