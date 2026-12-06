#pragma once
#include <cstdint>
#include <cstdlib>
#define AVSEEK_SIZE 0x10000
#define AVSEEK_FORCE 0x20000
struct AVIOContext {
    uint8_t *buffer;
    int buffer_size;
    void *opaque;
    int (*read_packet)(void *opaque, uint8_t *buf, int buf_size);
    int64_t (*seek)(void *opaque, int64_t offset, int whence);
};
inline AVIOContext *avio_alloc_context(unsigned char *buffer, int buffer_size, int, void *opaque,
    int (*read_packet)(void *, uint8_t *, int), int (*)(void *, const uint8_t *, int),
    int64_t (*seek)(void *, int64_t, int)) {
    auto *ctx = new AVIOContext{buffer, buffer_size, opaque, read_packet, seek};
    return ctx;
}
inline void avio_context_free(AVIOContext **s) {
    if (s && *s) { delete *s; *s = nullptr; }
}
