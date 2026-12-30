import json
import os
import time
import urllib.request

import pytest

from bis_telemetry import i18n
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
        assert "Back in Service komunitní rozšíření a SDK" in html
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


class QuietLink:
    """Steam with nobody else on it."""

    made: list = []

    def __init__(self) -> None:
        self.events, self.ads, self.stopped = [("ready", "steam:1")], [], False
        QuietLink.made.append(self)

    def poll(self):
        events, self.events = self.events, []
        return events

    def wait(self, seconds: float) -> None:
        time.sleep(seconds)

    def list(self) -> None:
        self.events = [*self.events, ("rooms", list(self.ads))]

    def advertise(self, ad) -> None:
        self.events = [*self.events, ("ad", 5)]

    def withdraw(self) -> None:
        pass

    def stop(self) -> None:
        self.stopped = True


def test_a_room_chosen_in_the_game_runs_without_the_webserver(monkeypatch, tmp_path) -> None:
    from bis_telemetry import runtime as module
    from bis_telemetry.game_rooms import GameRooms, OwnRoom
    from bis_telemetry.roomrules import BlockList

    path = tmp_path / "feed.json"
    monkeypatch.setenv("BIS_MP_REMOTE_FILE", str(path))
    monkeypatch.setenv("BIS_TELEMETRY_HOME", str(tmp_path))
    monkeypatch.setattr(module, "find_shipping_pid", lambda: 1)
    monkeypatch.setattr("bis_telemetry.sources.find_shipping_pid", lambda: None)
    monkeypatch.setattr(BridgeRuntime, "_make_rooms", lambda self: GameRooms(
        QuietLink, lambda: True, self._game_name, own=OwnRoom(tmp_path / "own.json"), blocks=BlockList()))
    QuietLink.made = []
    menu = {"open": False}

    def feed() -> dict:
        try:
            return json.loads(path.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            return {}

    def play_until(ready) -> None:
        """The game talks to the launcher all the time."""
        end = time.monotonic() + 8
        while time.monotonic() < end:
            try:
                with open(os.environ["BIS_TELEMETRY_PIPE"], "wb") as pipe:
                    pipe.write(json.dumps({"connected": False, "player_name": "Tester", "menu": menu}).encode())
            except OSError:
                pass
            if ready(feed()):
                return
            time.sleep(0.03)
        raise AssertionError(feed())

    runtime = BridgeRuntime()
    runtime.show_launcher(True)
    try:
        play_until(lambda said: (said.get("rooms") or {}).get("status") == "starting")
        assert not QuietLink.made
        menu = {"open": True}
        play_until(lambda said: len((said.get("rooms") or {}).get("rows", [])) == 4 and not said["rooms"]["loading"])
        monkeypatch.delenv("BIS_LANGUAGE")
        monkeypatch.setattr(i18n, "_heard", None)
        # Another language chosen in the menu of the game: the names and the rules follow at once.
        for language, name, cell in (("de", "Ernstbetrieb", "keine"), ("cs", "Ostrý provoz", "bez provozu")):
            menu = {"open": True, "language": language}
            play_until(lambda said: said["rooms"]["rows"][0]["name"] == name)
            assert feed()["rooms"]["rows"][0]["cells"][0] == i18n.text("rule.disable_ai_trains.cell_on", language)
        monkeypatch.setenv("BIS_LANGUAGE", "cs")
        menu = {"open": True, "id": int(time.time() * 1000), "do": "join", "key": "klidna-smena"}
        play_until(lambda said: said.get("room") and said["rooms"]["status"] == "inside")
        said = feed()
        assert said["room"]["name"] == "Klidná směna" and said["room"]["admin"] is True
        # The live map marks the player, the administrator and the founder by these.
        assert said["room"]["you"] == runtime.session.name and said["room"]["admin_id"] == said["player_id"]
        assert "founder_id" in said["room"]
        assert said["modes"]["multiplayer"] is True and runtime.room_role() == "admin"
        # The webserver can start and stop meanwhile, a relay cannot.
        runtime.start(source="ue4ss", port=0)
        assert runtime.mp_payload()["transport"] == "steam" and runtime.in_steam_room
        for refused in (runtime.start_relay, lambda: runtime.reload(source="ue4ss", port=0, multiplayer=True)):
            with pytest.raises(RuntimeError, match="hlavního menu"):
                refused()
        assert runtime.running and runtime.in_steam_room
        runtime.stop()
        assert runtime.in_steam_room
        menu = {"open": False}
        play_until(lambda said: said["rooms"]["ack"] and said.get("room"))
        menu = {"open": False, "id": int(time.time() * 1000) + 1, "do": "leave"}
        play_until(lambda said: said.get("room") is None and (said.get("rooms") or {}).get("status") == "starting" and QuietLink.made[0].stopped
                   and not runtime.in_steam_room)
        assert runtime.session is None
        # With a relay from the launcher the game offers nothing of its own.
        runtime.start_relay("127.0.0.1", 0)
        play_until(lambda said: said["modes"]["multiplayer"] and "rooms" not in said)
        runtime.stop_relay()
        play_until(lambda said: "rooms" in said)
    finally:
        runtime.stop()
        runtime.stop_relay()
        runtime.show_launcher(False)
    assert feed().get("modes") == {}
