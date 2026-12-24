import json
import urllib.request

from bis_telemetry.server import TelemetryStore, serve
from bis_telemetry.sources import MockSource


def test_http_telemetry_and_dashboard() -> None:
    store = TelemetryStore(MockSource().read)
    store.start()
    httpd = serve(store, "127.0.0.1", 0)
    host, port = httpd.server_address[:2]
    try:
        with urllib.request.urlopen(f"http://{host}:{port}/telemetry", timeout=2) as response:
            payload = json.loads(response.read().decode("utf-8"))
        assert payload["schema"] == "bis.telemetry.v1"
        assert payload["source"] == "mock"
        assert payload["connected"] is True
        assert "speed" in payload["train"]

        with urllib.request.urlopen(f"http://{host}:{port}/health", timeout=2) as response:
            health = json.loads(response.read().decode("utf-8"))
        assert health["ok"] is True
        assert health["sdk_version"] == "25714832"
        assert health["game_steam_build"] == 25714832

        with urllib.request.urlopen(f"http://{host}:{port}/", timeout=2) as response:
            html = response.read().decode("utf-8")
        assert "Back in Service telemetry" in html
        assert "Levé dveře" in html
        assert "consist" in html
        assert "tooltip" in html
        assert "Mapa pražského metra" in html
        assert "Upravit rozložení" in html
        assert "SDK 25714832" in html
        assert "hra 25714832" in html

        with urllib.request.urlopen(f"http://{host}:{port}/static/trains/81-71.svg", timeout=2) as response:
            drawing = response.read()
        assert response.headers.get_content_type() == "image/svg+xml"
        assert b"<svg" in drawing

        with urllib.request.urlopen(f"http://{host}:{port}/static/trains/ecs.jpg", timeout=2) as response:
            photo = response.read()
        assert response.headers.get_content_type() == "image/jpeg"
        assert photo[:2] == b"\xff\xd8"

        with urllib.request.urlopen(f"http://{host}:{port}/map", timeout=2) as response:
            metro = json.loads(response.read().decode("utf-8"))
        assert metro["metro_lines"]
        assert metro["game_stations"]
        assert metro["transform"]["flip_y"] is True
    finally:
        store.stop()
        httpd.shutdown()
