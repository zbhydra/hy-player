#!/usr/bin/env bash
# Configure the current Git Bash session for HyPlayer HarmonyOS builds.
#
# Usage:
#   . scripts/env.sh          # from the project root
#   source scripts/env.sh
#
# Sets DEVECO_SDK_HOME, NODE_HOME, JAVA_HOME and MSYS2_HOME, then prepends the
# DevEco Studio tool directories (node, java, hvigor, ohpm, hdc, native
# cmake/ninja, native llvm) plus make/nasm to PATH. MSYS2's usr/bin is appended
# at the END of PATH so pacman is available without shadowing make/nasm.
#
# Changes apply to the current shell only. No machine-level or user-level
# environment variable is modified, and no password/certificate material
# is written.
#
# DEVECO_HOME / MSYS2_HOME may be set before sourcing to override the default
# install directories. MSYS2_HOME defaults to C:\tools\msys64 (Chocolatey
# location) or C:\msys64 if present. Set HY_ENV_QUIET=1 to suppress the summary.

# shellcheck shell=bash

# Snapshot previous values so a failed validation can restore the caller's
# environment instead of leaving partially configured variables behind.
_hy_e01_prev_dev_eco_home_set="${DEVECO_HOME+x}"
_hy_e01_prev_dev_eco_home="${DEVECO_HOME-}"
_hy_e01_prev_sdk_home_set="${DEVECO_SDK_HOME+x}"
_hy_e01_prev_sdk_home="${DEVECO_SDK_HOME-}"
_hy_e01_prev_node_home_set="${NODE_HOME+x}"
_hy_e01_prev_node_home="${NODE_HOME-}"
_hy_e01_prev_java_home_set="${JAVA_HOME+x}"
_hy_e01_prev_java_home="${JAVA_HOME-}"
_hy_e01_prev_msys2_home_set="${MSYS2_HOME+x}"
_hy_e01_prev_msys2_home="${MSYS2_HOME-}"
_hy_e01_failed=0

_hy_e01_restore_vars() {
    if [ "$_hy_e01_prev_dev_eco_home_set" = "x" ]; then
        export DEVECO_HOME="$_hy_e01_prev_dev_eco_home"
    else
        unset DEVECO_HOME
    fi
    if [ "$_hy_e01_prev_sdk_home_set" = "x" ]; then
        export DEVECO_SDK_HOME="$_hy_e01_prev_sdk_home"
    else
        unset DEVECO_SDK_HOME
    fi
    if [ "$_hy_e01_prev_node_home_set" = "x" ]; then
        export NODE_HOME="$_hy_e01_prev_node_home"
    else
        unset NODE_HOME
    fi
    if [ "$_hy_e01_prev_java_home_set" = "x" ]; then
        export JAVA_HOME="$_hy_e01_prev_java_home"
    else
        unset JAVA_HOME
    fi
    if [ "$_hy_e01_prev_msys2_home_set" = "x" ]; then
        export MSYS2_HOME="$_hy_e01_prev_msys2_home"
    else
        unset MSYS2_HOME
    fi
}

_hy_e01_cleanup() {
    unset _hy_e01_dev_eco_home _hy_e01_msys2_home _hy_e01_msys2_home_unix
    unset _hy_e01_sdk_home _hy_e01_node_home _hy_e01_java_home
    unset _hy_e01_prepend _hy_e01_append _hy_e01_seen _hy_e01_label
    unset _hy_e01_win_dir _hy_e01_unix_dir _hy_e01_failed
    unset _hy_e01_prev_dev_eco_home_set _hy_e01_prev_dev_eco_home
    unset _hy_e01_prev_sdk_home_set _hy_e01_prev_sdk_home
    unset _hy_e01_prev_node_home_set _hy_e01_prev_node_home
    unset _hy_e01_prev_java_home_set _hy_e01_prev_java_home
    unset _hy_e01_prev_msys2_home_set _hy_e01_prev_msys2_home
    unset -f _hy_e01_to_unix_path _hy_e01_add_prepend _hy_e01_add_append
    unset -f _hy_e01_restore_vars _hy_e01_cleanup _hy_e01_fail
}

_hy_e01_fail() {
    echo "env.sh: ERROR: $*" >&2
    _hy_e01_failed=1
}

