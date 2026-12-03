#!/usr/bin/env bash
# Build FFmpeg 9.0.2 base (LGPL only, no network) for OHOS arm64-v8a/x86_64.
#
# Output: entry/src/main/cpp/thirdparty/<abi>/{include,lib}
# Logs:   docs/evidence/s1-native/logs/ffmpeg-<abi>-{configure,build}.log
#
# The base variant intentionally does not enable any network protocol and does
# not register OHCodec inside FFmpeg. It provides demux/parse/bsf/soft-decode
# only; hardware decode is a direct OHCodec path implemented elsewhere.

set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

parse_common_build_args "$@"
ABIS="${HYP_ABIS:-${DEFAULT_ABIS}}"

prepare_dirs
check_common_tools

if [ "${HYP_FFMPEG_SKIP_FETCH:-0}" != "1" ]; then
    fetch_verified \
        "https://ffmpeg.org/releases/ffmpeg-${FFMPEG_VERSION}.tar.xz" \
        "${DOWNLOAD_DIR}/ffmpeg-${FFMPEG_VERSION}.tar.xz" \
        "${FFMPEG_SHA256}"
fi

# Component allowlist. Keep this in sync with docs/research/12-build-native.md
# (K-37). PGS/VobSub decoders are built but remain behind G-T3 (OPEN).
FFMPEG_DEMUXERS="mov,matroska,avi,asf,flv,mpegps,mpegts,sup,vobsub,ogg,wav,flac,mp3,aac"
FFMPEG_PARSERS="h264,hevc,mpeg4video,mpegvideo,aac,ac3,dca,flac,opus,vorbis,mpegaudio"
FFMPEG_BSFS="h264_mp4toannexb,hevc_mp4toannexb,aac_adtstoasc"
FFMPEG_DECODERS="h264,hevc,mpeg4,mpeg2video,vc1,wmv3,rv40,aac,ac3,eac3,dca,flac,opus,vorbis,mp3,pcm_s16le,pcm_s24le,pcm_s32le,pcm_f32le,pcm_alaw,pcm_mulaw,pgssub,dvdsub"
FFMPEG_PROTOCOLS="file,pipe"

build_ffmpeg_abi() {
    local abi="$1"
    local arch cpu triple cc src prefix clog blog
    arch="$(abi_arch "${abi}")"
    cpu="$(abi_cpu "${abi}")"
    triple="$(abi_triple "${abi}")"
    cc="$(ohos_cc_for_abi "${abi}")"
    src="${SRC_DIR}/ffmpeg-${FFMPEG_VERSION}-${abi}"
    prefix="${NATIVE_ROOT}/${abi}"
    clog="${LOG_DIR}/ffmpeg-${abi}-configure.log"
    blog="${LOG_DIR}/ffmpeg-${abi}-build.log"

    log "FFmpeg ${FFMPEG_VERSION} / ${abi}: extract source"
    extract_tar "${DOWNLOAD_DIR}/ffmpeg-${FFMPEG_VERSION}.tar.xz" "${src}" J 1

    local extra_cflags="-O2 -fPIC -ffunction-sections -fdata-sections"
    local extra_ldflags
    extra_ldflags="$(common_ldflags)"
    local asm_flags=()
    if [ "${HYP_FFMPEG_DISABLE_ASM:-0}" = "1" ]; then
        asm_flags+=(--disable-asm)
    elif [ "${abi}" = "x86_64" ]; then
        asm_flags+=(--x86asmexe=nasm)
    fi

    log "FFmpeg ${FFMPEG_VERSION} / ${abi}: configure"
    (
        cd "${src}"
        export HYP_OHOS_SDK_NATIVE="${SDK_NATIVE_WIN}"
        ./configure \
            --prefix="${prefix}" \
            --target-os=linux \
            --host-os=linux \
            --arch="${arch}" \
            --cpu="${cpu}" \
            --enable-cross-compile \
            --enable-pic \
            --enable-shared \
            --disable-static \
            --cc="${cc}" \
            --ar="${OHOS_AR}" \
            --ranlib="${OHOS_RANLIB}" \
            --strip="${OHOS_STRIP}" \
            --disable-gpl \
            --disable-nonfree \
            --disable-autodetect \
            --disable-network \
            --disable-everything \
            --enable-zlib \
            --enable-demuxer="${FFMPEG_DEMUXERS}" \
            --enable-parser="${FFMPEG_PARSERS}" \
            --enable-bsf="${FFMPEG_BSFS}" \
            --enable-decoder="${FFMPEG_DECODERS}" \
            --enable-protocol="${FFMPEG_PROTOCOLS}" \
            --disable-programs \
            --disable-doc \
            --disable-debug \
            --disable-avdevice \
            --disable-avfilter \
            --disable-hardcoded-tables \
            --extra-cflags="${extra_cflags}" \
            --extra-ldflags="${extra_ldflags}" \
            "${asm_flags[@]}"
    ) 2>&1 | tee "${clog}"

    # FFmpeg's link rule uses nested $(call ...), which expands variables twice.
    # Four dollars become one literal dollar after both make expansions; the
    # single quotes then stop the shell from expanding $ORIGIN.
    (
        cd "${src}"
        if ! grep -q 'HYP_RPATH_APPENDED' ffbuild/config.mak; then
            {
                printf '\n# HYP_RPATH_APPENDED\n'
                printf "LDFLAGS += -Wl,-rpath,'\$\$\$\$ORIGIN' -Wl,--enable-new-dtags\n"
            } >> ffbuild/config.mak
        fi
    )

    log "FFmpeg ${FFMPEG_VERSION} / ${abi}: build with ${JOBS} jobs"
    (
        cd "${src}"
        export HYP_OHOS_SDK_NATIVE="${SDK_NATIVE_WIN}"
        "${MAKE_BIN}" -j"${JOBS}"
        "${MAKE_BIN}" install
    ) 2>&1 | tee "${blog}"

    materialize_sonames "${prefix}/lib"
    prune_linker_names "${prefix}/lib" libavcodec.so libavformat.so libavutil.so libswresample.so libswscale.so

    component_record "${abi}" "ffmpeg" "${FFMPEG_VERSION}" "${FFMPEG_SHA256}" \
        "LGPL-2.1-or-later (--disable-gpl --disable-nonfree)" \
        "--target-os=linux --arch=${arch} --cpu=${cpu} --enable-cross-compile --enable-shared --disable-static --disable-gpl --disable-nonfree --disable-autodetect --disable-network --disable-everything --enable-zlib --enable-demuxer=${FFMPEG_DEMUXERS} --enable-parser=${FFMPEG_PARSERS} --enable-bsf=${FFMPEG_BSFS} --enable-decoder=${FFMPEG_DECODERS} --enable-protocol=${FFMPEG_PROTOCOLS} --disable-programs --disable-doc --disable-debug --disable-avdevice --disable-avfilter --disable-hardcoded-tables --extra-cflags='${extra_cflags}' --extra-ldflags='${extra_ldflags}' --cc=${cc}"

    log "FFmpeg ${FFMPEG_VERSION} / ${abi}: installed to ${prefix}"
}

abns="${ABIS}"
for abi in ${abns}; do
    build_ffmpeg_abi "${abi}"
done

log "FFmpeg build complete"
