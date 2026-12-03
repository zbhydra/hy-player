set(ffmpeg "${CMAKE_CURRENT_SOURCE_DIR}/../thirdparty/${OHOS_ARCH}")

add_library(subtitlepgs SHARED PgsNapi.cpp PgsTrack.cpp VobSubPair.cpp ../networkdemux/ReadOnlyAvio.cpp)
target_compile_features(subtitlepgs PRIVATE cxx_std_17)
target_compile_options(subtitlepgs PRIVATE -Wall -Wextra -Werror=unguarded-availability -fvisibility=hidden)
target_include_directories(subtitlepgs SYSTEM PRIVATE "${ffmpeg}/include")
target_include_directories(subtitlepgs PRIVATE ../networkdemux)
# Hvigor collects native dependencies from explicit CMake link inputs. Keep the
# libavcodec runtime dependency in that model as well.
target_link_libraries(subtitlepgs PRIVATE
    "${ffmpeg}/lib/libavformat.so.63" "${ffmpeg}/lib/libavcodec.so.63" "${ffmpeg}/lib/libavutil.so.61"
    "${ffmpeg}/lib/libswresample.so.7"
    libace_napi.z.so)
set(relro_padding "${CMAKE_CURRENT_SOURCE_DIR}/relro-padding.ld")
target_link_options(subtitlepgs PRIVATE
    "LINKER:-T,${relro_padding}"
    -Wl,-z,defs -Wl,-z,relro,-z,now
    -Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384 -Wl,-z,noexecstack)
set_property(TARGET subtitlepgs APPEND PROPERTY LINK_DEPENDS "${relro_padding}")
set_target_properties(subtitlepgs PROPERTIES CXX_EXTENSIONS OFF INSTALL_RPATH "$ORIGIN" BUILD_WITH_INSTALL_RPATH ON)
