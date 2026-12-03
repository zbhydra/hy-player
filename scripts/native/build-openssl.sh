#!/usr/bin/env bash
# Build OpenSSL 3.5.x LTS (static, no apps/tests) for OHOS arm64-v8a/x86_64.
#
# TLS is used by libcurl only; FFmpeg base is built without TLS/network.
# Output: entry/src/main/cpp/thirdparty/<abi>/openssl/{include,lib}

set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

parse_common_build_args "$@"
ABIS="${HYP_ABIS:-${DEFAULT_ABIS}}"

prepare_dirs
check_common_tools
need_cmd perl

if [ "${HYP_OPENSSL_SKIP_FETCH:-0}" != "1" ]; then
    fetch_verified \
        "https://github.com/openssl/openssl/releases/download/openssl-${OPENSSL_VERSION}/openssl-${OPENSSL_VERSION}.tar.gz" \
        "${DOWNLOAD_DIR}/openssl-${OPENSSL_VERSION}.tar.gz" \
        "${OPENSSL_SHA256}"
fi

build_openssl_abi() {
    local abi="$1"
    local target src prefix clog blog
    src="${SRC_DIR}/openssl-${OPENSSL_VERSION}-${abi}"
    prefix="${NATIVE_ROOT}/${abi}/openssl"
    clog="${LOG_DIR}/openssl-${abi}-configure.log"
    blog="${LOG_DIR}/openssl-${abi}-build.log"

    case "${abi}" in
        arm64-v8a) target="linux-aarch64" ;;
        x86_64)    target="linux-x86_64" ;;
        *) die "unsupported ABI: ${abi}" ;;
    esac

    if [ "${HYP_REUSE_BUILD:-0}" = "1" ] && [ -f "${src}/Configure" ]; then
        log "OpenSSL ${OPENSSL_VERSION} / ${abi}: reuse source tree ${src}"
    else
        log "OpenSSL ${OPENSSL_VERSION} / ${abi}: extract source"
        extract_tar "${DOWNLOAD_DIR}/openssl-${OPENSSL_VERSION}.tar.gz" "${src}" z 1
    fi

    log "OpenSSL ${OPENSSL_VERSION} / ${abi}: Configure (${target})"
    (
        cd "${src}"
        export HYP_OHOS_SDK_NATIVE="${SDK_NATIVE_WIN}"
        export CC="$(ohos_cc_for_abi "${abi}")"
        export AR="${OHOS_AR}"
        export RANLIB="${OHOS_RANLIB}"
        export NM="${OHOS_NM}"
        export MAKE="${MAKE_BIN}"
        ./Configure "${target}" \
            --prefix="${prefix}" \
            --openssldir="${prefix}/ssl" \
            --libdir=lib \
            no-shared \
            no-tests \
            no-apps \
            no-docs \
            no-afalgeng \
            -fPIC -O2 -ffunction-sections -fdata-sections
    ) 2>&1 | tee "${clog}"

    log "OpenSSL ${OPENSSL_VERSION} / ${abi}: build with ${JOBS} jobs"
    (
        cd "${src}"
        export HYP_OHOS_SDK_NATIVE="${SDK_NATIVE_WIN}"
        "${MAKE_BIN}" -j"${JOBS}"
        "${MAKE_BIN}" install_sw
    ) 2>&1 | tee "${blog}"

    [ -f "${prefix}/lib/libcrypto.a" ] || die "OpenSSL libcrypto.a missing for ${abi}"
    [ -f "${prefix}/lib/libssl.a" ] || die "OpenSSL libssl.a missing for ${abi}"

    # The optional legacy provider is a loadable module without a SONAME and
    # with the default page alignment. It is not needed for TLS/curl and is not
    # shipped or covered by ARTIFACTS.sha256. Remove it from the install tree;
    # verify-elf.sh flags it if it ever reappears.
    rm -rf "${prefix}/lib/ossl-modules"

    component_record "${abi}" "openssl" "${OPENSSL_VERSION}" "${OPENSSL_SHA256}" \
        "Apache-2.0" \
        "Configure ${target} no-shared no-tests no-apps no-docs no-afalgeng -fPIC -O2 -ffunction-sections -fdata-sections; CC=$(ohos_cc_for_abi "${abi}"); AR=${OHOS_AR}; RANLIB=${OHOS_RANLIB}"

    log "OpenSSL ${OPENSSL_VERSION} / ${abi}: installed to ${prefix}"
}

abns="${ABIS}"
for abi in ${abns}; do
    build_openssl_abi "${abi}"
done

log "OpenSSL build complete"
