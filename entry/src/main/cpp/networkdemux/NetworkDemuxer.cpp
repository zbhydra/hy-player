#include "NetworkDemuxer.h"
#include "ReadOnlyAvio.h"

#include <cerrno>
#include <new>
#include <utility>

extern "C" {
#include <libavcodec/packet.h>
#include <libavformat/avformat.h>
#include <libavutil/dict.h>
#include <libavutil/error.h>
}

namespace hyplayer::networkdemux {
namespace {
using namespace std::chrono_literals;

constexpr int64_t OPEN_BYTES = 8 * 1024 * 1024;
constexpr int64_t OPERATION_BYTES = 16 * 1024 * 1024;
constexpr int MAX_PACKET_BYTES = 8 * 1024 * 1024;
constexpr int MAX_SKIPPED_PACKETS = 1024;
constexpr int MAX_STREAMS = 16;
constexpr auto STALL_TIMEOUT = 10s;
constexpr auto OPERATION_TIMEOUT = 30s;

int DenyExternalIo(AVFormatContext *, AVIOContext **, const char *, int, AVDictionary **)
{
    return AVERROR(EACCES);
}

bool IsMediaStream(const AVStream *stream)
{
    if (stream->disposition & AV_DISPOSITION_ATTACHED_PIC) {
        return false;
    }
    return stream->codecpar->codec_type == AVMEDIA_TYPE_VIDEO || stream->codecpar->codec_type == AVMEDIA_TYPE_AUDIO;
}
} // namespace

struct NetworkDemuxer::State {
    State(std::unique_ptr<ByteSource> source, std::shared_ptr<ReadCancellation> cancellation)
        : avio(std::move(source), std::move(cancellation)) {}

    ~State() { avformat_close_input(&format); }

    ReadOnlyAvio avio;
    AVFormatContext *format = nullptr;
    int selected = -1;
};

NetworkDemuxer::NetworkDemuxer(std::unique_ptr<State> state) : state_(std::move(state)) {}
NetworkDemuxer::~NetworkDemuxer() = default;

int NetworkDemuxer::Open(std::unique_ptr<ByteSource> source, std::shared_ptr<ReadCancellation> cancellation,
                         std::unique_ptr<NetworkDemuxer> &result)
{
    result.reset();
    std::unique_ptr<State> state(new (std::nothrow) State(std::move(source), std::move(cancellation)));
    if (!state) {
        return AVERROR(ENOMEM);
    }
    int error = state->avio.Init();
    if (error < 0) {
        return error;
    }
    state->avio.BeginOperation(OPEN_BYTES, STALL_TIMEOUT, OPERATION_TIMEOUT);
    if ((error = state->avio.Status()) < 0) {
        return error;
    }

    const AVInputFormat *mov = av_find_input_format("mov");
    if (!mov) {
        return AVERROR_DEMUXER_NOT_FOUND;
    }
    AVFormatContext *format = avformat_alloc_context();
    if (!format) {
        return AVERROR(ENOMEM);
    }
    state->format = format;
    format->pb = state->avio.Context();
    format->flags |= AVFMT_FLAG_CUSTOM_IO;
    format->io_open = DenyExternalIo;
    format->interrupt_callback = {ReadOnlyAvio::Interrupt, &state->avio};
    format->probesize = 2 * 1024 * 1024;
    format->max_analyze_duration = 2 * AV_TIME_BASE;
    format->max_probe_packets = 128;
    format->max_streams = MAX_STREAMS;
    format->max_index_size = 4 * 1024 * 1024;

    AVDictionary *options = nullptr;
    error = av_dict_set(&options, "enable_drefs", "0", 0);
    if (error >= 0) {
        error = av_dict_set(&options, "use_absolute_path", "0", 0);
    }
    if (error >= 0) {
        error = av_dict_set(&options, "protocol_whitelist", "", 0);
    }
    if (error >= 0) {
        error = avformat_open_input(&state->format, nullptr, mov, &options);
        if (error >= 0 && av_dict_count(options) != 0) {
            error = AVERROR_OPTION_NOT_FOUND;
        }
    }
    av_dict_free(&options);
    error = state->avio.Finish(error);
    if (error < 0) {
        return error;
    }
    error = state->avio.Finish(avformat_find_stream_info(state->format, nullptr));
    if (error < 0) {
        return error;
    }
    result.reset(new (std::nothrow) NetworkDemuxer(std::move(state)));
    return result ? 0 : AVERROR(ENOMEM);
}

int NetworkDemuxer::StreamCount() const
{
    return static_cast<int>(state_->format->nb_streams);
}

StreamInfo NetworkDemuxer::Stream(int index) const
{
    if (index < 0 || index >= StreamCount()) {
        return {};
    }
    const AVStream *stream = state_->format->streams[index];
    return {stream->codecpar, stream->time_base, stream->start_time, stream->duration};
}

int NetworkDemuxer::SelectStream(int index)
{
    if (index < 0 || index >= StreamCount() || !IsMediaStream(state_->format->streams[index])) {
        return AVERROR(EINVAL);
    }
    state_->selected = index;
    return 0;
}

int NetworkDemuxer::Read(AVPacket *packet)
{
    if (!packet) {
        return AVERROR(EINVAL);
    }
    av_packet_unref(packet);
    if (state_->selected < 0) {
        return AVERROR(EINVAL);
    }

    auto &avio = state_->avio;
    avio.BeginOperation(OPERATION_BYTES, STALL_TIMEOUT, OPERATION_TIMEOUT);
    for (int skipped = 0; skipped < MAX_SKIPPED_PACKETS; ++skipped) {
        if (int error = avio.Status(); error < 0) {
            return error;
        }
        int error = avio.Finish(av_read_frame(state_->format, packet));
        if (error < 0 || packet->size > MAX_PACKET_BYTES) {
            av_packet_unref(packet);
            return error < 0 ? error : AVERROR(ENOBUFS);
        }
        if (packet->stream_index == state_->selected) {
            return 0;
        }
        av_packet_unref(packet);
    }
    return AVERROR(ENOBUFS);
}

int NetworkDemuxer::Seek(int64_t timestamp)
{
    if (state_->selected < 0 || timestamp == AV_NOPTS_VALUE) {
        return AVERROR(EINVAL);
    }
    auto &avio = state_->avio;
    avio.BeginOperation(OPERATION_BYTES, STALL_TIMEOUT, OPERATION_TIMEOUT);
    if (int error = avio.Status(); error < 0) {
        return error;
    }
    return avio.Finish(av_seek_frame(state_->format, state_->selected, timestamp, AVSEEK_FLAG_BACKWARD));
}
} // namespace hyplayer::networkdemux
