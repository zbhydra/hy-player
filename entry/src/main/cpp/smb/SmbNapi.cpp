#include "SmbTransport.h"

#include <cstring>
#include <cmath>
#include <exception>
#include <limits>
#include <napi/native_api.h>
#include <utility>

namespace hyplayer::smb {
namespace {
enum class Operation { Shares, Directory, Stat, Open, Read };

struct FileHandle {
    explicit FileHandle(std::unique_ptr<File> value) : file(std::move(value)) {}

    std::unique_ptr<File> file;
    Stop closed {false};
    bool readPending = false;

    void Close()
    {
        closed.store(true);
        if (!readPending) {
            file.reset();
        }
    }
};

using FileRef = std::shared_ptr<FileHandle>;
using StopRef = std::shared_ptr<Stop>;
const napi_type_tag FILE_TAG = {0x449bba5929ba40deULL, 0xb6418409ae2f0bd1ULL};

struct Work {
    explicit Work(Operation action) : operation(action) {}

    Operation operation;
    napi_async_work work = nullptr;
    napi_deferred deferred = nullptr;
    StopRef stop = std::make_shared<Stop>(false);
    Error error = Error::Io;
    Endpoint endpoint;
    Credentials credentials;
    std::string path;
    Listing listing;
    Entry entry;
    FileRef handle;
    uint64_t offset = 0;
    uint32_t length = 0;
    std::vector<uint8_t> bytes;
};

napi_value CreateError(napi_env env, Error error)
{
    napi_value message = nullptr;
    napi_value code = nullptr;
    napi_value result = nullptr;
    if (napi_create_string_utf8(env, "SMB request failed", NAPI_AUTO_LENGTH, &message) != napi_ok ||
        napi_create_error(env, nullptr, message, &result) != napi_ok ||
        napi_create_int32(env, static_cast<int32_t>(error), &code) != napi_ok ||
        napi_set_named_property(env, result, "code", code) != napi_ok) {
        return nullptr;
    }
    return result;
}

napi_value Throw(napi_env env, Error error)
{
    if (auto value = CreateError(env, error)) {
        napi_throw(env, value);
    }
    return nullptr;
}

void Reject(napi_env env, napi_deferred deferred, Error error)
{
    napi_value value = CreateError(env, error);
    if (!value) {
        napi_get_undefined(env, &value);
    }
    if (value) {
        napi_reject_deferred(env, deferred, value);
    }
}

bool ReadString(napi_env env, napi_value value, size_t limit, std::string &text)
{
    size_t length = 0;
    if (value == nullptr || napi_get_value_string_utf8(env, value, nullptr, 0, &length) != napi_ok ||
        length > limit) {
        return false;
    }
    text.resize(length + 1);
    size_t written = 0;
    if (napi_get_value_string_utf8(env, value, text.data(), text.size(), &written) != napi_ok || written != length) {
        return false;
    }
    text.resize(length);
    return true;
}

bool ReadMember(napi_env env, napi_value value, const char *key, size_t limit, std::string &text)
{
    napi_value property = nullptr;
    return napi_get_named_property(env, value, key, &property) == napi_ok &&
        ReadString(env, property, limit, text);
}

bool ReadOptions(napi_env env, napi_value value, Work &work)
{
    napi_value requireEncryption = nullptr;
    if (!ReadMember(env, value, "host", 253, work.endpoint.host) ||
        !ReadMember(env, value, "user", 1024, work.credentials.user) ||
        !ReadMember(env, value, "domain", 1024, work.credentials.domain) ||
        napi_get_named_property(env, value, "requireEncryption", &requireEncryption) != napi_ok ||
        napi_get_value_bool(env, requireEncryption, &work.endpoint.requireEncryption) != napi_ok) {
        return false;
    }
    if (work.operation != Operation::Shares && !ReadMember(env, value, "share", 1024, work.endpoint.share)) {
        return false;
    }
    return ReadMember(env, value, "password", 4096, work.credentials.password);
}

bool ReadNumber(napi_env env, napi_value value, uint64_t limit, uint64_t &number)
{
    double raw = 0;
    if (value == nullptr || napi_get_value_double(env, value, &raw) != napi_ok ||
        !std::isfinite(raw) || raw < 0 || raw > static_cast<double>(limit) || std::trunc(raw) != raw) {
        return false;
    }
    number = static_cast<uint64_t>(raw);
    return true;
}

bool Put(napi_env env, napi_value object, const char *property, napi_value value)
{
    return napi_set_named_property(env, object, property, value) == napi_ok;
}

napi_value MakeEntry(napi_env env, const Entry &entry)
{
    napi_value object = nullptr;
    napi_value name = nullptr;
    napi_value directory = nullptr;
    napi_value size = nullptr;

    if (napi_create_object(env, &object) != napi_ok ||
        napi_create_string_utf8(env, entry.name.data(), entry.name.size(), &name) != napi_ok ||
        napi_get_boolean(env, entry.directory, &directory) != napi_ok ||
        napi_create_double(env, static_cast<double>(entry.size), &size) != napi_ok ||
        !Put(env, object, "name", name) || !Put(env, object, "directory", directory) ||
        !Put(env, object, "size", size)) {
        return nullptr;
    }
    return object;
}

napi_value MakeListing(napi_env env, const Listing &listing)
{
    napi_value values = nullptr;
    napi_value result = nullptr;
    napi_value truncated = nullptr;
    if (napi_create_object(env, &result) != napi_ok ||
        napi_create_array_with_length(env, listing.entries.size(), &values) != napi_ok ||
        napi_get_boolean(env, listing.truncated, &truncated) != napi_ok) {
        return nullptr;
    }
    for (uint32_t index = 0; index < listing.entries.size(); ++index) {
        napi_value entry = MakeEntry(env, listing.entries[index]);
        if (!entry || napi_set_element(env, values, index, entry) != napi_ok) {
            return nullptr;
        }
    }
    return Put(env, result, "entries", values) && Put(env, result, "truncated", truncated) ? result : nullptr;
}

napi_value ReadAt(napi_env env, napi_callback_info info);
napi_value Close(napi_env env, napi_callback_info info);

napi_value MakeFile(napi_env env, const FileRef &file)
{
    napi_value object = nullptr;
    napi_value size = nullptr;
    if (napi_create_object(env, &object) != napi_ok ||
        napi_type_tag_object(env, object, &FILE_TAG) != napi_ok ||
        napi_create_double(env, static_cast<double>(file->file->Size()), &size) != napi_ok ||
        !Put(env, object, "size", size)) {
        return nullptr;
    }
    napi_property_descriptor methods[] = {
        {"readAt", nullptr, ReadAt, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"close", nullptr, Close, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    auto holder = std::make_unique<FileRef>(file);
    auto finalize = [](napi_env, void *data, void *) {
        std::unique_ptr<FileRef> owned(static_cast<FileRef *>(data));
        (*owned)->Close();
    };
    if (napi_define_properties(env, object, sizeof(methods) / sizeof(methods[0]), methods) != napi_ok ||
        napi_wrap(env, object, holder.get(), finalize, nullptr, nullptr) != napi_ok) {
        return nullptr;
    }
    holder.release();
    return object;
}

napi_value MakeRead(napi_env env, const std::vector<uint8_t> &bytes)
{
    napi_value buffer = nullptr;
    void *data = nullptr;
    if (napi_create_arraybuffer(env, bytes.size(), &data, &buffer) != napi_ok) {
        return nullptr;
    }
    if (!bytes.empty()) {
        std::memcpy(data, bytes.data(), bytes.size());
    }
    return buffer;
}

void Execute(napi_env, void *arg)
{
    auto &job = *static_cast<Work *>(arg);
    try {
        switch (job.operation) {
            case Operation::Shares: {
                auto result = ListShares(job.endpoint, job.credentials, *job.stop);
                job.error = result.error;
                job.listing = std::move(result.value);
                break;
            }
            case Operation::Directory: {
                auto result = ListDirectory(job.endpoint, job.credentials, job.path, *job.stop);
                job.error = result.error;
                job.listing = std::move(result.value);
                break;
            }
            case Operation::Stat: {
                auto result = Stat(job.endpoint, job.credentials, job.path, *job.stop);
                job.error = result.error;
                job.entry = std::move(result.value);
                break;
            }
            case Operation::Open: {
                auto result = File::Open(job.endpoint, job.credentials, job.path, *job.stop);
                job.error = result.error;
                if (result.value) {
                    job.handle = std::make_shared<FileHandle>(std::move(result.value));
                }
                break;
            }
            case Operation::Read: {
                auto result = job.handle->file->Read(job.offset, job.length, *job.stop, job.handle->closed);
                job.error = result.error;
                job.bytes = std::move(result.value);
                break;
            }
        }
    } catch (...) {
        job.error = Error::Io;
    }
    job.credentials.ClearPassword();
}

napi_value FormatResult(napi_env env, const Work &job)
{
    switch (job.operation) {
        case Operation::Shares:
        case Operation::Directory: return MakeListing(env, job.listing);
        case Operation::Stat: return MakeEntry(env, job.entry);
        case Operation::Open: return MakeFile(env, job.handle);
        case Operation::Read: return MakeRead(env, job.bytes);
    }
    return nullptr;
}

void Complete(napi_env env, napi_status status, void *arg)
{
    std::unique_ptr<Work> job(static_cast<Work *>(arg));
    if (job->operation == Operation::Read) {
        job->handle->readPending = false;
        if (job->handle->closed.load()) {
            job->handle->Close();
            job->error = Error::Canceled;
        }
    }
    if (job->stop->load() || status == napi_cancelled) {
        job->error = Error::Canceled;
    } else if (status != napi_ok) {
        job->error = Error::Io;
    }
    napi_value value = nullptr;
    if (job->error == Error::Ok) {
        try {
            value = FormatResult(env, *job);
        } catch (...) {
            job->error = Error::Io;
        }
    }
    if (value) {
        napi_resolve_deferred(env, job->deferred, value);
    } else {
        Reject(env, job->deferred, job->error == Error::Ok ? Error::Io : job->error);
    }
    napi_delete_async_work(env, job->work);
}

napi_value Cancel(napi_env env, napi_callback_info info)
{
    void *data = nullptr;
    napi_get_cb_info(env, info, nullptr, nullptr, nullptr, &data);
    if (data != nullptr) {
        (*static_cast<StopRef *>(data))->store(true);
    }
    napi_value value = nullptr;
    napi_get_undefined(env, &value);
    return value;
}

napi_value Queue(napi_env env, std::unique_ptr<Work> job)
{
    napi_value result = nullptr;
    napi_value promise = nullptr;
    napi_value cancel = nullptr;
    napi_value label = nullptr;
    auto stop = std::make_unique<StopRef>(job->stop);
    auto finalize = [](napi_env, void *data, void *) { delete static_cast<StopRef *>(data); };

    if (napi_create_object(env, &result) != napi_ok ||
        napi_create_string_utf8(env, "SMB request", NAPI_AUTO_LENGTH, &label) != napi_ok ||
        napi_create_function(env, "cancel", NAPI_AUTO_LENGTH, Cancel, stop.get(), &cancel) != napi_ok ||
        napi_add_finalizer(env, cancel, stop.get(), finalize, nullptr, nullptr) != napi_ok) {
        return Throw(env, Error::Io);
    }
    stop.release();
    napi_property_descriptor cancelProperty {"cancel", nullptr, nullptr, nullptr, nullptr, cancel, napi_default, nullptr};
    if (napi_define_properties(env, result, 1, &cancelProperty) != napi_ok) {
        return Throw(env, Error::Io);
    }
    if (napi_create_async_work(env, nullptr, label, Execute, Complete, job.get(), &job->work) != napi_ok) {
        return Throw(env, Error::Io);
    }
    if (napi_create_promise(env, &job->deferred, &promise) != napi_ok) {
        napi_delete_async_work(env, job->work);
        return Throw(env, Error::Io);
    }
    napi_property_descriptor property {"result", nullptr, nullptr, nullptr, nullptr, promise, napi_default, nullptr};
    if (napi_define_properties(env, result, 1, &property) != napi_ok) {
        napi_value value = nullptr;
        if (napi_get_undefined(env, &value) == napi_ok) {
            napi_resolve_deferred(env, job->deferred, value);
        }
        napi_delete_async_work(env, job->work);
        return Throw(env, Error::Io);
    }
    if (job->operation == Operation::Read) {
        job->handle->readPending = true;
    }
    if (napi_queue_async_work(env, job->work) != napi_ok) {
        if (job->operation == Operation::Read) {
            job->handle->readPending = false;
        }
        napi_delete_async_work(env, job->work);
        Reject(env, job->deferred, Error::Io);
        return result;
    }
    job.release();
    return result;
}

FileRef GetFile(napi_env env, napi_value object)
{
    bool tagged = false;
    void *holder = nullptr;
    if (napi_check_object_type_tag(env, object, &FILE_TAG, &tagged) != napi_ok || !tagged ||
        napi_unwrap(env, object, &holder) != napi_ok || !holder) {
        return nullptr;
    }
    return *static_cast<FileRef *>(holder);
}

napi_value ReadAt(napi_env env, napi_callback_info info)
{
    napi_value arguments[2] = {};
    size_t count = 2;
    napi_value object = nullptr;
    if (napi_get_cb_info(env, info, &count, arguments, &object, nullptr) != napi_ok || count != 2) {
        return Throw(env, Error::InvalidArgument);
    }
    FileRef file = GetFile(env, object);
    if (!file || file->closed.load()) {
        return Throw(env, Error::Unavailable);
    }
    if (file->readPending) {
        return Throw(env, Error::Busy);
    }
    uint64_t offset = 0;
    uint64_t length = 0;
    if (!ReadNumber(env, arguments[0], MAX_SAFE_SIZE, offset) ||
        !ReadNumber(env, arguments[1], MAX_READ_SIZE, length) || length == 0) {
        return Throw(env, Error::InvalidArgument);
    }
    try {
        auto job = std::make_unique<Work>(Operation::Read);
        job->handle = std::move(file);
        job->offset = offset;
        job->length = static_cast<uint32_t>(length);
        return Queue(env, std::move(job));
    } catch (...) {
        return Throw(env, Error::Io);
    }
}

napi_value Close(napi_env env, napi_callback_info info)
{
    napi_value object = nullptr;
    napi_get_cb_info(env, info, nullptr, nullptr, &object, nullptr);
    if (auto file = GetFile(env, object)) {
        file->Close();
    }
    napi_value value = nullptr;
    napi_get_undefined(env, &value);
    return value;
}

template <Operation action>
napi_value WithOptions(napi_env env, napi_callback_info info)
{
    napi_value arguments[2] = {};
    size_t count = 2;
    if (napi_get_cb_info(env, info, &count, arguments, nullptr, nullptr) != napi_ok ||
        count != (action == Operation::Shares ? 1U : 2U)) {
        return Throw(env, Error::InvalidArgument);
    }
    try {
        auto job = std::make_unique<Work>(action);
        if (!ReadOptions(env, arguments[0], *job) ||
            (action != Operation::Shares && !ReadString(env, arguments[1], 4096, job->path))) {
            return Throw(env, Error::InvalidArgument);
        }
        return Queue(env, std::move(job));
    } catch (...) {
        return Throw(env, Error::Io);
    }
}

napi_value Init(napi_env env, napi_value exports)
{
    napi_property_descriptor methods[] = {
        {"listShares", nullptr, WithOptions<Operation::Shares>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"listDirectory", nullptr, WithOptions<Operation::Directory>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"stat", nullptr, WithOptions<Operation::Stat>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"openFile", nullptr, WithOptions<Operation::Open>, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    if (napi_define_properties(env, exports, sizeof(methods) / sizeof(methods[0]), methods) != napi_ok) {
        return nullptr;
    }
    return exports;
}

napi_module module = {1, 0, nullptr, Init, "hyplayer_smb", nullptr, {0}};
} // namespace
} // namespace hyplayer::smb

extern "C" __attribute__((constructor)) void RegisterHyPlayerSmb()
{
    napi_module_register(&hyplayer::smb::module);
}
