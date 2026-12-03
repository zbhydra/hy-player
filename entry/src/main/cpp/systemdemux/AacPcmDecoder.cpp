#include "AacPcmDecoder.h"

#include <multimedia/player_framework/native_avbuffer.h>
#include <multimedia/player_framework/native_avcodec_audiocodec.h>

#include <cstring>
#include <new>
#include <optional>
#include <utility>

namespace hyplayer::systemdemux {
namespace {

constexpr size_t MaxAudioSpecificConfigBytes = 4096;
constexpr uint32_t PcmBytesPerSample = 2;
constexpr int32_t MaxChannels = 8;
constexpr int32_t MaxSampleRate = 384'000;
constexpr size_t AdtsFixedHeaderBytes = 7;

struct CodecDeleter {
    void operator()(OH_AVCodec *codec) const noexcept { OH_AudioCodec_Destroy(codec); }
};
using AudioCodec = std::unique_ptr<OH_AVCodec, CodecDeleter>;

bool ValidAudioFormat(int32_t rate, int32_t channels)
{
    return rate > 0 && rate <= MaxSampleRate && channels > 0 && channels <= MaxChannels;
}

bool ValidConfigLength(size_t length)
{
    return length >= 2 && length <= MaxAudioSpecificConfigBytes;
}

Status BufferUnavailable(Status status)
{
    if (status.error == Error::Timeout) {
        status.error = Error::TryAgain;
    }
    return status;
}

bool HasAdtsSync(const uint8_t *bytes, size_t size)
{
    return size >= 2 && bytes[0] == 0xff && (bytes[1] & 0xf0) == 0xf0;
}

size_t AdtsFrameLength(const uint8_t *bytes, size_t remaining)
{
    if (remaining < AdtsFixedHeaderBytes || !HasAdtsSync(bytes, remaining) ||
        (bytes[1] & 0x06) != 0 || ((bytes[2] >> 2) & 0x0f) > 12) {
        return 0;
    }
    const auto frameBytes = (static_cast<size_t>(bytes[3] & 0x03) << 11) |
        (static_cast<size_t>(bytes[4]) << 3) | (bytes[5] >> 5);
    const bool hasCrc = (bytes[1] & 0x01) == 0;
    const size_t rawBlockCount = (bytes[6] & 0x03) + 1;
    const size_t headerBytes = AdtsFixedHeaderBytes + (hasCrc ? 2 * rawBlockCount : 0);
    return frameBytes > headerBytes && frameBytes <= remaining ? frameBytes : 0;
}

Status Configure(OH_AVCodec *codec, const AacConfig &config)
{
    const Format format(OH_AVFormat_CreateAudioFormat(OH_AVCODEC_MIMETYPE_AUDIO_AAC, config.sampleRate, config.channels));
    if (!format) {
        return {Error::NoMemory, "OH_AVFormat_CreateAudioFormat"};
    }
    const bool adts = config.isAdts.value_or(false);
    if (!OH_AVFormat_SetIntValue(format.get(), OH_MD_KEY_ENABLE_SYNC_MODE, 1) ||
        !OH_AVFormat_SetIntValue(format.get(), OH_MD_KEY_AAC_IS_ADTS, adts ? 1 : 0) ||
        !OH_AVFormat_SetIntValue(format.get(), OH_MD_KEY_AUDIO_SAMPLE_FORMAT, SAMPLE_S16LE)) {
        return {Error::NativeFailure, "AAC decoder format"};
    }
    if (!adts && !OH_AVFormat_SetBuffer(format.get(), OH_MD_KEY_CODEC_CONFIG, config.audioSpecificConfig.data(),
                                        config.audioSpecificConfig.size())) {
        return {Error::NativeFailure, "AAC decoder AudioSpecificConfig"};
    }
    auto result = NativeStatus(OH_AudioCodec_Configure(codec, format.get()), "OH_AudioCodec_Configure");
    if (!result) {
        return result;
    }
    result = NativeStatus(OH_AudioCodec_Prepare(codec), "OH_AudioCodec_Prepare");
    if (!result) {
        return result;
    }
    return NativeStatus(OH_AudioCodec_Start(codec), "OH_AudioCodec_Start");
}

Status FillInput(OH_AVCodec *codec, uint32_t index, const Sample &sample)
{
    auto *buffer = OH_AudioCodec_GetInputBuffer(codec, index);
    if (buffer == nullptr) {
        return {Error::NativeFailure, "OH_AudioCodec_GetInputBuffer"};
    }
    const int32_t capacity = OH_AVBuffer_GetCapacity(buffer);
    if (capacity < 0 || sample.bytes.size() > static_cast<size_t>(capacity)) {
        return {Error::SampleTooLarge, "AAC decoder input capacity"};
    }
    if (!sample.bytes.empty()) {
        uint8_t *addr = OH_AVBuffer_GetAddr(buffer);
        if (addr == nullptr) {
            return {Error::NativeFailure, "AAC decoder input address"};
        }
        std::memcpy(addr, sample.bytes.data(), sample.bytes.size());
    }

    // These buffers carry media samples. Raw AAC configuration comes from Configure.
    const uint32_t flags = sample.flags & ~static_cast<uint32_t>(AVCODEC_BUFFER_FLAGS_CODEC_DATA);
    const OH_AVCodecBufferAttr attrs{sample.ptsUs, static_cast<int32_t>(sample.bytes.size()), 0, flags};
    auto status = NativeStatus(OH_AVBuffer_SetBufferAttr(buffer, &attrs), "OH_AVBuffer_SetBufferAttr");
    if (!status) {
        return status;
    }
    return NativeStatus(OH_AudioCodec_PushInputBuffer(codec, index), "OH_AudioCodec_PushInputBuffer");
}

void Clear(PcmBlock &block, uint64_t generation)
{
    block.format = {};
    block.ptsUs = 0;
    block.generation = generation;
    block.flags = 0;
    block.frames = 0;
    block.eos = false;
    block.bytes.clear();
    block.nativeBuffer.reset();
}

} // namespace

AacPacketInfo InspectAacPacket(const Sample &sample) noexcept
{
    if (sample.bytes.empty()) {
        return {AacPacketKind::Empty};
    }
    if (!HasAdtsSync(sample.bytes.data(), sample.bytes.size())) {
        return {AacPacketKind::Raw};
    }
    uint32_t frames = 0;
    for (size_t offset = 0; offset < sample.bytes.size(); ++frames) {
        const auto frameBytes = AdtsFrameLength(sample.bytes.data() + offset, sample.bytes.size() - offset);
        if (frameBytes == 0) {
            return {AacPacketKind::InvalidAdts, frames};
        }
        offset += frameBytes;
    }
    return {AacPacketKind::Adts, frames};
}

const char *AacPacketKindName(AacPacketKind kind) noexcept
{
    switch (kind) {
        case AacPacketKind::Empty: return "empty";
        case AacPacketKind::Raw: return "no_adts_sync";
        case AacPacketKind::Adts: return "adts";
        case AacPacketKind::InvalidAdts: return "invalid_adts";
    }
    return "unknown";
}

Status ValidateAacPacketFraming(AacPacketInfo packet, bool expectedAdts) noexcept
{
    if (packet.kind == AacPacketKind::InvalidAdts) {
        return {Error::InvalidData, "malformed AAC ADTS packet"};
    }
    if (packet.kind == AacPacketKind::Empty) {
        return {Error::InvalidData, "empty AAC payload"};
    }
    if (expectedAdts && packet.kind != AacPacketKind::Adts) {
        return {Error::InvalidData, "AAC ADTS flag conflicts with payload"};
    }
    if (!expectedAdts && packet.kind == AacPacketKind::Adts) {
        return {Error::InvalidData, "AAC raw framing conflicts with ADTS payload"};
    }
    return {};
}

struct AacPcmDecoder::Impl {
    AudioCodec codec;
    uint64_t generation = 0;
    Status failure;
    std::optional<PcmFormat> format;
    std::optional<OH_AVCodecBufferAttr> eos;
    bool adts = false;
    bool sentEos = false;

