#!/usr/bin/env bash
# Static verification of the native third-party artifacts.
#
# Checks ELF machine, SONAME/NEEDED/RUNPATH, LOAD alignment, FFmpeg license and
# network configuration, and writes SHA256/size inventories. This script does
# NOT prove runtime loading on a device; G-E2/G-E3/G-E4 remain OPEN.

set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

prepare_dirs
need_cmd sha256sum
[ -x "${LLVM_READELF}" ] || die "llvm-readelf not found: ${LLVM_READELF}"

OUT_DIR="${PROJECT_ROOT}/docs/evidence/s1-native"
mkdir -p "${OUT_DIR}"
SUMMARY="${OUT_DIR}/verify-summary.txt"
: > "${SUMMARY}"

have_abi() { [ -d "${NATIVE_ROOT}/$1/lib" ]; }

check_ffmpeg_config() {
    local abi="$1" report="$2"
    local src="${SRC_DIR}/ffmpeg-${FFMPEG_VERSION}-${abi}"
    local bi="${NATIVE_ROOT}/${abi}/build-info/ffmpeg"
    local cfg_h="${bi}/config.h"
    local cfg_components="${bi}/config_components.h"
    local cfg_mak="${bi}/config.mak"
    local cfg_log="${bi}/config.log"

    # Build-info copies survive cleanup of _work; fall back to a live build tree.
    if [ ! -f "${cfg_h}" ]; then
        cfg_h="${src}/config.h"
        cfg_components="${src}/config_components.h"
        cfg_mak="${src}/ffbuild/config.mak"
        cfg_log="${src}/ffbuild/config.log"
    fi
    [ -f "${cfg_h}" ] || { echo "FFmpeg config.h missing (build-info and source tree)" >> "${report}"; echo "FFMPEG_CONFIG_${abi}: FAIL (config.h missing)" >> "${SUMMARY}"; return 1; }

    {
        echo "--- FFmpeg ${abi} license/network config (${cfg_h}) ---"
        grep -E '^#define CONFIG_(GPL|NONFREE|NETWORK|VERSION3|LIBX264|LIBX265|LIBVIDSTAB|FREI0R) ' "${cfg_h}" 2>/dev/null || true
        grep -E '^(CONFIG_GPL|CONFIG_NONFREE|CONFIG_NETWORK|CONFIG_VERSION3|CONFIG_LIBX264|CONFIG_LIBX265)=' "${cfg_mak}" 2>/dev/null || true
        grep -E '^#define CONFIG_(GPL|NONFREE|NETWORK) ' "${cfg_components}" 2>/dev/null || true
        grep -E '^License:' "${cfg_log}" 2>/dev/null || true
        echo "configure line (config.mak):"
        grep -E '^FFMPEG_CONFIGURATION=' "${cfg_mak}" 2>/dev/null || true
    } >> "${report}" 2>&1

    local gpl nonfree network
    gpl="$(grep -E '^#define CONFIG_GPL ' "${cfg_h}" 2>/dev/null | awk '{print $3}')"
    nonfree="$(grep -E '^#define CONFIG_NONFREE ' "${cfg_h}" 2>/dev/null | awk '{print $3}')"
    network="$(grep -E '^#define CONFIG_NETWORK ' "${cfg_h}" 2>/dev/null | awk '{print $3}')"
    if [ "${gpl}" = "0" ] && [ "${nonfree}" = "0" ] && [ "${network}" = "0" ]; then
        echo "FFMPEG_CONFIG_${abi}: PASS (CONFIG_GPL=0 CONFIG_NONFREE=0 CONFIG_NETWORK=0)" | tee -a "${SUMMARY}"
    else
        echo "FFMPEG_CONFIG_${abi}: FAIL (GPL=${gpl:-missing} NONFREE=${nonfree:-missing} NETWORK=${network:-missing})" | tee -a "${SUMMARY}"
    fi
}

