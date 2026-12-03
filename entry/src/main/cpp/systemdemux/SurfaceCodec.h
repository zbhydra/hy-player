#ifndef HYPLAYER_SURFACE_CODEC_H
#define HYPLAYER_SURFACE_CODEC_H

#include "SystemDemuxer.h"

#include <multimedia/player_framework/native_avbuffer.h>
#include <multimedia/player_framework/native_avcodec_videodecoder.h>

#include <cstring>
#include <memory>

namespace hyplayer::systemdemux::detail {

constexpr int32_t MaxDimension = 4096;
constexpr size_t MaxCodecConfigBytes = 64 * 1024;

struct DecoderDeleter {
    void operator()(OH_AVCodec *codec) const noexcept { OH_VideoDecoder_Destroy(codec); }
};
using SurfaceCodec = std::unique_ptr<OH_AVCodec, DecoderDeleter>;

inline Status ConfigureAndStart(OH_AVCodec *decoder, SystemDemuxer &demux, const TrackInfo &track, NativeWindow &window)
{
    Format trackFormat;
    const auto metadata = demux.CopyTrackFormat(track.id, trackFormat);
    if (!metadata) {
        return metadata;
    }
    const Format decoderFormat(OH_AVFormat_CreateVideoFormat(track.mime.c_str(), track.width, track.height));
    if (!decoderFormat) {
        return {Error::NoMemory, "OH_AVFormat_CreateVideoFormat"};
    }

    uint8_t *config = nullptr;
    size_t configBytes = 0;
    if (OH_AVFormat_GetBuffer(trackFormat.get(), OH_MD_KEY_CODEC_CONFIG, &config, &configBytes) && configBytes > 0) {
        if (config == nullptr || configBytes > MaxCodecConfigBytes) {
            return {Error::InvalidData, "codec configuration bounds"};
        }
        if (!OH_AVFormat_SetBuffer(decoderFormat.get(), OH_MD_KEY_CODEC_CONFIG, config, configBytes)) {
            return {Error::NativeFailure, "OH_AVFormat_SetBuffer"};
        }
    }
    if (!OH_AVFormat_SetIntValue(decoderFormat.get(), OH_MD_KEY_ENABLE_SYNC_MODE, 1)) {
        return {Error::NativeFailure, "synchronous decoder mode"};
    }

    auto result = NativeStatus(OH_VideoDecoder_Configure(decoder, decoderFormat.get()), "OH_VideoDecoder_Configure");
    if (!result) {
        return result;
    }
    result = NativeStatus(OH_VideoDecoder_SetSurface(decoder, &window), "OH_VideoDecoder_SetSurface");
    if (!result) {
        return result;
    }
    result = NativeStatus(OH_VideoDecoder_Prepare(decoder), "OH_VideoDecoder_Prepare");
    if (!result) {
        return result;
    }
    return NativeStatus(OH_VideoDecoder_Start(decoder), "OH_VideoDecoder_Start");
}

inline Status SubmitSample(OH_AVCodec *decoder, uint32_t index, const Sample &sample)
{
    OH_AVBuffer *buffer = OH_VideoDecoder_GetInputBuffer(decoder, index);
    if (buffer == nullptr) {
        return {Error::NativeFailure, "OH_VideoDecoder_GetInputBuffer"};
    }
    const int32_t capacity = OH_AVBuffer_GetCapacity(buffer);
    if (capacity < 0 || sample.bytes.size() > static_cast<size_t>(capacity)) {
        return {Error::SampleTooLarge, "decoder input capacity"};
    }
    if (!sample.bytes.empty()) {
        uint8_t *address = OH_AVBuffer_GetAddr(buffer);
        if (address == nullptr) {
            return {Error::NativeFailure, "decoder input address"};
        }
        std::memcpy(address, sample.bytes.data(), sample.bytes.size());
    }
    const OH_AVCodecBufferAttr attrs{sample.ptsUs, static_cast<int32_t>(sample.bytes.size()), 0, sample.flags};
    const auto attrStatus = NativeStatus(OH_AVBuffer_SetBufferAttr(buffer, &attrs), "OH_AVBuffer_SetBufferAttr");
    if (!attrStatus) {
        return attrStatus;
    }
    return NativeStatus(OH_VideoDecoder_PushInputBuffer(decoder, index), "OH_VideoDecoder_PushInputBuffer");
}

inline Status StartAvcSurface(SystemDemuxer &demux, uint32_t trackId, NativeWindow &window, SurfaceCodec &out)
{
    const auto &tracks = demux.Info().tracks;
    if (trackId >= tracks.size()) {
        return {Error::InvalidArgument, "video track index"};
    }
    const auto &track = tracks[trackId];
    if (track.kind != TrackKind::Video || track.mime != OH_AVCODEC_MIMETYPE_VIDEO_AVC) {
        return {Error::Unsupported, "H.264 video track"};
    }
    if (track.width <= 0 || track.height <= 0 || track.width > MaxDimension || track.height > MaxDimension) {
        return {Error::InvalidData, "video dimensions"};
    }
    const auto status = demux.Select(track.id);
    if (!status) {
        return status;
    }
    SurfaceCodec decoder(OH_VideoDecoder_CreateByMime(track.mime.c_str()));
    if (!decoder) {
        return {Error::Unsupported, "OH_VideoDecoder_CreateByMime"};
    }
    const auto started = ConfigureAndStart(decoder.get(), demux, track, window);
    if (started) {
        out = std::move(decoder);
    }
    return started;
}

inline bool PollUnavailable(const Status &status) noexcept
{
    return status.error == Error::TryAgain || status.error == Error::Timeout;
}

} // namespace hyplayer::systemdemux::detail

#endif
