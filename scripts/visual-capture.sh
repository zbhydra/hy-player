#!/usr/bin/env bash
# Reproducible E0.5 visual-baseline capture helper for HyPlayer.
#
# Scope: wake/launch/verify/screenshot the installed com.hy.player HAP, switch
# the *system* light/dark mode through the Settings UI, and query device state.
# It does not modify application source, build files, or device configuration.
#
# Requirements:
#   - DevEco Studio SDK hdc.exe and Emulator.exe at their default locations
#     (override with HDC / EMULATOR environment variables).
#   - com.hy.player installed and launched at least once on the target.
#   - The target is awake; if the device is locked, unlock it manually first.
#
# Usage:
#   scripts/visual-capture.sh status <target>
#   scripts/visual-capture.sh capture <target> <file-name>
#   scripts/visual-capture.sh theme <target> <light|dark>
#   scripts/visual-capture.sh fold <instance-name> <open|close|half-open>
#   scripts/visual-capture.sh list
#
# Screenshots are written to docs/evidence/screenshots/E0.5/<file-name>.png.
# Temporary layout dumps are written to entry/build/e0.5-tmp/ (git-ignored).
#
# Known limitation (2026-11-10): Emulator.exe -instance "<phone>" -rotation
# stopped the headless phone instance (isRunning=false, hdc Offline) twice.
# This script therefore does not rotate devices. See
# docs/evidence/E0.5-visual-baseline.md.

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
HDC="${HDC:-E:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/toolchains/hdc.exe}"
EMULATOR="${EMULATOR:-E:/Program Files/Huawei/DevEco Studio/tools/emulator/Emulator.exe}"
SHOTS="$ROOT/docs/evidence/screenshots/E0.5"
TMP="$ROOT/entry/build/e0.5-tmp"
BUNDLE="com.hy.player"
ABILITY="EntryAbility"
SETTINGS_BUNDLE="com.huawei.hmos.settings"
SETTINGS_ABILITY="com.huawei.hmos.settings.MainAbility"
HDC_TIMEOUT="${HDC_TIMEOUT:-30}"

usage() {
    sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//'
}

die() {
    echo "ERROR: $*" >&2
    exit 1
}

hdc_shell() {
    local target="$1"
    shift
    timeout "$HDC_TIMEOUT" "$HDC" -t "$target" shell "$@"
}

dump_layout() {
    local target="$1" name="$2" json="$TMP/$2.json"
    mkdir -p "$TMP"
    hdc_shell "$target" "uitest dumpLayout -p /data/local/tmp/$name.json" >/dev/null \
        || return 1
    (
        cd "$ROOT"
        MSYS_NO_PATHCONV=1 timeout "$HDC_TIMEOUT" "$HDC" -t "$target" file recv \
            "/data/local/tmp/$name.json" "entry/build/e0.5-tmp/$name.json" >/dev/null
    ) || return 1
    [ -s "$json" ] || return 1
    printf '%s\n' "$json"
}