check_openssl_modules() {
    # OpenSSL builds an optional loadable legacy provider even with no-shared.
    # It has no SONAME and may have a different page alignment, so it is not
    # shipped. If it reappears, scan it and fail on missing SONAME or <16K.
    local abi="$1" report="$2"
    local dir="${NATIVE_ROOT}/${abi}/openssl/lib/ossl-modules"
    local report_file="${OUT_DIR}/ossl-modules-${abi}.txt"
    : > "${report_file}"
    if [ ! -d "${dir}" ]; then
        echo "OSSL_MODULES_${abi}: PASS (not shipped; ossl-modules absent)" | tee -a "${SUMMARY}"
        echo "ossl-modules directory absent for ${abi}" >> "${report_file}"
        return 0
    fi
    local n=0 bad=0 so base soname runpath aligns align_ok a
    while IFS= read -r -d '' so; do
        n=$((n + 1))
        base="$(basename "${so}")"
        soname="$("${LLVM_READELF}" -d "${so}" | awk -F'[][]' '/SONAME/{print $2}')"
        runpath="$("${LLVM_READELF}" -d "${so}" | awk -F'[][]' '/RUNPATH|RPATH/{print $2}')"
        aligns="$("${LLVM_READELF}" -lW "${so}" | awk '/^  LOAD/{print $NF}' | sort -u | paste -sd, -)"
        align_ok="YES(>=0x4000)"
        while IFS= read -r a; do
            [ -n "${a}" ] || continue
            if [ $((a)) -lt 16384 ]; then align_ok="NO"; fi
        done < <("${LLVM_READELF}" -lW "${so}" | awk '/^  LOAD/{print $NF}')
        {
            echo "FILE=${base}"
            echo "  soname=${soname:-<none>}"
            echo "  runpath=${runpath:-<none>}"
            echo "  load_align_unique=${aligns:-<none>} all_load_ge_16k=${align_ok}"
        } >> "${report_file}"
        if [ -z "${soname}" ] || [ "${align_ok}" != "YES(>=0x4000)" ]; then
            bad=$((bad + 1))
            echo "OSSL_MODULE_${abi}_${base}: FAIL (soname=${soname:-<none>} align16k=${align_ok})" >> "${SUMMARY}"
        else
            echo "OSSL_MODULE_${abi}_${base}: PASS" >> "${SUMMARY}"
        fi
    done < <(find "${dir}" -maxdepth 1 -type f -name '*.so*' -print0 | sort -z)
    if [ "${n}" -eq 0 ]; then
        echo "OSSL_MODULES_${abi}: PASS (no loadable modules present)" >> "${SUMMARY}"
    elif [ "${bad}" -ne 0 ]; then
        echo "OSSL_MODULES_${abi}: FAIL (${bad}/${n} modules violate SONAME/16K rule; not shippable)" >> "${SUMMARY}"
    else
        echo "OSSL_MODULES_${abi}: PASS (${n} modules have SONAME and 16K LOAD)" >> "${SUMMARY}"
    fi
}

