"""Single-user hiking API. Python 3.9+, no third-party dependencies."""
import argparse
import hashlib
import hmac
import json
import math
import os
from pathlib import Path
import re
import sqlite3
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit

ID = re.compile(r"^[A-Za-z0-9_-]{1,100}$")
MAX_BODY = 16 * 1024 * 1024

def number(value, low, high):
    return isinstance(value, (int, float)) and not isinstance(value, bool) and low <= value <= high and math.isfinite(value)

def validate_coordinate(value):
    return isinstance(value, dict) and number(value.get("latitude"), -90, 90) and number(value.get("longitude"), -180, 180) and (value.get("elevation") is None or number(value["elevation"], -1500, 15000))

def validate_trail(value):
    if not isinstance(value, dict) or not ID.fullmatch(str(value.get("id", ""))):
        raise ValueError("invalid trail id")
    if not all(isinstance(value.get(k), str) and 0 < len(value[k]) <= 1000 for k in ("name", "source")):
        raise ValueError("name and source required")
    points = value.get("points")
    if not isinstance(points, list) or not 2 <= len(points) <= 100000 or not all(validate_coordinate(p) for p in points):
        raise ValueError("invalid trail points")
    if len({(p["latitude"], p["longitude"]) for p in points}) < 2:
        raise ValueError("trail must have distinct points")
    if value.get("verifiedAt") is not None and not isinstance(value["verifiedAt"], str):
        raise ValueError("invalid verifiedAt")

def validate_hike(value, hike_id):
    if not isinstance(value, dict) or value.get("id") != hike_id or not number(value.get("startedAt"), 0, 1e12):
        raise ValueError("invalid hike")
    if value.get("trailID") is not None and not ID.fullmatch(str(value["trailID"])):
        raise ValueError("invalid trailID")
    end = value.get("endedAt")
    if end is None or not number(end, value["startedAt"], 1e12):
        raise ValueError("upload a completed hike")
    samples = value.get("samples")
    if not isinstance(samples, list) or len(samples) > 100000:
        raise ValueError("invalid samples")
    previous = value["startedAt"]
    for sample in samples:
        if not isinstance(sample, dict) or not number(sample.get("timestamp"), previous, end) or not validate_coordinate(sample.get("coordinate")) or not number(sample.get("horizontalAccuracy"), 0, 100000):
            raise ValueError("invalid or unordered sensor sample")
        previous = sample["timestamp"]
        for key, low, high in [("heartRate", 1, 300), ("steps", 0, 1000000), ("relativeAltitude", -15000, 15000), ("verticalAccuracy", 0, 100000)]:
            if sample.get(key) is not None and not number(sample[key], low, high):
                raise ValueError("invalid " + key)
        if sample.get("heartRateTimestamp") is not None and not number(sample["heartRateTimestamp"], 0, end + 5):
            raise ValueError("invalid heart rate timestamp")
        if sample.get("heartRate") is not None and sample.get("heartRateTimestamp") is None:
            raise ValueError("heart rate timestamp required")

class Store:
    def __init__(self, directory):
        self.root = Path(directory)
        self.root.mkdir(parents=True, exist_ok=True)
        (self.root / "trails").mkdir(exist_ok=True)
        (self.root / "maps").mkdir(exist_ok=True)
        self.database = self.root / "hikes.sqlite3"
        with self.connect() as db:
            db.execute("CREATE TABLE IF NOT EXISTS hikes (id TEXT PRIMARY KEY, body TEXT NOT NULL, digest TEXT NOT NULL)")
    def connect(self):
        return sqlite3.connect(self.database, timeout=10)
    def save_hike(self, value):
        body = json.dumps(value, ensure_ascii=False, sort_keys=True, separators=(",", ":"), allow_nan=False)
        digest = hashlib.sha256(body.encode()).hexdigest()
        with self.connect() as db:
            db.execute("BEGIN IMMEDIATE")
            existing = db.execute("SELECT digest FROM hikes WHERE id=?", (value["id"],)).fetchone()
            if existing and existing[0] != digest:
                return False
            db.execute("INSERT OR IGNORE INTO hikes VALUES (?, ?, ?)", (value["id"], body, digest))
        return True

class HikingServer(ThreadingHTTPServer):
    daemon_threads = True
    def __init__(self, address, directory, token):
        self.store = Store(directory)
        self.token = token
        super().__init__(address, Handler)

