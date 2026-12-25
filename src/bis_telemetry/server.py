from __future__ import annotations

import json
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any, Callable
from urllib.parse import urlparse

from . import (
    GAME_BUILD_DATE,
    GAME_NAME,
    GAME_PROJECT_VERSION,
    GAME_STEAM_APP_ID,
    GAME_STEAM_BUILD,
    __version__,
)
from .mapdata import load_map
from .model import TelemetrySnapshot

STATIC_DIR = Path(__file__).with_name("static")
STATIC_TYPES = {
    ".svg": "image/svg+xml",
    ".jpg": "image/jpeg",
    ".jpeg": "image/jpeg",
    ".png": "image/png",
    ".webp": "image/webp",
}


def dashboard_html() -> str:
    return Path(__file__).with_name("dashboard.html").read_text(encoding="utf-8")


def static_file(url_path: str) -> tuple[bytes, str] | None:
    relative = url_path.removeprefix("/static/").replace("\\", "/")
    if not relative or relative.startswith("/") or ".." in relative.split("/"):
        return None
    target = (STATIC_DIR / relative).resolve()
    root = STATIC_DIR.resolve()
    if root not in target.parents or not target.is_file():
        return None
    content_type = STATIC_TYPES.get(target.suffix.lower())
    if content_type is None:
        return None
    return target.read_bytes(), content_type


class TelemetryStore:
    def __init__(self, reader: Callable[[], TelemetrySnapshot]) -> None:
        self._reader = reader
        self._lock = threading.Lock()
        self._snapshot = reader()
        self._stop = threading.Event()
        self._thread = threading.Thread(target=self._loop, daemon=True)

    def start(self) -> None:
        self._thread.start()

    def stop(self) -> None:
        self._stop.set()

    def latest(self) -> TelemetrySnapshot:
        with self._lock:
            return self._snapshot

    def _loop(self) -> None:
        while not self._stop.is_set():
            snapshot = self._reader()
            with self._lock:
                self._snapshot = snapshot
            time.sleep(0.05)


def make_handler(store: TelemetryStore, mp_reader: Callable[[], dict[str, Any]] | None = None):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, format: str, *args) -> None:  # noqa: A003
            return

        def _send(self, code: int, body: bytes, content_type: str) -> None:
            self.send_response(code)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Access-Control-Allow-Origin", "*")
            self.end_headers()
            self.wfile.write(body)

        def do_GET(self) -> None:  # noqa: N802
            path = urlparse(self.path).path
            if path in {"/", "/index.html"}:
                self._send(200, dashboard_html().encode("utf-8"), "text/html; charset=utf-8")
                return
            if path.startswith("/static/"):
                found = static_file(path)
                if found is None:
                    self._send(404, b'{"error":"not found"}', "application/json")
                    return
                body, content_type = found
                self._send(200, body, content_type)
                return
            if path == "/health":
                payload = {
                    "ok": True,
                    "connected": store.latest().connected,
                    "sdk_version": __version__,
                    "game_name": GAME_NAME,
                    "game_steam_app_id": GAME_STEAM_APP_ID,
                    "game_steam_build": GAME_STEAM_BUILD,
                    "game_build_date": GAME_BUILD_DATE,
                    "game_project_version": GAME_PROJECT_VERSION,
                }
                self._send(200, json.dumps(payload).encode("utf-8"), "application/json")
                return
            if path == "/telemetry":
                payload = store.latest().to_dict()
                self._send(200, json.dumps(payload, ensure_ascii=False).encode("utf-8"), "application/json")
                return
            if path == "/mp":
                payload = mp_reader() if mp_reader else {
                    "schema": "bis.mp.v1",
                    "connected": False,
                    "peers": [],
                    "notes": ["Multiplayer session is not running."],
                }
                self._send(200, json.dumps(payload, ensure_ascii=False).encode("utf-8"), "application/json")
                return
            if path == "/map":
                payload = load_map()
                self._send(200, json.dumps(payload, ensure_ascii=False).encode("utf-8"), "application/json")
                return
            self._send(404, b'{"error":"not found"}', "application/json")

    return Handler


def serve(
    store: TelemetryStore,
    host: str,
    port: int,
    mp_reader: Callable[[], dict] | None = None,
) -> ThreadingHTTPServer:
    server = ThreadingHTTPServer((host, port), make_handler(store, mp_reader))
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    return server
