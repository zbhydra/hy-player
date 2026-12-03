#include "../SmbDemuxSource.h"

#include <algorithm>
#include <cassert>
#include <cstdio>
#include <cstring>
#include <utility>

extern "C" {
#include <libavcodec/packet.h>
#include <libavutil/error.h>
}

namespace {
const std::vector<uint8_t> *sample = nullptr;
size_t reads = 0;
bool closed = false;
}

namespace hyplayer::smb {
struct File::State {};

File::File(std::unique_ptr<State> state) : state_(std::move(state)) {}
File::~File() { closed = true; }

Credentials::~Credentials() { ClearPassword(); }

void Credentials::ClearPassword() noexcept
{
    password.clear();
}

Result<std::unique_ptr<File>> File::Open(const Endpoint &endpoint, Credentials &credentials,
                                        const std::string &path, const Stop &cancel)
{
    if (cancel.load()) {
        return {Error::Canceled};
    }
    assert(endpoint.host == "fixture.local" && endpoint.share == "fixture" && endpoint.requireEncryption);
    assert(credentials.user == "fixture" && path == "clip.mp4");
    return {Error::Ok, std::unique_ptr<File>(new File(std::make_unique<State>()))};
}

uint64_t File::Size() const
{
    return sample->size();
}

Result<std::vector<uint8_t>> File::Read(uint64_t offset, uint32_t length, const Stop &cancel, const Stop &close,
                                     std::chrono::steady_clock::time_point deadline)
{
    assert(&cancel == &close);
    const auto now = std::chrono::steady_clock::now();
    assert(deadline <= now + std::chrono::seconds(10));
    if (cancel.load()) {
        return {Error::Canceled};
    }
    if (now >= deadline) {
        return {Error::Timeout};
    }
    assert(offset < sample->size() && length <= 64 * 1024);
    ++reads;
    const auto count = std::min<uint64_t>({313, length, sample->size() - offset});
    const auto begin = sample->begin() + static_cast<std::ptrdiff_t>(offset);
    return {Error::Ok, std::vector<uint8_t>(begin, begin + count)};
}
} // namespace hyplayer::smb

void VerifySmbAdapter(const std::vector<uint8_t> &bytes)
{
    using namespace hyplayer::networkdemux;
    sample = &bytes;
    const hyplayer::smb::Endpoint endpoint {"fixture.local", "fixture", true};
    hyplayer::smb::Credentials credentials;
    credentials.user = "fixture";

    auto cancellation = std::make_shared<ReadCancellation>();
    std::unique_ptr<NetworkDemuxer> demux;
    assert(OpenSmbDemuxer(endpoint, credentials, "clip.mp4", cancellation, demux) == 0);
    assert(demux->SelectStream(0) == 0 && demux->Seek(12288) == 0);
    AVPacket *packet = av_packet_alloc();
    assert(packet && demux->Read(packet) == 0 && packet->stream_index == 0);
    const auto pts = packet->pts;
    cancellation->Cancel();
    assert(demux->Read(packet) == AVERROR_EXIT && !packet->buf);
    av_packet_free(&packet);
    demux.reset();
    assert(closed && reads > 0);
    std::printf("SMB file adapter supplied %zu range reads and landed video PTS %lld, then closed the file\n",
                reads, static_cast<long long>(pts));
}
