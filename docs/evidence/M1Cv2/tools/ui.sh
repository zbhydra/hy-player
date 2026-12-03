#!/usr/bin/env bash
# M1Cv2 test-only UI helper. Usage: source docs/evidence/M1Cv2/tools/ui.sh
ROOT="/e/work/project/hy-player"
HDC_BIN="/e/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/toolchains/hdc.exe"
TMP="$ROOT/entry/build/m1cv2/tmp"
mkdir -p "$TMP"

h() { "$HDC_BIN" -t "$1" "${@:2}"; }

fg_bundle() {
  h "$1" shell "aa dump -a" 2>/dev/null \
    | awk '/app name \[/{app=$3} /state #FOREGROUND/{print app; exit}' | tr -d '[]'
}

bring() {
  local t="$1" i
  h "$t" shell power-shell wakeup >/dev/null 2>&1 || true
  h "$t" shell "aa start -a EntryAbility -b com.hy.player" >/dev/null 2>&1 || true
  for i in $(seq 1 15); do
    if h "$t" shell "aa dump -a" 2>/dev/null \
      | grep -A5 "app name \[com.hy.player\]" | grep -q "state #FOREGROUND"; then
      return 0
    fi
    sleep 1
  done
  echo "WARN: HyPlayer not foreground on $t (fg=$(fg_bundle "$t"))" >&2
  return 1
}

shot() {
  local t="$1" out="$2" name
  name="$(basename "$out")"
  bring "$t" >/dev/null 2>&1 || true
  h "$t" shell "snapshot_display -f /data/local/tmp/$name -t png" >/dev/null 2>&1
  MSYS_NO_PATHCONV=1 h "$t" file recv "/data/local/tmp/$name" "$out" >/dev/null 2>&1
  [ -s "$out" ] && echo "shot: $out ($(stat -c%s "$out") bytes)"
}

dumpui() {
  local t="$1" out="$2" name
  name="$(basename "$out")"
  h "$t" shell "uitest dumpLayout -p /data/local/tmp/$name" >/dev/null 2>&1
  MSYS_NO_PATHCONV=1 h "$t" file recv "/data/local/tmp/$name" "$out" >/dev/null 2>&1
}

click() { h "$1" shell "uitest uiInput click $2 $3" >/dev/null 2>&1; }
swipe() { h "$1" shell "uitest uiInput swipe $2 $3 $4 $5 ${6:-800}" >/dev/null 2>&1; }
key() { h "$1" shell "uitest uiInput keyEvent $2" >/dev/null 2>&1; }
find_text() { PYTHONIOENCODING=utf-8 python "$ROOT/docs/evidence/M1Cv2/tools/layout.py" find "$1" "$2" "${3:-0}"; }
