#!/usr/bin/env python3
"""A small private-LAN catalog backend for the SwiftUI example."""
import argparse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import uuid


class Catalog(BaseHTTPRequestHandler):
    def reply(self, status, text):
        data = text.encode()
        self.send_response(status)
        self.send_header("Content-Type", "text/plain; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path != "/catalog":
            return self.reply(404, "Unknown path")
        self.reply(200, "\n".join(p.name for p in sorted(self.server.catalog.glob("item-*"))))

    def do_POST(self):
        if self.path != "/catalog":
            return self.reply(404, "Unknown path")
        kind = self.headers.get_content_type()
        suffix = {"text/plain": ".txt", "image/jpeg": ".jpg", "audio/mp4": ".m4a"}.get(kind)
        if suffix is None:
            return self.reply(415, "Unsupported media type")
        try:
            length = int(self.headers["Content-Length"])
        except (TypeError, ValueError):
            return self.reply(411, "Supply a content length")
        if not 0 < length <= 64 * 1024 * 1024:
            return self.reply(413, "Expected 1 byte to 64 MiB")
        path = self.server.catalog / ("item-" + uuid.uuid4().hex + suffix)
        stage = path.with_suffix(".partial")
        try:
            with stage.open("xb") as f:
                remaining = length
                while remaining:
                    chunk = self.rfile.read(min(65536, remaining))
                    if not chunk:
                        return self.reply(400, "Incomplete body")
                    f.write(chunk)
                    remaining -= len(chunk)
            stage.rename(path)
        finally:
            stage.unlink(missing_ok=True)
        self.reply(201, f"stored {kind} ({length} bytes)")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bind", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8765)
    parser.add_argument("--directory", type=Path, required=True)
    args = parser.parse_args()
    args.directory.mkdir(parents=True, exist_ok=True)
    with ThreadingHTTPServer((args.bind, args.port), Catalog) as server:
        server.catalog = args.directory
        print(f"http://{args.bind}:{server.server_port}/catalog", flush=True)
        server.serve_forever()
