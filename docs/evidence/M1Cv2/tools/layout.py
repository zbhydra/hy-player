#!/usr/bin/env python3
"""Query a HarmonyOS uitest dumpLayout JSON.

Usage:
  layout.py list <file> [substring]
  layout.py find <file> <substring> [nth]
  layout.py click <file> <substring> [nth]
  layout.py id <file> <id> [nth]
  layout.py texts <file>
"""
import json
import re
import sys


def walk(node):
    yield node
    for child in node.get("children", []):
        yield from walk(child)


def attrs(node):
    return node.get("attributes", {}) or {}


def bounds(node):
    m = re.match(r"\[(-?\d+),(-?\d+)\]\[(-?\d+),(-?\d+)\]", attrs(node).get("bounds", ""))
    if not m:
        return None
    return tuple(int(x) for x in m.groups())


def center(node):
    b = bounds(node)
    if not b:
        return None
    return ((b[0] + b[2]) // 2, (b[1] + b[3]) // 2)


def label(node):
    a = attrs(node)
    return a.get("text", "") or a.get("description", "") or a.get("accessibilityId", "")


def matches(node, needle):
    a = attrs(node)
    hay = " ".join(
        str(a.get(k, ""))
        for k in ("text", "description", "accessibilityId", "id", "originalText")
    )
    return needle in hay


def main():
    cmd = sys.argv[1]
    path = sys.argv[2]
    with open(path, encoding="utf-8") as fh:
        root = json.load(fh)

    if cmd in ("list", "texts"):
        needle = sys.argv[3] if len(sys.argv) > 3 else ""
        for node in walk(root):
            text = label(node)
            if not text:
                continue
            if needle and not matches(node, needle):
                continue
            a = attrs(node)
            c = center(node)
            print(
                "%s | %s | %s | clickable=%s checked=%s enabled=%s | %s"
                % (
                    a.get("type", ""),
                    text.replace("\n", "\\n")[:120],
                    a.get("bounds", ""),
                    a.get("clickable", ""),
                    a.get("checked", ""),
                    a.get("enabled", ""),
                    c,
                )
            )
    elif cmd in ("find", "click", "id"):
        needle = sys.argv[3]
        nth = int(sys.argv[4]) if len(sys.argv) > 4 else 0
        hits = []
        for node in walk(root):
            if cmd == "id":
                if attrs(node).get("id") == needle:
                    hits.append(node)
            elif matches(node, needle):
                hits.append(node)
        if len(hits) <= nth:
            print("MISSING")
            sys.exit(2)
        c = center(hits[nth])
        if c is None:
            print("NO-BOUNDS")
            sys.exit(3)
        print("%d %d" % c)
    else:
        print("unknown command", cmd, file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
