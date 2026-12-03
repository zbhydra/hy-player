#ifndef HYPLAYER_SMB_TRANSPORT_H
#define HYPLAYER_SMB_TRANSPORT_H

#include <atomic>
#include <chrono>
#include <cstdint>
#include <memory>
#include <string>
#include <vector>

namespace hyplayer::smb {
enum class Error {
    Ok,
    InvalidArgument,
    Unavailable,
    Authentication,
    AccessDenied,
    NotFound,
    Timeout,
    Io,
    Canceled,
    SecurityPolicy,
    Busy,
};

template<typename T>
struct Result {
    Error error = Error::Ok;
    T value {};
};

struct Endpoint {
    std::string host;
    std::string share;
    bool requireEncryption = true;
};

struct Credentials {
    std::string user;
    std::string domain;
    std::string password;

    Credentials() = default;
    Credentials(const Credentials &) = delete;
    Credentials &operator=(const Credentials &) = delete;
    ~Credentials();
    void ClearPassword() noexcept;
};

using Stop = std::atomic<bool>;

constexpr uint32_t MAX_READ_SIZE = 1024 * 1024;
constexpr size_t MAX_LIST_ENTRIES = 200;
constexpr uint64_t MAX_SAFE_SIZE = (uint64_t{1} << 53) - 1;

struct Entry {
    std::string name;
    bool directory = false;
    uint64_t size = 0;
};

struct Listing {
    std::vector<Entry> entries;
    bool truncated = false;
};

class File {
public:
    File(const File &) = delete;
    File &operator=(const File &) = delete;
    ~File();

    uint64_t Size() const;
    Result<std::vector<uint8_t>> Read(uint64_t offset, uint32_t length, const Stop &cancel,
                                      const Stop &close);
    Result<std::vector<uint8_t>> Read(uint64_t offset, uint32_t length, const Stop &cancel,
                                      const Stop &close, std::chrono::steady_clock::time_point deadline);

    static Result<std::unique_ptr<File>> Open(const Endpoint &endpoint, Credentials &credentials,
                                               const std::string &path, const Stop &cancel);

private:
    struct State;
    explicit File(std::unique_ptr<State> state);
    std::unique_ptr<State> state_;
};

Result<Listing> ListShares(const Endpoint &endpoint, Credentials &credentials, const Stop &cancel);
Result<Listing> ListDirectory(const Endpoint &endpoint, Credentials &credentials, const std::string &path,
                              const Stop &cancel);
Result<Entry> Stat(const Endpoint &endpoint, Credentials &credentials, const std::string &path, const Stop &cancel);
} // namespace hyplayer::smb

#endif
