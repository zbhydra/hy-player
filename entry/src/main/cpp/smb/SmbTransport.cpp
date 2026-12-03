#include "SmbTransport.h"

#include <algorithm>
#include <arpa/inet.h>
#include <array>
#include <cerrno>
#include <chrono>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <functional>
#include <poll.h>
#include <string_view>
#include <strings.h>
#include <utility>

#include <smb2/smb2.h>
#include <smb2/libsmb2.h>
#include <smb2/libsmb2-raw.h>
#include <smb2/libsmb2-share-enum.h>
#include <smb2/smb2-errors.h>

namespace hyplayer::smb {
namespace {
using Clock = std::chrono::steady_clock;
using namespace std::chrono_literals;
using Context = std::unique_ptr<smb2_context, decltype(&smb2_destroy_context)>;

constexpr auto CONNECT_TIMEOUT = 5s;
constexpr auto IO_TIMEOUT = 10s;
constexpr auto CANCEL_INTERVAL = 50ms;
constexpr uint32_t DIRECTORY_BUFFER_SIZE = 16 * 1024;
constexpr size_t MAX_DIRECTORY_REQUESTS = 64;
constexpr size_t MAX_PATH_DEPTH = 32;
constexpr size_t MAX_CONNECTING_SOCKETS = 64;
constexpr int WERROR_ACCESS_DENIED = 5;
constexpr int WERROR_MORE_DATA = 234;

void Erase(char *data, size_t size) noexcept
{
    volatile char *bytes = data;
    while (size > 0) {
        *bytes++ = 0;
        --size;
    }
}

bool HasControl(std::string_view value)
{
    return std::any_of(value.begin(), value.end(), [](unsigned char byte) {
        return byte < 0x20 || byte == 0x7f;
    });
}

bool ValidComponent(std::string_view name)
{
    return !name.empty() && name.size() <= 1024 && !HasControl(name) &&
        name.find_first_of("/\\:*?\"<>|") == std::string_view::npos &&
        name.back() != '.' && name.back() != ' ';
}

bool ValidPath(std::string_view path)
{
    if (path.size() > 4096) {
        return false;
    }
    if (path.empty()) {
        return true;
    }
    size_t depth = 0;
    while (++depth <= MAX_PATH_DEPTH) {
        size_t slash = path.find('/');
        if (!ValidComponent(path.substr(0, slash))) {
            return false;
        }
        if (slash == std::string_view::npos) {
            return true;
        }
        path.remove_prefix(slash + 1);
    }
    return false;
}

bool ValidHost(const std::string &host)
{
    if (host.empty() || host.size() > 253) {
        return false;
    }
    if (host.front() == '[' && host.back() == ']') {
        in6_addr address {};
        return inet_pton(AF_INET6, host.substr(1, host.size() - 2).c_str(), &address) == 1;
    }
    return std::all_of(host.begin(), host.end(), [](char byte) {
        return (byte >= 'a' && byte <= 'z') || (byte >= 'A' && byte <= 'Z') ||
            (byte >= '0' && byte <= '9') || byte == '-' || byte == '.';
    });
}

bool SupportedDialect(uint16_t dialect)
{
    switch (dialect) {
        case SMB2_VERSION_0202:
        case SMB2_VERSION_0210:
        case SMB2_VERSION_0300:
        case SMB2_VERSION_0302:
        case SMB2_VERSION_0311:
            return true;
        default:
            return false;
    }
}

Error ToError(int status, uint32_t ntStatus = 0)
{
    for (uint32_t value : {ntStatus, static_cast<uint32_t>(status)}) {
        switch (value) {
            case SMB2_STATUS_LOGON_FAILURE:
            case SMB2_STATUS_WRONG_PASSWORD:
                return Error::Authentication;
            case SMB2_STATUS_ACCESS_DENIED:
                return Error::AccessDenied;
            case SMB2_STATUS_BAD_NETWORK_NAME:
            case SMB2_STATUS_OBJECT_NAME_NOT_FOUND:
            case SMB2_STATUS_OBJECT_PATH_NOT_FOUND:
                return Error::NotFound;
            case SMB2_STATUS_STOPPED_ON_SYMLINK:
            case SMB2_STATUS_PATH_NOT_COVERED:
            case SMB2_STATUS_NOT_SUPPORTED:
                return Error::SecurityPolicy;
            case SMB2_STATUS_NETWORK_NAME_DELETED:
            case SMB2_STATUS_USER_SESSION_DELETED:
                return Error::Unavailable;
            default:
                break;
        }
    }
    switch (status) {
        case 0: return Error::Ok;
        case -EACCES:
        case -EPERM: return Error::AccessDenied;
        case -ENOENT: return Error::NotFound;
        case -ETIMEDOUT: return Error::Timeout;
        case -ENOTCONN:
        case -EHOSTUNREACH:
        case -ECONNRESET:
        case -ECONNREFUSED: return Error::Unavailable;
        default: return Error::Io;
    }
}

struct Pending {
    using Callback = std::function<void(smb2_context *, int, void *)>;

