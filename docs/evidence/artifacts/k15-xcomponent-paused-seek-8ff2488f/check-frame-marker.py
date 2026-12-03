"""Check the original K-15 frame markers in a 16:9 canvas crop."""

import argparse
import json
from pathlib import Path
import subprocess


STAGE = Path(__file__).resolve().parent
COLUMNS = (24, 64, 104, 144, 184, 224, 264)
WIDTH, HEIGHT, FRAME_COUNT = 320, 180, 24


def marker(width, height, pixel):
    if not width or not height or abs(width / height - WIDTH / HEIGHT) > 0.04:
        raise ValueError("Expected the bounds of the 16:9 video canvas")

    def bit(x, y):
        r, g, b = pixel((x * width // WIDTH, y * height // HEIGHT))[:3]
        luma = (299 * r + 587 * g + 114 * b + 500) // 1000
        if luma <= 65:
            return 0
        if luma >= 185:
            return 1
        raise ValueError("Pixel is outside the marker bands")

    top = [bit(x, 24) for x in COLUMNS]
    bottom = [bit(x, 156) for x in COLUMNS]
    if top[0] != 1 or top[-1] != 0 or any(a == b for a, b in zip(top, bottom)):
        raise ValueError("Marker anchors or complement row differ")
    ordinal = sum(value << index for index, value in enumerate(top[1:-1]))
    if ordinal >= FRAME_COUNT:
        raise ValueError("Marker ordinal is outside the fixture")
    return {"marker": ordinal, "top": top, "bottom": bottom}


def self_test():
    fixture = STAGE / "app/entry/src/main/resources/rawfile/baseline.mp4"
    decoded = subprocess.check_output([
        "ffmpeg", "-v", "error", "-protocol_whitelist", "file,pipe", "-i", fixture,
        "-map", "0:v:0", "-f", "rawvideo", "-pix_fmt", "rgb24", "-",
    ])
    stride = WIDTH * HEIGHT * 3
    assert len(decoded) == FRAME_COUNT * stride
    markers = []
    for frame in range(FRAME_COUNT):
        def pixel(point):
            x, y = point
            offset = frame * stride + (y * WIDTH + x) * 3
            return decoded[offset:offset + 3]

        markers.append(marker(WIDTH, HEIGHT, pixel)["marker"])
    assert markers == list(range(FRAME_COUNT))
    try:
        marker(WIDTH, HEIGHT, lambda _point: (0, 0, 0))
    except ValueError:
        pass
    else:
        raise ValueError("Blank canvas was incorrectly accepted")
    print(json.dumps({"fixtureMarkers": markers, "blankRejected": True}))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("screenshot", type=Path, nargs="?")
    parser.add_argument("--crop", type=int, nargs=4, metavar=("LEFT", "TOP", "RIGHT", "BOTTOM"))
    parser.add_argument("--expected", type=int)
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    if args.self_test:
        self_test()
        return
    if args.screenshot is None or args.crop is None:
        parser.error("A screenshot and video bounds are required")
    from PIL import Image
    with Image.open(args.screenshot) as screenshot:
        left, top, right, bottom = args.crop
        if not (0 <= left < right <= screenshot.width and 0 <= top < bottom <= screenshot.height):
            raise ValueError("Canvas bounds fall outside the screenshot")
        crop = screenshot.crop(args.crop).convert("RGB")
        result = marker(*crop.size, crop.getpixel)
    print(json.dumps(result))
    if args.expected is not None and result["marker"] != args.expected:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
