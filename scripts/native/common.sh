#!/usr/bin/env bash
# Shared environment, pins and helpers for HyPlayer native third-party builds.
#
# Run these scripts from MSYS2 bash (C:/tools/msys64/usr/bin/bash.exe) or from
# Git Bash; Git Bash re-execs into MSYS2 automatically because the FFmpeg
# build needs a POSIX host compiler (gcc), perl (OpenSSL) and GNU make.
#
# Required host tools (MSYS2 packages):
#   bash make gcc perl curl tar xz sha256sum
# Optional but expected for x86_64 FFmpeg asm:
#   nasm
#
# Nothing here writes to the SDK.

set -euo pipefail

# --- re-exec into MSYS2 when started from Git Bash -------------------------
if [ -z "${HYP_MSYS_REEXEC:-}" ]; then
    if [ -x /c/tools/msys64/usr/bin/bash.exe ] && ! command -v gcc >/dev/null 2>&1; then
        export HYP_MSYS_REEXEC=1
        exec /c/tools/msys64/usr/bin/bash.exe "$0" "$@"
    fi
fi

export LC_ALL=C

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
NATIVE_ROOT="${PROJECT_ROOT}/entry/src/main/cpp/thirdparty"
WORK_DIR="${HYP_WORK_DIR:-${NATIVE_ROOT}/_work}"
LOCAL_SOURCES_DIR="${NATIVE_ROOT}/sources"
DOWNLOAD_DIR="${WORK_DIR}/downloads"
SRC_DIR="${WORK_DIR}/src"
BUILD_DIR="${WORK_DIR}/build"
LOG_DIR="${HYP_LOG_DIR:-${PROJECT_ROOT}/docs/evidence/s1-native/logs}"
TOOLCHAIN_DIR="${SCRIPT_DIR}/toolchain"

# --- version pins (source of truth for this script set) --------------------
FFMPEG_VERSION="9.0.2"
FFMPEG_SHA256="8c3850283eb25fa026482078a04051e0be17347b09ef81a0849bec15a96e002e"
CURL_VERSION="8.23.0"
CURL_SHA256="8dadd7d2536a314f982ad05a651b713f426bf7d02cc2c76cffb9796f2218e6c5"
LIBSMB2_VERSION="7.0.0"
LIBSMB2_COMMIT="62a861a043fadb69ee375464efb17e94099f8f76"
LIBSMB2_SHA256="b5a55dd1597f1de81f927015cf4cb865fe58ea48d80a0a6006f74c94eb915e29"
LIBSMB2_SONAME="libsmb2.so.7"
OPENSSL_VERSION="3.5.9"
OPENSSL_SHA256="603f5602e2eef00d77fbd429d34dcd5822bb301757a1bc9cdb24c670f1eb859a"

DEFAULT_ABIS="arm64-v8a x86_64"
JOBS="${HYP_JOBS:-$(nproc 2>/dev/null || echo 4)}"

# --- toolchain discovery ---------------------------------------------------
_sdk_candidate=""
if [ -n "${HYP_OHOS_SDK_NATIVE:-}" ]; then
    _sdk_candidate="${HYP_OHOS_SDK_NATIVE}"
elif [ -n "${DEVECO_SDK_HOME:-}" ]; then
    _dev_home="$(cygpath -u "${DEVECO_SDK_HOME}" 2>/dev/null || printf '%s' "${DEVECO_SDK_HOME}")"
    _sdk_candidate="${_dev_home}/default/openharmony/native"
elif [ -d "/e/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/native" ]; then
    _sdk_candidate="/e/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/native"
fi

[ -n "${_sdk_candidate}" ] || {
    echo "ERROR: OHOS native SDK not found. Set HYP_OHOS_SDK_NATIVE or DEVECO_SDK_HOME." >&2
    exit 1
}
SDK_NATIVE="$(cd "${_sdk_candidate}" && pwd)"
SDK_NATIVE_WIN="$(cygpath -m "${SDK_NATIVE}" 2>/dev/null || printf '%s' "${SDK_NATIVE}")"
export HYP_OHOS_SDK_NATIVE="${SDK_NATIVE_WIN}"

LLVM_BIN="${SDK_NATIVE}/llvm/bin"
CLANG="${LLVM_BIN}/clang.exe"
LLVM_AR="${LLVM_BIN}/llvm-ar.exe"
LLVM_RANLIB="${LLVM_BIN}/llvm-ranlib.exe"
LLVM_STRIP="${LLVM_BIN}/llvm-strip.exe"
MAKE_BIN="/usr/bin/make"
LLVM_READELF="${LLVM_BIN}/llvm-readelf.exe"
LLVM_NM="${LLVM_BIN}/llvm-nm.exe"
SDK_CMAKE="${SDK_NATIVE}/build-tools/cmake/bin/cmake.exe"
SDK_NINJA="${SDK_NATIVE}/build-tools/cmake/bin/ninja.exe"
OHOS_TOOLCHAIN_FILE="${SDK_NATIVE}/build/cmake/ohos.toolchain.cmake"

