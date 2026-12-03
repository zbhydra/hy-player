cmake_minimum_required(VERSION 3.13)
project(hyplayer_systemdemux LANGUAGES CXX)

option(HY_SYSTEMDEMUX_BUILD_PROBE "Build the S-04 local media diagnostic executable" OFF)

add_library(hyplayer_systemdemux STATIC SystemDemuxer.cpp)
target_compile_features(hyplayer_systemdemux PUBLIC cxx_std_17)
target_include_directories(hyplayer_systemdemux PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}")
target_compile_options(hyplayer_systemdemux PRIVATE -Wall -Wextra -Werror=unguarded-availability)
target_link_libraries(hyplayer_systemdemux PUBLIC
    libnative_media_avsource.so
    libnative_media_avdemuxer.so
    libnative_media_core.so
    libnative_media_codecbase.so)
set_target_properties(hyplayer_systemdemux PROPERTIES CXX_EXTENSIONS OFF POSITION_INDEPENDENT_CODE ON)

add_library(hyplayer_surface_video STATIC SurfaceVideoSession.cpp)
target_compile_options(hyplayer_surface_video PRIVATE -Wall -Wextra -Werror=unguarded-availability)
target_link_libraries(hyplayer_surface_video PUBLIC hyplayer_systemdemux libnative_media_vdec.so)
set_target_properties(hyplayer_surface_video PROPERTIES CXX_EXTENSIONS OFF POSITION_INDEPENDENT_CODE ON)

add_library(hyplayer_aac_pcm STATIC AacPcmDecoder.cpp)
target_compile_options(hyplayer_aac_pcm PRIVATE -Wall -Wextra -Werror=unguarded-availability)
target_link_libraries(hyplayer_aac_pcm PUBLIC hyplayer_systemdemux libnative_media_acodec.so)
set_target_properties(hyplayer_aac_pcm PROPERTIES CXX_EXTENSIONS OFF POSITION_INDEPENDENT_CODE ON)

if(HY_SYSTEMDEMUX_BUILD_PROBE)
    add_executable(s04_systemdemux_probe S04Probe.cpp SurfaceFirstFrame.cpp)
    target_compile_options(s04_systemdemux_probe PRIVATE -Wall -Wextra -Werror=unguarded-availability)
    target_link_options(s04_systemdemux_probe PRIVATE
        -Wl,-z,defs -Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384)
    target_link_libraries(s04_systemdemux_probe PRIVATE
        hyplayer_systemdemux
        libnative_media_vdec.so
        libnative_window.so
        libimage_receiver.so
        libohimage.so)
    set_target_properties(s04_systemdemux_probe PROPERTIES CXX_EXTENSIONS OFF)
endif()
