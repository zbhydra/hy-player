#include "PgsTrack.h"
#include "VobSubPair.h"

#include <napi/native_api.h>

#include <climits>
#include <cmath>
#include <cstring>
#include <fcntl.h>
#include <new>
#include <unistd.h>

namespace hyplayer::subtitlepgs {
namespace {
constexpr napi_type_tag PGS_TAG {0xc5578ca4f75c41d0ULL, 0x9b43af34c868a172ULL};

class PairedTrack {
public:
    PairedTrack(int index, int data, std::string cache)
        : cache_(std::move(cache)), attempt_(std::make_shared<networkdemux::ReadCancellation>()),
          index_(fcntl(index, F_DUPFD_CLOEXEC, 0)), data_(fcntl(data, F_DUPFD_CLOEXEC, 0)) {}

    ~PairedTrack() { Close(); }
    bool HasInputs() const { return index_ >= 0 && data_ >= 0; }
    void Cancel() noexcept { attempt_->Cancel(); }

    int FrameAt(int64_t timeMs, Frame &frame)
    {
        const bool opening = !pair_;
        if (opening) {
            if (!HasInputs()) {
                return -1;
            }
            const int result = vobsub::Pair::Open(cache_, index_, data_, attempt_, pair_);
            DropInputs();
            if (result < 0) {
                return result;
            }
        }
        int result = pair_->FrameAt(timeMs, frame);
        if (opening && result == 0 && frame.startMs == 0 && frame.bitmaps.empty()) {
            // Opening before the first timestamp leaves the partner untested until a cue is read.
            Frame firstCue;
            result = pair_->FrameAt(frame.endMs, firstCue);
        }
        if (opening && result < 0) {
            frame = {};
            pair_.reset();
        }
        return result;
    }

    void Close() noexcept
    {
        pair_.reset();
        DropInputs();
    }

private:
    void DropInputs() noexcept
    {
        if (index_ >= 0) {
            close(index_);
            index_ = -1;
        }
        if (data_ >= 0) {
            close(data_);
            data_ = -1;
        }
    }

