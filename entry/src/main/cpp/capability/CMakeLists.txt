cmake_minimum_required(VERSION 3.5.0)
project(hyplayer_capability CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

add_library(capability SHARED
    napi_init.cpp
    capability_query.cpp
)

target_include_directories(capability PRIVATE
    ${CMAKE_CURRENT_SOURCE_DIR}
)

target_compile_options(capability PRIVATE
    -Wall
    -Wextra
    -Werror=unguarded-availability
    -fvisibility=hidden
)

# 16KB page compatibility for the self-built NAPI library. The SDK platform
# libraries remain outside this assertion (S1 measured 0x1000 for some).
target_link_options(capability PRIVATE
    -Wl,-z,max-page-size=16384
    -Wl,-z,common-page-size=16384
)

target_link_libraries(capability PUBLIC
    libace_napi.z.so
    libhilog_ndk.z.so
    libdeviceinfo_ndk.z.so
    libnative_media_codecbase.so
    libnative_media_core.so
)

set_target_properties(capability PROPERTIES
    OUTPUT_NAME capability
    POSITION_INDEPENDENT_CODE ON
)

add_subdirectory(../subtitlepgs subtitlepgs)
