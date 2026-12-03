#!/usr/bin/env python3
"""Local HTTP/WebDAV fixture for L-19 download evidence.

Serves a throttled MP4 with Range support, a fast variant (``?fast=1``), a
404 entry, and a minimal WebDAV PROPFIND listing. Test-only; binds 0.0.0.0 so
the HarmonyOS emulator can reach the host through 10.0.2.2.
"""

import argparse
import datetime
import os
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import unquote, urlparse

FILES = {
    "chapter_demo.mp4": ("video/mp4", 0),
    "fast.mp4": ("video/mp4", 1),
    "pause.mp4": ("video/mp4", 0),
    "big.mp4": ("video/mp4", 0),
    "hls.m3u8": ("application/vnd.apple.mpegurl", 0),
    "broken.mp4": ("video/mp4", 0),
}


def iso_now() -> str:
    return datetime.datetime.now(datetime.timezone.utc).strftime("%a, %d %b %Y %H:%M:%S GMT")


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    server_version = "HyPlayerL19Fixture/1.0"

    def log_message(self, fmt, *args):
        if self.server.log_path:
            with open(self.server.log_path, "a", encoding="utf-8") as fh:
                fh.write("%s %s\n" % (time.strftime("%Y-%m-%dT%H:%M:%S"), fmt % args))

    def _parts(self):
        parsed = urlparse(self.path)
        path = unquote(parsed.path)
        query = parsed.query
        return path, query

    def _consume_body(self):
        """Drain PROPFIND bodies so keep-alive does not parse XML as a request."""
        try:
            length = int(self.headers.get("Content-Length", "0") or "0")
        except ValueError:
            length = 0
        if length > 0:
            self.rfile.read(length)
            return
        if "chunked" in self.headers.get("Transfer-Encoding", "").lower():
            while True:
                line = self.rfile.readline().strip()
                if not line:
                    break
                try:
                    size = int(line.split(b";", 1)[0], 16)
                except ValueError:
                    break
                if size <= 0:
                    self.rfile.read(2)
                    break
                self.rfile.read(size)
                self.rfile.read(2)

    def _file_info(self, path):
        name = os.path.basename(path)
        if name not in FILES or (name == "broken.mp4" and self.server.break_broken):
            return None
        full = os.path.join(self.server.root, name)
        if not os.path.isfile(full):
            return None
        return name, full, FILES[name][0]

    def _propfind_xml(self, path):
        base = path if path.endswith("/") else path + "/"
        rows = [
            '<D:response><D:href>%s</D:href><D:propstat><D:prop>'
            '<D:resourcetype><D:collection/></D:resourcetype>'
            '<D:displayname>dav</D:displayname>'
            '</D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>' % base
        ]
        for name, (mime, _) in FILES.items():
            full = os.path.join(self.server.root, name)
            if not os.path.isfile(full):
                continue
            size = os.path.getsize(full)
            rows.append(
                '<D:response><D:href>%s%s</D:href><D:propstat><D:prop>'
                '<D:resourcetype/>'
                '<D:displayname>%s</D:displayname>'
                '<D:getcontentlength>%d</D:getcontentlength>'
                '<D:getcontenttype>%s</D:getcontenttype>'
                '<D:getlastmodified>%s</D:getlastmodified>'
                '</D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>'
                % (base, name, name, size, mime, iso_now())
            )
        body = (
            '<?xml version="1.0" encoding="utf-8"?>'
            '<D:multistatus xmlns:D="DAV:">%s</D:multistatus>' % "".join(rows)
        ).encode("utf-8")
        self.send_response(207)
        self.send_header("Content-Type", "application/xml; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_PROPFIND(self):
        self._consume_body()
        path, _ = self._parts()
        if not path.startswith("/dav"):
            self.send_error(404)
            return
        self._propfind_xml("/dav/")

    def _send_file(self, head_only=False):
        path, query = self._parts()
        info = self._file_info(path)
        if info is None:
            self.send_error(404)
            return
        name, full, mime = info
        size = os.path.getsize(full)
        start = 0
        end = size - 1
        status = 200
        range_header = self.headers.get("Range", "")
        if range_header.startswith("bytes="):
            spec = range_header[6:].split(",", 1)[0]
            left, _, right = spec.partition("-")
            try:
                if left:
                    start = int(left)
                if right:
                    end = int(right)
            except ValueError:
                self.send_error(416)
                return
            if start >= size or end < start:
                self.send_response(416)
                self.send_header("Content-Range", "bytes */%d" % size)
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            end = min(end, size - 1)
            status = 206
        length = end - start + 1
        # Deterministic Range evidence: log the request header and the exact
        # response window so a resume cannot be mistaken for a full 200.
        if range_header:
            self.log_message("range_request path=%s range=%r status=%d start=%d end=%d size=%d",
                             path, range_header, status, start, end, size)
        self.send_response(status)
        self.send_header("Content-Type", mime)
        self.send_header("Content-Length", str(length))
        self.send_header("Accept-Ranges", "bytes")
        if status == 206:
            self.send_header("Content-Range", "bytes %d-%d/%d" % (start, end, size))
        self.end_headers()
        if head_only:
            return
        fast = "fast=1" in query or name == "fast.mp4"
        delay = 0.0 if fast else self.server.delay
        # pause.mp4 is deliberately slow so pause/resume evidence has a wide,
        # deterministic window instead of racing a 1.8 MB transfer.
        if name == "pause.mp4":
            delay = max(delay, 0.5)
        with open(full, "rb") as fh:
            fh.seek(start)
            remaining = length
            while remaining > 0:
                chunk = fh.read(min(8192, remaining))
                if not chunk:
                    break
                self.wfile.write(chunk)
                remaining -= len(chunk)
                if delay > 0:
                    time.sleep(delay)

    def do_GET(self):
        self._consume_body()
        self._send_file(False)

    def do_HEAD(self):
        self._consume_body()
        self._send_file(True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", required=True)
    parser.add_argument("--port", type=int, default=18080)
    parser.add_argument("--delay", type=float, default=0.1)
    parser.add_argument("--log", default="")
    parser.add_argument("--break-broken", action="store_true", default=True)
    args = parser.parse_args()
    server = ThreadingHTTPServer(("0.0.0.0", args.port), Handler)
    server.root = args.root
    server.delay = args.delay
    server.log_path = args.log
    server.break_broken = args.break_broken
    print("serving %s on 0.0.0.0:%d" % (args.root, args.port), flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
