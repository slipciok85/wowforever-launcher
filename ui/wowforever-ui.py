#!/usr/bin/env python3
# Local web UI for WoW Forever Launcher.
# Serves a Battle.net-style window on 127.0.0.1 and calls back into the
# `wowforever` shell launcher. It never handles your Blizzard password:
# signing in happens in the real Battle.net window (once, "Remember me").
import json
import os
import secrets
import socketserver
import subprocess
import threading
import time
import urllib.parse
from http.server import BaseHTTPRequestHandler

HERE = os.path.dirname(os.path.abspath(__file__))
BIN = os.environ.get("WOWFOREVER_BIN") or os.path.expanduser("~/.local/bin/wowforever")
TOKEN = secrets.token_urlsafe(16)
IDLE_LIMIT = 15 * 60          # no request for 15 minutes: the window is gone, stop
last_seen = time.monotonic()

# endpoint -> fixed argument list for `wowforever`. No user text is ever
# passed to the shell, so the API cannot be used to run arbitrary commands.
ACTIONS = {
    "play":    ["play"],
    "signin":  ["bnet"],
    "stop":    ["stop"],
    "addons":  ["addons"],
    "update":  ["update"],
    "install": ["install"],
    "use":     ["use"],
    "log":     ["log"],
    "background":       ["background"],
    "background_reset": ["background", "--remove"],
}


def spawn(args):
    """Run `wowforever <args>` detached; never block the request."""
    try:
        subprocess.Popen(
            [BIN, *args],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
            stdin=subprocess.DEVNULL, start_new_session=True,
        )
        return True
    except Exception:
        return False


def status():
    try:
        out = subprocess.run([BIN, "status"], capture_output=True, text=True,
                             timeout=20).stdout.strip()
        return json.loads(out)
    except Exception:
        return {"installed": False, "error": True}


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def setup(self):
        global last_seen
        last_seen = time.monotonic()
        super().setup()

    # --- guards -------------------------------------------------------------
    def _host_ok(self):
        host = self.headers.get("Host", "").split(":")[0]
        return host in ("127.0.0.1", "localhost")

    def _auth(self, q):
        tok = (q.get("t", [""])[0]) or self.headers.get("X-Token", "")
        return bool(tok) and secrets.compare_digest(tok, TOKEN)

    def _send(self, code, body=b"", ctype="text/plain"):
        if isinstance(body, str):
            body = body.encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        if body:
            try:
                self.wfile.write(body)
            except BrokenPipeError:
                pass

    # --- routes -------------------------------------------------------------
    def do_GET(self):
        u = urllib.parse.urlparse(self.path)
        q = urllib.parse.parse_qs(u.query)
        if not self._host_ok():
            return self._send(403, "forbidden")
        if u.path in ("/", "/index.html"):
            try:
                with open(os.path.join(HERE, "index.html"), "rb") as f:
                    return self._send(200, f.read(), "text/html; charset=utf-8")
            except OSError:
                return self._send(500, "ui missing")
        if u.path == "/background":
            # A background picture the user chose ("wowforever background <file>").
            for ext, ctype in (("jpg", "image/jpeg"), ("jpeg", "image/jpeg"),
                               ("png", "image/png"), ("webp", "image/webp")):
                p = os.path.join(HERE, "background." + ext)
                if os.path.exists(p):
                    with open(p, "rb") as f:
                        return self._send(200, f.read(), ctype)
            return self._send(404, "no background")
        if u.path == "/game-logo":
            # A logo the user placed themselves ("wowforever logo <file>").
            for ext, ctype in (("png", "image/png"), ("jpg", "image/jpeg"),
                               ("jpeg", "image/jpeg"), ("webp", "image/webp"),
                               ("svg", "image/svg+xml")):
                p = os.path.join(HERE, "game-logo." + ext)
                if os.path.exists(p):
                    with open(p, "rb") as f:
                        return self._send(200, f.read(), ctype)
            return self._send(404, "no logo")
        if u.path == "/api/status":
            if not self._auth(q):
                return self._send(403, "forbidden")
            return self._send(200, json.dumps(status()), "application/json")
        return self._send(404, "not found")

    def do_POST(self):
        u = urllib.parse.urlparse(self.path)
        q = urllib.parse.parse_qs(u.query)
        if not self._host_ok() or not self._auth(q):
            return self._send(403, "forbidden")
        name = u.path[5:] if u.path.startswith("/api/") else ""
        if name in ("gpu", "optimize", "hidebnet"):
            mode = q.get("mode", [""])[0]
            if mode not in ("on", "off"):
                return self._send(400, "bad mode")
            spawn([name, mode])
            return self._send(200, '{"ok":true}', "application/json")
        if name == "quit":
            threading.Thread(target=self.server.shutdown, daemon=True).start()
            return self._send(200, "bye")
        if name in ACTIONS:
            spawn(ACTIONS[name])
            return self._send(200, '{"ok":true}', "application/json")
        return self._send(404, "not found")


def main():
    srv = socketserver.ThreadingTCPServer(("127.0.0.1", 0), Handler)
    srv.daemon_threads = True
    port = srv.server_address[1]
    # First line of stdout is the URL the launcher opens.
    print(f"http://127.0.0.1:{port}/?t={TOKEN}", flush=True)

    def watchdog():
        while True:
            time.sleep(30)
            if time.monotonic() - last_seen > IDLE_LIMIT:
                srv.shutdown()
                return
    threading.Thread(target=watchdog, daemon=True).start()
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