_hy_e01_to_unix_path() {
    local win_path="$1"
    if command -v cygpath >/dev/null 2>&1; then
        cygpath -u "$win_path" 2>/dev/null
    else
        printf '%s\n' "$win_path" | sed -e 's|\\|/|g' -e 's|^\([A-Za-z]\):|/\L\1|'
    fi
}

_hy_e01_dev_eco_home="${DEVECO_HOME:-E:\\Program Files\\Huawei\\DevEco Studio}"
if command -v cygpath >/dev/null 2>&1; then
    _hy_e01_dev_eco_home="$(cygpath -w "$_hy_e01_dev_eco_home" 2>/dev/null)" \
        || _hy_e01_dev_eco_home="${DEVECO_HOME:-E:\\Program Files\\Huawei\\DevEco Studio}"
fi
while [ "${_hy_e01_dev_eco_home%\\}" != "$_hy_e01_dev_eco_home" ]; do
    _hy_e01_dev_eco_home="${_hy_e01_dev_eco_home%\\}"
done
if [ ! -d "$(_hy_e01_to_unix_path "$_hy_e01_dev_eco_home")" ]; then
    _hy_e01_fail "DevEco Studio home not found: $_hy_e01_dev_eco_home. Set DEVECO_HOME before sourcing."
fi

_hy_e01_msys2_home="${MSYS2_HOME:-}"
if [ -z "$_hy_e01_msys2_home" ]; then
    if [ -d "/c/tools/msys64" ]; then
        _hy_e01_msys2_home='C:\tools\msys64'
    elif [ -d "/c/msys64" ]; then
        _hy_e01_msys2_home='C:\msys64'
    else
        _hy_e01_msys2_home='C:\tools\msys64'
    fi
fi
if command -v cygpath >/dev/null 2>&1; then
    _hy_e01_msys2_home="$(cygpath -w "$_hy_e01_msys2_home" 2>/dev/null)" \
        || _hy_e01_msys2_home="${MSYS2_HOME:-$_hy_e01_msys2_home}"
fi
while [ "${_hy_e01_msys2_home%\\}" != "$_hy_e01_msys2_home" ]; do
    _hy_e01_msys2_home="${_hy_e01_msys2_home%\\}"
done
_hy_e01_msys2_home_unix="$(_hy_e01_to_unix_path "$_hy_e01_msys2_home")"
if [ ! -d "$_hy_e01_msys2_home_unix" ] || \
   [ ! -x "$_hy_e01_msys2_home_unix/usr/bin/bash.exe" ] || \
   [ ! -x "$_hy_e01_msys2_home_unix/usr/bin/pacman.exe" ]; then
    _hy_e01_fail "MSYS2 not found or incomplete: $_hy_e01_msys2_home (expected usr/bin/bash.exe and usr/bin/pacman.exe)."
fi

_hy_e01_sdk_home="${_hy_e01_dev_eco_home}\\sdk"
_hy_e01_node_home="${_hy_e01_dev_eco_home}\\tools\\node"
_hy_e01_java_home="${_hy_e01_dev_eco_home}\\jbr"

for _hy_e01_label in \
    "DEVECO_SDK_HOME|$_hy_e01_sdk_home" \
    "NODE_HOME|$_hy_e01_node_home" \
    "JAVA_HOME|$_hy_e01_java_home" \
    "hvigor bin|${_hy_e01_dev_eco_home}\\tools\\hvigor\\bin" \
    "ohpm bin|${_hy_e01_dev_eco_home}\\tools\\ohpm\\bin" \
    "hdc toolchains|${_hy_e01_sdk_home}\\default\\openharmony\\toolchains" \
    "native cmake/ninja|${_hy_e01_sdk_home}\\default\\openharmony\\native\\build-tools\\cmake\\bin"; do
    _hy_e01_win_dir="${_hy_e01_label#*|}"
    _hy_e01_label="${_hy_e01_label%%|*}"
    if [ ! -d "$(_hy_e01_to_unix_path "$_hy_e01_win_dir")" ]; then
        _hy_e01_fail "required path for $_hy_e01_label not found: $_hy_e01_win_dir"
    fi
done