    std::string cache_;
    std::shared_ptr<networkdemux::ReadCancellation> attempt_;
    int index_;
    int data_;
    std::unique_ptr<vobsub::Pair> pair_;
};

struct Session {
    std::shared_ptr<PgsTrack> track;
    std::shared_ptr<PairedTrack> paired;
    bool pending = false;
    bool closed = false;
};

using SessionRef = std::shared_ptr<Session>;

struct Request {
    SessionRef session;
    std::shared_ptr<PgsTrack> track;
    std::shared_ptr<PairedTrack> paired;
    int64_t timeMs = 0;
    int status = -1;
    Frame frame;
    napi_async_work work = nullptr;
    napi_deferred deferred = nullptr;
};

napi_value Fail(napi_env env)
{
    napi_throw_error(env, "PGS_UNAVAILABLE", "Could not read the bitmap subtitle");
    return nullptr;
}

bool Value(napi_env env, napi_value obj, const char *name, int64_t number)
{
    napi_value value = nullptr;
    return napi_create_int64(env, number, &value) == napi_ok &&
           napi_set_named_property(env, obj, name, value) == napi_ok;
}

bool GetInteger(napi_env env, napi_value arg, double max, double &result)
{
    return napi_get_value_double(env, arg, &result) == napi_ok && std::isfinite(result) &&
           result >= 0 && result <= max && std::floor(result) == result;
}

napi_value FrameValue(napi_env env, const Frame &frame)
{
    napi_value obj = nullptr;
    napi_value rects = nullptr;
    if (napi_create_object(env, &obj) != napi_ok ||
        !Value(env, obj, "startMs", frame.startMs) || !Value(env, obj, "endMs", frame.endMs) ||
        !Value(env, obj, "canvasWidth", frame.canvasWidth) || !Value(env, obj, "canvasHeight", frame.canvasHeight) ||
        napi_create_array_with_length(env, frame.bitmaps.size(), &rects) != napi_ok) {
        return nullptr;
    }
    for (size_t i = 0; i < frame.bitmaps.size(); ++i) {
        const Bitmap &bitmap = frame.bitmaps[i];
        napi_value rect = nullptr;
        napi_value buffer = nullptr;
        void *bytes = nullptr;
        if (napi_create_object(env, &rect) != napi_ok ||
            !Value(env, rect, "x", bitmap.x) || !Value(env, rect, "y", bitmap.y) ||
            !Value(env, rect, "width", bitmap.width) || !Value(env, rect, "height", bitmap.height) ||
            napi_create_arraybuffer(env, bitmap.rgba.size(), &bytes, &buffer) != napi_ok) {
            return nullptr;
        }
        std::memcpy(bytes, bitmap.rgba.data(), bitmap.rgba.size());
        if (napi_set_named_property(env, rect, "rgba", buffer) != napi_ok ||
            napi_set_element(env, rects, i, rect) != napi_ok) {
            return nullptr;
        }
    }
    return napi_set_named_property(env, obj, "bitmaps", rects) == napi_ok ? obj : nullptr;
}

SessionRef ReadSession(napi_env env, napi_value value)
{
    bool tagged = false;
    void *holder = nullptr;
    if (napi_check_object_type_tag(env, value, &PGS_TAG, &tagged) != napi_ok || !tagged ||
        napi_unwrap(env, value, &holder) != napi_ok || !holder) {
        return nullptr;
    }
    return *static_cast<SessionRef *>(holder);
}

struct PairedCleanup {
    std::shared_ptr<PairedTrack> track;
    napi_async_work work = nullptr;
};

void DisposePaired(napi_env env, std::shared_ptr<PairedTrack> track) noexcept
{
    auto cleanup = std::unique_ptr<PairedCleanup>(new (std::nothrow) PairedCleanup{std::move(track)});
    if (!cleanup || !env) {
        return;
    }
    napi_value label = nullptr;
    auto execute = [](napi_env, void *data) { static_cast<PairedCleanup *>(data)->track->Close(); };
    auto complete = [](napi_env env, napi_status, void *data) {
        std::unique_ptr<PairedCleanup> completed(static_cast<PairedCleanup *>(data));
        napi_delete_async_work(env, completed->work);
    };
    if (napi_create_string_utf8(env, "VobSub cleanup", NAPI_AUTO_LENGTH, &label) != napi_ok ||
        napi_create_async_work(env, nullptr, label, execute, complete, cleanup.get(), &cleanup->work) != napi_ok) {
        return;
    }
    if (napi_queue_async_work(env, cleanup->work) == napi_ok) {
        cleanup.release();
    } else {
        napi_delete_async_work(env, cleanup->work);
    }
}

void Release(napi_env env, Session &session)
{
    session.closed = true;
    if (session.track) {
        session.track->Cancel();
        session.track.reset();
    }
    if (session.paired) {
        session.paired->Cancel();
        if (!session.pending) {
            DisposePaired(env, std::move(session.paired));
        }
    }
}

napi_value MakeSession(napi_env env, SessionRef session)
{
    napi_value value = nullptr;
    if (napi_create_object(env, &value) != napi_ok || napi_type_tag_object(env, value, &PGS_TAG) != napi_ok) {
        return Fail(env);
    }
    auto holder = std::make_unique<SessionRef>(std::move(session));
    auto finalize = [](napi_env, void *data, void *) {
        std::unique_ptr<SessionRef> owned(static_cast<SessionRef *>(data));
        Release(nullptr, **owned);
    };
    if (napi_wrap(env, value, holder.get(), finalize, nullptr, nullptr) != napi_ok) {
        return Fail(env);
    }
    holder.release();
    return value;
}

napi_value Open(napi_env env, napi_callback_info info)
{
    size_t count = 1;
    napi_value input = nullptr;
    double fd = 0;
    if (napi_get_cb_info(env, info, &count, &input, nullptr, nullptr) != napi_ok || count != 1 ||
        !GetInteger(env, input, INT_MAX, fd)) {
        return Fail(env);
    }
    try {
        auto session = std::make_shared<Session>();
        session->track = PgsTrack::FromFd(static_cast<int>(fd));
        return session->track ? MakeSession(env, std::move(session)) : Fail(env);
    } catch (...) {
        return Fail(env);
    }
}

napi_value OpenVobSub(napi_env env, napi_callback_info info)
{
    size_t count = 3;
    napi_value args[3] {};
    double index = 0;
    double data = 0;
    size_t length = 0;
    if (napi_get_cb_info(env, info, &count, args, nullptr, nullptr) != napi_ok || count != 3 ||
        !GetInteger(env, args[0], INT_MAX, index) || !GetInteger(env, args[1], INT_MAX, data) || index == data ||
        napi_get_value_string_utf8(env, args[2], nullptr, 0, &length) != napi_ok || length == 0 || length > PATH_MAX) {
        return Fail(env);
    }
    try {
        std::string cache(length + 1, '\0');
        size_t copied = 0;
        if (napi_get_value_string_utf8(env, args[2], cache.data(), cache.size(), &copied) != napi_ok || copied != length) {
            return Fail(env);
        }
        cache.resize(length);
        auto session = std::make_shared<Session>();
        session->paired = std::make_shared<PairedTrack>(static_cast<int>(index), static_cast<int>(data), std::move(cache));
        return session->paired->HasInputs() ? MakeSession(env, std::move(session)) : Fail(env);
    } catch (...) {
        return Fail(env);
    }
}

void Execute(napi_env, void *data)
{
    auto &request = *static_cast<Request *>(data);
    try {
        request.status = request.paired ? request.paired->FrameAt(request.timeMs, request.frame) :
            request.track->FrameAt(request.timeMs, request.frame);
    } catch (...) {
        request.status = -1;
    }
}

void Reject(napi_env env, napi_deferred deferred)
{
    napi_value message = nullptr;
    napi_value error = nullptr;
    if (napi_create_string_utf8(env, "Could not read the bitmap subtitle", NAPI_AUTO_LENGTH, &message) == napi_ok &&
        napi_create_error(env, nullptr, message, &error) == napi_ok) {
        napi_reject_deferred(env, deferred, error);
    }
}

void Complete(napi_env env, napi_status status, void *data)
{
    std::unique_ptr<Request> request(static_cast<Request *>(data));
    request->session->pending = false;
    if (request->session->closed && request->paired) {
        request->paired.reset();
        DisposePaired(env, std::move(request->session->paired));
    }
    napi_value frame = status == napi_ok && !request->session->closed && request->status >= 0 ?
        FrameValue(env, request->frame) : nullptr;
    if (frame) {
        napi_resolve_deferred(env, request->deferred, frame);
    } else {
        Reject(env, request->deferred);
    }
    napi_delete_async_work(env, request->work);
}

napi_value ReadFrame(napi_env env, napi_callback_info info)
{
    size_t count = 2;
    napi_value args[2] {};
    double timeMs = 0;
    if (napi_get_cb_info(env, info, &count, args, nullptr, nullptr) != napi_ok || count != 2 ||
        !GetInteger(env, args[1], 8999999999999.0, timeMs)) {
        return Fail(env);
    }
    SessionRef session = ReadSession(env, args[0]);
    if (!session || session->closed || session->pending || (!session->track && !session->paired)) {
        return Fail(env);
    }
    try {
        auto request = std::make_unique<Request>();
        request->session = session;
        request->track = session->track;
        request->paired = session->paired;
        request->timeMs = static_cast<int64_t>(timeMs);
        napi_value promise = nullptr;
        napi_value label = nullptr;
        if (napi_create_string_utf8(env, "Bitmap subtitle", NAPI_AUTO_LENGTH, &label) != napi_ok ||
            napi_create_async_work(env, nullptr, label, Execute, Complete, request.get(), &request->work) != napi_ok) {
            return Fail(env);
        }
        if (napi_create_promise(env, &request->deferred, &promise) != napi_ok) {
            napi_delete_async_work(env, request->work);
            return Fail(env);
        }
        if (napi_queue_async_work(env, request->work) != napi_ok) {
            Reject(env, request->deferred);
            napi_delete_async_work(env, request->work);
            return promise;
        }
        session->pending = true;
        request.release();
        return promise;
    } catch (...) {
        return Fail(env);
    }
}

napi_value Close(napi_env env, napi_callback_info info)
{
    size_t count = 1;
    napi_value arg = nullptr;
    if (napi_get_cb_info(env, info, &count, &arg, nullptr, nullptr) != napi_ok || count != 1) {
        return Fail(env);
    }
    if (SessionRef session = ReadSession(env, arg)) {
        Release(env, *session);
    }
    napi_value value = nullptr;
    napi_get_undefined(env, &value);
    return value;
}

napi_value Init(napi_env env, napi_value exports)
{
    const napi_property_descriptor methods[] {
        {"openPgs", nullptr, Open, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"openVobSub", nullptr, OpenVobSub, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"frameAt", nullptr, ReadFrame, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"closePgs", nullptr, Close, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    return napi_define_properties(env, exports, 4, methods) == napi_ok ? exports : nullptr;
}

napi_module module {1, 0, nullptr, Init, "subtitlepgs", nullptr, {nullptr}};
}
}

extern "C" __attribute__((constructor)) void RegisterSubtitlePgs()
{
    napi_module_register(&hyplayer::subtitlepgs::module);
}