export PATH="/usr/bin:${LLVM_BIN}:${SDK_NATIVE}/build-tools/cmake/bin:${PATH}"
if [ -d /c/ProgramData/chocolatey/bin ]; then
    export PATH="${PATH}:/c/ProgramData/chocolatey/bin"
fi
# Use a project-local temp directory with a forward-slash Windows path. This
# works for MSYS2 shell tools (mktemp) and for the native Windows clang.exe,
# and avoids FFmpeg configure mangling backslash Windows TMP paths.
# No-space wrappers for llvm tools: SDK paths contain spaces and some build
# systems (OpenSSL's generated Makefile) do not quote $(AR)/$(RANLIB).
OHOS_AR="${TOOLCHAIN_DIR}/ohos-ar.sh"
OHOS_RANLIB="${TOOLCHAIN_DIR}/ohos-ranlib.sh"
OHOS_STRIP="${TOOLCHAIN_DIR}/ohos-strip.sh"
OHOS_NM="${TOOLCHAIN_DIR}/ohos-nm.sh"

WORK_TMP="${WORK_DIR}/tmp"
mkdir -p "${WORK_TMP}"
HYP_TMPDIR_WIN="$(cygpath -m "${WORK_TMP}" 2>/dev/null || printf '%s' "${WORK_TMP}")"
export TMPDIR="${HYP_TMPDIR_WIN}"
export TMP="${HYP_TMPDIR_WIN}"

# --- helpers ---------------------------------------------------------------
log()  { printf '==> %s\n' "$*"; }
warn() { printf 'WARN: %s\n' "$*" >&2; }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

need_cmd() {
    command -v "$1" >/dev/null 2>&1 || die "required command not found: $1"
}

sha256_of() {
    sha256sum "$1" | awk '{print $1}'
}

fetch_verified() {
    local url="$1" out="$2" want="$3"
    mkdir -p "$(dirname "${out}")"
    if [ -f "${out}" ] && [ "$(sha256_of "${out}")" = "${want}" ]; then
        log "reuse verified source: $(basename "${out}")"
        return 0
    fi
    # Offline/reproducible path: use the pinned tarball kept in thirdparty/sources.
    local local_src="${LOCAL_SOURCES_DIR}/$(basename "${out}")"
    if [ -f "${local_src}" ] && [ "$(sha256_of "${local_src}")" = "${want}" ]; then
        cp -f "${local_src}" "${out}"
        log "reuse pinned local source: ${local_src}"
        return 0
    fi
    log "download ${url}"
    curl -fL --retry 3 --connect-timeout 30 --max-time 900 -o "${out}.part" "${url}" \
        || die "download failed: ${url}"
    local got
    got="$(sha256_of "${out}.part")"
    if [ "${got}" != "${want}" ]; then
        rm -f "${out}.part"
        die "SHA256 mismatch for ${url}: got ${got}, expected ${want}"
    fi
    mv "${out}.part" "${out}"
}

extract_tar() {
    local archive="$1" dest="$2" compression="$3" strip="$4"
    rm -rf "${dest}"
    mkdir -p "${dest}"
    log "extract $(basename "${archive}") -> ${dest}"
    tar -x"${compression}"f "${archive}" -C "${dest}" --strip-components="${strip}"
}

parse_common_build_args() {
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --abi)
                [ "$#" -ge 2 ] || die "--abi requires a value"
                HYP_ABIS="$2"; shift 2 ;;
            --abi=*)
                HYP_ABIS="${1#--abi=}"; shift ;;
            --jobs|-j)
                [ "$#" -ge 2 ] || die "$1 requires a value"
                HYP_JOBS="$2"; shift 2 ;;
            --jobs=*)
                HYP_JOBS="${1#--jobs=}"; shift ;;
            --reuse)
                HYP_REUSE_BUILD=1; shift ;;
            -h|--help)
                printf 'usage: %s [--abi arm64-v8a|x86_64] [--jobs N] [--reuse]
' "$(basename "$0")"
                exit 0 ;;
            *)
                die "unknown argument: $1" ;;
        esac
    done
    export HYP_ABIS HYP_JOBS HYP_REUSE_BUILD
    JOBS="${HYP_JOBS:-${JOBS}}"
}

abi_triple() {
    case "$1" in
        arm64-v8a) printf 'aarch64-linux-ohos\n' ;;
        x86_64)    printf 'x86_64-linux-ohos\n' ;;
        *) die "unsupported ABI: $1" ;;
    esac
}

