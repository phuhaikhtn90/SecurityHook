"""Run the local SecurityHook settings page."""
import argparse
import hashlib
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
import os
from pathlib import Path
import sys
from tempfile import NamedTemporaryFile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "secret-guard"))
from guard import load_catalog
from policy import MAX_POLICY_BYTES, POLICY_PATH, load_policy, validate_policy

ASSETS = {
    "/": ("index.html", "text/html"),
    "/style.css": ("style.css", "text/css"),
    "/app.js": ("app.js", "text/javascript"),
}


def encode(value):
    return (json.dumps(value, ensure_ascii=False, indent=2) + "\n").encode("utf-8")


def revision(policy):
    return hashlib.sha256(encode(policy)).hexdigest()


def write_atomic(path, contents):
    with NamedTemporaryFile(dir=path.parent, delete=False) as handle:
        temporary = Path(handle.name)
        try:
            handle.write(contents)
            handle.flush()
            os.fsync(handle.fileno())
            handle.close()
            os.replace(temporary, path)
        finally:
            temporary.unlink(missing_ok=True)


class SettingsHandler(BaseHTTPRequestHandler):
    def reply(self, status, data, media="application/json"):
        if not isinstance(data, bytes):
            data = encode(data)
        self.send_response(status)
        self.send_header("Content-Type", media + "; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Content-Security-Policy", "default-src 'self'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'")
        self.end_headers()
        self.wfile.write(data)

    def verify_host(self, writing=False):
        origin = f"http://127.0.0.1:{self.server.server_port}"
        allowed = self.headers.get("Host") == origin.removeprefix("http://")
        if writing:
            allowed = allowed and self.headers.get("Origin") == origin
        if not allowed:
            self.reply(403, {"error": "Only the local settings page can access this endpoint."})
        return allowed

    def do_GET(self):
        if not self.verify_host():
            return
        if self.path in ASSETS:
            name, media = ASSETS[self.path]
            self.reply(200, Path(__file__).with_name(name).read_bytes(), media)
        elif self.path == "/api/settings":
            catalog, _ = load_catalog()
            policy = load_policy()
            self.reply(200, {"rules": catalog["rules"], "policy": policy, "revision": revision(policy)})
        else:
            self.reply(404, {"error": "Page not found."})

    def do_PUT(self):
        if not self.verify_host(writing=True):
            return
        if self.path != "/api/settings":
            self.reply(404, {"error": "Page not found."})
            return
        if self.headers.get_content_type() != "application/json":
            self.reply(415, {"error": "A JSON request body is required."})
            return
        try:
            size = int(self.headers.get("Content-Length", "0"))
            if not 0 < size <= MAX_POLICY_BYTES:
                raise ValueError("Settings exceed the size limit.")
            payload = json.loads(self.rfile.read(size))
            current = load_policy()
            if payload["revision"] != revision(current):
                self.reply(409, {"error": "Settings changed elsewhere. Reload the page before saving."})
                return
            catalog, _ = load_catalog()
            policy = validate_policy(payload["policy"], {rule["id"] for rule in catalog["rules"]})
            encoded = encode(policy)
            if len(encoded) > MAX_POLICY_BYTES:
                raise ValueError("Settings exceed the size limit.")
            write_atomic(POLICY_PATH, encoded)
        except (ValueError, KeyError, TypeError, RecursionError) as error:
            self.reply(400, {"error": str(error)})
            return
        except OSError:
            self.reply(500, {"error": "Could not write policy.json. Check the project folder permissions."})
            return

        synced = True
        try:
            overlay = {"enabled": policy["channels"]["slack"], "rules": {
                key: {field: value for field, value in rule.items() if field in {"slack", "label"}}
                for key, rule in policy["rules"].items()
            }}
            write_atomic(ROOT / "slack-extension" / "policy.generated.js",
                         b"const securityHookSlackPolicy = " + encode(overlay).rstrip() + b";\n")
        except OSError:
            synced = False
        self.reply(200, {"revision": revision(policy), "webSynced": synced})


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", type=int, default=8765)
    args = parser.parse_args()
    with HTTPServer(("127.0.0.1", args.port), SettingsHandler) as server:
        server.timeout = 10
        print(f"SecurityHook settings: http://127.0.0.1:{server.server_port}/", flush=True)
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass
