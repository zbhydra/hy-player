#include <napi/native_api.h>

#include <exception>
#include <string>
#include <vector>

#include "capability_query.h"

namespace {

napi_value MakeString(napi_env env, const std::string &value)
{
    napi_value result = nullptr;
    if (napi_create_string_utf8(env, value.c_str(), value.size(), &result) != napi_ok) {
        return nullptr;
    }
    return result;
}

napi_value MakeInt(napi_env env, int32_t value)
{
    napi_value result = nullptr;
    if (napi_create_int32(env, value, &result) != napi_ok) {
        return nullptr;
    }
    return result;
}

napi_value MakeBool(napi_env env, bool value)
{
    napi_value result = nullptr;
    if (napi_get_boolean(env, value, &result) != napi_ok) {
        return nullptr;
    }
    return result;
}

napi_value MakeNull(napi_env env)
{
    napi_value result = nullptr;
    if (napi_get_null(env, &result) != napi_ok) {
        return nullptr;
    }
    return result;
}

bool SetProperty(napi_env env, napi_value object, const char *name, napi_value value)
{
    if (value == nullptr) {
        return false;
    }
    return napi_set_named_property(env, object, name, value) == napi_ok;
}

napi_value MakeStringArray(napi_env env, const std::vector<std::string> &values)
{
    napi_value array = nullptr;
    if (napi_create_array_with_length(env, values.size(), &array) != napi_ok) {
        return nullptr;
    }
    for (size_t i = 0; i < values.size(); ++i) {
        napi_value item = MakeString(env, values[i]);
        if (item == nullptr || napi_set_element(env, array, static_cast<uint32_t>(i), item) != napi_ok) {
            return nullptr;
        }
    }
    return array;
}

napi_value MakeIntArray(napi_env env, const std::vector<int32_t> &values)
{
    napi_value array = nullptr;
    if (napi_create_array_with_length(env, values.size(), &array) != napi_ok) {
        return nullptr;
    }
    for (size_t i = 0; i < values.size(); ++i) {
        napi_value item = MakeInt(env, values[i]);
        if (item == nullptr || napi_set_element(env, array, static_cast<uint32_t>(i), item) != napi_ok) {
            return nullptr;
        }
    }
    return array;
}

napi_value MakeLevelsArray(napi_env env, const std::vector<hycap::ProfileLevels> &entries)
{
    napi_value array = nullptr;
    if (napi_create_array_with_length(env, entries.size(), &array) != napi_ok) {
        return nullptr;
    }
    for (size_t i = 0; i < entries.size(); ++i) {
        const hycap::ProfileLevels &entry = entries[i];
        napi_value object = nullptr;
        if (napi_create_object(env, &object) != napi_ok) {
            return nullptr;
        }
        if (!SetProperty(env, object, "profile", MakeInt(env, entry.profile)) ||
            !SetProperty(env, object, "profileLabel", MakeString(env, entry.profileLabel)) ||
            !SetProperty(env, object, "levels", MakeIntArray(env, entry.levels)) ||
            !SetProperty(env, object, "levelLabels", MakeStringArray(env, entry.levelLabels))) {
            return nullptr;
        }
        if (napi_set_element(env, array, static_cast<uint32_t>(i), object) != napi_ok) {
            return nullptr;
        }
    }
    return array;
}

napi_value MakeSlot(napi_env env, const hycap::Slot &slot)
{
    napi_value object = nullptr;
    if (napi_create_object(env, &object) != napi_ok) {
        return nullptr;
    }
    if (!SetProperty(env, object, "name", MakeString(env, slot.name)) ||
        !SetProperty(env, object, "hardware", MakeBool(env, slot.hardware)) ||
        !SetProperty(env, object, "secure", MakeString(env, hycap::TriText(slot.secure))) ||
        !SetProperty(env, object, "profilesKnown", MakeBool(env, slot.profilesKnown)) ||
        !SetProperty(env, object, "profiles", MakeIntArray(env, slot.profiles)) ||
        !SetProperty(env, object, "profileLabels", MakeStringArray(env, slot.profileLabels)) ||
        !SetProperty(env, object, "levels", MakeLevelsArray(env, slot.levels)) ||
        !SetProperty(env, object, "maxWidth", MakeInt(env, slot.maxWidth)) ||
        !SetProperty(env, object, "maxHeight", MakeInt(env, slot.maxHeight)) ||
        !SetProperty(env, object, "maxFrameRate", MakeInt(env, slot.maxFrameRate)) ||
        !SetProperty(env, object, "maxFrameRate4K", MakeInt(env, slot.maxFrameRate4K)) ||
        !SetProperty(env, object, "supports4K", MakeString(env, hycap::TriText(slot.supports4K))) ||
        !SetProperty(env, object, "supports4K60", MakeString(env, hycap::TriText(slot.supports4K60))) ||
        !SetProperty(env, object, "supports1080p60",
                     MakeString(env, hycap::TriText(slot.supports1080p60))) ||
        !SetProperty(env, object, "pixelFormatsKnown", MakeBool(env, slot.pixelFormatsKnown)) ||
        !SetProperty(env, object, "pixelFormats", MakeIntArray(env, slot.pixelFormats)) ||
        !SetProperty(env, object, "pixelFormatLabels", MakeStringArray(env, slot.pixelFormatLabels)) ||
        !SetProperty(env, object, "lowLatency", MakeString(env, hycap::TriText(slot.lowLatency))) ||
        !SetProperty(env, object, "tenBit", MakeString(env, hycap::TriText(slot.tenBit))) ||
        !SetProperty(env, object, "hdr", MakeString(env, hycap::TriText(slot.hdr)))) {
        return nullptr;
    }
    return object;
}

napi_value MakeCodec(napi_env env, const hycap::Codec &codec)
{
    napi_value object = nullptr;
    if (napi_create_object(env, &object) != napi_ok) {
        return nullptr;
    }
    napi_value decoders = nullptr;
    if (napi_create_array_with_length(env, codec.decoders.size(), &decoders) != napi_ok) {
        return nullptr;
    }
    napi_value hardware = nullptr;
    napi_value software = nullptr;
    for (size_t i = 0; i < codec.decoders.size(); ++i) {
        const hycap::Slot &slot = codec.decoders[i];
        napi_value decoder = MakeSlot(env, slot);
        if (decoder == nullptr || napi_set_element(env, decoders, static_cast<uint32_t>(i), decoder) != napi_ok) {
            return nullptr;
        }
        if (slot.secure != hycap::Tri::kYes) {
            napi_value &first = slot.hardware ? hardware : software;
            if (first == nullptr) {
                first = decoder;
            }
        }
    }
    if (!SetProperty(env, object, "label", MakeString(env, codec.label)) ||
        !SetProperty(env, object, "mime", MakeString(env, codec.mime)) ||
        !SetProperty(env, object, "available", MakeBool(env, codec.available)) ||
        !SetProperty(env, object, "hardware", hardware != nullptr ? hardware : MakeNull(env)) ||
        !SetProperty(env, object, "software", software != nullptr ? software : MakeNull(env)) ||
        !SetProperty(env, object, "decoders", decoders) ||
        !SetProperty(env, object, "secure", MakeString(env, hycap::TriText(codec.secure))) ||
        !SetProperty(env, object, "lowLatency", MakeString(env, hycap::TriText(codec.lowLatency))) ||
        !SetProperty(env, object, "tenBit", MakeString(env, hycap::TriText(codec.tenBit))) ||
        !SetProperty(env, object, "hdr", MakeString(env, hycap::TriText(codec.hdr))) ||
        !SetProperty(env, object, "supports4K", MakeString(env, hycap::TriText(codec.supports4K))) ||
        !SetProperty(env, object, "supports4K60", MakeString(env, hycap::TriText(codec.supports4K60))) ||
        !SetProperty(env, object, "notes", MakeString(env, codec.notes))) {
        return nullptr;
    }
    return object;
}

napi_value GetVideoDecoderCapabilities(napi_env env, napi_callback_info info)
{
    (void)info;
    try {
        hycap::Report report = hycap::QueryVideoDecoderCapabilities();
        napi_value result = nullptr;
        if (napi_create_object(env, &result) != napi_ok) {
            return nullptr;
        }
        if (!SetProperty(env, result, "apiVersion", MakeInt(env, report.apiVersion)) ||
            !SetProperty(env, result, "queryMode",
                         MakeString(env, report.capabilityListAvailable ? "capability-list+per-mime"
                                                                        : "per-mime")) ||
            !SetProperty(env, result, "capabilityListAvailable",
                         MakeBool(env, report.capabilityListAvailable)) ||
            !SetProperty(env, result, "secureApiAvailable", MakeBool(env, report.secureApiAvailable)) ||
            !SetProperty(env, result, "decoderCount", MakeInt(env, report.decoderCount)) ||
            !SetProperty(env, result, "decoderMimes", MakeStringArray(env, report.decoderMimes)) ||
            !SetProperty(env, result, "error", MakeString(env, ""))) {
            return nullptr;
        }
        napi_value codecs = nullptr;
        if (napi_create_array_with_length(env, report.codecs.size(), &codecs) != napi_ok) {
            return nullptr;
        }
        for (size_t i = 0; i < report.codecs.size(); ++i) {
            napi_value codec = MakeCodec(env, report.codecs[i]);
            if (codec == nullptr ||
                napi_set_element(env, codecs, static_cast<uint32_t>(i), codec) != napi_ok) {
                return nullptr;
            }
        }
        if (!SetProperty(env, result, "codecs", codecs)) {
            return nullptr;
        }
        return result;
    } catch (const std::exception &error) {
        napi_value result = nullptr;
        if (napi_create_object(env, &result) != napi_ok) {
            return nullptr;
        }
        napi_value emptyCodecs = nullptr;
        napi_create_array_with_length(env, 0, &emptyCodecs);
        SetProperty(env, result, "apiVersion", MakeInt(env, 0));
        SetProperty(env, result, "queryMode", MakeString(env, "none"));
        SetProperty(env, result, "capabilityListAvailable", MakeBool(env, false));
        SetProperty(env, result, "secureApiAvailable", MakeBool(env, false));
        SetProperty(env, result, "decoderCount", MakeInt(env, 0));
        SetProperty(env, result, "decoderMimes", MakeStringArray(env, {}));
        SetProperty(env, result, "codecs", emptyCodecs);
        SetProperty(env, result, "error", MakeString(env, error.what()));
        return result;
    }
}

napi_value Init(napi_env env, napi_value exports)
{
    napi_property_descriptor properties[] = {
        { "getVideoDecoderCapabilities", nullptr, GetVideoDecoderCapabilities, nullptr, nullptr,
          nullptr, napi_default, nullptr },
    };
    napi_define_properties(env, exports, sizeof(properties) / sizeof(properties[0]), properties);
    return exports;
}

napi_module capabilityModule = {
    1,             // nm_version
    0,             // nm_flags
    nullptr,       // nm_filename
    Init,          // nm_register_func
    "capability",  // nm_modname
    nullptr,       // nm_priv
    { 0 },         // reserved
};

} // namespace

extern "C" __attribute__((constructor)) void RegisterCapabilityModule()
{
    napi_module_register(&capabilityModule);
}
