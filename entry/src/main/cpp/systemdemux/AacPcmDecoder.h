#ifndef HYPLAYER_AAC_PCM_DECODER_H
#define HYPLAYER_AAC_PCM_DECODER_H

#include "SystemDemuxer.h"

#include <optional>

namespace hyplayer::systemdemux {

struct AacConfig {
    int32_t sampleRate = 0;
    int32_t channels = 0;
    std::vector<uint8_t> audioSpecificConfig;
    std::optional<bool> isAdts;
};

enum class AacPacketKind { Empty, Raw, Adts, InvalidAdts };

struct AacPacketInfo {
    AacPacketKind kind;
    uint32_t adtsFrames = 0;
};

Status ReadAacTrackConfig(SystemDemuxer &demux, uint32_t trackId, AacConfig &config);
AacPacketInfo InspectAacPacket(const Sample &sample) noexcept;
const char *AacPacketKindName(AacPacketKind kind) noexcept;
Status ValidateAacPacketFraming(AacPacketInfo packet, bool expectedAdts) noexcept;

struct PcmFormat {
    int32_t sampleRate = 0;
    int32_t channels = 0;
};

struct PcmBufferInfo {
    uint32_t index;
    int32_t size;
    int32_t offset;
    int32_t capacity;
};

struct PcmBlock {
    PcmFormat format;
    int64_t ptsUs = 0;
    uint64_t generation = 0;
    uint32_t flags = 0;
    uint32_t frames = 0;
    bool eos = false;
    std::vector<uint8_t> bytes;
    std::optional<PcmBufferInfo> nativeBuffer;
};

class AacPcmDecoder {
public:
    static constexpr int64_t MaxReadWaitUs = 20'000;
    static constexpr uint32_t MaxAccessUnitBytes = 256 * 1024;
    static constexpr uint32_t MaxPcmBlockBytes = 512 * 1024;

    // The owner serializes all operations on one decode worker. The returned
    // S16LE blocks are interleaved and own their bytes independently of OHCodec.
    static Status Open(const AacConfig &config, uint64_t generation, std::unique_ptr<AacPcmDecoder> &out);
    ~AacPcmDecoder();

    // Submit one raw access unit, complete ADTS frames, or EOS.
    // TryAgain leaves the sample with the caller.
    Status Submit(const Sample &sample);
    Status Read(PcmBlock &block, int64_t waitUs = 0);
    Status Flush(uint64_t generation);
    Status Stop();

private:
    struct Impl;
    explicit AacPcmDecoder(std::unique_ptr<Impl> impl);

    std::unique_ptr<Impl> impl_;
};

} // namespace hyplayer::systemdemux

#endif
