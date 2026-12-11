"""Stand-in graph feed and push-to-talk endpoint for check.sh.

Serves the feed over HTTP and the voice endpoint over HTTPS with a P-256
certificate, on 127.0.0.1 or the address given after the work directory. The file `mode` picks the voice behaviour per
connection: reply, refuse, or wrong-cert (a different key the build doesn't pin).
"""
import base64
import hashlib
import http.server
import json
import ssl
import subprocess
import sys
import threading
from pathlib import Path

work = Path(sys.argv[1])
HOST = sys.argv[2] if len(sys.argv) > 2 else "127.0.0.1"
KEY = "f" * 64


def certificate(name):
    subprocess.run(["openssl", "req", "-x509", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:prime256v1",
                    "-nodes", "-keyout", work / f"{name}.key", "-out", work / f"{name}.pem", "-days", "2",
                    "-subj", "/CN=voice test", "-addext", f"subjectAltName=IP:{HOST}"],
                   check=True, capture_output=True)
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(work / f"{name}.pem", work / f"{name}.key")
    return context


contexts = {"good": certificate("good"), "wrong": certificate("wrong")}
der = subprocess.run(["openssl", "x509", "-in", work / "good.pem", "-pubkey", "-noout"],
                     check=True, capture_output=True).stdout
spki = subprocess.run(["openssl", "pkey", "-pubin", "-outform", "der"], input=der,
                      check=True, capture_output=True).stdout
(work / "pin").write_text("sha256/" + base64.b64encode(hashlib.sha256(spki).digest()).decode())
(work / "key").write_text(KEY + "\n")
(work / "mode").write_text("reply")
subprocess.run(["say", "-o", work / "reply.m4a", "--data-format=aac", "Two threads are running."], check=True)
AUDIO = base64.b64encode((work / "reply.m4a").read_bytes()).decode()
FEED = json.dumps({"version": 1, "metrics": {"workers": 1}, "nodes": [
    {"id": "agora", "label": "Agora", "x": 0, "y": 0, "rgb": 0x93a1a1},
    {"id": "gizmo", "label": "gizmo", "parent": "agora", "x": 40, "y": 30, "rgb": 0xeee8d5}]}).encode()


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def send(self, status, body, kind="application/json"):
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        self.send(200, FEED) if self.path == "/graph" else self.send(404, b"{}")

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", "0")))
        with (work / "requests.log").open("a") as log:
            log.write(json.dumps({"path": self.path, "type": self.headers.get("Content-Type"),
                                  "authorized": self.headers.get("Authorization") == "Bearer " + KEY,
                                  "bytes": len(body), "ftyp": body[4:8] == b"ftyp"}) + "\n")
        if (work / "mode").read_text() == "refuse":
            return self.send(503, b'{"error": "Gizmo isn\'t running in RPC mode; start it with gizmo/scripts/start"}')
        self.send(200, json.dumps({"heard": "test", "reply": "Two threads are running.",
                                   "audio": {"type": "audio/mp4", "data": AUDIO}}).encode())


class Voice(http.server.ThreadingHTTPServer):
    def get_request(self):
        sock, address = self.socket.accept()
        mode = (work / "mode").read_text()
        return contexts["wrong" if mode == "wrong-cert" else "good"].wrap_socket(sock, server_side=True), address

    def handle_error(self, request, address):
        pass  # The app refusing the wrong certificate ends handshakes early.


feed = http.server.ThreadingHTTPServer((HOST, 0), Handler)
voice = Voice((HOST, 0), Handler)
for server in (feed, voice):
    threading.Thread(target=server.serve_forever, daemon=True).start()
print(json.dumps({"feed": feed.server_port, "voice": voice.server_port}), flush=True)
threading.Event().wait()
