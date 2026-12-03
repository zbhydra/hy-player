#!/usr/bin/env python3
"""F1 Engine A / PlayerPage probe UI driver (dev-only helper).

Usage (from the project root):
  python scripts/probe/f1_probe.py buttons
  python scripts/probe/f1_probe.py click-text "进入播放器"
  python scripts/probe/f1_probe.py click-index 2
  python scripts/probe/f1_probe.py click-xy 640 600
  python scripts/probe/f1_probe.py key Home
  python scripts/probe/f1_probe.py shot F1-local
  python scripts/probe/f1_probe.py logs
  python scripts/probe/f1_probe.py start
  python scripts/probe/f1_probe.py foreground

The target device defaults to 127.0.0.1:5555; override with HDC_TARGET.
Screenshots are saved under docs/evidence/screenshots/F1/.
"""

import json
import os
import re
import subprocess
import sys

TARGET = os.environ.get("HDC_TARGET", "127.0.0.1:5555")
HDC = os.environ.get(
    "HDC",
    r"E:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/toolchains/hdc.exe",
)
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
LAYOUT_LOCAL = "entry/build/f1_layout.json"
SHOT_DIR = os.path.join(ROOT, "docs", "evidence", "screenshots", "F1")
BUNDLE = "com.hy.player"
TAG_FILTER = "AvProbe,PlayerController,PlayerPage,MediaSourceResolver,SurfaceLeasePage,ProbePage,EntryAbility"


def run(args, check=True):
    proc = subprocess.run(
        args,
        cwd=ROOT,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        encoding="utf-8",
        errors="replace",
    )
    out = proc.stdout or ""
    if check and proc.returncode != 0:
        raise SystemExit(f"command failed ({proc.returncode}): {' '.join(args)}\n{out}")
    return out


def hdc(*args):
    return run([HDC, "-t", TARGET, *args])


def dump_layout():
    out = hdc("shell", f"uitest dumpLayout -b {BUNDLE}")
    match = re.search(r"DumpLayout saved to:(\S+)", out)
    if not match:
        raise SystemExit(f"cannot find layout path in output:\n{out}")
    remote = match.group(1)
    env = dict(os.environ)
    env["MSYS_NO_PATHCONV"] = "1"
    proc = subprocess.run(
        [HDC, "-t", TARGET, "file", "recv", remote, LAYOUT_LOCAL],
        cwd=ROOT,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        encoding="utf-8",
        errors="replace",
        env=env,
    )
    if proc.returncode != 0:
        raise SystemExit(f"layout recv failed:\n{proc.stdout}")
    path = os.path.join(ROOT, LAYOUT_LOCAL)
    with open(path, "r", encoding="utf-8") as handle:
        return json.load(handle)


def walk(node, out):
    attrs = node.get("attributes", {})
    if attrs.get("clickable") == "true":
        text = attrs.get("text") or attrs.get("originalText") or ""
        bounds = attrs.get("bounds") or ""
        nums = re.findall(r"-?\d+", bounds)
        if len(nums) == 4 and text.strip():
            x1, y1, x2, y2 = (int(v) for v in nums)
            out.append(
                {
                    "text": text.strip(),
                    "bounds": bounds,
                    "x": (x1 + x2) // 2,
                    "y": (y1 + y2) // 2,
                    "top": y1,
                    "left": x1,
                }
            )
    for child in node.get("children", []):
        walk(child, out)


def buttons():
    data = dump_layout()
    found = []
    walk(data, found)
    found.sort(key=lambda item: (item["top"], item["left"]))
    for index, item in enumerate(found):
        print(f"{index}: {item['text']!r} bounds={item['bounds']} click=({item['x']},{item['y']})")
    return found


def click_index(index):
    found = buttons()
    if index < 0 or index >= len(found):
        raise SystemExit(f"index out of range 0..{len(found) - 1}")
    item = found[index]
    print(f"clicking {index}: {item['text']!r} at ({item['x']},{item['y']})")
    print(hdc("shell", "uitest", "uiInput", "click", str(item["x"]), str(item["y"])))


def click_text(needle):
    found = buttons()
    matches = [item for item in found if needle in item["text"]]
    if not matches:
        raise SystemExit(f"no clickable text contains {needle!r}")
    item = matches[0]
    print(f"clicking {item['text']!r} at ({item['x']},{item['y']})")
    print(hdc("shell", "uitest", "uiInput", "click", str(item["x"]), str(item["y"])))


def click_xy(x, y):
    print(hdc("shell", "uitest", "uiInput", "click", str(x), str(y)))


def shot(name):
    os.makedirs(SHOT_DIR, exist_ok=True)
    remote = "/data/local/tmp/f1_shot.png"
    print(hdc("shell", "uitest", "screenCap", "-p", remote))
    env = dict(os.environ)
    env["MSYS_NO_PATHCONV"] = "1"
    local = os.path.join(SHOT_DIR, f"{name}.png")
    proc = subprocess.run(
        [HDC, "-t", TARGET, "file", "recv", remote, local],
        cwd=ROOT,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        encoding="utf-8",
        errors="replace",
        env=env,
    )
    if proc.returncode != 0:
        raise SystemExit(f"screenshot recv failed:\n{proc.stdout}")
    print(f"shot saved: {local} ({os.path.getsize(local)} bytes)")


def logs():
    print(hdc("shell", "hilog", "-x", "-T", TAG_FILTER))


def start():
    print(hdc("shell", "aa", "start", "-a", "EntryAbility", "-b", BUNDLE))


def foreground():
    out = hdc("shell", "aa", "dump", "-l")
    for line in out.splitlines():
        if "com.hy.player" in line or "Mission ID" in line:
            print(line)


def main():
    if len(sys.argv) < 2:
        raise SystemExit(__doc__)
    command = sys.argv[1]
    if command == "buttons":
        buttons()
    elif command == "click-index":
        click_index(int(sys.argv[2]))
    elif command == "click-text":
        click_text(sys.argv[2])
    elif command == "click-xy":
        click_xy(int(sys.argv[2]), int(sys.argv[3]))
    elif command == "shot":
        shot(sys.argv[2])
    elif command == "logs":
        logs()
    elif command == "key":
        print(hdc("shell", "uitest", "uiInput", "keyEvent", sys.argv[2]))
    elif command == "start":
        start()
    elif command == "foreground":
        foreground()
    else:
        raise SystemExit(f"unknown command: {command}")


if __name__ == "__main__":
    main()