check_abi() {
    local abi="$1"
    local libdir="${NATIVE_ROOT}/${abi}/lib"
    local report="${OUT_DIR}/elf-${abi}.txt"
    local expected_machine
    case "${abi}" in
        arm64-v8a) expected_machine="AArch64" ;;
        x86_64)    expected_machine="Advanced Micro Devices X86-64" ;;
        *) die "unsupported ABI: ${abi}" ;;
    esac

    : > "${report}"
    {
        echo "# ELF report for ${abi}"
        echo "# generated: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
        echo "# tool: $("${LLVM_READELF}" --version | head -1)"
        echo
    } >> "${report}"

    local found=0 soname_fail=0 runpath_fail=0
    while IFS= read -r -d '' so; do
        found=$((found + 1))
        local base machine soname needed runpath
        base="$(basename "${so}")"
        {
            echo "================ ${base} ================"
            ls -l "${so}"
            echo "---- -h ----"
            "${LLVM_READELF}" -h "${so}" | grep -E 'Class:|Data:|Type:|Machine:|OS/ABI:' || true
            echo "---- -d (SONAME/NEEDED/RUNPATH/RPATH) ----"
            "${LLVM_READELF}" -d "${so}" | grep -E 'SONAME|NEEDED|RUNPATH|RPATH' || true
            echo "---- -lW LOAD alignment ----"
            "${LLVM_READELF}" -lW "${so}" | grep -E '^  LOAD' || true
            echo "---- exported symbols (grep for known GPL codecs) ----"
            "${LLVM_NM}" -D --defined-only "${so}" 2>/dev/null | grep -Ei 'x264_|x265_|libvidstab|frei0r' || echo "(none)"
            echo
        } >> "${report}" 2>&1

        machine="$("${LLVM_READELF}" -h "${so}" | awk -F: '/Machine:/{gsub(/^ +/,"",$2); print $2}')"
        soname="$("${LLVM_READELF}" -d "${so}" | awk -F'[][]' '/SONAME/{print $2}')"
        needed="$("${LLVM_READELF}" -d "${so}" | awk -F'[][]' '/NEEDED/{print $2}' | paste -sd, -)"
        runpath="$("${LLVM_READELF}" -d "${so}" | awk -F'[][]' '/RUNPATH|RPATH/{print $2}' | paste -sd, -)"

        local machine_ok="NO"
        [ "${machine}" = "${expected_machine}" ] && machine_ok="YES"
        local align_ok="YES(>=0x4000)"
        local aligns a
        aligns="$("${LLVM_READELF}" -lW "${so}" | awk '/^  LOAD/{print $NF}' | sort -u | paste -sd, -)"
        while IFS= read -r a; do
            [ -n "${a}" ] || continue
            if [ $((a)) -lt 16384 ]; then align_ok="NO"; fi
        done < <("${LLVM_READELF}" -lW "${so}" | awk '/^  LOAD/{print $NF}')
        {
            echo "FILE=${base}"
            echo "  machine_expected=${expected_machine} machine_actual=${machine} machine_ok=${machine_ok}"
            echo "  soname=${soname:-<none>}"
            echo "  needed=${needed:-<none>}"
            echo "  runpath=${runpath:-<none>}"
            echo "  load_align_unique=${aligns:-<none>} all_load_ge_16k=${align_ok}"
        } >> "${report}"
        echo "${abi} ${base}: machine=${machine} soname=${soname:-<none>} needed=${needed:-<none>} align=${aligns:-?} 16k=${align_ok}" >> "${SUMMARY}"

        if [ "${machine}" != "${expected_machine}" ]; then
            echo "ABI_MACHINE_${abi}_${base}: FAIL" >> "${SUMMARY}"
        fi
        if [ -z "${soname}" ]; then
            soname_fail=$((soname_fail + 1))
            echo "SONAME_${abi}_${base}: FAIL (missing)" >> "${SUMMARY}"
        fi
        if [ -z "${runpath}" ] || [ "${runpath}" != '$ORIGIN' ]; then
            runpath_fail=$((runpath_fail + 1))
            echo "RUNPATH_${abi}_${base}: FAIL (expected \$ORIGIN, got ${runpath:-<none>})" >> "${SUMMARY}"
        fi
    done < <(find "${libdir}" -maxdepth 1 -type f -name '*.so*' -print0 | sort -z)

    if [ "${found}" -eq 0 ]; then
        echo "ABI_${abi}: FAIL (no shared libraries in ${libdir})" | tee -a "${SUMMARY}"
    else
        echo "ABI_${abi}: ${found} shared library files inspected" | tee -a "${SUMMARY}"
    fi
    if [ "${soname_fail}" -eq 0 ]; then
        echo "MAIN_SONAME_${abi}: PASS (${found}/${found} have SONAME)" >> "${SUMMARY}"
    else
        echo "MAIN_SONAME_${abi}: FAIL (${soname_fail}/${found} missing SONAME)" >> "${SUMMARY}"
    fi
    if [ "${runpath_fail}" -eq 0 ]; then
        echo "MAIN_RUNPATH_${abi}: PASS (${found}/${found} RUNPATH=\$ORIGIN)" >> "${SUMMARY}"
    else
        echo "MAIN_RUNPATH_${abi}: FAIL (${runpath_fail}/${found} not \$ORIGIN)" >> "${SUMMARY}"
    fi

    check_ffmpeg_config "${abi}" "${report}"
    check_openssl_modules "${abi}" "${report}"

    # FFmpeg libs must not pull in TLS. libcurl is the only TLS consumer and
    # uses static OpenSSL, so no artifact should NEED libssl/libcrypto.
    local ffmpeg_report="${OUT_DIR}/ffmpeg-${abi}-needed.txt"
    : > "${ffmpeg_report}"
    while IFS= read -r -d '' so; do
        echo "$(basename "${so}"): $("${LLVM_READELF}" -d "${so}" | awk -F'[][]' '/NEEDED/{print $2}' | paste -sd, -)" >> "${ffmpeg_report}"
    done < <(find "${libdir}" -maxdepth 1 -type f -name 'libav*.so*' -print0 | sort -z)
    if grep -Eq 'libssl|libcrypto' "${ffmpeg_report}"; then
        echo "FFMPEG_TLS_DEP_${abi}: FAIL" >> "${SUMMARY}"
    else
        echo "FFMPEG_TLS_DEP_${abi}: PASS (no libssl/libcrypto NEEDED)" >> "${SUMMARY}"
    fi
}