    bool done = false;
    int status = 0;
    Error error = Error::Ok;
    Callback accept;

    static void Complete(smb2_context *context, int status, void *data, void *argument) noexcept
    {
        auto &pending = *static_cast<Pending *>(argument);
        pending.status = status;
        pending.done = true;
        try {
            if (pending.accept) {
                pending.accept(context, status, data);
            }
        } catch (...) {
            pending.error = Error::Io;
        }
    }
};

Error Await(Context &context, Pending &pending, const Stop &stop, Clock::time_point deadline,
            const Stop *close = nullptr)
{
    auto nextAddress = Clock::time_point::max();
    size_t lastCount = 0;
    while (!pending.done) {
        // A canceled read drains its bounded reply so future reads can reuse the session.
        if ((close == nullptr && stop.load()) || (close != nullptr && close->load())) {
            context.reset();
            return Error::Canceled;
        }
        const auto now = Clock::now();
        if (now >= deadline) {
            context.reset();
            return Error::Timeout;
        }
        size_t count = 0;
        int connectionDelay = -1;
        const auto *fds = smb2_get_fds(context.get(), &count, &connectionDelay);
        if (count == 0 || count > MAX_CONNECTING_SOCKETS || fds == nullptr) {
            context.reset();
            return Error::Unavailable;
        }
        if (count != lastCount && connectionDelay >= 0) {
            nextAddress = now + std::chrono::milliseconds(connectionDelay);
        }
        lastCount = count;
        int result = 0;
        if (connectionDelay >= 0 && now >= nextAddress) {
            nextAddress = now + std::chrono::milliseconds(connectionDelay);
            result = smb2_service_fd(context.get(), -1, 0);
        } else {
            std::array<pollfd, MAX_CONNECTING_SOCKETS> sockets {};
            for (size_t index = 0; index < count; ++index) {
                sockets[index] = {fds[index], static_cast<short>(smb2_which_events(context.get())), 0};
            }
            const auto wakeAt = std::min({now + CANCEL_INTERVAL, deadline, nextAddress});
            int delay = static_cast<int>(std::chrono::duration_cast<std::chrono::milliseconds>(wakeAt - now).count());
            int ready = poll(sockets.data(), count, std::max(delay, 0));
            if (ready < 0 && errno == EINTR) {
                continue;
            }
            if (ready < 0) {
                context.reset();
                return Error::Io;
            }
            if (ready > 0) {
                auto socket = std::find_if(sockets.begin(), sockets.begin() + count, [](const pollfd &value) {
                    return value.revents != 0;
                });
                result = smb2_service_fd(context.get(), socket->fd, socket->revents);
            }
        }
        if (result < 0) {
            Error error = pending.done && pending.status != 0
                ? ToError(pending.status, smb2_get_nterror(context.get())) : Error::Unavailable;
            context.reset();
            return error;
        }
        // The sockets only contain integer descriptors. Re-read them after servicing a connection.
        if (connectionDelay < 0) {
            nextAddress = Clock::time_point::max();
        }
    }
    if (stop.load() || (close != nullptr && close->load())) {
        return Error::Canceled;
    }
    return pending.error;
}

Error Connect(Context &context, const Endpoint &endpoint, Credentials &credentials, const Stop &stop,
              bool shareEnumeration = false)
{
    if (stop.load()) {
        return Error::Canceled;
    }
    if (!ValidHost(endpoint.host) || (!shareEnumeration &&
        (!ValidComponent(endpoint.share) || strcasecmp(endpoint.share.c_str(), "IPC$") == 0)) ||
        credentials.user.empty() || credentials.password.empty() ||
        credentials.user.size() > 1024 || credentials.domain.size() > 1024 || credentials.password.size() > 4096 ||
        HasControl(credentials.user) || HasControl(credentials.domain) ||
        credentials.password.find('\0') != std::string::npos) {
        return Error::InvalidArgument;
    }
    if (std::getenv("NTLM_USER_FILE") != nullptr || !smb2_client_session_flags_valid(0)) {
        return Error::SecurityPolicy;
    }

    context.reset(smb2_init_context());
    if (!context) {
        return Error::Io;
    }
    smb2_set_authentication(context.get(), SMB2_SEC_NTLMSSP);
    smb2_set_security_mode(context.get(), SMB2_NEGOTIATE_SIGNING_REQUIRED | SMB2_NEGOTIATE_SIGNING_ENABLED);
    smb2_set_sign(context.get(), 1);
    smb2_set_version(context.get(), endpoint.requireEncryption ? SMB2_VERSION_ANY3 : SMB2_VERSION_ANY);
    if (endpoint.requireEncryption) {
        smb2_set_seal(context.get(), 1);
    }
    smb2_set_user(context.get(), credentials.user.c_str());
    smb2_set_domain(context.get(), credentials.domain.c_str());
    smb2_set_password(context.get(), credentials.password.c_str());
    credentials.ClearPassword();

    Pending pending;
    const auto deadline = Clock::now() + CONNECT_TIMEOUT;
    int queued = smb2_connect_share_async(context.get(), endpoint.host.c_str(),
        shareEnumeration ? "IPC$" : endpoint.share.c_str(), nullptr, Pending::Complete, &pending);
    if (queued < 0) {
        return ToError(queued, smb2_get_nterror(context.get()));
    }
    Error error = Await(context, pending, stop, deadline);
    if (error != Error::Ok) {
        return error;
    }
    if (pending.status != 0) {
        return ToError(pending.status, smb2_get_nterror(context.get()));
    }
    smb2_set_password(context.get(), nullptr);
    uint16_t dialect = smb2_get_dialect(context.get());
    if (!SupportedDialect(dialect) || (endpoint.requireEncryption && dialect < SMB2_VERSION_0300)) {
        return Error::SecurityPolicy;
    }
    return Error::Ok;
}

Error Submit(Context &context, smb2_pdu *request, Pending &pending, const Stop &stop,
             Clock::time_point deadline)
{
    if (request == nullptr) {
        return Error::Io;
    }
    smb2_queue_pdu(context.get(), request);
    return Await(context, pending, stop, deadline);
}

struct Opened {
    smb2_file_id id {};
    Entry stat;
};

Error CreateReadHandle(Context &context, const std::string &name, bool directory, bool regular,
                       Opened &opened, const Stop &stop, Clock::time_point deadline)
{
    smb2_create_request request {};
    request.requested_oplock_level = SMB2_OPLOCK_LEVEL_NONE;
    request.impersonation_level = SMB2_IMPERSONATION_IMPERSONATION;
    request.desired_access = SMB2_FILE_READ_ATTRIBUTES;
    if (directory || regular) {
        request.desired_access |= directory ? SMB2_FILE_LIST_DIRECTORY : SMB2_FILE_READ_DATA;
    }
    request.share_access = SMB2_FILE_SHARE_READ;
    request.create_disposition = SMB2_FILE_OPEN;
    request.create_options = SMB2_FILE_OPEN_REPARSE_POINT;
    if (directory || regular) {
        request.create_options |= directory ? SMB2_FILE_DIRECTORY_FILE : SMB2_FILE_NON_DIRECTORY_FILE;
    }
    request.name = name.c_str();

    Pending pending;
    pending.accept = [&](smb2_context *, int status, void *data) {
        if (status != 0) {
            return;
        }
        const auto *reply = static_cast<smb2_create_reply *>(data);
        if (reply == nullptr) {
            pending.error = Error::Io;
            return;
        }
        if ((reply->file_attributes & SMB2_FILE_ATTRIBUTE_REPARSE_POINT) != 0) {
            pending.error = Error::SecurityPolicy;
            return;
        }
        bool isDirectory = (reply->file_attributes & SMB2_FILE_ATTRIBUTE_DIRECTORY) != 0;
        if ((directory && !isDirectory) || (regular && isDirectory) || reply->end_of_file > MAX_SAFE_SIZE) {
            pending.error = Error::InvalidArgument;
            return;
        }
        std::memcpy(opened.id, reply->file_id, sizeof(opened.id));
        opened.stat = {{}, isDirectory, isDirectory ? 0 : reply->end_of_file};
    };
    auto *pdu = smb2_cmd_create_async(context.get(), &request, Pending::Complete, &pending);
    Error error = Submit(context, pdu, pending, stop, deadline);
    return error == Error::Ok ? ToError(pending.status) : error;
}

Error OpenPath(Context &context, const std::string &path, bool directory, bool regular,
               Opened &opened, const Stop &stop, Clock::time_point deadline)
{
    // Hold each parent open with read-only sharing until the child is opened.
    size_t separator = path.find('/');
    while (separator != std::string::npos) {
        Opened parent;
        Error error = CreateReadHandle(context, path.substr(0, separator), true, false, parent, stop, deadline);
        if (error != Error::Ok) {
            return error;
        }
        separator = path.find('/', separator + 1);
    }
    return CreateReadHandle(context, path, directory, regular, opened, stop, deadline);
}

void AppendEntry(Listing &listing, std::string_view name, bool directory, uint64_t size)
{
    if (!ValidComponent(name) || size > MAX_SAFE_SIZE) {
        return;
    }
    if (listing.entries.size() == MAX_LIST_ENTRIES) {
        listing.truncated = true;
        return;
    }
    listing.entries.push_back({std::string(name), directory, size});
}

Error DecodeDirectory(smb2_context *context, const smb2_query_directory_reply *reply, Listing &listing)
{
    if (!reply || !reply->output_buffer || reply->output_buffer_length > DIRECTORY_BUFFER_SIZE) {
        return Error::Io;
    }
    size_t remaining = reply->output_buffer_length;
    uint8_t *data = reply->output_buffer;
    while (remaining >= SMB2_FILEID_FULL_DIRECTORY_INFORMATION_SIZE) {
        smb2_iovec view {data, remaining, nullptr};
        smb2_fileidfulldirectoryinformation info {};
        if (smb2_decode_fileidfulldirectoryinformation(context, &info, &view) < 0) {
            return Error::Io;
        }
        std::unique_ptr<const char, void (*)(const char *)> name(info.name, [](const char *value) {
            std::free(const_cast<char *>(value));
        });
        if (name && !(info.file_attributes & SMB2_FILE_ATTRIBUTE_REPARSE_POINT)) {
            bool directory = (info.file_attributes & SMB2_FILE_ATTRIBUTE_DIRECTORY) != 0;
            AppendEntry(listing, name.get(), directory, directory ? 0 : info.end_of_file);
        }
        if (listing.truncated || info.next_entry_offset == 0) {
            return Error::Ok;
        }
        size_t offset = info.next_entry_offset;
        if (offset < SMB2_FILEID_FULL_DIRECTORY_INFORMATION_SIZE || offset % 8 != 0 || offset > remaining) {
            return Error::Io;
        }
        remaining -= offset;
        data += offset;
    }
    return Error::Io;
}
} // namespace

Credentials::~Credentials()
{
    ClearPassword();
}

void Credentials::ClearPassword() noexcept
{
    Erase(password.data(), password.size());
    password.clear();
}

struct File::State {
    Context context {nullptr, smb2_destroy_context};
    smb2fh *file = nullptr;
    uint64_t size = 0;
};

File::File(std::unique_ptr<State> state) : state_(std::move(state)) {}
File::~File() = default;

uint64_t File::Size() const
{
    return state_->size;
}

Result<std::unique_ptr<File>> File::Open(const Endpoint &endpoint, Credentials &credentials,
                                        const std::string &path, const Stop &cancel)
{
    if (path.empty() || !ValidPath(path)) {
        return {Error::InvalidArgument};
    }
    auto state = std::make_unique<State>();
    Error error = Connect(state->context, endpoint, credentials, cancel);
    if (error != Error::Ok) {
        return {error};
    }
    Opened opened;
    error = OpenPath(state->context, path, false, true, opened, cancel, Clock::now() + IO_TIMEOUT);
    if (error != Error::Ok) {
        return {error};
    }
    state->file = smb2_fh_from_file_id(state->context.get(), &opened.id);
    if (!state->file) {
        return {Error::Io};
    }
    state->size = opened.stat.size;
    return {Error::Ok, std::unique_ptr<File>(new File(std::move(state)))};
}

Result<std::vector<uint8_t>> File::Read(uint64_t offset, uint32_t length, const Stop &cancel, const Stop &close)
{
    return Read(offset, length, cancel, close, Clock::time_point::max());
}

Result<std::vector<uint8_t>> File::Read(uint64_t offset, uint32_t length, const Stop &cancel, const Stop &close,
                                     std::chrono::steady_clock::time_point readDeadline)
{
    if (cancel.load() || close.load()) {
        return {Error::Canceled};
    }
    if (length == 0 || length > MAX_READ_SIZE || offset > MAX_SAFE_SIZE) {
        return {Error::InvalidArgument};
    }
    if (!state_->context) {
        return {Error::Unavailable};
    }
    if (offset >= state_->size) {
        return {};
    }
    uint64_t limit = std::min<uint64_t>(length, state_->size - offset);
    limit = std::min<uint64_t>(limit, smb2_get_max_read_size(state_->context.get()));
    if (limit == 0) {
        return {Error::Io};
    }

    std::vector<uint8_t> buffer(limit);
    Pending pending;
    const auto now = Clock::now();
    if (now >= readDeadline) {
        state_->context.reset();
        return {Error::Timeout};
    }
    const auto deadline = std::min(readDeadline, now + IO_TIMEOUT);
    int queued = smb2_pread_async(state_->context.get(), state_->file, buffer.data(), static_cast<uint32_t>(limit),
        offset, Pending::Complete, &pending);
    if (queued < 0) {
        return {ToError(queued, smb2_get_nterror(state_->context.get()))};
    }
    Error error = Await(state_->context, pending, cancel, deadline, &close);
    if (error != Error::Ok) {
        return {error};
    }
    if (pending.status < 0) {
        return {ToError(pending.status, smb2_get_nterror(state_->context.get()))};
    }
    if (static_cast<size_t>(pending.status) > buffer.size()) {
        return {Error::Io};
    }
    buffer.resize(static_cast<size_t>(pending.status));
    return {Error::Ok, std::move(buffer)};
}

Result<Entry> Stat(const Endpoint &endpoint, Credentials &credentials, const std::string &path, const Stop &cancel)
{
    if (!ValidPath(path)) {
        return {Error::InvalidArgument};
    }
    Context context {nullptr, smb2_destroy_context};
    Error error = Connect(context, endpoint, credentials, cancel);
    if (error != Error::Ok) {
        return {error};
    }
    Opened opened;
    error = OpenPath(context, path, false, false, opened, cancel, Clock::now() + IO_TIMEOUT);
    if (error != Error::Ok) {
        return {error};
    }
    opened.stat.name = path.substr(path.find_last_of('/') + 1);
    return {Error::Ok, std::move(opened.stat)};
}

Result<Listing> ListDirectory(const Endpoint &endpoint, Credentials &credentials, const std::string &path,
                              const Stop &cancel)
{
    if (!ValidPath(path)) {
        return {Error::InvalidArgument};
    }
    Context context {nullptr, smb2_destroy_context};
    Error error = Connect(context, endpoint, credentials, cancel);
    if (error != Error::Ok) {
        return {error};
    }
    Opened opened;
    const auto deadline = Clock::now() + IO_TIMEOUT;
    error = OpenPath(context, path, true, false, opened, cancel, deadline);
    if (error != Error::Ok) {
        return {error};
    }
    Listing listing;
    for (size_t index = 0; index < MAX_DIRECTORY_REQUESTS; ++index) {
        smb2_query_directory_request request {};
        request.file_information_class = SMB2_FILE_ID_FULL_DIRECTORY_INFORMATION;
        request.output_buffer_length = DIRECTORY_BUFFER_SIZE;
        request.name = "*";
        std::memcpy(request.file_id, opened.id, sizeof(request.file_id));

        Pending pending;
        pending.accept = [&](smb2_context *smb2, int status, void *data) {
            if (status == 0) {
                pending.error = DecodeDirectory(smb2, static_cast<smb2_query_directory_reply *>(data), listing);
            }
        };
        auto *pdu = smb2_cmd_query_directory_async(context.get(), &request, Pending::Complete, &pending);
        error = Submit(context, pdu, pending, cancel, deadline);
        if (error != Error::Ok) {
            return {error};
        }
        if (static_cast<uint32_t>(pending.status) == SMB2_STATUS_NO_MORE_FILES || listing.truncated) {
            return {Error::Ok, std::move(listing)};
        }
        if (pending.status != 0) {
            return {ToError(pending.status)};
        }
    }
    listing.truncated = true;
    return {Error::Ok, std::move(listing)};
}

Result<Listing> ListShares(const Endpoint &endpoint, Credentials &credentials, const Stop &cancel)
{
    Context context {nullptr, smb2_destroy_context};
    Error error = Connect(context, endpoint, credentials, cancel, true);
    if (error != Error::Ok) {
        return {error};
    }
    Listing listing;
    Pending pending;
    pending.accept = [&listing, &pending](smb2_context *smb2, int status, void *data) {
        auto freeData = [smb2](void *value) { smb2_free_data(smb2, value); };
        std::unique_ptr<void, decltype(freeData)> payload(data, freeData);
        if (status != 0 && status != WERROR_MORE_DATA) {
            return;
        }
        const auto *reply = static_cast<smb2_share_enum_reply *>(payload.get());
        if (!reply || reply->level != SMB2_SHARE_INFO_1 ||
            (reply->entries_read > 0 && reply->share_info.info_1 == nullptr)) {
            pending.error = Error::Io;
            return;
        }
        size_t rows = std::min<size_t>(reply->entries_read, MAX_LIST_ENTRIES);
        listing.truncated = status == WERROR_MORE_DATA || reply->total_entries > rows;
        for (size_t index = 0; index < rows; ++index) {
            const auto &share = reply->share_info.info_1[index];
            if ((share.type & 3U) == SMB2_SHARE_TYPE_DISKTREE && share.netname) {
                AppendEntry(listing, share.netname, true, 0);
            }
        }
    };
    int queued = smb2_share_enum_async(context.get(), SMB2_SHARE_INFO_1, Pending::Complete, &pending);
    if (queued < 0) {
        return {ToError(queued, smb2_get_nterror(context.get()))};
    }
    error = Await(context, pending, cancel, Clock::now() + IO_TIMEOUT);
    if (error != Error::Ok) {
        return {error};
    }
    if (pending.status > 0 && pending.status != WERROR_MORE_DATA) {
        return {pending.status == WERROR_ACCESS_DENIED ? Error::AccessDenied : Error::Io};
    }
    if (pending.status < 0) {
        return {ToError(pending.status, smb2_get_nterror(context.get()))};
    }
    return {Error::Ok, std::move(listing)};
}
} // namespace hyplayer::smb
