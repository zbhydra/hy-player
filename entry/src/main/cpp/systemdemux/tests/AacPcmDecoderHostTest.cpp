#include "AacPcmDecoder.h"

#include <multimedia/player_framework/native_avbuffer.h>
#include <multimedia/player_framework/native_avcodec_audiocodec.h>

#include <array>
#include <cassert>
#include <cstring>
#include <iostream>

using namespace hyplayer::systemdemux;

struct OH_AVFormat {
    int32_t rate = 48'000;
    int32_t channels = 1;
    int32_t sampleFormat = SAMPLE_S16LE;
    int32_t adts = -1;
    bool synchronous = false;
    std::vector<uint8_t> asc{0x11, 0x88};
};

struct OH_AVBuffer {
    OH_AVCodecBufferAttr attr{};
    std::array<uint8_t, 16> data{};
};

struct OH_AVCodec {
    OH_AVBuffer input;
    OH_AVBuffer output;
    bool configured = false;
    bool running = false;
    bool ready = false;
    bool held = false;
    bool streamChanged = true;
    bool adts = false;
};

namespace {

int codecCount = 0;
int returnedBuffers = 0;
int flushes = 0;
int submittedPackets = 0;
bool badBounds = false;
bool injectUnsupportedPcm = false;
int demuxAdts = 0;
bool hasAsc = true;
constexpr std::array<uint8_t, 8> AdtsFrame{0xff, 0xf1, 0x4c, 0x40, 0x01, 0x1f, 0xfc, 0xa5};

} // namespace

namespace hyplayer::systemdemux {

struct SystemDemuxer::State {};

SystemDemuxer::SystemDemuxer() : state_(std::make_unique<State>()) {}
SystemDemuxer::~SystemDemuxer() = default;

Status SystemDemuxer::Open(FdRange, Protection, std::unique_ptr<SystemDemuxer> &out, int32_t)
{
    out.reset(new SystemDemuxer());
    out->info_.tracks.push_back({0, TrackKind::Audio, "audio/mp4a-latm", 0, 0, 1, 48'000});
    return {};
}

Status SystemDemuxer::CopyTrackFormat(uint32_t, Format &format)
{
    format.reset(new OH_AVFormat());
    format->adts = demuxAdts;
    if (!hasAsc) {
        format->asc.clear();
    }
    return {};
}

void FormatDeleter::operator()(OH_AVFormat *format) const noexcept { delete format; }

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
        case AV_ERR_STREAM_CHANGED: return {Error::StreamChanged, operation, code};
        default: return {Error::NativeFailure, operation, code};
    }
}

} // namespace hyplayer::systemdemux

extern "C" {
const char *OH_AVCODEC_MIMETYPE_AUDIO_AAC = "audio/mp4a-latm";
const char *OH_MD_KEY_CODEC_CONFIG = "codec-config";
const char *OH_MD_KEY_ENABLE_SYNC_MODE = "sync-mode";
const char *OH_MD_KEY_AAC_IS_ADTS = "aac-is-adts";
const char *OH_MD_KEY_AUDIO_SAMPLE_FORMAT = "audio-format";
const char *OH_MD_KEY_AUD_SAMPLE_RATE = "audio-rate";
const char *OH_MD_KEY_AUD_CHANNEL_COUNT = "audio-channels";
}

OH_AVFormat *OH_AVFormat_CreateAudioFormat(const char *, int32_t rate, int32_t channels)
{
    auto *format = new OH_AVFormat();
    format->rate = rate;
    format->channels = channels;
    format->asc.clear();
    return format;
}

bool OH_AVFormat_GetBuffer(OH_AVFormat *format, const char *key, uint8_t **data, size_t *size)
{
    assert(key == OH_MD_KEY_CODEC_CONFIG);
    if (format->asc.empty()) {
        return false;
    }
    *data = format->asc.data();
    *size = format->asc.size();
    return true;
}

bool OH_AVFormat_SetBuffer(OH_AVFormat *format, const char *key, const uint8_t *data, size_t size)
{
    assert(key == OH_MD_KEY_CODEC_CONFIG);
    format->asc.assign(data, data + size);
    return true;
}

bool OH_AVFormat_SetIntValue(OH_AVFormat *format, const char *key, int32_t value)
{
    if (key == OH_MD_KEY_ENABLE_SYNC_MODE) {
        format->synchronous = value == 1;
    } else if (key == OH_MD_KEY_AAC_IS_ADTS) {
        format->adts = value;
    } else {
        assert(key == OH_MD_KEY_AUDIO_SAMPLE_FORMAT);
        format->sampleFormat = value;
    }
    return true;
}

