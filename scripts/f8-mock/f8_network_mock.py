#!/usr/bin/env python3
"""W2-F8 local mock: WebDAV PROPFIND/GET + DLNA SSDP/SOAP/DIDL.

This is a test harness, not product code. It serves the real sample media
files already in the repository (entry/src/main/resources/rawfile) so the
emulator plays actual bytes, not a fake "success" page.

Usage (host):
  python -I scripts/f8-mock/f8_network_mock.py --advertise-host 10.0.2.2

Defaults:
  WebDAV  http://0.0.0.0:8091/dav/   user demo / pass f8pass
  DLNA    http://0.0.0.0:8090/desc.xml
  SSDP    UDP 0.0.0.0:1900 (may be unavailable on Windows; --no-ssdp skips)

Emulator access:
  hdc -t 127.0.0.1:5555 rport tcp:8091 tcp:8091
  hdc -t 127.0.0.1:5555 rport tcp:8090 tcp:8090
  WebDAV URL in app: http://127.0.0.1:8091/dav/
  DLNA manual URL:  http://127.0.0.1:8090/desc.xml
  SSDP multicast/unicast may be isolated by the emulator; the manual URL path
  exercises the same description/SOAP/DIDL code.

Security: the mock binds 0.0.0.0 for emulator convenience, accepts only the
fixed demo credential, and logs method/path/status only (never Authorization).
"""

import argparse
import base64
import datetime
import email.utils
import os
import socket
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import quote, unquote, urlparse

ROOT = Path(__file__).resolve().parents[2]
RAWFILE = ROOT / "entry" / "src" / "main" / "resources" / "rawfile"
VIDEO = RAWFILE / "sample_video_75s.mp4"
AUDIO = RAWFILE / "sample_audio_90s.mp3"

WEBDAV_USER = "demo"
WEBDAV_PASS = "f8pass"
WEBDAV_USER_OVERRIDE = None
WEBDAV_PASS_OVERRIDE = None
DLNA_UDN = "uuid:f8f8f8f8-1234-5678-9abc-def012345678"
DLNA_ST = "urn:schemas-upnp-org:device:MediaServer:1"


def log(message):
    print(message, flush=True)


def basic_ok(header_value):
    if not header_value or not header_value.startswith("Basic "):
        return False
    try:
        decoded = base64.b64decode(header_value[6:]).decode("utf-8")
    except Exception:
        return False
    return decoded == (WEBDAV_USER_OVERRIDE or WEBDAV_USER) + ":" + (WEBDAV_PASS_OVERRIDE or WEBDAV_PASS)


def http_date(timestamp):
    return email.utils.formatdate(timestamp, usegmt=True)


def video_size():
    return VIDEO.stat().st_size


def audio_size():
    return AUDIO.stat().st_size


def response_entry(href, display, is_dir, size, content_type, prefix="D"):
    p = prefix + ":"
    resource_type = f"<{p}resourcetype><{p}collection/></{p}resourcetype>" if is_dir else \
        f"<{p}resourcetype/>"
    length = "" if is_dir else f"<{p}getcontentlength>{size}</{p}getcontentlength>"
    ctype = "" if is_dir else f"<{p}getcontenttype>{content_type}</{p}getcontenttype>"
    mtime = http_date((VIDEO.stat().st_mtime if not is_dir else VIDEO.stat().st_mtime))
    return (
        f"<{p}response>"
        f"<{p}href>{href}</{p}href>"
        f"<{p}propstat><{p}prop>"
        f"<{p}displayname>{display}</{p}displayname>"
        f"{resource_type}"
        f"{length}{ctype}"
        f"<{p}getlastmodified>{mtime}</{p}getlastmodified>"
        f"</{p}prop><{p}status>HTTP/1.1 200 OK</{p}status></{p}propstat>"
        f"</{p}response>"
    )


WEBDAV_TREE = {
    "/dav/": [
        ("/dav/Movies/", "电影", True, 0, ""),
        ("/dav/%E4%B8%AD%E6%96%87%20%E7%A9%BA%E6%A0%BC/", "中文 空格", True, 0, ""),
        ("/dav/empty/", "空目录", True, 0, ""),
        ("/dav/no-range/", "无 Range", True, 0, ""),
    ],
    "/dav/Movies/": [
        ("/dav/Movies/sample_video_75s.mp4", "sample_video_75s.mp4", False, video_size(), "video/mp4"),
        ("/dav/Movies/sample_audio_90s.mp3", "sample_audio_90s.mp3", False, audio_size(), "audio/mpeg"),
        ("/dav/Movies/notes.txt", "notes.txt", False, 18, "text/plain"),
    ],
    "/dav/%E4%B8%AD%E6%96%87%20%E7%A9%BA%E6%A0%BC/": [
        ("%E6%A0%B7%E4%BE%8B%20%E8%A7%86%E9%A2%91.mp4",
         "样例 视频.mp4", False, video_size(), "video/mp4"),
    ],
    "/dav/empty/": [],
    "/dav/no-range/": [
        ("/dav/no-range/norange.mp4", "norange.mp4", False, video_size(), "video/mp4"),
    ],
}