class Handler(BaseHTTPRequestHandler):
    server_version = "HikingAPI/1"
    def log_message(self, format, *args):
        # Avoid writing route IDs, coordinates, tokens, or request bodies to logs.
        pass
    def respond(self, status, body, content_type="application/json; charset=utf-8"):
        data = json.dumps(body, ensure_ascii=False, allow_nan=False).encode() if isinstance(body, (dict, list)) else body
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.end_headers()
        self.wfile.write(data)
    def do_GET(self): self.dispatch()
    def do_PUT(self): self.dispatch()
    def dispatch(self):
        path = urlsplit(self.path).path
        if path == "/health" and self.command == "GET":
            return self.respond(200, {"status": "ok", "schemaVersion": 1})
        expected = "Bearer " + self.server.token
        if not hmac.compare_digest(self.headers.get("Authorization", "").encode(), expected.encode()):
            return self.respond(401, {"error": "unauthorized"})
        parts = path.strip("/").split("/")
        if any(not ID.fullmatch(p) for p in parts):
            return self.respond(400, {"error": "invalid path"})
        try:
            if self.command == "GET" and parts == ["v1", "trails"]:
                trails = []
                for file in sorted((self.server.store.root / "trails").glob("*.json")):
                    value = json.loads(file.read_text()); validate_trail(value)
                    trails.append({k: value.get(k) for k in ("id", "name", "source", "verifiedAt")})
                return self.respond(200, trails)
            if self.command == "GET" and len(parts) == 3 and parts[:2] == ["v1", "trails"]:
                file = self.server.store.root / "trails" / (parts[2] + ".json")
                if file.is_file():
                    value = json.loads(file.read_text()); validate_trail(value)
                    return self.respond(200, value)
            if self.command == "GET" and parts == ["v1", "maps"]:
                manifests = []
                for file in sorted((self.server.store.root / "maps").glob("*/manifest.json")):
                    value = json.loads(file.read_text())
                    manifests.append({"id": value["id"], "attribution": value["attribution"]})
                return self.respond(200, manifests)
            if self.command == "GET" and len(parts) == 4 and parts[:2] == ["v1", "maps"] and parts[3] == "manifest":
                file = self.server.store.root / "maps" / parts[2] / "manifest.json"
                if file.is_file(): return self.respond(200, json.loads(file.read_text()))
            if self.command == "GET" and len(parts) == 7 and parts[:2] == ["v1", "maps"] and parts[3] == "tiles":
                z, x, y = (int(v) for v in parts[4:])
                if not 0 <= z <= 18 or not 0 <= x < 2**z or not 0 <= y < 2**z:
                    return self.respond(400, {"error": "invalid tile"})
                file = self.server.store.root / "maps" / parts[2] / str(z) / str(x) / (str(y) + ".png")
                if file.is_file(): return self.respond(200, file.read_bytes(), "image/png")
            if len(parts) == 3 and parts[:2] == ["v1", "hikes"]:
                if self.command == "PUT":
                    if self.headers.get_content_type() != "application/json":
                        return self.respond(415, {"error": "application/json required"})
                    if self.headers.get("Transfer-Encoding"):
                        return self.respond(400, {"error": "chunked bodies unsupported"})
                    size = int(self.headers.get("Content-Length", "0"))
                    if not 0 < size <= MAX_BODY:
                        return self.respond(413, {"error": "body must be between 1 and 16777216 bytes"})
                    self.connection.settimeout(15)
                    data = self.rfile.read(size)
                    if len(data) != size: raise ValueError("incomplete body")
                    value = json.loads(data, parse_constant=lambda _: (_ for _ in ()).throw(ValueError("nonfinite number")))
                    validate_hike(value, parts[2])
                    if not self.server.store.save_hike(value):
                        return self.respond(409, {"error": "id already contains a different hike"})
                    return self.respond(200, {"id": parts[2], "saved": True})
                if self.command == "GET":
                    with self.server.store.connect() as db:
                        row = db.execute("SELECT body FROM hikes WHERE id=?", (parts[2],)).fetchone()
                    if row: return self.respond(200, json.loads(row[0]))
            return self.respond(404, {"error": "not found"})
        except (ValueError, TypeError, KeyError, UnicodeError):
            return self.respond(400, {"error": "invalid data"})
        except (OSError, sqlite3.Error):
            return self.respond(503, {"error": "storage unavailable"})

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8787)
    parser.add_argument("--data", default=str(Path(__file__).parent / "data"))
    args = parser.parse_args()
    token = os.environ.get("HIKING_API_TOKEN", "")
    if len(token) < 24: parser.error("set HIKING_API_TOKEN to a random token of at least 24 characters")
    server = HikingServer((args.host, args.port), args.data, token)
    print("Hiking API listening on %s:%d" % server.server_address)
    try: server.serve_forever()
    except KeyboardInterrupt: pass
    finally: server.server_close()

if __name__ == "__main__": main()
