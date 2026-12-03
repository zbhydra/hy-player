cmake_minimum_required(VERSION 3.13)
project(hyplayer_smb CXX)

set(HYP_SMB2_ROOT "" CACHE PATH "Installed ABI prefix with the libsmb2 client-session policy patch")
set(smb2_library "${HYP_SMB2_ROOT}/lib/libsmb2.so.7")
set(smb2_record "${HYP_SMB2_ROOT}/build-info/libsmb2.txt")
if(NOT EXISTS "${HYP_SMB2_ROOT}/include/smb2/libsmb2.h" OR
   NOT EXISTS "${smb2_library}" OR NOT EXISTS "${smb2_record}")
    message(FATAL_ERROR "Set HYP_SMB2_ROOT to the ABI prefix built with the client-session policy patch.")
endif()
get_filename_component(smb2_patch
    "${CMAKE_CURRENT_SOURCE_DIR}/../../../../../scripts/native/patches/libsmb2-client-session.patch" ABSOLUTE)
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS
    "${smb2_patch}" "${smb2_record}" "${smb2_library}")
file(SHA256 "${smb2_patch}" policy_hash)
file(SHA256 "${smb2_library}" library_hash)
file(STRINGS "${smb2_record}" smb2_hashes REGEX "^(client_policy_patch_sha256|soname_sha256)=")
if(NOT "client_policy_patch_sha256=${policy_hash}" IN_LIST smb2_hashes OR
   NOT "soname_sha256=${library_hash}" IN_LIST smb2_hashes)
    message(FATAL_ERROR "Rebuild the selected libsmb2 prefix with the current client-session policy patch.")
endif()

add_library(hyplayer_smb SHARED SmbTransport.cpp SmbNapi.cpp)
target_compile_features(hyplayer_smb PRIVATE cxx_std_17)
target_compile_options(hyplayer_smb PRIVATE -Wall -Wextra -Werror=unguarded-availability -fvisibility=hidden)
target_include_directories(hyplayer_smb SYSTEM PRIVATE "${HYP_SMB2_ROOT}/include")
target_link_libraries(hyplayer_smb PRIVATE "${smb2_library}" libace_napi.z.so)
target_link_options(hyplayer_smb PRIVATE
    -Wl,-z,defs -Wl,-z,relro,-z,now
    -Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384)
set_target_properties(hyplayer_smb PROPERTIES
    CXX_EXTENSIONS OFF
    INSTALL_RPATH "$ORIGIN"
    BUILD_WITH_INSTALL_RPATH ON)