bool OH_AVFormat_GetIntValue(OH_AVFormat *format, const char *key, int32_t *value)
{
    if (key == OH_MD_KEY_AAC_IS_ADTS) {
        if (format->adts == -1) {
            return false;
        }
        *value = format->adts;
    } else if (key == OH_MD_KEY_AUD_SAMPLE_RATE) {
        *value = format->rate;
    } else if (key == OH_MD_KEY_AUD_CHANNEL_COUNT) {
        *value = format->channels;
    } else {
        assert(key == OH_MD_KEY_AUDIO_SAMPLE_FORMAT);
        *value = format->sampleFormat;
    }
    return true;
}

OH_AVCodec *OH_AudioCodec_CreateByMime(const char *mime, bool encoder)
{
    assert(std::strcmp(mime, OH_AVCODEC_MIMETYPE_AUDIO_AAC) == 0 && !encoder);
    ++codecCount;
    return new OH_AVCodec();
}

OH_AVErrCode OH_AudioCodec_Destroy(OH_AVCodec *codec)
{
    assert(codecCount > 0 && !codec->held);
    --codecCount;
    delete codec;
    return AV_ERR_OK;
}

OH_AVErrCode OH_AudioCodec_Configure(OH_AVCodec *codec, const OH_AVFormat *format)
{
    assert(format->synchronous && format->sampleFormat == SAMPLE_S16LE);
    assert(format->adts == 0 || format->adts == 1);
    codec->adts = format->adts == 1;
    if (codec->adts) {
        assert(format->asc.empty());
    } else {
        assert((format->asc == std::vector<uint8_t>{0x11, 0x88}));
    }
    assert(format->rate == 48'000 && format->channels == 1);
    codec->configured = true;
    return AV_ERR_OK;
}

OH_AVErrCode OH_AudioCodec_Prepare(OH_AVCodec *codec)
{
    assert(codec->configured && !codec->running);
    return AV_ERR_OK;
}

OH_AVErrCode OH_AudioCodec_Start(OH_AVCodec *codec)
{
    assert(codec->configured && !codec->running && !codec->held);
    codec->running = true;
    return AV_ERR_OK;
}

OH_AVErrCode OH_AudioCodec_Stop(OH_AVCodec *codec)
{
    assert(codec->running && !codec->held);
    codec->running = false;
    return AV_ERR_OK;
}

OH_AVErrCode OH_AudioCodec_Flush(OH_AVCodec *codec)
{
    assert(codec->running && !codec->held);
    ++flushes;
    codec->ready = false;
    codec->running = false;
    codec->streamChanged = true;
    return AV_ERR_OK;
}

OH_AVErrCode OH_AudioCodec_QueryInputBuffer(OH_AVCodec *codec, uint32_t *index, int64_t wait)
{
    assert(codec->running && wait == 0);
    if (codec->ready) {
        return AV_ERR_TRY_AGAIN_LATER;
    }
    *index = 0;
    return AV_ERR_OK;
}

OH_AVBuffer *OH_AudioCodec_GetInputBuffer(OH_AVCodec *codec, uint32_t index)
{
    assert(index == 0);
    return &codec->input;
}

OH_AVErrCode OH_AudioCodec_PushInputBuffer(OH_AVCodec *codec, uint32_t index)
{
    const auto &input = codec->input.attr;
    assert(index == 0 && !codec->ready && (input.flags & AVCODEC_BUFFER_FLAGS_CODEC_DATA) == 0);
    assert(input.offset == 0);
    const bool eos = (input.flags & AVCODEC_BUFFER_FLAGS_EOS) != 0;
    if (!eos) {
        ++submittedPackets;
        if (codec->adts) {
            assert(input.size == 2 * static_cast<int32_t>(AdtsFrame.size()));
            assert(std::memcmp(codec->input.data.data(), AdtsFrame.data(), AdtsFrame.size()) == 0);
            assert(std::memcmp(codec->input.data.data() + AdtsFrame.size(), AdtsFrame.data(), AdtsFrame.size()) == 0);
        } else {
            assert(input.size == 3 && codec->input.data[0] == 1);
        }
        assert((input.flags & AVCODEC_BUFFER_FLAGS_SYNC_FRAME) != 0);
    }
    codec->output.attr = {input.pts, 8, badBounds ? 12 : 2,
                         eos ? static_cast<uint32_t>(AVCODEC_BUFFER_FLAGS_EOS) : 0};
    codec->output.data = {99, 99, 1, 2, 3, 4, 5, 6, 7, 8};
    codec->ready = true;
    return AV_ERR_OK;
}

OH_AVErrCode OH_AudioCodec_QueryOutputBuffer(OH_AVCodec *codec, uint32_t *index, int64_t wait)
{
    assert(codec->running && !codec->held && wait >= 0 && wait <= AacPcmDecoder::MaxReadWaitUs);
    if (!codec->ready) {
        return AV_ERR_TRY_AGAIN_LATER;
    }
    if (codec->streamChanged) {
        codec->streamChanged = false;
        return AV_ERR_STREAM_CHANGED;
    }
    *index = 1;
    codec->held = true;
    return AV_ERR_OK;
}

OH_AVFormat *OH_AudioCodec_GetOutputDescription(OH_AVCodec *)
{
    auto *format = new OH_AVFormat();
    format->sampleFormat = injectUnsupportedPcm ? SAMPLE_F32LE : SAMPLE_S16LE;
    return format;
}

OH_AVBuffer *OH_AudioCodec_GetOutputBuffer(OH_AVCodec *codec, uint32_t index)
{
    assert(index == 1 && codec->held);
    return &codec->output;
}

OH_AVErrCode OH_AudioCodec_FreeOutputBuffer(OH_AVCodec *codec, uint32_t index)
{
    assert(index == 1 && codec->held);
    codec->held = false;
    codec->ready = false;
    ++returnedBuffers;
    return AV_ERR_OK;
}

OH_AVErrCode OH_AVBuffer_SetBufferAttr(OH_AVBuffer *buffer, const OH_AVCodecBufferAttr *attrs)
{
    buffer->attr = *attrs;
    return AV_ERR_OK;
}

OH_AVErrCode OH_AVBuffer_GetBufferAttr(OH_AVBuffer *buffer, OH_AVCodecBufferAttr *attrs)
{
    *attrs = buffer->attr;
    return AV_ERR_OK;
}

int32_t OH_AVBuffer_GetCapacity(OH_AVBuffer *buffer) { return static_cast<int32_t>(buffer->data.size()); }
uint8_t *OH_AVBuffer_GetAddr(OH_AVBuffer *buffer) { return buffer->data.data(); }

int main()
{
    std::unique_ptr<SystemDemuxer> demux;
    assert(SystemDemuxer::Open({0, 0, 16}, Protection::Clear, demux));
    AacConfig config;
    assert(ReadAacTrackConfig(*demux, 0, config) && config.isAdts == false);
    demuxAdts = -1;
    assert(ReadAacTrackConfig(*demux, 0, config) && !config.isAdts.has_value());
    demuxAdts = 2;
    assert(ReadAacTrackConfig(*demux, 0, config).error == Error::InvalidData);
    demuxAdts = 0;
    hasAsc = false;
    assert(ReadAacTrackConfig(*demux, 0, config).error == Error::InvalidData);
    hasAsc = true;

    Sample adts;
    adts.ptsUs = 21'333;
    adts.flags = AVCODEC_BUFFER_FLAGS_CODEC_DATA | AVCODEC_BUFFER_FLAGS_SYNC_FRAME;
    adts.bytes.insert(adts.bytes.end(), AdtsFrame.begin(), AdtsFrame.end());
    adts.bytes.insert(adts.bytes.end(), AdtsFrame.begin(), AdtsFrame.end());
    const auto framing = InspectAacPacket(adts);
    assert(framing.kind == AacPacketKind::Adts && framing.adtsFrames == 2);
    Sample truncated = adts;
    truncated.bytes.pop_back();
    const auto badFraming = InspectAacPacket(truncated);
    assert(badFraming.kind == AacPacketKind::InvalidAdts && badFraming.adtsFrames == 1);
    Sample badHeader = adts;
    badHeader.bytes[1] |= 0x02;
    assert(InspectAacPacket(badHeader).kind == AacPacketKind::InvalidAdts);

    std::unique_ptr<AacPcmDecoder> decoder;
    assert(AacPcmDecoder::Open({}, 0, decoder).error == Error::InvalidArgument && codecCount == 0);
    assert(AacPcmDecoder::Open(config, 0, decoder));
    assert(decoder->Submit(adts).error == Error::InvalidData && submittedPackets == 0);
    PcmBlock block;
    assert(decoder->Read(block, AacPcmDecoder::MaxReadWaitUs + 1).error == Error::InvalidArgument);
    assert(decoder->Read(block).error == Error::TryAgain && block.bytes.empty());
    Sample packet;
    packet.ptsUs = -21'333;
    packet.flags = AVCODEC_BUFFER_FLAGS_CODEC_DATA | AVCODEC_BUFFER_FLAGS_SYNC_FRAME | AVCODEC_BUFFER_FLAGS_DISCARD;
    packet.bytes = {1, 2, 3};
    assert(decoder->Submit(packet));
    assert(decoder->Submit(packet).error == Error::TryAgain);
    assert(decoder->Read(block).error == Error::TryAgain);
    assert(decoder->Read(block) && block.format.channels == 1 && block.format.sampleRate == 48'000);
    assert(block.frames == 4 && block.ptsUs == -21'333 && block.generation == 0 && !block.eos);
    assert(block.nativeBuffer && block.nativeBuffer->index == 1 && block.nativeBuffer->size == 8 &&
           block.nativeBuffer->offset == 2 && block.nativeBuffer->capacity == 16);
    assert((block.bytes == std::vector<uint8_t>{1, 2, 3, 4, 5, 6, 7, 8}));
    assert(returnedBuffers == 1 && (packet.flags & AVCODEC_BUFFER_FLAGS_CODEC_DATA) != 0);

    assert(decoder->Submit(packet));
    assert(decoder->Flush(0).error == Error::InvalidArgument);
    assert(decoder->Flush(1) && flushes == 1);
    assert(decoder->Read(block).error == Error::TryAgain && block.generation == 1);
    assert(decoder->Submit(packet).error == Error::InvalidState);
    packet.generation = 1;
    packet.ptsUs = 1'500'000;
    assert(decoder->Submit(packet));
    assert(decoder->Read(block).error == Error::TryAgain);
    assert(decoder->Read(block) && block.ptsUs == 1'500'000 && block.generation == 1);

    Sample eos;
    eos.flags = AVCODEC_BUFFER_FLAGS_EOS;
    eos.generation = 1;
    eos.ptsUs = 1'520'000;
    assert(decoder->Submit(eos) && decoder->Read(block) && block.eos && block.frames == 4);
    assert(block.nativeBuffer && block.ptsUs == 1'520'000 && block.nativeBuffer->size == 8);
    assert(decoder->Read(block) && block.eos && block.bytes.empty() && block.generation == 1 && !block.nativeBuffer);
    assert(decoder->Submit(packet).error == Error::InvalidState);
    assert(decoder->Stop() && decoder->Stop() && codecCount == 0);

    assert(AacPcmDecoder::Open(config, 1, decoder));
    badBounds = true;
    assert(decoder->Submit(packet) && decoder->Read(block).error == Error::TryAgain);
    const int priorReturns = returnedBuffers;
    assert(decoder->Read(block).error == Error::InvalidData && block.bytes.empty());
    assert(returnedBuffers == priorReturns + 1 && codecCount == 0);
    badBounds = false;

    injectUnsupportedPcm = true;
    assert(AacPcmDecoder::Open(config, 1, decoder));
    assert(decoder->Submit(packet) && decoder->Read(block).error == Error::Unsupported);
    assert(codecCount == 0);
    injectUnsupportedPcm = false;

    demuxAdts = 1;
    AacConfig adtsConfig;
    assert(ReadAacTrackConfig(*demux, 0, adtsConfig) && adtsConfig.isAdts == true);
    assert(!adtsConfig.audioSpecificConfig.empty());
    assert(AacPcmDecoder::Open(adtsConfig, 0, decoder) && decoder->Stop());
    hasAsc = false;
    assert(ReadAacTrackConfig(*demux, 0, adtsConfig) && adtsConfig.audioSpecificConfig.empty());
    assert(AacPcmDecoder::Open(adtsConfig, 0, decoder));
    packet.generation = 0;
    const auto beforeAdts = submittedPackets;
    assert(decoder->Submit(packet).error == Error::InvalidData);
    assert(decoder->Submit(truncated).error == Error::InvalidData && submittedPackets == beforeAdts);
    assert(decoder->Submit(adts) && decoder->Read(block).error == Error::TryAgain);
    assert(decoder->Read(block) && block.frames == 4 && block.ptsUs == 21'333 && block.format.channels == 1);
    assert(decoder->Submit(adts) && decoder->Flush(1));
    assert(decoder->Read(block).error == Error::TryAgain && block.generation == 1);
    assert(decoder->Submit(adts).error == Error::InvalidState);
    adts.generation = 1;
    adts.ptsUs = 1'500'000;
    assert(decoder->Submit(adts) && decoder->Read(block).error == Error::TryAgain);
    assert(decoder->Read(block) && block.generation == 1 && block.ptsUs == adts.ptsUs);
    assert(decoder->Submit(eos) && decoder->Read(block) && block.eos && block.frames == 4);
    assert(decoder->Read(block) && block.eos && block.bytes.empty());
    assert(decoder->Stop() && codecCount == 0);
    std::cout << "K-15 raw AAC and ADTS PCM host checks passed\n";
    return 0;
}