    Status Fail(Status status)
    {
        codec.reset();
        failure = status;
        return status;
    }

    Status UpdateOutputFormat()
    {
        const Format output(OH_AudioCodec_GetOutputDescription(codec.get()));
        if (!output) {
            return {Error::NativeFailure, "OH_AudioCodec_GetOutputDescription"};
        }
        PcmFormat next;
        int32_t sampleFormat = -1;
        if (!OH_AVFormat_GetIntValue(output.get(), OH_MD_KEY_AUD_SAMPLE_RATE, &next.sampleRate) ||
            !OH_AVFormat_GetIntValue(output.get(), OH_MD_KEY_AUD_CHANNEL_COUNT, &next.channels) ||
            !OH_AVFormat_GetIntValue(output.get(), OH_MD_KEY_AUDIO_SAMPLE_FORMAT, &sampleFormat) ||
            !ValidAudioFormat(next.sampleRate, next.channels)) {
            return {Error::InvalidData, "PCM output format"};
        }
        if (sampleFormat != SAMPLE_S16LE) {
            return {Error::Unsupported, "PCM output sample format"};
        }
        format = next;
        return {};
    }

    Status CopyOutput(uint32_t index, PcmBlock &block)
    {
        auto *buffer = OH_AudioCodec_GetOutputBuffer(codec.get(), index);
        if (buffer == nullptr) {
            return {Error::NativeFailure, "OH_AudioCodec_GetOutputBuffer"};
        }
        OH_AVCodecBufferAttr attrs{};
        const auto attrStatus = NativeStatus(OH_AVBuffer_GetBufferAttr(buffer, &attrs), "OH_AVBuffer_GetBufferAttr");
        if (!attrStatus) {
            return attrStatus;
        }
        const int32_t capacity = OH_AVBuffer_GetCapacity(buffer);
        if (capacity < 0 || attrs.offset < 0 || attrs.offset > capacity || attrs.size < 0 ||
            attrs.size > capacity - attrs.offset) {
            return {Error::InvalidData, "PCM buffer bounds"};
        }
        const bool end = (attrs.flags & AVCODEC_BUFFER_FLAGS_EOS) != 0;
        if (end && !sentEos) {
            return {Error::InvalidState, "PCM EOS before input EOS"};
        }
        if (attrs.size == 0 && !end) {
            return {Error::TryAgain, "empty PCM output"};
        }
        if (static_cast<uint32_t>(attrs.size) > AacPcmDecoder::MaxPcmBlockBytes) {
            return {Error::SampleTooLarge, "PCM block capacity"};
        }
        if (attrs.size > 0) {
            if (!format) {
                const auto description = UpdateOutputFormat();
                if (!description) {
                    return description;
                }
            }
            const uint32_t frameBytes = static_cast<uint32_t>(format->channels) * PcmBytesPerSample;
            const auto *address = OH_AVBuffer_GetAddr(buffer);
            if (address == nullptr || attrs.size % frameBytes != 0) {
                return {Error::InvalidData, "PCM frame layout"};
            }
            try {
                const auto *begin = address + attrs.offset;
                block.bytes.assign(begin, begin + attrs.size);
            } catch (const std::bad_alloc &) {
                return {Error::NoMemory, "copy PCM output"};
            }
            block.frames = static_cast<uint32_t>(attrs.size) / frameBytes;
        }
        block.format = format.value_or(PcmFormat{});
        block.ptsUs = attrs.pts;
        block.flags = attrs.flags;
        block.eos = end;
        block.nativeBuffer = PcmBufferInfo{index, attrs.size, attrs.offset, capacity};
        if (end) {
            eos = attrs;
        }
        return {};
    }
};

Status ReadAacTrackConfig(SystemDemuxer &demux, uint32_t trackId, AacConfig &config)
{
    const auto &tracks = demux.Info().tracks;
    if (trackId >= tracks.size()) {
        return {Error::InvalidArgument, "audio track index"};
    }
    const auto &track = tracks[trackId];
    if (track.kind != TrackKind::Audio || track.mime != OH_AVCODEC_MIMETYPE_AUDIO_AAC) {
        return {Error::Unsupported, "AAC audio track"};
    }
    if (!ValidAudioFormat(track.sampleRate, track.channelCount)) {
        return {Error::InvalidData, "AAC track audio format"};
    }

    Format metadata;
    const auto copied = demux.CopyTrackFormat(trackId, metadata);
    if (!copied) {
        return copied;
    }
    AacConfig result;
    result.sampleRate = track.sampleRate;
    result.channels = track.channelCount;
    int32_t adts = 0;
    if (OH_AVFormat_GetIntValue(metadata.get(), OH_MD_KEY_AAC_IS_ADTS, &adts)) {
        if (adts != 0 && adts != 1) {
            return {Error::InvalidData, "AAC ADTS track flag"};
        }
        result.isAdts = adts == 1;
    }
    uint8_t *asc = nullptr;
    size_t length = 0;
    try {
        if (OH_AVFormat_GetBuffer(metadata.get(), OH_MD_KEY_CODEC_CONFIG, &asc, &length) && length != 0) {
            if (asc == nullptr || !ValidConfigLength(length)) {
                return {Error::InvalidData, "AAC AudioSpecificConfig"};
            }
            result.audioSpecificConfig.assign(asc, asc + length);
        }
        if (!result.isAdts.value_or(false) && result.audioSpecificConfig.empty()) {
            return {Error::InvalidData, "AAC AudioSpecificConfig"};
        }
        config = std::move(result);
    } catch (const std::bad_alloc &) {
        return {Error::NoMemory, "copy AAC AudioSpecificConfig"};
    }
    return {};
}

AacPcmDecoder::AacPcmDecoder(std::unique_ptr<Impl> impl) : impl_(std::move(impl)) {}
AacPcmDecoder::~AacPcmDecoder() = default;

Status AacPcmDecoder::Open(const AacConfig &config, uint64_t generation, std::unique_ptr<AacPcmDecoder> &out)
{
    const bool adts = config.isAdts.value_or(false);
    if (!ValidAudioFormat(config.sampleRate, config.channels) ||
        ((!adts || !config.audioSpecificConfig.empty()) && !ValidConfigLength(config.audioSpecificConfig.size()))) {
        return {Error::InvalidArgument, "AAC decoder configuration"};
    }
    try {
        auto impl = std::make_unique<Impl>();
        impl->codec.reset(OH_AudioCodec_CreateByMime(OH_AVCODEC_MIMETYPE_AUDIO_AAC, false));
        if (!impl->codec) {
            return {Error::Unsupported, "OH_AudioCodec_CreateByMime"};
        }
        const auto configured = Configure(impl->codec.get(), config);
        if (!configured) {
            return configured;
        }
        impl->adts = adts;
        impl->generation = generation;
        out.reset(new AacPcmDecoder(std::move(impl)));
    } catch (const std::bad_alloc &) {
        return {Error::NoMemory, "open AAC decoder"};
    }
    return {};
}

Status AacPcmDecoder::Submit(const Sample &sample)
{
    if (!impl_->codec) {
        return impl_->failure ? Status{Error::Closed, "submit AAC access unit"} : impl_->failure;
    }
    if (impl_->sentEos || sample.generation != impl_->generation) {
        return {Error::InvalidState, "AAC access unit generation or EOS"};
    }
    if (sample.bytes.size() > MaxAccessUnitBytes) {
        return {Error::SampleTooLarge, "AAC access unit limit"};
    }
    if (sample.bytes.empty() != sample.EndOfStream() || (sample.flags & AVCODEC_BUFFER_FLAGS_INCOMPLETE_FRAME) != 0) {
        return {Error::InvalidArgument, "AAC access unit flags"};
    }
    if (!sample.EndOfStream()) {
        const auto framing = ValidateAacPacketFraming(InspectAacPacket(sample), impl_->adts);
        if (!framing) {
            return framing;
        }
    }
    uint32_t index = 0;
    const auto available = BufferUnavailable(NativeStatus(OH_AudioCodec_QueryInputBuffer(impl_->codec.get(), &index, 0),
        "OH_AudioCodec_QueryInputBuffer"));
    if (!available) {
        return available.error == Error::TryAgain ? available : impl_->Fail(available);
    }
    const auto result = FillInput(impl_->codec.get(), index, sample);
    if (!result) {
        return impl_->Fail(result);
    }
    impl_->sentEos = sample.EndOfStream();
    return {};
}

Status AacPcmDecoder::Read(PcmBlock &block, int64_t waitUs)
{
    Clear(block, impl_->generation);
    if (!impl_->codec) {
        return impl_->failure ? Status{Error::Closed, "read PCM"} : impl_->failure;
    }
    if (waitUs < 0 || waitUs > MaxReadWaitUs) {
        return {Error::InvalidArgument, "PCM wait limit"};
    }
    if (impl_->eos) {
        block.format = impl_->format.value_or(PcmFormat{});
        block.ptsUs = impl_->eos->pts;
        block.flags = impl_->eos->flags;
        block.eos = true;
        return {};
    }

    uint32_t index = 0;
    const auto available = BufferUnavailable(NativeStatus(
        OH_AudioCodec_QueryOutputBuffer(impl_->codec.get(), &index, waitUs), "OH_AudioCodec_QueryOutputBuffer"));
    if (available.error == Error::StreamChanged) {
        const auto format = impl_->UpdateOutputFormat();
        return format ? Status{Error::TryAgain, "PCM stream format changed", available.nativeCode} : impl_->Fail(format);
    }
    if (!available) {
        return available.error == Error::TryAgain ? available : impl_->Fail(available);
    }
    const auto copied = impl_->CopyOutput(index, block);
    const auto freed = NativeStatus(OH_AudioCodec_FreeOutputBuffer(impl_->codec.get(), index),
                                    "OH_AudioCodec_FreeOutputBuffer");
    if (!freed || (!copied && copied.error != Error::TryAgain)) {
        Clear(block, impl_->generation);
        return impl_->Fail(freed ? copied : freed);
    }
    return copied;
}

Status AacPcmDecoder::Flush(uint64_t generation)
{
    if (!impl_->codec) {
        return impl_->failure ? Status{Error::Closed, "flush AAC decoder"} : impl_->failure;
    }
    if (generation <= impl_->generation) {
        return {Error::InvalidArgument, "AAC decoder generation"};
    }
    auto status = NativeStatus(OH_AudioCodec_Flush(impl_->codec.get()), "OH_AudioCodec_Flush");
    if (!status) {
        return impl_->Fail(status);
    }
    status = NativeStatus(OH_AudioCodec_Start(impl_->codec.get()), "OH_AudioCodec_Start after flush");
    if (!status) {
        return impl_->Fail(status);
    }
    impl_->generation = generation;
    impl_->sentEos = false;
    impl_->format.reset();
    impl_->eos.reset();
    return {};
}

Status AacPcmDecoder::Stop()
{
    if (!impl_->codec) {
        return impl_->failure;
    }
    const auto status = NativeStatus(OH_AudioCodec_Stop(impl_->codec.get()), "OH_AudioCodec_Stop");
    impl_->codec.reset();
    impl_->failure = status;
    return status;
}

} // namespace hyplayer::systemdemux
