#!/usr/bin/env python3
"""
localTunes Companion Bridge — Zero-Dependency Wi-Fi Auto-Import for Apple Music & iTunes.
Run on the Mac or Windows PC signed into your Apple Music / iTunes library:

    curl -fsSL https://localtunes.soliman.cfd/bridge.py | python3 -

Any MP3 pushed from the localTunes iOS app lands directly inside Apple Music / iTunes's
"Automatically Add to Music" (or "Automatically Add to iTunes") folder, triggering
immediate local import and iCloud Music Library sync without overwriting existing tracks.
"""

from __future__ import annotations

import cgi
import json
import os
import platform
import re
import socket
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path


def detect_auto_add_folder() -> Path:
    custom = os.environ.get("LOCALTUNES_AUTO_ADD_DIR")
    if custom:
        p = Path(custom).expanduser()
        p.mkdir(parents=True, exist_ok=True)
        return p

    home = Path.home()
    candidates = [
        # macOS Apple Music app
        home / "Music" / "Music" / "Media.localized" / "Automatically Add to Music.localized",
        home / "Music" / "Music" / "Media" / "Automatically Add to Music",
        # Windows standalone Apple Music app
        home / "Music" / "Apple Music" / "Apple Music Media" / "Automatically Add to Apple Music",
        # Windows & legacy macOS iTunes
        home / "Music" / "iTunes" / "iTunes Media" / "Automatically Add to iTunes",
        home / "Music" / "iTunes" / "iTunes Media" / "Automatically Add to Music",
    ]
    for candidate in candidates:
        if candidate.exists():
            return candidate

    # Fallback: create a clean localTunes folder inside Music if Apple Music hasn't initialized one yet
    if platform.system() == "Darwin":
        fallback = home / "Music" / "Music" / "Media.localized" / "Automatically Add to Music.localized"
    elif platform.system() == "Windows":
        fallback = home / "Music" / "Apple Music" / "Apple Music Media" / "Automatically Add to Apple Music"
    else:
        fallback = home / "Music" / "localTunes_Inbox"
    fallback.mkdir(parents=True, exist_ok=True)
    return fallback


def get_lan_ip() -> str:
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(("8.8.8.8", 80))
        ip = s.getsockname()[0]
        s.close()
        return ip
    except Exception:
        return "127.0.0.1"


def sanitize_filename(name: str) -> str:
    base = Path(name).name
    cleaned = re.sub(r'[\\/:*?"<>|]+', "_", base).strip()
    if not cleaned.lower().endswith(".mp3"):
        cleaned += ".mp3"
    return cleaned or "track.mp3"


AUTO_ADD_DIR = detect_auto_add_folder()


class BridgeHandler(BaseHTTPRequestHandler):
    def _send_json(self, code: int, payload: dict) -> None:
        raw = json.dumps(payload).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(raw)))
        self.send_header("Access-Control-Allow-Origin", "*")
        self.end_headers()
        self.wfile.write(raw)

    def do_OPTIONS(self) -> None:
        self.send_response(204)
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
        self.send_header("Access-Control-Allow-Headers", "*")
        self.end_headers()

    def do_GET(self) -> None:
        if self.path.rstrip("/") in ("", "/health"):
            self._send_json(
                200,
                {
                    "status": "ok",
                    "service": "localTunes-bridge",
                    "platform": platform.system(),
                    "autoAddFolder": str(AUTO_ADD_DIR),
                },
            )
            return
        self._send_json(404, {"error": "Not found"})

    def do_POST(self) -> None:
        if self.path.rstrip("/") != "/ingest":
            self._send_json(404, {"error": "Not found"})
            return

        ctype = self.headers.get("Content-Type", "")
        if "multipart/form-data" not in ctype:
            self._send_json(400, {"error": "Expected multipart/form-data with 'file'"})
            return

        try:
            form = cgi.FieldStorage(
                fp=self.rfile,
                headers=self.headers,
                environ={"REQUEST_METHOD": "POST", "CONTENT_TYPE": ctype},
            )
            if "file" not in form:
                self._send_json(400, {"error": "Missing 'file' field"})
                return
            item = form["file"]
            data = item.file.read()
            if not data:
                self._send_json(400, {"error": "Empty upload"})
                return

            filename = sanitize_filename(item.filename or "track.mp3")
            dest = AUTO_ADD_DIR / filename
            counter = 2
            while dest.exists():
                stem = Path(filename).stem
                dest = AUTO_ADD_DIR / f"{stem} ({counter}).mp3"
                counter += 1

            dest.write_bytes(data)
            print(f"[localTunes] Imported -> {dest}")
            self._send_json(200, {"status": "imported", "path": str(dest), "bytes": len(data)})
        except Exception as exc:
            self._send_json(500, {"error": str(exc)})

    def log_message(self, fmt: str, *args) -> None:
        sys.stderr.write(f"[bridge] {fmt % args}\n")


def main() -> None:
    port = int(os.environ.get("LOCALTUNES_BRIDGE_PORT", "8765"))
    lan_ip = get_lan_ip()
    print("=" * 60)
    print(" localTunes Apple Music / iTunes Wi-Fi Bridge")
    print("=" * 60)
    print(f" Auto-Add Folder : {AUTO_ADD_DIR}")
    print(f" Bridge URL      : http://{lan_ip}:{port}")
    print(" Enter this URL in localTunes (iOS) -> Sync -> Bridge URL")
    print("=" * 60)

    server = HTTPServer(("0.0.0.0", port), BridgeHandler)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nBridge stopped.")


if __name__ == "__main__":
    main()
