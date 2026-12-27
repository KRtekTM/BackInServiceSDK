import json
import urllib.request

from bis_telemetry.runtime import BridgeRuntime, choose_source


def test_choose_source_keeps_explicit_mode() -> None:
    assert choose_source("mock") == "mock"
    assert choose_source("live") == "live"
    assert choose_source("ue4ss") == "ue4ss"


def test_auto_prefers_installed_ue4ss(monkeypatch) -> None:
    monkeypatch.setattr("bis_telemetry.runtime.find_shipping_pid", lambda: 123)
    monkeypatch.setattr(
        "bis_telemetry.runtime.inspect_install",
        lambda: type("Status", (), {"telemetry_mod": True})(),
    )
    assert choose_source("auto") == "ue4ss"


def test_auto_uses_live_without_ue4ss(monkeypatch) -> None:
    monkeypatch.setattr("bis_telemetry.runtime.find_shipping_pid", lambda: 123)
    monkeypatch.setattr(
        "bis_telemetry.runtime.inspect_install",
        lambda: type("Status", (), {"telemetry_mod": False})(),
    )
    assert choose_source("auto") == "live"


def test_auto_uses_mock_when_nothing_is_available(monkeypatch) -> None:
    monkeypatch.setattr("bis_telemetry.runtime.find_shipping_pid", lambda: None)
    monkeypatch.setattr(
        "bis_telemetry.runtime.inspect_install",
        lambda: type("Status", (), {"telemetry_mod": False})(),
    )
    assert choose_source("auto") == "mock"


def test_bridge_runtime_serves_dashboard() -> None:
    runtime = BridgeRuntime()
    kind = runtime.start(source="mock", port=0, name="Tester")
    host, port = runtime.httpd.server_address[:2]
    try:
        assert kind == "mock"
        with urllib.request.urlopen(f"http://{host}:{port}/telemetry", timeout=2) as response:
            payload = json.loads(response.read().decode("utf-8"))
        assert payload["source"] == "mock"
        assert payload["player_name"] == "Mock"
        with urllib.request.urlopen(f"http://{host}:{port}/", timeout=2) as response:
            html = response.read().decode("utf-8")
        assert "Otevřít" not in html
        assert "Back in Service neoficiální komunitní SDK" in html
    finally:
        runtime.stop()
    assert runtime.running is False
    runtime.start_relay("127.0.0.1", 27133)
    try:
        assert runtime.relay_running is True
        runtime.start(
            source="mock",
            port=0,
            multiplayer=True,
            name="Tester",
            relay_host="127.0.0.1",
            relay_port=27133,
        )
        host, port = runtime.httpd.server_address[:2]
        payload = {}
        for _ in range(30):
            with urllib.request.urlopen(f"http://{host}:{port}/mp", timeout=2) as response:
                payload = json.loads(response.read().decode("utf-8"))
            if payload.get("relay_connected") and payload.get("players"):
                break
        assert payload.get("relay_connected") is True
        assert payload.get("relay_host") == "127.0.0.1"
        assert payload.get("relay_port") == 27133
        assert payload.get("relay_listen_host") == "127.0.0.1"
        assert payload.get("relay_listen_port") == 27133
        assert payload.get("session_running") is True
        assert payload.get("players")
        assert any(item.get("self") for item in payload["players"])
        runtime.stop()
        assert runtime.relay_running is True
    finally:
        if runtime.running:
            runtime.stop()
        runtime.stop_relay()
    assert runtime.relay_running is False
    kind = runtime.reload(source="mock", port=0, demo=True, name="Tester")
    host, port = runtime.httpd.server_address[:2]
    try:
        assert kind == "mock"
        with urllib.request.urlopen(f"http://{host}:{port}/mp", timeout=2) as response:
            payload = json.loads(response.read().decode("utf-8"))
        assert payload["peers"]
        assert payload["session_running"] is True
    finally:
        runtime.stop()
    assert runtime.running is False


def test_open_launcher_is_shown_in_the_game_until_it_closes(monkeypatch, tmp_path) -> None:
    import json
    import os
    import time

    path = tmp_path / "feed.json"
    monkeypatch.setenv("BIS_MP_REMOTE_FILE", str(path))

    def modes():
        try:
            return json.loads(path.read_text(encoding="utf-8")).get("modes")
        except (OSError, ValueError):
            return None

    def wait_for(expected) -> bool:
        end = time.monotonic() + 4
        while time.monotonic() < end:
            if modes() == expected:
                return True
            time.sleep(0.02)
        return False

    idle = {"telemetry": False, "multiplayer": False, "launcher": True}
    runtime = BridgeRuntime()
    runtime.show_launcher(True)
    try:
        assert wait_for(idle)
        runtime.start(source="mock", port=0, name="Tester")
        assert wait_for({**idle, "telemetry": True})
        runtime.stop()
        assert wait_for(idle)
    finally:
        runtime.stop()
        runtime.show_launcher(False)
    assert modes() == {}

    # Another SDK process with something running goes first.
    from bis_telemetry.mp import GhostFeed

    other = GhostFeed(path)
    monkeypatch.setattr(os, "getpid", lambda: -1)
    other.publish([], modes={"telemetry": True, "multiplayer": False})
    monkeypatch.undo()
    assert other.foreign_session_active(("multiplayer", "telemetry"))
    assert not other.foreign_session_active()
    other._close()
