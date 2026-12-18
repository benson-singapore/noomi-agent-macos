#!/usr/bin/env python3
"""A tiny read-only file server for Noomi, to run next to Hermes.

Hermes tells Noomi about pictures and videos by their path on the server
("MEDIA:/opt/data/profiles/noomi/cache/scratch/lunch.png"), but its chat API cannot send
the file itself. This serves those files so the Mac app can fetch them.

  NOOMI_MEDIA_KEY=<the API_SERVER_KEY> python3 noomi-media-server.py --root /opt/data --port 8650

Then, in Noomi: Settings -> AI model -> "Media address":  http://<host>:8650/{path}

Safe by design: it needs the key (Authorization: Bearer ..., or X-API-Key), only serves files
inside --root (symlinks resolved), only picture / video / audio extensions, and never lists
directories. Range requests work, so videos can be seeked. Standard library only.
"""
import argparse
import hmac
import mimetypes
import os
import sys
import urllib.parse
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

ALLOWED = {
    ".png": "image/png", ".jpg": "image/jpeg", ".jpeg": "image/jpeg", ".gif": "image/gif",
    ".webp": "image/webp", ".bmp": "image/bmp", ".heic": "image/heic",
    ".mp4": "video/mp4", ".mov": "video/quicktime", ".m4v": "video/x-m4v", ".webm": "video/webm",
    ".mp3": "audio/mpeg", ".wav": "audio/wav", ".m4a": "audio/mp4", ".ogg": "audio/ogg",
    ".opus": "audio/ogg", ".aac": "audio/aac", ".flac": "audio/flac",
}


class Handler(BaseHTTPRequestHandler):
    server_version = "NoomiMedia/1"
    protocol_version = "HTTP/1.1"
    roots: list = []
    key: str = ""

    def log_message(self, fmt, *args):
        sys.stderr.write("%s %s\n" % (self.address_string(), fmt % args))

    def _fail(self, status: HTTPStatus, text: str = ""):
        body = (text or status.phrase).encode()
        self.send_response(status)
        self.send_header("Content-Type", "text/plain; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def _authorized(self) -> bool:
        given = self.headers.get("X-API-Key", "")
        auth = self.headers.get("Authorization", "")
        if auth.lower().startswith("bearer "):
            given = auth[7:]
        return bool(given) and hmac.compare_digest(given.strip(), self.key)

    def _resolve(self):
        raw = urllib.parse.unquote(urllib.parse.urlsplit(self.path).path)
        if "\x00" in raw:
            return None
        candidate = Path("/" + raw.lstrip("/"))
        try:
            real = candidate.resolve(strict=True)
        except (OSError, RuntimeError):
            return None
        if real.suffix.lower() not in ALLOWED or not real.is_file():
            return None
        for root in self.roots:
            if real == root or root in real.parents:
                return real
        return None

    def do_HEAD(self):
        self.do_GET()

    def do_GET(self):
        if urllib.parse.urlsplit(self.path).path in ("/health", "/healthz"):
            return self._fail(HTTPStatus.OK, "ok")
        if not self._authorized():
            return self._fail(HTTPStatus.UNAUTHORIZED, "Unauthorized")
        target = self._resolve()
        if target is None:
            return self._fail(HTTPStatus.NOT_FOUND, "Not found")
        size = target.stat().st_size
        start, end, status = 0, size - 1, HTTPStatus.OK
        spec = self.headers.get("Range", "")
        if spec.startswith("bytes=") and "," not in spec:
            first, _, last = spec[6:].partition("-")
            try:
                if first == "":
                    start = max(0, size - int(last))
                else:
                    start = int(first)
                    end = min(size - 1, int(last)) if last else size - 1
            except ValueError:
                return self._fail(HTTPStatus.BAD_REQUEST, "Bad range")
            if start > end or start >= size:
                self.send_response(HTTPStatus.REQUESTED_RANGE_NOT_SATISFIABLE)
                self.send_header("Content-Range", f"bytes */{size}")
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            status = HTTPStatus.PARTIAL_CONTENT
        length = end - start + 1
        self.send_response(status)
        self.send_header("Content-Type", ALLOWED.get(target.suffix.lower()) or mimetypes.guess_type(target.name)[0] or "application/octet-stream")
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Length", str(length))
        self.send_header("Cache-Control", "private, max-age=3600")
        self.send_header("X-Content-Type-Options", "nosniff")
        if status == HTTPStatus.PARTIAL_CONTENT:
            self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
        self.end_headers()
        if self.command == "HEAD":
            return
        with open(target, "rb") as handle:
            handle.seek(start)
            left = length
            while left > 0:
                chunk = handle.read(min(256 * 1024, left))
                if not chunk:
                    break
                try:
                    self.wfile.write(chunk)
                except (BrokenPipeError, ConnectionResetError):
                    return
                left -= len(chunk)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--root", action="append", required=True, help="a folder whose media may be served (repeatable)")
    parser.add_argument("--host", default="0.0.0.0")
    parser.add_argument("--port", type=int, default=8650)
    args = parser.parse_args()
    key = os.environ.get("NOOMI_MEDIA_KEY", "")
    if len(key) < 16:
        sys.exit("Set NOOMI_MEDIA_KEY to a secret of at least 16 characters (use the Hermes API_SERVER_KEY).")
    Handler.key = key
    Handler.roots = [Path(r).resolve() for r in args.root]
    print(f"Serving media from {', '.join(map(str, Handler.roots))} on {args.host}:{args.port}", file=sys.stderr)
    ThreadingHTTPServer((args.host, args.port), Handler).serve_forever()


if __name__ == "__main__":
    main()
