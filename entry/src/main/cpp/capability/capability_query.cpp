#include "capability_query.h"

#include <dlfcn.h>
#include <deviceinfo.h>

#include <multimedia/player_framework/native_avcapability.h>
#include <multimedia/player_framework/native_avcodec_base.h>

#include <algorithm>
#include <cstddef>
#include <map>
#include <set>
#include <string>
#include <vector>

namespace hycap {
namespace {

// API 24-only entry points. Declared here as plain function pointers so the
// module never creates a link-time dependency on symbols that may be missing
// on an API 20 device. Types are ABI-compatible with the SDK declarations.
using GetCapabilityListFn = OH_AVCapability **(*)(OH_AVCodecType codecType, uint32_t *count);
using GetMimeTypeFn = const char *(*)(OH_AVCapability *capability);
using IsSecureFn = bool (*)(OH_AVCapability *capability);

struct Api {
    int32_t sdkVersion = 0;
    GetCapabilityListFn getCapabilityList = nullptr;
    GetMimeTypeFn getMimeType = nullptr;
    IsSecureFn isSecure = nullptr;
};

// RTLD_DEFAULT is not reliable on every OHOS loader build; resolve symbols
// through an explicit handle to libnative_media_codecbase.so first, then fall
// back to the global scope.
void *CodecBaseHandle()
{
    static void *handle = dlopen("libnative_media_codecbase.so", RTLD_NOW | RTLD_LOCAL);
    return handle;
}

void *LookupSymbol(const char *name)
{
    void *handle = CodecBaseHandle();
    if (handle != nullptr) {
        void *symbol = dlsym(handle, name);
        if (symbol != nullptr) {
            return symbol;
        }
    }
    return dlsym(RTLD_DEFAULT, name);
}

Api LoadApi()
{
    Api api;
    api.sdkVersion = OH_GetSdkApiVersion();
    // All three entry points were introduced in API 24. Do not even resolve
    // them below that level; secure must stay unknown on API < 24.
    if (api.sdkVersion >= 24) {
        api.getCapabilityList =
            reinterpret_cast<GetCapabilityListFn>(LookupSymbol("OH_AVCodec_GetCapabilityList"));
        api.getMimeType =
            reinterpret_cast<GetMimeTypeFn>(LookupSymbol("OH_AVCapability_GetMimeType"));
        api.isSecure = reinterpret_cast<IsSecureFn>(LookupSymbol("OH_AVCapability_IsSecure"));
    }
    return api;
}

const Api &GetApi()
{
    static const Api api = LoadApi();
    return api;
}

// The MIME constants are data symbols in libnative_media_codecbase.so. Some of
// them were introduced after API 20, so resolve them at runtime and fall back
// to the literal value (verified against the device library strings) when the
// symbol is absent.
std::string ResolveMime(const char *symbol, const char *fallback)
{
    void *raw = LookupSymbol(symbol);
    if (raw != nullptr) {
        const char *value = *reinterpret_cast<const char *const *>(raw);
        if (value != nullptr && value[0] != '\0') {
            return std::string(value);
        }
    }
    return std::string(fallback);
}

struct Target {
    const char *label;
    const char *symbol;
    const char *fallback;
};

const Target kTargets[] = {
    { "H.264 / AVC", "OH_AVCODEC_MIMETYPE_VIDEO_AVC", "video/avc" },
    { "H.265 / HEVC", "OH_AVCODEC_MIMETYPE_VIDEO_HEVC", "video/hevc" },
    { "H.266 / VVC", "OH_AVCODEC_MIMETYPE_VIDEO_VVC", "video/vvc" },
    { "VP9", "OH_AVCODEC_MIMETYPE_VIDEO_VP9", "video/vp9" },
    { "AV1", "OH_AVCODEC_MIMETYPE_VIDEO_AV1", "video/av1" },
    { "MPEG-2", "OH_AVCODEC_MIMETYPE_VIDEO_MPEG2", "video/mpeg2" },
    { "MPEG-4 Part 2", "OH_AVCODEC_MIMETYPE_VIDEO_MPEG4_PART2", "video/mp4v-es" },
    { "VC-1", "OH_AVCODEC_MIMETYPE_VIDEO_VC1", "video/vc1" },
    { "WMV3", "OH_AVCODEC_MIMETYPE_VIDEO_WMV3", "video/wmv3" },
    { "RealVideo 4 (RV40)", "OH_AVCODEC_MIMETYPE_VIDEO_RV40", "video/rv40" },
};

struct Candidate {
    OH_AVCapability *capability = nullptr;
    bool hardware = false;
    Tri secure = Tri::kUnknown;
};

void AddCandidate(std::vector<Candidate> &candidates, OH_AVCapability *capability, const Api &api)
{
    if (capability == nullptr) {
        return;
    }
    for (const Candidate &existing : candidates) {
        if (existing.capability == capability) {
            return;
        }
    }
    Candidate candidate;
    candidate.capability = capability;
    candidate.hardware = OH_AVCapability_IsHardware(capability);
    if (api.isSecure != nullptr) {
        candidate.secure = api.isSecure(capability) ? Tri::kYes : Tri::kNo;
    }
    candidates.push_back(candidate);
}

std::string AvcProfileLabel(int32_t profile)
{
    switch (profile) {
        case AVC_PROFILE_BASELINE:
            return "Baseline";
        case AVC_PROFILE_MAIN:
            return "Main";
        case AVC_PROFILE_HIGH:
            return "High";
        default:
            return "Profile " + std::to_string(profile);
    }
}

std::string HevcProfileLabel(int32_t profile)
{
    switch (profile) {
        case HEVC_PROFILE_MAIN:
            return "Main";
        case HEVC_PROFILE_MAIN_10:
            return "Main10";
        case HEVC_PROFILE_MAIN_STILL:
            return "Main Still";
        case HEVC_PROFILE_MAIN_10_HDR10:
            return "Main10 HDR10 (deprecated)";
        case HEVC_PROFILE_MAIN_10_HDR10_PLUS:
            return "Main10 HDR10+ (deprecated)";
        default:
            return "Profile " + std::to_string(profile);
    }
}

std::string VvcProfileLabel(int32_t profile)
{
    switch (profile) {
        case VVC_PROFILE_MAIN_10:
            return "Main10";
        case VVC_PROFILE_MAIN_12:
            return "Main12";
        case VVC_PROFILE_MAIN_12_INTRA:
            return "Main12 Intra";
        case VVC_PROFILE_MULTI_MAIN_10:
            return "Multi Main10";
        case VVC_PROFILE_MAIN_10_444:
            return "Main10 4:4:4";
        case VVC_PROFILE_MAIN_12_444:
            return "Main12 4:4:4";
        case VVC_PROFILE_MAIN_16_444:
            return "Main16 4:4:4";
        case VVC_PROFILE_MAIN_12_444_INTRA:
            return "Main12 4:4:4 Intra";
        case VVC_PROFILE_MAIN_16_444_INTRA:
            return "Main16 4:4:4 Intra";
        case VVC_PROFILE_MULTI_MAIN_10_444:
            return "Multi Main10 4:4:4";
        case VVC_PROFILE_MAIN_10_STILL:
            return "Main10 Still";
        case VVC_PROFILE_MAIN_12_STILL:
            return "Main12 Still";
        case VVC_PROFILE_MAIN_10_444_STILL:
            return "Main10 4:4:4 Still";
        case VVC_PROFILE_MAIN_12_444_STILL:
            return "Main12 4:4:4 Still";
        case VVC_PROFILE_MAIN_16_444_STILL:
            return "Main16 4:4:4 Still";
        default:
            return "Profile " + std::to_string(profile);
    }
}

std::string ProfileLabel(const std::string &mime, int32_t profile)
{
    if (mime == "video/avc") {
        return AvcProfileLabel(profile);
    }
    if (mime == "video/hevc") {
        return HevcProfileLabel(profile);
    }
    if (mime == "video/vvc") {
        return VvcProfileLabel(profile);
    }
    return "Profile " + std::to_string(profile);
}

std::string AvcLevelLabel(int32_t level)
{
    static const char *kLabels[] = {
        "1", "1b", "1.1", "1.2", "1.3", "2", "2.1", "2.2", "3", "3.1",
        "3.2", "4", "4.1", "4.2", "5", "5.1", "5.2", "6", "6.1", "6.2",
    };
    if (level >= 0 && level < static_cast<int32_t>(sizeof(kLabels) / sizeof(kLabels[0]))) {
        return std::string("L") + kLabels[level];
    }
    return "Level " + std::to_string(level);
}

std::string HevcLevelLabel(int32_t level)
{
    static const char *kLabels[] = {
        "1", "2", "2.1", "3", "3.1", "4", "4.1", "5", "5.1", "5.2", "6", "6.1", "6.2",
    };
    if (level >= 0 && level < static_cast<int32_t>(sizeof(kLabels) / sizeof(kLabels[0]))) {
        return std::string("L") + kLabels[level];
    }
    return "Level " + std::to_string(level);
}

std::string VvcLevelLabel(int32_t level)
{
    switch (level) {
        case VVC_LEVEL_1:
            return "L1.0";
        case VVC_LEVEL_2:
            return "L2.0";
        case VVC_LEVEL_21:
            return "L2.1";
        case VVC_LEVEL_3:
            return "L3.0";
        case VVC_LEVEL_31:
            return "L3.1";
        case VVC_LEVEL_4:
            return "L4.0";
        case VVC_LEVEL_41:
            return "L4.1";
        case VVC_LEVEL_5:
            return "L5.0";
        case VVC_LEVEL_51:
            return "L5.1";
        case VVC_LEVEL_52:
            return "L5.2";
        case VVC_LEVEL_6:
            return "L6.0";
        case VVC_LEVEL_61:
            return "L6.1";
        case VVC_LEVEL_62:
            return "L6.2";
        case VVC_LEVEL_63:
            return "L6.3";
        case VVC_LEVEL_155:
            return "L15.5";
        default:
            return "Level " + std::to_string(level);
    }
}

std::string LevelLabel(const std::string &mime, int32_t level)
{
    if (mime == "video/avc") {
        return AvcLevelLabel(level);
    }
    if (mime == "video/hevc") {
        return HevcLevelLabel(level);
    }
    if (mime == "video/vvc") {
        return VvcLevelLabel(level);
    }
    return "Level " + std::to_string(level);
}

std::string PixelFormatLabel(int32_t format)
{
    switch (format) {
        case AV_PIXEL_FORMAT_YUVI420:
            return "YUVI420";
        case AV_PIXEL_FORMAT_NV12:
            return "NV12";
        case AV_PIXEL_FORMAT_NV21:
            return "NV21";
        case AV_PIXEL_FORMAT_SURFACE_FORMAT:
            return "SURFACE_FORMAT";
        case AV_PIXEL_FORMAT_RGBA:
            return "RGBA8888";
        case AV_PIXEL_FORMAT_RGBA1010102:
            return "RGBA1010102";
        default:
            return "format(" + std::to_string(format) + ")";
    }
}

bool ContainsInt(const std::vector<int32_t> &values, int32_t wanted)
{
    return std::find(values.begin(), values.end(), wanted) != values.end();
}

bool IsVvcTenBitProfile(int32_t profile)
{
    switch (profile) {
        case VVC_PROFILE_MAIN_10:
        case VVC_PROFILE_MAIN_12:
        case VVC_PROFILE_MAIN_12_INTRA:
        case VVC_PROFILE_MULTI_MAIN_10:
        case VVC_PROFILE_MAIN_10_444:
        case VVC_PROFILE_MAIN_12_444:
        case VVC_PROFILE_MAIN_16_444:
        case VVC_PROFILE_MAIN_12_444_INTRA:
        case VVC_PROFILE_MAIN_16_444_INTRA:
        case VVC_PROFILE_MULTI_MAIN_10_444:
        case VVC_PROFILE_MAIN_10_STILL:
        case VVC_PROFILE_MAIN_12_STILL:
        case VVC_PROFILE_MAIN_10_444_STILL:
        case VVC_PROFILE_MAIN_12_444_STILL:
        case VVC_PROFILE_MAIN_16_444_STILL:
            return true;
        default:
            return false;
    }
}

Tri DetectTenBit(const std::string &mime, const Slot &slot)
{
    if (mime == "video/hevc") {
        if (!slot.profilesKnown) {
            return Tri::kUnknown;
        }
        return (ContainsInt(slot.profiles, HEVC_PROFILE_MAIN_10) ||
                ContainsInt(slot.profiles, HEVC_PROFILE_MAIN_10_HDR10) ||
                ContainsInt(slot.profiles, HEVC_PROFILE_MAIN_10_HDR10_PLUS))
                   ? Tri::kYes
                   : Tri::kNo;
    }
    if (mime == "video/vvc") {
        if (!slot.profilesKnown) {
            return Tri::kUnknown;
        }
        for (int32_t profile : slot.profiles) {
            if (IsVvcTenBitProfile(profile)) {
                return Tri::kYes;
            }
        }
        return Tri::kNo;
    }
    if (slot.pixelFormatsKnown && ContainsInt(slot.pixelFormats, AV_PIXEL_FORMAT_RGBA1010102)) {
        return Tri::kYes;
    }
    return Tri::kUnknown;
}

Tri AnyOrdinaryDecoderSupports(const std::vector<Slot> &decoders, Tri Slot::*member)
{
    bool sawNo = false;
    bool sawUnknown = false;
    for (const Slot &decoder : decoders) {
        if (decoder.secure == Tri::kYes) {
            continue;
        }
        const Tri value = decoder.*member;
        if (value == Tri::kYes) {
            return Tri::kYes;
        }
        sawNo = sawNo || value == Tri::kNo;
        sawUnknown = sawUnknown || value == Tri::kUnknown;
    }
    return sawNo && !sawUnknown ? Tri::kNo : Tri::kUnknown;
}

Slot ReadSlot(const std::string &mime, const Candidate &candidate)
{
    OH_AVCapability *capability = candidate.capability;
    Slot slot;
    slot.hardware = candidate.hardware;
    slot.secure = candidate.secure;
    const char *name = OH_AVCapability_GetName(capability);
    slot.name = (name != nullptr && name[0] != '\0') ? std::string(name) : std::string("unknown");

    const int32_t *profiles = nullptr;
    uint32_t profileCount = 0;
    if (OH_AVCapability_GetSupportedProfiles(capability, &profiles, &profileCount) == AV_ERR_OK &&
        profiles != nullptr) {
        slot.profilesKnown = true;
        for (uint32_t i = 0; i < profileCount; ++i) {
            const int32_t profile = profiles[i];
            slot.profiles.push_back(profile);
            slot.profileLabels.push_back(ProfileLabel(mime, profile));

            ProfileLevels entry;
            entry.profile = profile;
            entry.profileLabel = ProfileLabel(mime, profile);
            const int32_t *levels = nullptr;
            uint32_t levelCount = 0;
            if (OH_AVCapability_GetSupportedLevelsForProfile(capability, profile, &levels, &levelCount) ==
                    AV_ERR_OK &&
                levels != nullptr) {
                for (uint32_t j = 0; j < levelCount; ++j) {
                    entry.levels.push_back(levels[j]);
                    entry.levelLabels.push_back(LevelLabel(mime, levels[j]));
                }
            }
            slot.levels.push_back(entry);
        }
    }

    OH_AVRange range = { 0, 0 };
    bool widthKnown = false;
    bool heightKnown = false;
    if (OH_AVCapability_GetVideoWidthRange(capability, &range) == AV_ERR_OK) {
        slot.maxWidth = range.maxVal;
        widthKnown = true;
    }
    if (OH_AVCapability_GetVideoHeightRange(capability, &range) == AV_ERR_OK) {
        slot.maxHeight = range.maxVal;
        heightKnown = true;
    }
    slot.sizeKnown = widthKnown && heightKnown;
    if (OH_AVCapability_GetVideoFrameRateRange(capability, &range) == AV_ERR_OK) {
        slot.maxFrameRate = range.maxVal;
    }

    slot.supports4K =
        OH_AVCapability_IsVideoSizeSupported(capability, 3840, 2160) ? Tri::kYes : Tri::kNo;
    slot.supports4K60 =
        OH_AVCapability_AreVideoSizeAndFrameRateSupported(capability, 3840, 2160, 60) ? Tri::kYes
                                                                                     : Tri::kNo;
    slot.supports1080p60 =
        OH_AVCapability_AreVideoSizeAndFrameRateSupported(capability, 1920, 1080, 60) ? Tri::kYes
                                                                                      : Tri::kNo;
    if (slot.supports4K == Tri::kYes &&
        OH_AVCapability_GetVideoFrameRateRangeForSize(capability, 3840, 2160, &range) == AV_ERR_OK) {
        slot.maxFrameRate4K = range.maxVal;
    }

    const int32_t *pixelFormats = nullptr;
    uint32_t pixelFormatCount = 0;
    if (OH_AVCapability_GetVideoSupportedPixelFormats(capability, &pixelFormats, &pixelFormatCount) ==
            AV_ERR_OK &&
        pixelFormats != nullptr) {
        slot.pixelFormatsKnown = true;
        for (uint32_t i = 0; i < pixelFormatCount; ++i) {
            slot.pixelFormats.push_back(pixelFormats[i]);
            slot.pixelFormatLabels.push_back(PixelFormatLabel(pixelFormats[i]));
        }
    }

    slot.lowLatency =
        OH_AVCapability_IsFeatureSupported(capability, VIDEO_LOW_LATENCY) ? Tri::kYes : Tri::kNo;
    slot.tenBit = DetectTenBit(mime, slot);
    // The AVCodec capability API does not expose HDR output, transfer
    // characteristics, or display tone-mapping support. Keep it unknown.
    slot.hdr = Tri::kUnknown;
    return slot;
}

void AppendNote(std::string &notes, const std::string &note)
{
    if (note.empty()) {
        return;
    }
    if (!notes.empty()) {
        notes += ". ";
    }
    notes += note;
}

Codec ProbeTarget(const Target &target, const std::map<std::string, std::vector<Candidate>> &byMime,
                  const Api &api, bool listUsable)
{
    const std::string mime = ResolveMime(target.symbol, target.fallback);
    Codec codec;
    codec.label = target.label;
    codec.mime = mime;

    std::vector<Candidate> candidates;
    auto found = byMime.find(mime);
    // Enumeration can include DRM decoder instances. MIME queries provide
    // the legacy path when the runtime cannot classify an enumerated entry.
    if (found != byMime.end() && api.isSecure != nullptr) {
        candidates = found->second;
    }

    // The list path is preferred on API 24+, but per-MIME queries remain the
    // authoritative fallback and also pick up a capability that the list did
    // not return.
    AddCandidate(candidates, OH_AVCodec_GetCapability(mime.c_str(), false), api);
    AddCandidate(candidates, OH_AVCodec_GetCapabilityByCategory(mime.c_str(), false, HARDWARE), api);
    AddCandidate(candidates, OH_AVCodec_GetCapabilityByCategory(mime.c_str(), false, SOFTWARE), api);

    bool ordinaryHardware = false;
    codec.decoders.reserve(candidates.size());
    for (const Candidate &candidate : candidates) {
        codec.decoders.push_back(ReadSlot(mime, candidate));
        if (candidate.secure == Tri::kYes) {
            codec.secure = Tri::kYes;
            continue;
        }
        codec.available = true;
        ordinaryHardware = ordinaryHardware || candidate.hardware;
    }

    codec.supports4K = AnyOrdinaryDecoderSupports(codec.decoders, &Slot::supports4K);
    codec.supports4K60 = AnyOrdinaryDecoderSupports(codec.decoders, &Slot::supports4K60);
    codec.lowLatency = AnyOrdinaryDecoderSupports(codec.decoders, &Slot::lowLatency);
    codec.tenBit = AnyOrdinaryDecoderSupports(codec.decoders, &Slot::tenBit);
    codec.hdr = AnyOrdinaryDecoderSupports(codec.decoders, &Slot::hdr);
    if (codec.secure == Tri::kUnknown && codec.available && listUsable &&
        api.getMimeType != nullptr && api.isSecure != nullptr) {
        codec.secure = Tri::kNo;
    }

    if (codec.decoders.empty()) {
        AppendNote(codec.notes, "No decoder capability returned");
        if (!listUsable) {
            AppendNote(codec.notes, "Queried by MIME");
        }
    } else {
        if (!codec.available) {
            AppendNote(codec.notes, "Only secure decoders found");
        } else if (!ordinaryHardware) {
            AppendNote(codec.notes, "Only software decoders found for ordinary video");
        }
        if (codec.secure == Tri::kYes) {
            AppendNote(codec.notes, "DRM playback requires device verification");
        }
        if (codec.supports4K == Tri::kNo) {
            AppendNote(codec.notes, "4K outside declared decoder capability");
        }
        if (codec.available && codec.tenBit == Tri::kUnknown) {
            AppendNote(codec.notes, "10-bit capability unknown");
        }
    }
    if (codec.notes.empty()) {
        codec.notes = "capability query returned";
    }
    return codec;
}

} // namespace

const char *TriText(Tri value)
{
    switch (value) {
        case Tri::kYes:
            return "yes";
        case Tri::kNo:
            return "no";
        default:
            return "unknown";
    }
}

Report QueryVideoDecoderCapabilities()
{
    const Api &api = GetApi();
    Report report;
    report.apiVersion = api.sdkVersion;
    report.secureApiAvailable = (api.sdkVersion >= 24 && api.isSecure != nullptr);

    std::vector<OH_AVCapability *> decoderCapabilities;
    uint32_t listCount = 0;
    bool listUsable = false;
    if (api.sdkVersion >= 24 && api.getCapabilityList != nullptr) {
        OH_AVCapability **list = api.getCapabilityList(OH_AVCODEC_TYPE_VIDEO_DECODER, &listCount);
        if (list != nullptr) {
            listUsable = true;
            for (uint32_t i = 0; i < listCount; ++i) {
                if (list[i] != nullptr) {
                    decoderCapabilities.push_back(list[i]);
                }
            }
        }
    }
    report.capabilityListAvailable = listUsable;
    report.decoderCount = static_cast<int32_t>(decoderCapabilities.size());

    std::map<std::string, std::vector<Candidate>> byMime;
    std::set<std::string> mimes;
    if (listUsable && api.getMimeType != nullptr) {
        for (OH_AVCapability *capability : decoderCapabilities) {
            const char *mime = api.getMimeType(capability);
            if (mime == nullptr || mime[0] == '\0') {
                continue;
            }
            std::string key(mime);
            mimes.insert(key);
            AddCandidate(byMime[key], capability, api);
        }
    }
    report.decoderMimes.assign(mimes.begin(), mimes.end());

    for (const Target &target : kTargets) {
        report.codecs.push_back(ProbeTarget(target, byMime, api, listUsable));
    }
    return report;
}

} // namespace hycap
