/*
 * Video decoder capability probe for HyPlayer F12.
 *
 * Uses only OH_AVCodec_GetCapability / OH_AVCodec_GetCapabilityByCategory
 * (API 10) plus OH_AVCapability_* query functions. API 24-only symbols
 * (OH_AVCodec_GetCapabilityList, OH_AVCapability_IsSecure,
 * OH_AVCapability_GetMimeType) are resolved with dlsym and gated by
 * OH_GetSdkApiVersion(), so the module still builds with
 * OHOS_COMPATIBLE_SDK_VERSION=20 and does not fabricate fields when the
 * runtime does not expose them.
 */

#ifndef HYPLAYER_CAPABILITY_QUERY_H
#define HYPLAYER_CAPABILITY_QUERY_H

#include <cstdint>
#include <string>
#include <vector>

namespace hycap {

enum class Tri {
    kUnknown = 0,
    kYes = 1,
    kNo = 2,
};

const char *TriText(Tri value);

struct ProfileLevels {
    int32_t profile = -1;
    std::string profileLabel;
    std::vector<int32_t> levels;
    std::vector<std::string> levelLabels;
};

struct Slot {
    std::string name;
    bool hardware = false;
    Tri secure = Tri::kUnknown;
    bool profilesKnown = false;
    std::vector<int32_t> profiles;
    std::vector<std::string> profileLabels;
    std::vector<ProfileLevels> levels;
    bool sizeKnown = false;
    int32_t maxWidth = -1;
    int32_t maxHeight = -1;
    int32_t maxFrameRate = -1;
    int32_t maxFrameRate4K = -1;
    Tri supports4K = Tri::kUnknown;
    Tri supports4K60 = Tri::kUnknown;
    Tri supports1080p60 = Tri::kUnknown;
    bool pixelFormatsKnown = false;
    std::vector<int32_t> pixelFormats;
    std::vector<std::string> pixelFormatLabels;
    Tri lowLatency = Tri::kUnknown;
    Tri tenBit = Tri::kUnknown;
    Tri hdr = Tri::kUnknown;
};

struct Codec {
    std::string label;
    std::string mime;
    bool available = false;
    std::vector<Slot> decoders;
    Tri secure = Tri::kUnknown;
    Tri lowLatency = Tri::kUnknown;
    Tri tenBit = Tri::kUnknown;
    Tri hdr = Tri::kUnknown;
    Tri supports4K = Tri::kUnknown;
    Tri supports4K60 = Tri::kUnknown;
    std::string notes;
};

struct Report {
    int32_t apiVersion = 0;
    bool capabilityListAvailable = false;
    bool secureApiAvailable = false;
    int32_t decoderCount = 0;
    std::vector<std::string> decoderMimes;
    std::vector<Codec> codecs;
};

Report QueryVideoDecoderCapabilities();

} // namespace hycap

#endif // HYPLAYER_CAPABILITY_QUERY_H