class WebDavHandler(BaseHTTPRequestHandler):
    server_version = "HyPlayerF8WebDAV/1.0"

    def log_message(self, fmt, *args):
        # Never log headers; BaseHTTPRequestHandler's default only logs request line.
        log("webdav " + (fmt % args))

    def _authorized(self):
        if basic_ok(self.headers.get("Authorization")):
            return True
        self.send_response(401)
        self.send_header("WWW-Authenticate", 'Basic realm="f8"')
        self.send_header("Content-Length", "0")
        self.end_headers()
        return False

    def _path_key(self, directory=True):
        parsed = urlparse(self.path)
        path = parsed.path
        if directory and not path.endswith("/"):
            path += "/"
        return path

    def do_PROPFIND(self):
        if not self._authorized():
            log("webdav PROPFIND 401")
            return
        depth = self.headers.get("Depth", "")
        content_type = self.headers.get("Content-Type", "")
        if depth != "1":
            body = b"PROPFIND requires Depth: 1\n"
            self.send_response(400)
            self.send_header("Content-Type", "text/plain; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            log("webdav PROPFIND 400 missing/invalid Depth")
            return
        if not content_type.lower().startswith("application/xml"):
            body = b"PROPFIND requires Content-Type: application/xml\n"
            self.send_response(415)
            self.send_header("Content-Type", "text/plain; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            log("webdav PROPFIND 415 missing/invalid Content-Type")
            return
        key = self._path_key()
        if key not in WEBDAV_TREE:
            self.send_response(404)
            self.send_header("Content-Length", "0")
            self.end_headers()
            log("webdav PROPFIND 404 " + key)
            return
        items = WEBDAV_TREE[key]
        # Prefix varies by server; both D: and lp1: appear to exercise localName matching.
        body = ('<?xml version="1.0" encoding="utf-8"?>'
                '<D:multistatus xmlns:D="DAV:" xmlns:lp1="DAV:">')
        body += response_entry(key, key.strip("/").split("/")[-1] or "dav", True, 0, "", "D")
        for index, item in enumerate(items):
            prefix = "lp1" if index % 2 == 0 else "D"
            body += response_entry(item[0], item[1], item[2], item[3], item[4], prefix)
        body += "</D:multistatus>"
        data = body.encode("utf-8")
        self.send_response(207)
        self.send_header("Content-Type", "application/xml; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)
        log(f"webdav PROPFIND 207 {key} items={len(items)}")

    def _serve_file(self, path, allow_range=True):
        if path.endswith("/norange.mp4"):
            allow_range = False
        try:
            size = os.path.getsize(path)
            with open(path, "rb") as handle:
                start = 0
                end = size - 1
                status = 200
                range_header = self.headers.get("Range")
                if allow_range and range_header and range_header.startswith("bytes="):
                    spec = range_header[6:].strip()
                    if "," not in spec:
                        left, _, right = spec.partition("-")
                        try:
                            if left:
                                start = int(left)
                                end = int(right) if right else size - 1
                            else:
                                start = max(0, size - int(right))
                                end = size - 1
                        except ValueError:
                            start, end = 0, size - 1
                        if start >= size or end < start:
                            self.send_response(416)
                            self.send_header("Content-Range", f"bytes */{size}")
                            self.send_header("Content-Length", "0")
                            self.end_headers()
                            return
                        end = min(end, size - 1)
                        status = 206
                length = end - start + 1
                self.send_response(status)
                self.send_header("Content-Type", "video/mp4" if path.endswith(".mp4") else
                                 ("audio/mpeg" if path.endswith(".mp3") else "text/plain"))
                self.send_header("Content-Length", str(length))
                self.send_header("Accept-Ranges", "bytes" if allow_range else "none")
                if status == 206:
                    self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
                self.end_headers()
                if self.command == "HEAD":
                    return
                handle.seek(start)
                remaining = length
                while remaining > 0:
                    chunk = handle.read(min(64 * 1024, remaining))
                    if not chunk:
                        break
                    self.wfile.write(chunk)
                    remaining -= len(chunk)
        except FileNotFoundError:
            self.send_response(404)
            self.send_header("Content-Length", "0")
            self.end_headers()

    def do_GET(self):
        if not self._authorized():
            log("webdav GET 401")
            return
        key = self._path_key(False)
        decoded = unquote(key)
        if decoded.startswith("/dav/Movies/"):
            name = decoded[len("/dav/Movies/"):]
            if name == "sample_video_75s.mp4":
                self._serve_file(str(VIDEO))
                log("webdav GET media sample_video_75s.mp4")
                return
            if name == "sample_audio_90s.mp3":
                self._serve_file(str(AUDIO))
                log("webdav GET media sample_audio_90s.mp3")
                return
            if name == "notes.txt":
                data = b"unsupported-format\n"
                self.send_response(200)
                self.send_header("Content-Type", "text/plain")
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)
                log("webdav GET notes.txt")
                return
        if decoded.startswith("/dav/中文 空格/") or decoded.startswith("/dav/%E4%B8%AD%E6%96%87"):
            self._serve_file(str(VIDEO))
            log("webdav GET media chinese-name")
            return
        if decoded.startswith("/dav/no-range/"):
            self._serve_file(str(VIDEO), allow_range=False)
            log("webdav GET media no-range")
            return
        self.send_response(404)
        self.send_header("Content-Length", "0")
        self.end_headers()
        log("webdav GET 404 " + key)

    def do_HEAD(self):
        self.do_GET()


DLNA_DESC = f"""<?xml version="1.0" encoding="utf-8"?>
<root xmlns="urn:schemas-upnp-org:device-1-0">
  <specVersion><major>1</major><minor>0</minor></specVersion>
  <device>
    <deviceType>urn:schemas-upnp-org:device:MediaServer:1</deviceType>
    <friendlyName>F8 Mock MediaServer</friendlyName>
    <manufacturer>HyPlayer</manufacturer>
    <modelName>F8 Mock DLNA</modelName>
    <UDN>{DLNA_UDN}</UDN>
    <serviceList>
      <service>
        <serviceType>urn:schemas-upnp-org:service:ConnectionManager:1</serviceType>
        <serviceId>urn:upnp-org:serviceId:ConnectionManager</serviceId>
        <controlURL>/cm</controlURL>
        <eventSubURL>/cme</eventSubURL>
        <SCPDURL>/cm.xml</SCPDURL>
      </service>
      <service>
        <serviceType>urn:schemas-upnp-org:service:ContentDirectory:1</serviceType>
        <serviceId>urn:upnp-org:serviceId:ContentDirectory</serviceId>
        <controlURL>/ctl</controlURL>
        <eventSubURL>/evt</eventSubURL>
        <SCPDURL>/scpd.xml</SCPDURL>
      </service>
    </serviceList>
  </device>
</root>
"""


def didl_container(object_id, parent_id, title, child_count):
    return (
        f'<container id="{object_id}" parentID="{parent_id}" restricted="1" childCount="{child_count}">'
        f"<dc:title>{title}</dc:title>"
        "<upnp:class>object.container.storageFolder</upnp:class>"
        "</container>"
    )


def didl_item(object_id, parent_id, title, url, protocol, size, duration=None, upnp_class="object.item.videoItem"):
    duration_attr = f' duration="{duration}"' if duration else ""
    return (
        f'<item id="{object_id}" parentID="{parent_id}" restricted="1">'
        f"<dc:title>{title}</dc:title>"
        f"<upnp:class>{upnp_class}</upnp:class>"
        f'<res protocolInfo="{protocol}" size="{size}"{duration_attr}>{url}</res>'
        "</item>"
    )


def didl_for_object(object_id, base_url):
    if object_id == "0":
        entries = [
            didl_container("1", "0", "Movies", 2),
            didl_container("2", "0", "中文 目录", 1),
            didl_item("3", "0", "sample_video_75s.mp4",
                      base_url + "/media/sample_video_75s.mp4",
                      "http-get:*:video/mp4:*", video_size(), "PT1M15S"),
            didl_item("4", "0", "notes.txt", base_url + "/media/notes.txt",
                      "http-get:*:text/plain:*", 18, None, "object.item"),
        ]
    elif object_id == "1":
        entries = [
            didl_item("5", "1", "sample_video_75s.mp4",
                      base_url + "/media/sample_video_75s.mp4",
                      "http-get:*:video/mp4:*", video_size(), "PT1M15S"),
            didl_item("6", "1", "sample_audio_90s.mp3",
                      base_url + "/media/sample_audio_90s.mp3",
                      "http-get:*:audio/mpeg:*", audio_size(), "PT1M30S",
                      "object.item.audioItem.musicTrack"),
        ]
    elif object_id == "2":
        entries = [
            didl_item("7", "2", "样例 视频.mp4",
                      base_url + "/media/sample_video_75s.mp4",
                      "http-get:*:video/mp4:*", video_size(), "PT1M15S"),
        ]
    else:
        return None, 0
    return entries, len(entries)


class DlnaHandler(BaseHTTPRequestHandler):
    server_version = "HyPlayerF8DLNA/1.0"

    def log_message(self, fmt, *args):
        log("dlna " + (fmt % args))

    def _base_url(self):
        host = self.headers.get("Host")
        if not host:
            host = f"{self.server.server_address[0]}:{self.server.server_address[1]}"
        return "http://" + host

    def do_GET(self):
        path = urlparse(self.path).path
        if path == "/desc.xml":
            data = DLNA_DESC.encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "text/xml; charset=utf-8")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
            log("dlna GET desc.xml")
            return
        if path.startswith("/media/"):
            name = path[len("/media/"):]
            if name == "sample_video_75s.mp4":
                self._serve(VIDEO, "video/mp4")
                log("dlna GET media video")
                return
            if name == "sample_audio_90s.mp3":
                self._serve(AUDIO, "audio/mpeg")
                log("dlna GET media audio")
                return
            if name == "notes.txt":
                data = b"unsupported-format\n"
                self.send_response(200)
                self.send_header("Content-Type", "text/plain")
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)
                log("dlna GET notes.txt")
                return
        self.send_response(404)
        self.send_header("Content-Length", "0")
        self.end_headers()
        log("dlna GET 404 " + path)

    def _serve(self, path, content_type):
        size = os.path.getsize(path)
        start, end = 0, size - 1
        status = 200
        range_header = self.headers.get("Range")
        if range_header and range_header.startswith("bytes="):
            spec = range_header[6:].strip()
            if "," not in spec:
                left, _, right = spec.partition("-")
                try:
                    start = int(left) if left else 0
                    end = int(right) if right else size - 1
                except ValueError:
                    start, end = 0, size - 1
                if start < size and end >= start:
                    end = min(end, size - 1)
                    status = 206
        length = end - start + 1
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(length))
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("transferMode.dlna.org", "Streaming")
        if status == 206:
            self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
        self.end_headers()
        if self.command == "HEAD":
            return
        with open(path, "rb") as handle:
            handle.seek(start)
            remaining = length
            while remaining > 0:
                chunk = handle.read(min(64 * 1024, remaining))
                if not chunk:
                    break
                self.wfile.write(chunk)
                remaining -= len(chunk)

    def do_HEAD(self):
        self.do_GET()

    def do_POST(self):
        path = urlparse(self.path).path
        if path != "/ctl":
            self.send_response(404)
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        length = int(self.headers.get("Content-Length", "0"))
        body = self.rfile.read(length).decode("utf-8", "replace")
        object_id = "0"
        start_index = 0
        requested = 200
        for tag, target in (("ObjectID", "object"), ("StartingIndex", "start"), ("RequestedCount", "count")):
            open_tag = f"<{tag}>"
            close_tag = f"</{tag}>"
            if open_tag in body:
                value = body.split(open_tag, 1)[1].split(close_tag, 1)[0].strip()
                if target == "object":
                    object_id = value
                elif target == "start":
                    start_index = int(value) if value.isdigit() else 0
                else:
                    requested = int(value) if value.isdigit() else 200
        base_url = self._base_url()
        entries, total = didl_for_object(object_id, base_url)
        if entries is None:
            fault = (
                '<?xml version="1.0"?><s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">'
                "<s:Body><s:Fault><faultcode>s:Client</faultcode><faultstring>UPnPError</faultstring>"
                "<detail><UPnPError xmlns=\"urn:schemas-upnp-org:control-1-0\">"
                "<errorCode>701</errorCode><errorDescription>No such object</errorDescription>"
                "</UPnPError></detail></s:Fault></s:Body></s:Envelope>"
            ).encode("utf-8")
            self.send_response(500)
            self.send_header("Content-Type", "text/xml; charset=utf-8")
            self.send_header("Content-Length", str(len(fault)))
            self.end_headers()
            self.wfile.write(fault)
            log("dlna SOAP 701 object=" + object_id)
            return
        page = entries[start_index:start_index + requested]
        page_didl = ('<DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" '
                     'xmlns:dc="http://purl.org/dc/elements/1.1/" '
                     'xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">' +
                     "".join(page) + "</DIDL-Lite>")
        escaped = (page_didl.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")
                   .replace('"', "&quot;"))
        soap = (
            '<?xml version="1.0" encoding="utf-8"?>'
            '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" '
            's:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">'
            "<s:Body><u:BrowseResponse xmlns:u=\"urn:schemas-upnp-org:service:ContentDirectory:1\">"
            f"<Result>{escaped}</Result>"
            f"<NumberReturned>{len(page)}</NumberReturned>"
            f"<TotalMatches>{total}</TotalMatches>"
            "<UpdateID>1</UpdateID>"
            "</u:BrowseResponse></s:Body></s:Envelope>"
        ).encode("utf-8")
        self.send_response(200)
        self.send_header("Content-Type", 'text/xml; charset="utf-8"')
        self.send_header("Content-Length", str(len(soap)))
        self.end_headers()
        self.wfile.write(soap)
        log(f"dlna SOAP 200 object={object_id} start={start_index} returned={len(page)} total={total}")