if [ "$_hy_e01_failed" -ne 0 ]; then
    echo "env.sh: ERROR: required paths are missing; environment was not changed." >&2
    _hy_e01_restore_vars
    _hy_e01_cleanup
    return 1 2>/dev/null || exit 1
fi

export DEVECO_HOME="$_hy_e01_dev_eco_home"
export DEVECO_SDK_HOME="$_hy_e01_sdk_home"
export NODE_HOME="$_hy_e01_node_home"
export JAVA_HOME="$_hy_e01_java_home"
export MSYS2_HOME="$_hy_e01_msys2_home"

_hy_e01_prepend=""
_hy_e01_append=""
_hy_e01_seen=":$PATH:"

_hy_e01_add_prepend() {
    local label="$1"
    local win_dir="$2"
    local unix_dir
    unix_dir="$(_hy_e01_to_unix_path "$win_dir")"
    if [ -z "$unix_dir" ] || [ ! -d "$unix_dir" ]; then
        echo "env.sh: WARN: optional path for $label not found, skipped: $win_dir" >&2
        return 0
    fi
    case "$_hy_e01_seen" in
        *":$unix_dir:"*) return 0 ;;
    esac
    _hy_e01_seen="${_hy_e01_seen}${unix_dir}:"
    _hy_e01_prepend="${_hy_e01_prepend}${unix_dir}:"
}

_hy_e01_add_append() {
    local label="$1"
    local win_dir="$2"
    local unix_dir
    unix_dir="$(_hy_e01_to_unix_path "$win_dir")"
    if [ -z "$unix_dir" ] || [ ! -d "$unix_dir" ]; then
        echo "env.sh: WARN: optional path for $label not found, skipped: $win_dir" >&2
        return 0
    fi
    case "$_hy_e01_seen" in
        *":$unix_dir:"*) return 0 ;;
    esac
    _hy_e01_seen="${_hy_e01_seen}${unix_dir}:"
    _hy_e01_append="${_hy_e01_append}:${unix_dir}"
}

# Prepend order: node first so DevEco's hvigorw.bat never picks another node.exe.
_hy_e01_add_prepend "NODE_HOME"          "$NODE_HOME"
_hy_e01_add_prepend "JAVA_HOME/bin"      "${JAVA_HOME}\\bin"
_hy_e01_add_prepend "hvigor bin"         "${DEVECO_HOME}\\tools\\hvigor\\bin"
_hy_e01_add_prepend "ohpm bin"           "${DEVECO_HOME}\\tools\\ohpm\\bin"
_hy_e01_add_prepend "hdc toolchains"     "${DEVECO_SDK_HOME}\\default\\openharmony\\toolchains"
_hy_e01_add_prepend "native cmake/ninja" "${DEVECO_SDK_HOME}\\default\\openharmony\\native\\build-tools\\cmake\\bin"
_hy_e01_add_prepend "native llvm"        "${DEVECO_SDK_HOME}\\default\\openharmony\\native\\llvm\\bin"
_hy_e01_add_prepend "NASM"               "C:\\Program Files\\NASM"
_hy_e01_add_prepend "Chocolatey shims"   "C:\\ProgramData\\chocolatey\\bin"

# Append MSYS2 last so its make/bash do not shadow the pinned make/nasm above.
_hy_e01_add_append "MSYS2 usr/bin"       "${MSYS2_HOME}\\usr\\bin"

if [ -n "$_hy_e01_prepend" ]; then
    PATH="${_hy_e01_prepend}${PATH}"
fi
if [ -n "$_hy_e01_append" ]; then
    PATH="${PATH}${_hy_e01_append}"
fi
export PATH

if [ "${HY_ENV_QUIET:-0}" != "1" ]; then
    echo "HyPlayer build environment ready (current shell only):"
    echo "  DEVECO_SDK_HOME = $DEVECO_SDK_HOME"
    echo "  NODE_HOME       = $NODE_HOME"
    echo "  JAVA_HOME       = $JAVA_HOME"
    echo "  MSYS2_HOME      = $MSYS2_HOME"
    echo "  PATH prepend    = ${_hy_e01_prepend%:}"
    echo "  PATH append     = ${_hy_e01_append#:}"
fi

_hy_e01_cleanup