write_inventory() {
    local abi="$1"
    local inv="${NATIVE_ROOT}/${abi}/ARTIFACTS.sha256"
    local sizes="${NATIVE_ROOT}/${abi}/ARTIFACTS.sizes.txt"
    : > "${inv}"
    : > "${sizes}"
    while IFS= read -r -d '' f; do
        local rel size hash
        rel="${f#${NATIVE_ROOT}/${abi}/}"
        size="$(stat -c '%s' "${f}")"
        hash="$(sha256_of "${f}")"
        printf '%s  %s\n' "${hash}" "${rel}" >> "${inv}"
        printf '%10s  %s\n' "${size}" "${rel}" >> "${sizes}"
    done < <(find "${NATIVE_ROOT}/${abi}" -type f \( -name '*.so*' -o -name '*.a' \) ! -path '*/ossl-modules/*' -print0 | sort -z)
    echo "INVENTORY_${abi}: ${inv} (and ${sizes})" >> "${SUMMARY}"
}

check_api_headers() {
    local abi="$1"
    local miss=0
    for h in libavformat/avformat.h libavcodec/avcodec.h libavutil/avutil.h libswresample/swresample.h libswscale/swscale.h curl/curl.h smb2/libsmb2.h openssl/ssl.h; do
        if [ ! -f "${NATIVE_ROOT}/${abi}/include/${h}" ] && [ ! -f "${NATIVE_ROOT}/${abi}/openssl/include/${h}" ]; then
            echo "HEADER_MISSING_${abi}: ${h}" >> "${SUMMARY}"
            miss=$((miss + 1))
        fi
    done
    [ "${miss}" -eq 0 ] && echo "HEADERS_${abi}: PASS" >> "${SUMMARY}"
}

abns="${HYP_ABIS:-${DEFAULT_ABIS}}"
for abi in ${abns}; do
    have_abi "${abi}" || die "missing lib directory for ${abi}: ${NATIVE_ROOT}/${abi}/lib"
    log "verify ${abi}"
    check_abi "${abi}"
    check_api_headers "${abi}"
    write_inventory "${abi}"
done

log "summary written to ${SUMMARY}"
cat "${SUMMARY}"
