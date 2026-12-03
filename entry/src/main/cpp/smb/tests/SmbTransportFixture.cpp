#include "../SmbTransport.h"

#include <cassert>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <future>
#include <poll.h>
#include <stdexcept>
#include <unistd.h>
#include <utility>

#include <smb2/smb2.h>
#include <smb2/libsmb2.h>
#include <smb2/libsmb2-raw.h>
#include <smb2/libsmb2-share-enum.h>
#include <smb2/smb2-errors.h>

using namespace hyplayer::smb;

struct smb2fh {};
struct smb2_pdu {
    smb2_command_cb callback;
    void *argument;
    std::string name;
    bool directoryQuery;
};
struct smb2_context {
    bool requireSeal = false;
    bool requireSign = false;
    bool ntlm = false;
    uint16_t securityMode = 0;
    uint16_t version = 0;
    smb2fh file;
    int readPipe[2] {-1, -1};
    smb2_command_cb queuedRead = nullptr;
    void *queuedReadData = nullptr;
};

namespace {
constexpr uint64_t FILE_SIZE = (uint64_t{1} << 32) + 8;
constexpr char FILE_PATH[] = "folder/movie.bin";
size_t connections = 0;
size_t directoryQueries = 0;
int shareResult = 0;
bool reparseParent = false;
bool alternateDialect = false;
bool holdRead = false;
size_t abortedReads = 0;
uint64_t lastOffset = 0;
uint32_t lastLength = 0;
std::promise<void> readStarted;

Endpoint Address()
{
    return {"fixture.local", "fixture", true};
}

void CredentialsForFixture(Credentials &value)
{
    value.user = "fixture";
    value.password = "fixture-only";
}
} // namespace

