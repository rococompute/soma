"""Stand-in graph feed and push-to-talk endpoint for check.sh.

Serves the feed over HTTP and the voice endpoint over HTTPS with a P-256
certificate, on 127.0.0.1 or the address given after the work directory. The file `mode` picks the voice behaviour per
connection: reply, refuse, wrong-cert (a different key the build doesn't pin),
transcript (only {"heard"}), slow (a transcript after four seconds) or down
(nothing listens on the voice port, as for an endpoint that went away).
"""
import base64
import hashlib
import http.server
import json
import ssl
import subprocess
import sys
import threading
import time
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
        mode = (work / "mode").read_text()
        if mode == "stages":
            count = len((work / "requests.log").read_text().splitlines())
            if count == 1:
                return self.send(200, b'{"heard":"Mars","reply":"Fourth planet"}')
            if count == 2:
                return self.send(503, b'{"heard":"Venus","stage":"agent","error":"target stopped"}')
            return self.send(422, b'{"stage":"transcription","error":"no speech"}')
        if mode == "no-speech":
            return self.send(422, b'{"stage":"transcription","error":"no speech was recognized"}')
        if mode == "refuse":
            return self.send(503, b'{"error": "Gizmo isn\'t running in RPC mode; start it with gizmo/scripts/start"}')
        if mode in ("transcript", "slow"):
            if mode == "slow":
                time.sleep(4)
            return self.send(200, b'{"heard": "test"}')
        self.send(200, json.dumps({"heard": "test", "reply": "Two threads are running.",
                                   "audio": {"type": "audio/mp4", "data": AUDIO}}).encode())


class Voice(http.server.ThreadingHTTPServer):
    def get_request(self):
        sock, address = self.socket.accept()
        mode = (work / "mode").read_text()
        return contexts["wrong" if mode == "wrong-cert" else "good"].wrap_socket(sock, server_side=True), address

    def handle_error(self, request, address):
        pass  # The app refusing the wrong certificate ends handshakes early.


def serve(server):
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server


feed = serve(http.server.ThreadingHTTPServer((HOST, 0), Handler))
voice = serve(Voice((HOST, 0), Handler))
port = voice.server_port
print(json.dumps({"feed": feed.server_port, "voice": port}), flush=True)
while True:
    time.sleep(0.1)
    down = (work / "mode").read_text() == "down"
    if down and voice:
        voice.shutdown()
        voice.server_close()
        voice = None
    elif not down and not voice:
        Voice.allow_reuse_address = True
        voice = serve(Voice((HOST, port), Handler))