def ssdp_responder(advertise_host, http_port):
    try:
        sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM, socket.IPPROTO_UDP)
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        sock.bind(("0.0.0.0", 1900))
    except OSError as exc:
        log(f"ssdp disabled: bind 1900 failed ({exc})")
        return
    location = f"http://{advertise_host}:{http_port}/desc.xml"
    log(f"ssdp listening on 0.0.0.0:1900, LOCATION={location}")
    while True:
        try:
            data, addr = sock.recvfrom(4096)
        except OSError:
            break
        text = data.decode("utf-8", "replace")
        if not text.upper().startswith("M-SEARCH"):
            continue
        if "ssdp:discover" not in text.lower() and "mediaserver" not in text.lower():
            continue
        response = (
            "HTTP/1.1 200 OK\r\n"
            "CACHE-CONTROL: max-age=1800\r\n"
            f"LOCATION: {location}\r\n"
            f"ST: {DLNA_ST}\r\n"
            f"USN: {DLNA_UDN}::{DLNA_ST}\r\n"
            "SERVER: HyPlayer-F8-Mock/1.0 UPnP/1.1\r\n"
            "EXT:\r\n"
            "\r\n"
        ).encode("utf-8")
        sock.sendto(response, addr)
        log(f"ssdp M-SEARCH from {addr[0]}:{addr[1]} -> {location}")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--webdav-port", type=int, default=8091)
    parser.add_argument("--dlna-port", type=int, default=8090)
    parser.add_argument("--advertise-host", default="10.0.2.2",
                        help="host/IP the emulator uses to reach this machine (LOCATION)")
    parser.add_argument("--no-ssdp", action="store_true")
    parser.add_argument("--webdav-user", default=WEBDAV_USER)
    parser.add_argument("--webdav-pass", default=WEBDAV_PASS)
    args = parser.parse_args()

    global WEBDAV_USER_OVERRIDE, WEBDAV_PASS_OVERRIDE
    WEBDAV_USER_OVERRIDE = args.webdav_user
    WEBDAV_PASS_OVERRIDE = args.webdav_pass
    if not VIDEO.exists():
        raise SystemExit(f"missing sample video: {VIDEO}")
    if not AUDIO.exists():
        raise SystemExit(f"missing sample audio: {AUDIO}")

    webdav = ThreadingHTTPServer(("0.0.0.0", args.webdav_port), WebDavHandler)
    dlna = ThreadingHTTPServer(("0.0.0.0", args.dlna_port), DlnaHandler)
    threads = [
        threading.Thread(target=webdav.serve_forever, daemon=True),
        threading.Thread(target=dlna.serve_forever, daemon=True),
    ]
    if not args.no_ssdp:
        threads.append(threading.Thread(target=ssdp_responder,
                                        args=(args.advertise_host, args.dlna_port), daemon=True))
    for thread in threads:
        thread.start()
    log(f"webdav http://127.0.0.1:{args.webdav_port}/dav/ user={args.webdav_user} pass={args.webdav_pass}")
    log(f"dlna   http://127.0.0.1:{args.dlna_port}/desc.xml")
    try:
        threading.Event().wait()
    except KeyboardInterrupt:
        log("stopping")


if __name__ == "__main__":
    main()
