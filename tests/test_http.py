import json
import urllib.request

from bis_telemetry import i18n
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
        assert payload["player_name"] == "Mock"
        assert "speed" in payload["train"]

        with urllib.request.urlopen(f"http://{host}:{port}/health", timeout=2) as response:
            health = json.loads(response.read().decode("utf-8"))
        assert health["ok"] is True
        assert health["sdk_version"] == "25714832.0.4.366"
        assert health["game_steam_build"] == 25714832

        with urllib.request.urlopen(f"http://{host}:{port}/", timeout=2) as response:
            html = response.read().decode("utf-8")
        assert "Back in Service komunitní rozšíření a SDK" in html
        assert "Levé dveře" in html
        assert "consist" in html
        assert "Žádná souprava." in html
        assert "tooltip" in html
        assert "Živá herní mapa" in html
        assert "zoomPlayer" in html
        assert "Vycentrovat na soupravu" in html
        assert "Multiplayer" in html
        assert "Hráč" in html
        assert "ecs.jpg" not in html
        assert "train-photo" not in html
        assert "81-71.svg" in html
        assert "Hráči na relay" in html

        with urllib.request.urlopen(f"http://{host}:{port}/texts", timeout=2) as response:
            texts = json.loads(response.read().decode("utf-8"))
        assert texts["language"] == "cs" and isinstance(texts["texts"], dict)

        with urllib.request.urlopen(f"http://{host}:{port}/mp", timeout=2) as response:
            mp_payload = json.loads(response.read().decode("utf-8"))
        assert mp_payload["schema"] == "bis.mp.v2"
        assert mp_payload["peers"] == []
        assert "Upravit rozložení" in html
        assert "SDK 25714832.0.4.366" in html
        assert "build 25714832" in html
        assert '<html lang="cs"' in html and '<script type="application/json" id="texts">{"language": "cs"' in html
        i18n.hear("ru")
        with urllib.request.urlopen(f"http://{host}:{port}/health", timeout=2) as response:
            assert json.loads(response.read())["language"] == i18n.language()

        with urllib.request.urlopen(f"http://{host}:{port}/static/trains/81-71.svg", timeout=2) as response:
            drawing = response.read()
        assert response.headers.get_content_type() == "image/svg+xml"
        assert b"<svg" in drawing

        with urllib.request.urlopen(f"http://{host}:{port}/map", timeout=2) as response:
            metro = json.loads(response.read().decode("utf-8"))
        assert metro["metro_lines"]
        assert metro["game_stations"]
        assert metro["transform"]["flip_y"] is True
    finally:
        store.stop()
        httpd.shutdown()
