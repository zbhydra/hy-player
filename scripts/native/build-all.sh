#!/usr/bin/env bash
# Build all native third-party components for the requested ABI(s).
#
# Order: OpenSSL -> libcurl -> libsmb2 -> FFmpeg(base) -> ELF verification.
# FFmpeg does not depend on the others; the order keeps failures early for the
# TLS stack that libcurl needs.
#
# Usage:
#   C:/tools/msys64/usr/bin/bash.exe scripts/native/build-all.sh
#   HYP_ABIS="arm64-v8a" scripts/native/build-all.sh
#   HYP_JOBS=8 scripts/native/build-all.sh --abi x86_64

set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

SELECTED_ABIS="${HYP_ABIS:-${DEFAULT_ABIS}}"
while [ "$#" -gt 0 ]; do
    case "$1" in
        --abi)
            [ "$#" -ge 2 ] || die "--abi requires a value"
            SELECTED_ABIS="$2"
            shift 2
            ;;
        --abi=*)
            SELECTED_ABIS="${1#--abi=}"
            shift
            ;;
        --jobs|-j)
            [ "$#" -ge 2 ] || die "$1 requires a value"
            JOBS="$2"
            shift 2
            ;;
        --jobs=*)
            JOBS="${1#--jobs=}"
            shift
            ;;
        -h|--help)
            sed -n '2,16p' "$0"
            exit 0
            ;;
        *)
            die "unknown argument: $1"
            ;;
    esac
done
export HYP_ABIS="${SELECTED_ABIS}"
export HYP_JOBS="${JOBS}"

for abi in ${HYP_ABIS}; do
    case "${abi}" in arm64-v8a|x86_64) ;; *) die "unsupported ABI: ${abi}" ;; esac
done

prepare_dirs
check_common_tools
log "ABIs: ${HYP_ABIS}; jobs: ${JOBS}"
log "SDK native: ${SDK_NATIVE_WIN}"
log "work dir: ${WORK_DIR}"
log "output root: ${NATIVE_ROOT}"

"${SCRIPT_DIR}/build-openssl.sh"
"${SCRIPT_DIR}/build-libcurl.sh"
"${SCRIPT_DIR}/build-libsmb2.sh"
"${SCRIPT_DIR}/build-ffmpeg.sh"
"${SCRIPT_DIR}/verify-elf.sh"