# Print "x y" for a node id, "checked", "click x y", or "missing" for a theme
# option. The theme options in Settings are a Column containing a Text label
# ("浅色"/"深色") and a Radio child.
layout_query() {
    local json="$1" action="$2" arg="${3:-}"
    python - "$json" "$action" "$arg" <<'PY'
import json
import re
import sys

path, action, arg = sys.argv[1], sys.argv[2], sys.argv[3]
with open(path, encoding="utf-8") as fh:
    root = json.load(fh)


def walk(node):
    yield node
    for child in node.get("children", []):
        yield from walk(child)


def bounds(node):
    value = node.get("attributes", {}).get("bounds", "")
    match = re.match(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]", value)
    if not match:
        return None
    return tuple(int(part) for part in match.groups())


def center(node):
    box = bounds(node)
    if not box:
        return None
    return ((box[0] + box[2]) // 2, (box[1] + box[3]) // 2)


if action == "row":
    for node in walk(root):
        if node.get("attributes", {}).get("id") == arg:
            point = center(node)
            if point:
                print(point[0], point[1])
            break
elif action == "settings":
    for node in walk(root):
        node_id = node.get("attributes", {}).get("id", "") or ""
        if node_id == "display_settings" or node_id.startswith("Setting."):
            print("yes")
            sys.exit(0)
    print("no")
elif action == "theme":
    for node in walk(root):
        if node.get("attributes", {}).get("type") != "Column":
            continue
        children = node.get("children", [])
        texts = [child.get("attributes", {}).get("text", "") for child in children]
        if arg not in texts:
            continue
        for child in children:
            attrs = child.get("attributes", {})
            if attrs.get("type") != "Radio":
                continue
            if attrs.get("checked", "false") == "true":
                print("checked")
            else:
                point = center(child)
                if point:
                    print("click", point[0], point[1])
            sys.exit(0)
    print("missing")
else:
    print("missing")
PY
}

wait_foreground() {
    local target="$1" attempt dump
    for attempt in $(seq 1 10); do
        hdc_shell "$target" 'power-shell wakeup' >/dev/null 2>&1 || true
        hdc_shell "$target" aa start -a "$ABILITY" -b "$BUNDLE" >/dev/null 2>&1 || true
        dump="$(hdc_shell "$target" 'aa dump -a' 2>&1 || true)"
        if printf '%s\n' "$dump" \
            | grep -A6 "bundle name \[$BUNDLE\]" \
            | grep -q 'state #FOREGROUND'; then
            return 0
        fi
        sleep 2
    done
    return 1
}

capture() {
    local target="$1" name="$2" out
    [ -n "$target" ] && [ -n "$name" ] || die "capture requires <target> <file-name>"
    case "$name" in
        *[!A-Za-z0-9._-]*) die "file-name may only contain A-Z a-z 0-9 . _ -" ;;
    esac
    out="$SHOTS/$name.png"
    mkdir -p "$SHOTS"

    wait_foreground "$target" || die "HyPlayer is not FOREGROUND on $target"

    local cap_out recv_out
    cap_out="$(hdc_shell "$target" "uitest screenCap -p /data/local/tmp/$name.png" 2>&1)" || true
    printf '%s\n' "$cap_out" | grep -q 'ScreenCap saved' \
        || die "screenCap failed on $target (offline, locked, or display off?): $cap_out"

    recv_out="$(
        cd "$ROOT"
        MSYS_NO_PATHCONV=1 timeout "$HDC_TIMEOUT" "$HDC" -t "$target" file recv \
            "/data/local/tmp/$name.png" "docs/evidence/screenshots/E0.5/$name.png" 2>&1
    )" || true
    printf '%s\n' "$recv_out" | grep -q 'FileTransfer finish' \
        || die "could not pull /data/local/tmp/$name.png: $recv_out"
    [ -s "$out" ] || die "pulled screenshot is empty: $out"

    python - "$out" <<'PY'
import hashlib
import struct
import sys

path = sys.argv[1]
data = open(path, "rb").read()
if data[:8] != b"\x89PNG\r\n\x1a\n":
    raise SystemExit("not a PNG: " + path)
width, height = struct.unpack(">II", data[16:24])
print("screenshot: %s" % path)
print("resolution: %dx%d" % (width, height))
print("bytes: %d" % len(data))
print("sha256: %s" % hashlib.sha256(data).hexdigest())
PY
}

start_settings() {
    local target="$1"
    hdc_shell "$target" 'power-shell wakeup' >/dev/null 2>&1 || true
    hdc_shell "$target" aa start -a "$SETTINGS_ABILITY" -b "$SETTINGS_BUNDLE" >/dev/null 2>&1 || true
    sleep 2
}

