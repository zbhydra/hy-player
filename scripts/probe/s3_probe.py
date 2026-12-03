#!/usr/bin/env python3
"""S3 SurfaceLease/rotation/PiP probe UI driver (dev-only helper).

Usage (from the project root):
  python scripts/probe/s3_probe.py buttons
  python scripts/probe/s3_probe.py click-text "进入PiP"
  python scripts/probe/s3_probe.py click-index 3
  python scripts/probe/s3_probe.py click-xy 640 600
  python scripts/probe/s3_probe.py key Home
  python scripts/probe/s3_probe.py shot S3-pip
  python scripts/probe/s3_probe.py logs

The target device defaults to 127.0.0.1:5555; override with HDC_TARGET.
Screenshots are saved under docs/evidence/screenshots/S3/.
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
LAYOUT_LOCAL = "entry/build/s3_layout.json"
SHOT_DIR = os.path.join(ROOT, "docs", "evidence", "screenshots", "S3")
BUNDLE = "com.hy.player"
TAG_FILTER = "AvProbe,SurfaceLeasePage,ProbePage,EntryAbility"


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
    for index, item in enumerate(found):
        if needle in item["text"]:
            print(f"clicking {index}: {item['text']!r} at ({item['x']},{item['y']})")
            print(hdc("shell", "uitest", "uiInput", "click", str(item["x"]), str(item["y"])))
            return
    raise SystemExit(f"no clickable element containing {needle!r}")


def click_xy(x, y):
    print(hdc("shell", "uitest", "uiInput", "click", str(x), str(y)))


def key(name):
    print(hdc("shell", "uitest", "uiInput", "keyEvent", name))


def screenshot(name):
    remote = f"/data/local/tmp/{name}.png"
    print(hdc("shell", "uitest", "screenCap", "-p", remote))
    os.makedirs(SHOT_DIR, exist_ok=True)
    local_rel = os.path.join("docs", "evidence", "screenshots", "S3", f"{name}.png")
    env = dict(os.environ)
    env["MSYS_NO_PATHCONV"] = "1"
    proc = subprocess.run(
        [HDC, "-t", TARGET, "file", "recv", remote, local_rel],
        cwd=ROOT,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        encoding="utf-8",
        errors="replace",
        env=env,
    )
    if proc.returncode != 0 or "FileTransfer finish" not in (proc.stdout or ""):
        raise SystemExit(f"screenshot recv failed:\n{proc.stdout}")
    print(proc.stdout)
    print(os.path.join(ROOT, local_rel))


def logs():
    print(hdc("shell", "hilog", "-x", "-T", TAG_FILTER))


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
    elif command == "key":
        key(sys.argv[2])
    elif command == "shot":
        screenshot(sys.argv[2])
    elif command == "logs":
        logs()
    else:
        raise SystemExit(f"unknown command: {command}\n{__doc__}")


if __name__ == "__main__":
    main()
