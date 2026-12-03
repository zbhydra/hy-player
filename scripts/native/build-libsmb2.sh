#!/usr/bin/env bash
# Build the pinned libsmb2 release for OHOS arm64-v8a/x86_64.
#
# Application enablement requires G-E2 acceptance.
# Output: entry/src/main/cpp/thirdparty/<abi>/{include,lib}

set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

parse_common_build_args "$@"
ABIS="${HYP_ABIS:-${DEFAULT_ABIS}}"

prepare_dirs
check_common_tools
[ -x "${LLVM_READELF}" ] || die "llvm-readelf not found: ${LLVM_READELF}"

source_url="https://github.com/sahlberg/libsmb2/archive/${LIBSMB2_COMMIT}.tar.gz"
archive="${DOWNLOAD_DIR}/libsmb2-${LIBSMB2_VERSION}-${LIBSMB2_COMMIT}.tar.gz"
client_policy_patch=""
if [ "${HYP_LIBSMB2_CLIENT_POLICY:-0}" = "1" ]; then
    need_cmd git
    client_policy_patch="${SCRIPT_DIR}/patches/libsmb2-client-session.patch"
fi
if [ "${HYP_LIBSMB2_SKIP_FETCH:-0}" = "1" ]; then
    [ -f "${archive}" ] || die "Pinned libsmb2 archive missing at ${archive}. Run without HYP_LIBSMB2_SKIP_FETCH to restore it."
    [ "$(sha256_of "${archive}")" = "${LIBSMB2_SHA256}" ] || \
        die "libsmb2 archive at ${archive} failed SHA-256 verification. Run without HYP_LIBSMB2_SKIP_FETCH to restore it."
else
    fetch_verified "${source_url}" "${archive}" "${LIBSMB2_SHA256}"
fi

build_smb2_abi() {
    local abi="$1"
    local src build prefix clog blog
    abi_triple "${abi}" >/dev/null
    src="${SRC_DIR}/libsmb2-${LIBSMB2_COMMIT}-${abi}"
    build="${BUILD_DIR}/libsmb2-${abi}"
    prefix="${NATIVE_ROOT}/${abi}"
    clog="${LOG_DIR}/libsmb2-${abi}-cmake.log"
    blog="${LOG_DIR}/libsmb2-${abi}-build.log"

    log "libsmb2 ${LIBSMB2_VERSION} (${LIBSMB2_COMMIT:0:7}) / ${abi}: extract source"
    extract_tar "${archive}" "${src}" z 1
    if [ -n "${client_policy_patch}" ]; then
        git -C "${src}" apply "$(cygpath -m "${client_policy_patch}")"
    fi
    rm -rf "${build}"

    local ldflags
    ldflags="$(common_ldflags)"
    local cmake_options=(
        -DBUILD_SHARED_LIBS=ON
        -DENABLE_EXAMPLES=OFF
        -DENABLE_UTILS=OFF
        -DENABLE_LIBKRB5=OFF
        -DENABLE_GSSAPI=OFF
        -DENABLE_LIBDCERPC=OFF
        -DENABLE_OPENSSL=OFF
    )

    log "libsmb2 ${LIBSMB2_VERSION} / ${abi}: CMake configure"
    (
        "${SDK_CMAKE}" -S "${src}" -B "${build}" -G Ninja \
            -DCMAKE_MAKE_PROGRAM="${SDK_NINJA}" \
            -DCMAKE_TOOLCHAIN_FILE="${OHOS_TOOLCHAIN_FILE}" \
            -DOHOS_ARCH="${abi}" \
            -DOHOS_STL=c++_shared \
            -DOHOS_COMPATIBLE_SDK_VERSION=20 \
            -DCMAKE_BUILD_TYPE=Release \
            -DCMAKE_INSTALL_PREFIX="${prefix}" \
            -DCMAKE_BUILD_WITH_INSTALL_RPATH=ON \
            -DCMAKE_INSTALL_RPATH=\$ORIGIN \
            -DCMAKE_SHARED_LINKER_FLAGS="${ldflags}" \
            "${cmake_options[@]}"
    ) 2>&1 | tee "${clog}"

    local cmake_version
    cmake_version="$(sed -n 's/^CMAKE_PROJECT_VERSION:STATIC=\([^[:space:]]*\).*/\1/p' "${build}/CMakeCache.txt")"
    [ "${cmake_version}" = "${LIBSMB2_VERSION}" ] || \
        die "libsmb2 CMake configured version '${cmake_version}' for ${abi}, expected ${LIBSMB2_VERSION}."

    log "libsmb2 ${LIBSMB2_VERSION} / ${abi}: build with ${JOBS} jobs"
    (
        "${SDK_CMAKE}" --build "${build}" --target install -- -j"${JOBS}"
    ) 2>&1 | tee "${blog}"

    local soname_file elf_soname
    soname_file="${prefix}/lib/${LIBSMB2_SONAME}"
    [ -f "${soname_file}" ] || die "libsmb2 SONAME file missing at ${soname_file}"
    elf_soname="$("${LLVM_READELF}" -d "${soname_file}" | awk -F'[][]' '/\(SONAME\)/ {print $2}')"
    [ "${elf_soname}" = "${LIBSMB2_SONAME}" ] || \
        die "libsmb2 file ${soname_file} declares SONAME '${elf_soname}', expected ${LIBSMB2_SONAME}."

    if [ -L "${soname_file}" ]; then
        cp -fL "${soname_file}" "${soname_file}.hyp-tmp"
        mv -f "${soname_file}.hyp-tmp" "${soname_file}"
    fi
    prune_linker_names "${prefix}/lib" libsmb2.so

    local library name
    for library in "${prefix}/lib"/libsmb2.so.*; do
        name="${library##*/}"
        [[ "${name}" =~ ^libsmb2\.so\.[0-9]+(\.[0-9]+)*$ ]] || continue
        case "${name}" in
            "${LIBSMB2_SONAME}"|"libsmb2.so.${cmake_version}") continue ;;
        esac
        rm -f -- "${library}" || die "Could not remove the obsolete libsmb2 library at ${library}. Check its permissions and file type."
        log "removed obsolete libsmb2 library ${library}"
    done

    component_record "${abi}" "libsmb2" "${LIBSMB2_VERSION}" "${LIBSMB2_SHA256}" \
        "LGPL-2.1-or-later" \
        "CMake + OHOS toolchain; ${cmake_options[*]}; shared linker flags='${ldflags}'"
    {
        echo "upstream_release=${LIBSMB2_VERSION}"
        echo "upstream_tag=libsmb2-${LIBSMB2_VERSION}"
        echo "source_commit=${LIBSMB2_COMMIT}"
        echo "source_url=${source_url}"
        echo "cmake_project_version=${cmake_version}"
        echo "soname=${elf_soname}"
        echo "soname_sha256=$(sha256_of "${soname_file}")"
        if [ -n "${client_policy_patch}" ]; then
            echo "client_policy_patch_sha256=$(sha256_of "${client_policy_patch}")"
        fi
    } >> "${NATIVE_ROOT}/${abi}/build-info/libsmb2.txt"

    log "libsmb2 ${LIBSMB2_VERSION} / ${abi}: installed to ${prefix}"
}

for abi in ${ABIS}; do
    build_smb2_abi "${abi}"
done

log "libsmb2 build complete"
