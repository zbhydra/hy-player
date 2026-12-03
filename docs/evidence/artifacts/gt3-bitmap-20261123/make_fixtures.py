"""Generate original, fixed two-cue SUP and IDX/SUB fixtures. No inputs required."""

from itertools import groupby
from pathlib import Path
from struct import pack


OUTPUT = Path(__file__).resolve().parent / "fixtures"
WIDTH, HEIGHT = 24, 8
CUES = ((1000, 48, 360), (3250, 96, 380))
DVD_STOP = 132  # DVD control ticks yield 1501 ms with FFmpeg's integer conversion.


def bitmap(cue_number):
    def pixel(x, y):
        if x in (0, WIDTH - 1) and y in (0, HEIGHT - 1):
            return 2
        if cue_number == 0:
            if 3 <= x <= 9 and 1 <= y <= 6:
                return 1
            if 13 <= x <= 20 and 2 <= y <= 5:
                return 2
        else:
            if 2 <= x <= 6 and 2 <= y <= 5:
                return 2
            if 11 <= x <= 19 and 1 <= y <= 6:
                return 1
        return 0

    return [[pixel(x, y) for x in range(WIDTH)] for y in range(HEIGHT)]


def runs(row):
    for color, pixels in groupby(row):
        yield color, sum(1 for _ in pixels)


def pgs_segment(pts_ms, kind, payload=b""):
    clock = pts_ms * 90
    return b"PG" + pack(">IIBH", clock, clock, kind, len(payload)) + payload


def pgs_composition(number, flags, objects=b""):
    return pack(">HHBHBBBB", 1280, 720, 0x10, number, flags, 0, 0, int(bool(objects))) + objects


def pgs_display_set(index, pts, x, y):
    pixels = bytearray()
    for row in bitmap(index):
        for color, count in runs(row):
            pixels.extend(bytes((color,)) * count if color else bytes((0, count)))
        pixels.extend(b"\x00\x00")

    palette = bytes((0, 0, 0, 16, 128, 128, 0, 1, 144, 100, 160, 128, 2, 201, 146, 90, 255))
    obj = pack(">HBB", 0, 0, 0xC0) + (len(pixels) + 4).to_bytes(3, "big")
    obj += pack(">HH", WIDTH, HEIGHT) + pixels
    window = pack(">BBHHHH", 1, 0, x, y, WIDTH, HEIGHT)
    placement = pack(">HBBHH", 0, 0, 0, x, y)
    return b"".join((
        pgs_segment(pts, 0x16, pgs_composition(2 * index, 0x80, placement)),
        pgs_segment(pts, 0x17, window),
        pgs_segment(pts, 0x14, palette),
        pgs_segment(pts, 0x15, obj),
        pgs_segment(pts, 0x80),
        pgs_segment(pts + 1500, 0x16, pgs_composition(2 * index + 1, 0)),
        pgs_segment(pts + 1500, 0x80),
    ))


def dvd_field(rows):
    encoded = bytearray()
    for row in rows:
        nibbles = []
        for color, count in runs(row):
            while count:
                run = min(count, 3)
                nibbles.append((run << 2) | color)
                count -= run
        if len(nibbles) % 2:
            nibbles.append(0)
        for i in range(0, len(nibbles), 2):
            encoded.append((nibbles[i] << 4) | nibbles[i + 1])
    return bytes(encoded)


def dvd_axis(first, last):
    return ((first << 12) | last).to_bytes(3, "big")


def dvd_subpicture(index, x, y):
    rows = bitmap(index)
    even, odd = dvd_field(rows[::2]), dvd_field(rows[1::2])
    control = 4 + len(even) + len(odd)
    display = b"\x01\x03\x32\x10\x04\xff\x80\x05"
    display += dvd_axis(x, x + WIDTH - 1) + dvd_axis(y, y + HEIGHT - 1)
    display += b"\x06" + pack(">HH", 4, 4 + len(even)) + b"\xff"
    stop = control + 4 + len(display)
    commands = pack(">HH", 0, stop) + display + pack(">HH", DVD_STOP, stop) + b"\x02\xff"
    return pack(">HH", control + len(commands), control) + even + odd + commands


def dvd_pack(pts_ms, subpicture):
    ticks = pts_ms * 90
    fields = ((1, 2), (ticks >> 30, 3), (1, 1), ((ticks >> 15) & 32767, 15),
              (1, 1), (ticks & 32767, 15), (1, 1), (0, 9), (1, 1), (25200, 22),
              (3, 2), (31, 5), (0, 3))
    bits = "".join(f"{value:0{width}b}" for value, width in fields)
    assert len(bits) == 80
    header = b"\x00\x00\x01\xba" + int(bits, 2).to_bytes(10, "big")
    pts = bytes((0x21 | ((ticks >> 29) & 0x0E), (ticks >> 22) & 0xFF,
                 1 | ((ticks >> 14) & 0xFE), (ticks >> 7) & 0xFF, 1 | ((ticks << 1) & 0xFE)))
    payload = b"\x80\x80\x05" + pts + b"\x20" + subpicture
    packet = b"\x00\x00\x01\xbd" + pack(">H", len(payload)) + payload
    padding = 2048 - len(header) - len(packet) - 6
    return header + packet + b"\x00\x00\x01\xbe" + pack(">H", padding) + b"\xff" * padding


def main():
    OUTPUT.mkdir(parents=True, exist_ok=True)
    (OUTPUT / "tiles.sup").write_bytes(b"".join(
        pgs_display_set(index, pts, x, y) for index, (pts, x, y) in enumerate(CUES)
    ))
    (OUTPUT / "tiles.sub").write_bytes(b"".join(
        dvd_pack(pts, dvd_subpicture(index, x, y)) for index, (pts, x, y) in enumerate(CUES)
    ))
    (OUTPUT / "tiles.idx").write_bytes(b"\n".join((
        b"# VobSub index file, v7 (do not modify this line!)",
        b"size: 720x480",
        b"palette: 000000, 39a7df, fec453, ffffff, 000000, 000000, 000000, 000000, "
        b"000000, 000000, 000000, 000000, 000000, 000000, 000000, 000000",
        b"langidx: 0",
        b"id: en, index: 0",
        b"timestamp: 00:00:01:000, filepos: 000000000",
        b"timestamp: 00:00:03:250, filepos: 000000800",
        b"",
    )))


if __name__ == "__main__":
    main()
