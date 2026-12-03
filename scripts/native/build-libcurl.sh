#!/usr/bin/env bash
# Build libcurl 8.23.0 (shared, HTTP/HTTPS only) for OHOS arm64-v8a/x86_64.
#
# TLS: OpenSSL 3.5.9 static archives are linked into libcurl. FFmpeg does not
# link OpenSSL. Run build-openssl.sh first.
# Output: entry/src/main/cpp/thirdparty/<abi>/{include,lib}

set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

parse_common_build_args "$@"
ABIS="${HYP_ABIS:-${DEFAULT_ABIS}}"

prepare_dirs
check_common_tools

if [ "${HYP_CURL_SKIP_FETCH:-0}" != "1" ]; then
    fetch_verified \
        "https://curl.se/download/curl-${CURL_VERSION}.tar.xz" \
        "${DOWNLOAD_DIR}/curl-${CURL_VERSION}.tar.xz" \
        "${CURL_SHA256}"
fi

build_curl_abi() {
    local abi="$1"
    local src build prefix ssl_prefix clog blog
    src="${SRC_DIR}/curl-${CURL_VERSION}-${abi}"
    build="${BUILD_DIR}/curl-${abi}"
    prefix="${NATIVE_ROOT}/${abi}"
    ssl_prefix="${NATIVE_ROOT}/${abi}/openssl"
    clog="${LOG_DIR}/curl-${abi}-cmake.log"
    blog="${LOG_DIR}/curl-${abi}-build.log"

    [ -f "${ssl_prefix}/lib/libssl.a" ] || \
        die "OpenSSL static libs not found for ${abi}; run build-openssl.sh first"
    [ -f "${ssl_prefix}/lib/libcrypto.a" ] || \
        die "OpenSSL libcrypto.a not found for ${abi}; run build-openssl.sh first"

    log "libcurl ${CURL_VERSION} / ${abi}: extract source"
    extract_tar "${DOWNLOAD_DIR}/curl-${CURL_VERSION}.tar.xz" "${src}" J 1
    rm -rf "${build}"

    local ldflags
    ldflags="$(common_ldflags)"

    log "libcurl ${CURL_VERSION} / ${abi}: CMake configure"
    (
        "${SDK_CMAKE}" -S "${src}" -B "${build}" -G Ninja \
            -DCMAKE_MAKE_PROGRAM="${SDK_NINJA}" \
            -DCMAKE_TOOLCHAIN_FILE="${OHOS_TOOLCHAIN_FILE}" \
            -DOHOS_ARCH="${abi}" \
            -DOHOS_STL=c++_shared \
            -DOHOS_COMPATIBLE_SDK_VERSION=20 \
            -DCMAKE_BUILD_TYPE=Release \
            -DCMAKE_INSTALL_PREFIX="${prefix}" \
            -DCMAKE_INSTALL_LIBDIR=lib \
            -DCMAKE_BUILD_WITH_INSTALL_RPATH=ON \
            -DCMAKE_INSTALL_RPATH=\$ORIGIN \
            -DCMAKE_SHARED_LINKER_FLAGS="${ldflags}" \
            -DBUILD_SHARED_LIBS=ON \
            -DBUILD_STATIC_LIBS=OFF \
            -DBUILD_CURL_EXE=OFF \
            -DBUILD_TESTING=OFF \
            -DCURL_USE_OPENSSL=ON \
            -DOPENSSL_USE_STATIC_LIBS=TRUE \
            -DOPENSSL_INCLUDE_DIR="${ssl_prefix}/include" \
            -DOPENSSL_SSL_LIBRARY="${ssl_prefix}/lib/libssl.a" \
            -DOPENSSL_CRYPTO_LIBRARY="${ssl_prefix}/lib/libcrypto.a" \
            -DCURL_USE_LIBPSL=OFF \
            -DCURL_USE_LIBSSH2=OFF \
            -DUSE_NGHTTP2=OFF \
            -DUSE_NGTCP2=OFF \
            -DUSE_QUICHE=OFF \
            -DUSE_MSH3=OFF \
            -DENABLE_ARES=OFF \
            -DCURL_ZLIB=OFF \
            -DCURL_BROTLI=OFF \
            -DCURL_ZSTD=OFF \
            -DCURL_DISABLE_NETRC=ON \
            -DCURL_DISABLE_FTP=ON \
            -DCURL_DISABLE_FILE=ON \
            -DCURL_DISABLE_LDAP=ON \
            -DCURL_DISABLE_LDAPS=ON \
            -DCURL_DISABLE_TELNET=ON \
            -DCURL_DISABLE_TFTP=ON \
            -DCURL_DISABLE_MQTT=ON \
            -DCURL_DISABLE_WEBSOCKETS=ON \
            -DCURL_DISABLE_RTSP=ON \
            -DCURL_DISABLE_DICT=ON \
            -DCURL_DISABLE_GOPHER=ON \
            -DCURL_DISABLE_IMAP=ON \
            -DCURL_DISABLE_POP3=ON \
            -DCURL_DISABLE_SMTP=ON
    ) 2>&1 | tee "${clog}"

    log "libcurl ${CURL_VERSION} / ${abi}: build with ${JOBS} jobs"
    (
        "${SDK_CMAKE}" --build "${build}" --target install -- -j"${JOBS}"
    ) 2>&1 | tee "${blog}"

    [ -f "${prefix}/lib/libcurl.so" ] || die "libcurl.so missing for ${abi}"

    materialize_sonames "${prefix}/lib"
    prune_linker_names "${prefix}/lib" libcurl.so

    component_record "${abi}" "libcurl" "${CURL_VERSION}" "${CURL_SHA256}" \
        "curl (MIT-style)" \
        "CMake + OHOS toolchain; BUILD_SHARED_LIBS=ON; CURL_USE_OPENSSL=ON with static OpenSSL ${OPENSSL_VERSION}; HTTP/HTTPS only (FTP/FILE/LDAP/TELNET/TFTP/MQTT/WEBSOCKETS/RTSP/DICT/GOPHER/IMAP/POP3/SMTP disabled); netrc disabled; zlib/brotli/zstd/nghttp2/ssh disabled; shared linker flags='${ldflags}'"

    log "libcurl ${CURL_VERSION} / ${abi}: installed to ${prefix}"
}

abns="${ABIS}"
for abi in ${abns}; do
    build_curl_abi "${abi}"
done

log "libcurl build complete"