abi_arch() {
    case "$1" in
        arm64-v8a) printf 'aarch64\n' ;;
        x86_64)    printf 'x86_64\n' ;;
        *) die "unsupported ABI: $1" ;;
    esac
}

abi_cpu() {
    case "$1" in
        arm64-v8a) printf 'armv8-a\n' ;;
        x86_64)    printf 'x86-64\n' ;;
        *) die "unsupported ABI: $1" ;;
    esac
}

ohos_cc_for_abi() {
    case "$1" in
        arm64-v8a) printf '%s\n' "${TOOLCHAIN_DIR}/ohos-clang-arm64.sh" ;;
        x86_64)    printf '%s\n' "${TOOLCHAIN_DIR}/ohos-clang-x86_64.sh" ;;
        *) die "unsupported ABI: $1" ;;
    esac
}

common_ldflags() {
    # $ORIGIN is resolved at run time by the OHOS loader; support is recorded,
    # not assumed. Page-size flags are an attempt; readelf evidence decides.
    printf '%s\n' "-fuse-ld=lld --rtlib=compiler-rt -Wl,--gc-sections -Wl,-z,relro,-z,now -Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384 -Wl,--enable-new-dtags -Wl,--exclude-libs,ALL"
}

prepare_dirs() {
    mkdir -p "${DOWNLOAD_DIR}" "${SRC_DIR}" "${BUILD_DIR}" "${LOG_DIR}"
}

check_common_tools() {
    need_cmd gcc
    [ -x "${MAKE_BIN}" ] || die "GNU make not found at ${MAKE_BIN} (MSYS2 package: make)"
    need_cmd perl
    need_cmd curl
    need_cmd sha256sum
    need_cmd tar
    [ -x "${CLANG}" ] || die "clang not found: ${CLANG}"
    [ -f "${OHOS_TOOLCHAIN_FILE}" ] || die "OHOS CMake toolchain not found: ${OHOS_TOOLCHAIN_FILE}"
    [ -x "${LLVM_AR}" ] || die "llvm-ar not found: ${LLVM_AR}"
}

materialize_sonames() {
    # Replace SONAME symlinks (libfoo.so.N) with real files so the HAP always
    # contains the DT_SONAME-named object. Linker-only names (libfoo.so) are
    # removed by prune_linker_names.
    local dir="$1" link name target tmp
    for link in "${dir}"/*.so*; do
        [ -L "${link}" ] || continue
        name="$(basename "${link}")"
        case "${name}" in
            *.so) continue ;;
            *.so.[0-9]*) ;;
            *) continue ;;
        esac
        target="$(readlink -f "${link}" 2>/dev/null || true)"
        [ -n "${target}" ] && [ -f "${target}" ] || continue
        tmp="${link}.hyp-tmp"
        cp -f "${target}" "${tmp}"
        mv -f "${tmp}" "${link}"
        log "materialized SONAME $(basename "${link}") from $(basename "${target}")"
    done
}

prune_linker_names() {
    # MSYS2 may emulate symlinks as full copies. Remove the unversioned linker
    # name only when an identical versioned file exists; the SONAME-named file
    # stays. This avoids shipping duplicate copies in the HAP.
    local dir="$1"; shift
    local name h dup f
    for name in "$@"; do
        [ -f "${dir}/${name}" ] || continue
        h="$(sha256_of "${dir}/${name}")"
        dup=""
        for f in "${dir}/${name}".*; do
            [ -f "${f}" ] || continue
            if [ "$(sha256_of "${f}")" = "${h}" ]; then dup="${f}"; break; fi
        done
        if [ -n "${dup}" ]; then
            log "remove duplicate linker name $(basename "${name}") (same bytes as $(basename "${dup}"))"
            rm -f "${dir}/${name}"
        fi
    done
}

component_record() {
    local abi="$1" name="$2" version="$3" source_sha="$4" license="$5" config="$6"
    local out="${NATIVE_ROOT}/${abi}/build-info/${name}.txt"
    mkdir -p "$(dirname "${out}")"
    {
        echo "component=${name}"
        echo "version=${version}"
        echo "source_sha256=${source_sha}"
        echo "license=${license}"
        echo "abi=${abi}"
        echo "built_at_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
        echo "sdk_native=${SDK_NATIVE_WIN}"
        echo "sdk_metadata=$(sed -n 's/.*\"version\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p' "${SDK_NATIVE}/oh-uni-package.json" | head -1)"
        echo "clang=$("${CLANG}" --version 2>/dev/null | head -1)"
        echo "host_cc=$(gcc --version 2>/dev/null | head -1)"
        echo "configure_or_cmake=${config}"
    } > "${out}"
}