extern "C" {
smb2_context *smb2_init_context(void)
{
    ++connections;
    return new smb2_context;
}

void smb2_destroy_context(smb2_context *context)
{
    if (context->queuedRead) {
        context->queuedRead(context, -ECANCELED, nullptr, context->queuedReadData);
        close(context->readPipe[0]);
        close(context->readPipe[1]);
        ++abortedReads;
    }
    delete context;
}

int smb2_client_session_flags_valid(uint16_t flags)
{
    return !(flags & (SMB2_SESSION_FLAG_IS_GUEST | SMB2_SESSION_FLAG_IS_NULL));
}

void smb2_set_authentication(smb2_context *context, int mode)
{
    context->ntlm = mode == SMB2_SEC_NTLMSSP;
}

void smb2_set_security_mode(smb2_context *context, uint16_t mode)
{
    context->securityMode = mode;
}

void smb2_set_sign(smb2_context *context, int required)
{
    context->requireSign = required != 0;
}

void smb2_set_seal(smb2_context *context, int required)
{
    context->requireSeal = required != 0;
}

void smb2_set_version(smb2_context *context, smb2_negotiate_version version)
{
    context->version = version;
}

void smb2_set_user(smb2_context *, const char *user)
{
    assert(std::strcmp(user, "fixture") == 0);
}

void smb2_set_domain(smb2_context *, const char *) {}

void smb2_set_password(smb2_context *, const char *password)
{
    assert(password == nullptr || std::strcmp(password, "fixture-only") == 0);
}

uint16_t smb2_get_dialect(smb2_context *)
{
    return alternateDialect ? SMB2_VERSION_0202 : SMB2_VERSION_0311;
}

int smb2_get_nterror(smb2_context *) { return 0; }

int smb2_connect_share_async(smb2_context *context, const char *server, const char *share, const char *user,
                            smb2_command_cb callback, void *data)
{
    assert(std::strcmp(server, "fixture.local") == 0);
    assert(std::strcmp(share, "fixture") == 0 || std::strcmp(share, "IPC$") == 0);
    assert(user == nullptr);
    assert(context->ntlm && context->requireSign);
    assert(context->securityMode & SMB2_NEGOTIATE_SIGNING_REQUIRED);
    assert(context->requireSeal ? context->version == SMB2_VERSION_ANY3 : context->version == SMB2_VERSION_ANY);
    callback(context, 0, nullptr, data);
    return 0;
}

smb2_pdu *smb2_cmd_create_async(smb2_context *, smb2_create_request *request, smb2_command_cb callback, void *data)
{
    assert(request->create_options & SMB2_FILE_OPEN_REPARSE_POINT);
    assert(request->create_disposition == SMB2_FILE_OPEN);
    assert(request->share_access == SMB2_FILE_SHARE_READ);
    return new smb2_pdu {callback, data, request->name, false};
}

smb2_pdu *smb2_cmd_query_directory_async(smb2_context *, smb2_query_directory_request *request,
                                        smb2_command_cb callback, void *data)
{
    assert(request->output_buffer_length <= 64 * 1024);
    return new smb2_pdu {callback, data, {}, true};
}

void smb2_queue_pdu(smb2_context *context, smb2_pdu *pdu)
{
    std::unique_ptr<smb2_pdu> request(pdu);
    if (request->directoryQuery) {
        if (++directoryQueries > 1) {
            request->callback(context, static_cast<int>(SMB2_STATUS_NO_MORE_FILES), nullptr, request->argument);
            return;
        }
        uint8_t bytes[SMB2_FILEID_FULL_DIRECTORY_INFORMATION_SIZE + sizeof(uint16_t)] {};
        smb2_query_directory_reply result {0, sizeof(bytes), bytes};
        request->callback(context, 0, &result, request->argument);
        return;
    }
    smb2_create_reply reply {};
    if (request->name == "folder" || request->name.empty()) {
        reply.file_attributes = SMB2_FILE_ATTRIBUTE_DIRECTORY;
        if (reparseParent && request->name == "folder") {
            reply.file_attributes |= SMB2_FILE_ATTRIBUTE_REPARSE_POINT;
        }
    } else {
        assert(request->name == FILE_PATH);
        reply.end_of_file = FILE_SIZE;
    }
    request->callback(context, 0, &reply, request->argument);
}

int smb2_decode_fileidfulldirectoryinformation(smb2_context *, smb2_fileidfulldirectoryinformation *entry, smb2_iovec *)
{
    entry->name = strdup("movie.bin");
    entry->end_of_file = FILE_SIZE;
    return 0;
}

smb2fh *smb2_fh_from_file_id(smb2_context *context, smb2_file_id *)
{
    return &context->file;
}

uint32_t smb2_get_max_read_size(smb2_context *) { return 4; }

int smb2_pread_async(smb2_context *context, smb2fh *, uint8_t *buffer, uint32_t length, uint64_t offset,
                    smb2_command_cb callback, void *data)
{
    lastOffset = offset;
    lastLength = length;
    if (!holdRead) {
        buffer[0] = 42;
        callback(context, 1, nullptr, data);
        return 0;
    }
    assert(pipe(context->readPipe) == 0);
    context->queuedRead = callback;
    context->queuedReadData = data;
    readStarted.set_value();
    return 0;
}

const t_socket *smb2_get_fds(smb2_context *context, size_t *count, int *delay)
{
    *delay = -1;
    *count = 1;
    return &context->readPipe[0];
}

int smb2_which_events(smb2_context *) { return POLLIN; }
int smb2_service_fd(smb2_context *, t_socket, int) { return 0; }

int smb2_share_enum_async(smb2_context *context, smb2_share_info_level level, smb2_command_cb callback, void *data)
{
    assert(level == SMB2_SHARE_INFO_1);
    smb2_share_info_1 entry {};
    entry.netname = const_cast<char *>("fixture");
    entry.type = SMB2_SHARE_TYPE_DISKTREE;
    smb2_share_enum_reply reply {};
    reply.level = level;
    reply.entries_read = 1;
    reply.total_entries = 1;
    reply.share_info.info_1 = &entry;
    callback(context, shareResult, &reply, data);
    return 0;
}

void smb2_free_data(smb2_context *, void *) {}
}

