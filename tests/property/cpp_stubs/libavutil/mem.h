#pragma once
#include <cstdlib>
inline void *av_malloc(size_t size) { return std::malloc(size); }
inline void av_free(void *ptr) { std::free(ptr); }
inline void av_freep(void *arg) {
    void **ptr = static_cast<void **>(arg);
    if (ptr && *ptr) { std::free(*ptr); *ptr = nullptr; }
}