theme() {
    local target="$1" mode="$2" label json result row attempt
    case "$mode" in
        light) label="浅色" ;;
        dark) label="深色" ;;
        *) die "theme mode must be light or dark" ;;
    esac

    json=""
    for attempt in 1 2 3 4 5; do
        start_settings "$target"
        json="$(dump_layout "$target" "e05-settings-$attempt")" || json=""
        if [ -n "$json" ] \
            && [ "$(layout_query "$json" settings)" = "yes" ]; then
            break
        fi
        sleep 2
    done
    [ -n "$json" ] || die "could not dump Settings layout on $target"
    [ "$(layout_query "$json" settings)" = "yes" ] \
        || die "Settings is not in the foreground on $target"
    result="$(layout_query "$json" theme "$label")"

    if [ "$result" = "missing" ]; then
        row="$(layout_query "$json" row display_settings)"
        if [ -n "$row" ]; then
            # shellcheck disable=SC2086
            hdc_shell "$target" "uitest uiInput click $row" >/dev/null
            sleep 2
            json="$(dump_layout "$target" e05-settings-display)" \
                || die "could not dump display settings layout"
            result="$(layout_query "$json" theme "$label")"
        else
            # Settings may have reopened on a nested page; go back and retry once.
            hdc_shell "$target" "uitest uiInput keyEvent Back" >/dev/null 2>&1 || true
            sleep 1
            json="$(dump_layout "$target" e05-settings-home-retry)" \
                || die "could not dump Settings layout"
            row="$(layout_query "$json" row display_settings)"
            [ -n "$row" ] || die "display settings row not found on $target"
            # shellcheck disable=SC2086
            hdc_shell "$target" "uitest uiInput click $row" >/dev/null
            sleep 2
            json="$(dump_layout "$target" e05-settings-display-retry)" \
                || die "could not dump display settings layout"
            result="$(layout_query "$json" theme "$label")"
        fi
    fi

    case "$result" in
        checked)
            echo "theme already $mode on $target (verified via Settings radio)"
            return 0
            ;;
        click\ *)
            # shellcheck disable=SC2086
            hdc_shell "$target" "uitest uiInput click ${result#click }" >/dev/null
            sleep 3
            json="$(dump_layout "$target" e05-settings-verify)" \
                || die "could not verify theme on $target"
            result="$(layout_query "$json" theme "$label")"
            [ "$result" = "checked" ] || die "theme $mode not applied on $target"
            echo "theme set to $mode on $target (verified via Settings radio)"
            ;;
        *)
            die "theme control '$label' not found on $target"
            ;;
    esac
}

status() {
    local target="$1"
    [ -n "$target" ] || die "status requires <target>"
    echo "=== target $target ==="
    hdc_shell "$target" 'param get const.product.devicetype' || true
    hdc_shell "$target" 'param get const.product.model' || true
    hdc_shell "$target" 'param get const.product.software.version' || true
    hdc_shell "$target" 'param get const.ohos.apiversion' || true
    hdc_shell "$target" 'hidumper -s RenderService -a screen' 2>/dev/null \
        | grep -E 'render resolution|powerStatus' | head -4 || true
    echo "--- HyPlayer ---"
    hdc_shell "$target" "aa dump -a" 2>/dev/null \
        | grep -A6 "bundle name \[$BUNDLE\]" | head -7 || true
}

fold() {
    local instance="$1" state="$2"
    [ -n "$instance" ] && [ -n "$state" ] || die "fold requires <instance-name> <state>"
    "$EMULATOR" -instance "$instance" -foldedState "$state"
}

list() {
    echo "=== hdc targets ==="
    "$HDC" list targets -v || true
    echo "=== emulator instances ==="
    "$EMULATOR" -list -details || true
}

command="${1:-}"
case "$command" in
    capture) shift; capture "$@" ;;
    theme) shift; theme "$@" ;;
    status) shift; status "$@" ;;
    fold) shift; fold "$@" ;;
    list) list ;;
    -h|--help|help|"") usage ;;
    *) die "unknown command: $command (try --help)" ;;
esac