int main()
{
    Stop cancel {false};
    Stop closed {false};
    auto endpoint = Address();
    Credentials credentials;
    CredentialsForFixture(credentials);

    assert(File::Open(endpoint, credentials, "../movie.bin", cancel).error == Error::InvalidArgument);
    assert(File::Open(endpoint, credentials, "folder\\movie.bin", cancel).error == Error::InvalidArgument);
    assert(File::Open(endpoint, credentials, "/folder/movie.bin", cancel).error == Error::InvalidArgument);
    auto pipeEndpoint = endpoint;
    pipeEndpoint.share = "ipc$";
    assert(File::Open(pipeEndpoint, credentials, FILE_PATH, cancel).error == Error::InvalidArgument);
    assert(ListDirectory(pipeEndpoint, credentials, "", cancel).error == Error::InvalidArgument);
    assert(connections == 0);

    assert(setenv("NTLM_USER_FILE", "absent-fixture-file", 1) == 0);
    assert(File::Open(endpoint, credentials, FILE_PATH, cancel).error == Error::SecurityPolicy);
    assert(unsetenv("NTLM_USER_FILE") == 0);
    assert(connections == 0);

    auto shares = ListShares(endpoint, credentials, cancel);
    assert(shares.error == Error::Ok && shares.value.entries.size() == 1);
    assert(shares.value.entries[0].name == "fixture" && credentials.password.empty());

    CredentialsForFixture(credentials);
    shareResult = 5;
    assert(ListShares(endpoint, credentials, cancel).error == Error::AccessDenied);

    CredentialsForFixture(credentials);
    shareResult = 234;
    auto partial = ListShares(endpoint, credentials, cancel);
    assert(partial.error == Error::Ok && partial.value.truncated && partial.value.entries.size() == 1);
    shareResult = 0;

    CredentialsForFixture(credentials);
    auto listing = ListDirectory(endpoint, credentials, "folder", cancel);
    assert(listing.error == Error::Ok && listing.value.entries.size() == 1);
    assert(listing.value.entries[0].name == "movie.bin" && listing.value.entries[0].size == FILE_SIZE);

    CredentialsForFixture(credentials);
    auto stat = Stat(endpoint, credentials, FILE_PATH, cancel);
    assert(stat.error == Error::Ok && stat.value.size == FILE_SIZE && !stat.value.directory);

    CredentialsForFixture(credentials);
    reparseParent = true;
    assert(File::Open(endpoint, credentials, FILE_PATH, cancel).error == Error::SecurityPolicy);
    reparseParent = false;

    CredentialsForFixture(credentials);
    alternateDialect = true;
    assert(File::Open(endpoint, credentials, FILE_PATH, cancel).error == Error::SecurityPolicy);
    CredentialsForFixture(credentials);
    endpoint.requireEncryption = false;
    auto opened = File::Open(endpoint, credentials, FILE_PATH, cancel);
    assert(opened.error == Error::Ok && opened.value->Size() == FILE_SIZE);

    const uint64_t offset = FILE_SIZE - 3;
    auto read = opened.value->Read(offset, 400, cancel, closed);
    assert(read.error == Error::Ok && read.value == std::vector<uint8_t> {42});
    assert(lastOffset == offset && lastLength == 3);
    assert(opened.value->Read(FILE_SIZE, 400, cancel, closed).value.empty());
    assert(opened.value->Read(0, MAX_READ_SIZE + 1, cancel, closed).error == Error::InvalidArgument);

    holdRead = true;
    auto inProgress = std::async(std::launch::async, [&]() { return opened.value->Read(0, 1, cancel, closed); });
    assert(readStarted.get_future().wait_for(std::chrono::seconds(2)) == std::future_status::ready);
    closed.store(true);
    assert(inProgress.wait_for(std::chrono::seconds(2)) == std::future_status::ready);
    assert(inProgress.get().error == Error::Canceled);
    assert(opened.value->Read(0, 1, cancel, closed).error == Error::Canceled);

    closed.store(false);
    readStarted = std::promise<void>();
    CredentialsForFixture(credentials);
    auto timed = File::Open(endpoint, credentials, FILE_PATH, cancel);
    assert(timed.error == Error::Ok);
    const size_t before = abortedReads;
    const auto waitLimit = std::chrono::milliseconds(20);
    auto awaiting = std::async(std::launch::async, [&]() {
        const auto started = std::chrono::steady_clock::now();
        auto result = timed.value->Read(0, 1, cancel, closed, started + waitLimit);
        return std::make_pair(result.error, std::chrono::steady_clock::now() - started);
    });
    assert(readStarted.get_future().wait_for(std::chrono::seconds(2)) == std::future_status::ready);
    assert(awaiting.wait_for(std::chrono::seconds(1)) == std::future_status::ready);
    const auto [result, elapsed] = awaiting.get();
    assert(result == Error::Timeout && elapsed >= waitLimit);
    assert(abortedReads == before + 1);
    assert(timed.value->Read(0, 1, cancel, closed).error == Error::Unavailable);
    std::printf("SMB read reached its 20 ms deadline and closed the pending context after %lld us\n",
        static_cast<long long>(std::chrono::duration_cast<std::chrono::microseconds>(elapsed).count()));
    return 0;
}
