#include "SurfaceFirstFrame.h"

#include "SurfaceCodec.h"

#include <chrono>

namespace hyplayer::systemdemux {
namespace {

constexpr uint32_t MaxInputSamples = 512;
constexpr int64_t OutputWaitUs = 5'000;
constexpr auto PollTimeout = std::chrono::seconds(5);

} // namespace

Status RenderFirstAvcFrame(SystemDemuxer &demux, uint32_t trackId, NativeWindow &window, FirstFrame &frame)
{
    frame = {};
    detail::SurfaceCodec decoder;
    auto status = detail::StartAvcSurface(demux, trackId, window, decoder);
    if (!status) {
        return status;
    }

    Sample sample;
    uint32_t submitted = 0;
    bool haveSample = false;
    bool inputEnded = false;
    const auto deadline = std::chrono::steady_clock::now() + PollTimeout;
    while (std::chrono::steady_clock::now() < deadline) {
        if (!haveSample && !inputEnded && submitted < MaxInputSamples) {
            status = demux.Read(trackId, sample);
            if (!status && status.error != Error::TryAgain) {
                return status;
            }
            haveSample = static_cast<bool>(status);
        }
        uint32_t index = 0;
        if (haveSample) {
            status = NativeStatus(OH_VideoDecoder_QueryInputBuffer(decoder.get(), &index, 0),
                                  "OH_VideoDecoder_QueryInputBuffer");
            if (status) {
                status = detail::SubmitSample(decoder.get(), index, sample);
                if (!status) {
                    return status;
                }
                ++submitted;
                inputEnded = sample.EndOfStream();
                haveSample = false;
            } else if (!detail::PollUnavailable(status)) {
                return status;
            }
        }

        status = NativeStatus(OH_VideoDecoder_QueryOutputBuffer(decoder.get(), &index, OutputWaitUs),
                              "OH_VideoDecoder_QueryOutputBuffer");
        if (detail::PollUnavailable(status)) {
            continue;
        }
        if (status.error == Error::StreamChanged) {
            continue;
        }
        if (!status) {
            return status;
        }
        OH_AVBuffer *output = OH_VideoDecoder_GetOutputBuffer(decoder.get(), index);
        if (output == nullptr) {
            return {Error::NativeFailure, "OH_VideoDecoder_GetOutputBuffer"};
        }
        OH_AVCodecBufferAttr attrs{};
        status = NativeStatus(OH_AVBuffer_GetBufferAttr(output, &attrs), "decoder output attributes");
        if (!status) {
            return status;
        }

        constexpr uint32_t NonFrameFlags = AVCODEC_BUFFER_FLAGS_EOS | AVCODEC_BUFFER_FLAGS_CODEC_DATA |
            AVCODEC_BUFFER_FLAGS_DISCARD;
        if ((attrs.flags & NonFrameFlags) != 0) {
            status = NativeStatus(OH_VideoDecoder_FreeOutputBuffer(decoder.get(), index),
                                  "OH_VideoDecoder_FreeOutputBuffer");
            if (!status) {
                return status;
            }
            if ((attrs.flags & AVCODEC_BUFFER_FLAGS_EOS) != 0) {
                return {Error::InvalidData, "end of stream before first frame"};
            }
            continue;
        }
        status = NativeStatus(OH_VideoDecoder_RenderOutputBuffer(decoder.get(), index),
                              "OH_VideoDecoder_RenderOutputBuffer");
        if (status) {
            frame = {attrs.pts, submitted};
        }
        return status;
    }
    return {Error::Timeout, "wait for H.264 surface frame"};
}

} // namespace hyplayer::systemdemux
