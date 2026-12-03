cmake_minimum_required(VERSION 3.13)
project(hyplayer_networkdemux CXX)

set(HYP_SMB2_ROOT "" CACHE PATH "Installed ABI prefix with the reviewed SMB client-session policy")
set(ffmpeg_root "${CMAKE_CURRENT_SOURCE_DIR}/../thirdparty/${OHOS_ARCH}")
set(ffmpeg_config "${ffmpeg_root}/build-info/ffmpeg/config.h")
set(smb2_library "${HYP_SMB2_ROOT}/lib/libsmb2.so.7")
set(smb2_record "${HYP_SMB2_ROOT}/build-info/libsmb2.txt")
get_filename_component(smb2_patch
    "${CMAKE_CURRENT_SOURCE_DIR}/../../../../../scripts/native/patches/libsmb2-client-session.patch" ABSOLUTE)

if(NOT EXISTS "${ffmpeg_config}")
    message(FATAL_ERROR "Build FFmpeg base for the selected OHOS ABI first.")
endif()
if(NOT EXISTS "${HYP_SMB2_ROOT}/include/smb2/libsmb2.h" OR
    NOT EXISTS "${smb2_library}" OR NOT EXISTS "${smb2_record}")
    message(FATAL_ERROR "Set HYP_SMB2_ROOT to the reviewed SMB policy build for this ABI.")
endif()

set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS
    "${ffmpeg_config}" "${smb2_patch}" "${smb2_record}" "${smb2_library}")
file(STRINGS "${ffmpeg_config}" ffmpeg_flags REGEX "^#define CONFIG_(NETWORK|GPL|NONFREE) ")
if(NOT "#define CONFIG_NETWORK 0" IN_LIST ffmpeg_flags OR
    NOT "#define CONFIG_GPL 0" IN_LIST ffmpeg_flags OR
    NOT "#define CONFIG_NONFREE 0" IN_LIST ffmpeg_flags)
    message(FATAL_ERROR "Network demuxing requires the workspace FFmpeg base without networking, GPL or nonfree code.")
endif()
file(SHA256 "${smb2_patch}" policy_hash)
file(SHA256 "${smb2_library}" library_hash)
file(STRINGS "${smb2_record}" smb2_hashes REGEX "^(client_policy_patch_sha256|soname_sha256)=")
if(NOT "client_policy_patch_sha256=${policy_hash}" IN_LIST smb2_hashes OR
    NOT "soname_sha256=${library_hash}" IN_LIST smb2_hashes)
    message(FATAL_ERROR "Rebuild the selected libsmb2 prefix with the current client-session policy patch.")
endif()

add_library(hyplayer_networkdemux SHARED
    NetworkDemuxer.cpp ReadOnlyAvio.cpp SmbDemuxSource.cpp ../smb/SmbTransport.cpp)
target_compile_features(hyplayer_networkdemux PRIVATE cxx_std_17)
target_compile_options(hyplayer_networkdemux PRIVATE -Wall -Wextra -Werror=unguarded-availability)
target_include_directories(hyplayer_networkdemux SYSTEM BEFORE PRIVATE "${HYP_SMB2_ROOT}/include")
target_include_directories(hyplayer_networkdemux SYSTEM PUBLIC "${ffmpeg_root}/include")
target_link_libraries(hyplayer_networkdemux PRIVATE
    "${ffmpeg_root}/lib/libavformat.so.63"
    "${ffmpeg_root}/lib/libavcodec.so.63"
    "${ffmpeg_root}/lib/libavutil.so.61"
    "${smb2_library}")
target_link_options(hyplayer_networkdemux PRIVATE
    -Wl,-z,defs -Wl,-z,relro,-z,now
    -Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384)
set_target_properties(hyplayer_networkdemux PROPERTIES
    CXX_EXTENSIONS OFF
    INSTALL_RPATH "$ORIGIN"
    BUILD_WITH_INSTALL_RPATH ON)
