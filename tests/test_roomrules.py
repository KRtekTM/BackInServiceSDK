import json
import socket
import sys
import time
import tkinter as tk
import urllib.error
import urllib.request
from collections.abc import Callable

import pytest

from bis_telemetry.keepsafe import protect, reveal
from bis_telemetry.launcher import LauncherApp, parse_limit
from bis_telemetry.mock import mock_snapshot
from bis_telemetry.mp import MpClient, MpRelay, room_info
from bis_telemetry.players_window import PlayersWindow
from bis_telemetry.preferences import launcher_settings_path
from bis_telemetry.roomrules import (
    KICK_S, WRONG_LIMIT, BlockList, RoomRules, Visitor, answer_challenge, clean_limit, clean_room_name, load_secret_id,
    refusal_text, tcp_key,
)
from bis_telemetry.runtime import BridgeRuntime
from bis_telemetry.server import TelemetryStore, serve


@pytest.fixture(autouse=True)
def _own_home(monkeypatch, tmp_path) -> None:
    monkeypatch.setenv("BIS_TELEMETRY_HOME", str(tmp_path / "home"))


def wait_for(condition: Callable[[], object], timeout: float = 5.0) -> None:
    deadline = time.monotonic() + timeout
    while not condition():
        assert time.monotonic() < deadline, "it did not happen in time"
        time.sleep(0.01)


def visitor(name: str, host: bool = False) -> Visitor:
    return Visitor(name, name.title(), f"secret:{name}", host)


# The rules alone ---------------------------------------------------------------

def test_name_and_limit_are_cleaned() -> None:
    assert clean_room_name("  Tvrdý náraz - pozor na AI vlaky!\n") == "Tvrdý náraz - pozor na AI vlaky!"
    assert clean_room_name("a\u202eb\x00c") == "a b c" and len(clean_room_name("x" * 500)) == 40
    assert clean_room_name(None) == ""
    assert [clean_limit(value) for value in (1, 35, "20", 0, 36, True, "x", "", None, 2.0)] == [1, 35, 20] + [None] * 7


def test_password_is_proved_and_never_sent() -> None:
    rules = RoomRules(password="tajné heslo")
    challenge = rules.challenge()
    proof = answer_challenge("tajné heslo", challenge, "eva")
    assert rules.refusal(visitor("eva"), [], nonce=challenge["nonce"], proof=proof) is None
    assert "tajné" not in json.dumps([rules.info(), challenge, proof])
    # An overheard answer opens nothing: neither for another connection, nor for another player.
    assert rules.refusal(visitor("eva"), [], nonce=rules.challenge()["nonce"], proof=proof)["reason"] == "wrong_password"
    assert rules.refusal(visitor("petr"), [], nonce=challenge["nonce"], proof=proof)["reason"] == "wrong_password"
    assert rules.refusal(visitor("eva"), [])["reason"] == "password_needed"
    for nonsense in ("ž", 5, "", None, "0" * 64):
        assert rules.refusal(visitor("eva"), [], nonce=challenge["nonce"], proof=nonsense, source="other")


def test_challenge_of_a_malicious_room_does_not_keep_the_computer_busy() -> None:
    good = RoomRules(password="x").challenge()
    for change in ({"rounds": 10**9}, {"rounds": "1"}, {"rounds": True}, {"salt": "zz"}, {"salt": 5}, {"nonce": None}, {"nonce": ""}):
        assert answer_challenge("x", {**good, **change}, "eva") is None


def test_guessing_the_password_is_slowed_down() -> None:
    now = [100.0]
    rules = RoomRules(password="x", clock=lambda: now[0])
    nonce = rules.challenge()["nonce"]
    for _ in range(WRONG_LIMIT):
        assert rules.refusal(visitor("eva"), [], nonce=nonce, proof="0", source="10.0.0.5")["reason"] == "wrong_password"
    assert rules.refusal(visitor("eva"), [], nonce=nonce, proof="0", source="10.0.0.5")["reason"] == "too_many_tries"
    assert rules.refusal(visitor("eva"), [], nonce=nonce, proof="0", source="10.0.0.6")["reason"] == "wrong_password"
    now[0] += 61
    assert rules.refusal(visitor("eva"), [], nonce=nonce, proof="0", source="10.0.0.5")["reason"] == "wrong_password"


def test_limit_counts_players_and_lets_the_returning_one_and_the_host_in() -> None:
    rules = RoomRules(max_players=2)
    assert rules.refusal(visitor("c"), ["a"]) is None
    assert rules.refusal(visitor("c"), ["a", "b"]) == {"reason": "full"}
    assert rules.refusal(visitor("a"), ["a", "b"]) is None
    assert rules.refusal(visitor("c", host=True), ["a", "b"]) is None


def test_kick_lasts_a_minute_and_a_block_until_it_is_lifted(tmp_path) -> None:
    now = [0.0]
    path = tmp_path / "blocked.json"
    rules = RoomRules(blocks=BlockList(path), clock=lambda: now[0])
    rules.kick(visitor("eva"))
    assert rules.refusal(visitor("eva"), []) == {"reason": "kicked", "seconds": 60}
    now[0] = KICK_S + 1
    assert rules.refusal(visitor("eva"), []) is None
    rules.block(visitor("eva"))
    # The list survives a restart, and a new nickname or ID does not help.
    rules = RoomRules(blocks=BlockList(path))
    assert rules.refusal(Visitor("new-id", "Jiná", "secret:eva"), []) == {"reason": "blocked"}
    shown = rules.blocks.shown()
    assert [item["name"] for item in shown] == ["Eva"] and "secret" not in json.dumps(shown)
    assert rules.blocks.remove(shown[0]["id"]) == "Eva" and rules.blocks.remove("nobody") is None
    assert RoomRules(blocks=BlockList(path)).refusal(visitor("eva"), []) is None


def test_broken_block_list_does_not_stop_the_relay(tmp_path) -> None:
    path = tmp_path / "blocked.json"
    for content in ("", "[]", '{"blocked": [5, {"key": 3}, {"key": "secret:x"}]}', "\udcff"):
        path.write_text(content, encoding="utf-8", errors="replace")
        BlockList(path)
    path.write_text('{"blocked": [5, {"key": 3}, {"key": "secret:x"}]}', encoding="utf-8")
    assert [item["name"] for item in BlockList(path).shown()] == ["neznámý hráč"]


def test_rights() -> None:
    rules = RoomRules()
    guest, host = visitor("guest"), visitor("host", host=True)
    assert rules.may("host", "kick", guest) and rules.may("host", "block", guest) and rules.may("host", "unblock")
    assert rules.may("admin", "kick", guest)
    assert not rules.may("admin", "block", guest) and not rules.may("admin", "unblock")
    assert not rules.may(None, "kick", guest) and not rules.may("host", "explode", guest)
    assert not rules.may("admin", "kick", host) and not rules.may("host", "block", host)


def test_secret_id_stays_and_an_old_client_is_known_by_its_public_id() -> None:
    assert load_secret_id() == load_secret_id() and len(load_secret_id()) == 64
    assert load_secret_id() not in tcp_key(load_secret_id(), "eva")
    assert tcp_key(None, "eva") == tcp_key("short", "eva") == "player:eva"


def test_every_refusal_is_explained() -> None:
    for reason in ("password_needed", "wrong_password", "too_many_tries", "full", "blocked", "id_taken", "kicked"):
        assert refusal_text({"reason": reason}) != refusal_text({})
    assert "Eva" in refusal_text({"reason": "name_taken", "name": "Eva"})
    assert refusal_text({"reason": ["x"]}) == refusal_text({"reason": "new"}) == "Relay připojení odmítlo."


def test_sealed_password_can_be_read_back_only_here() -> None:
    sealed = protect("tajné")
    if sys.platform == "win32":
        assert sealed and "tajn" not in sealed and reveal(sealed) == "tajné"
    assert protect("") == reveal("") == reveal("není base64") == reveal("QUJD") == ""


# A relay over TCP --------------------------------------------------------------

class Room:
    """A relay and its clients, which are all closed at the end."""

    def __init__(self, **options) -> None:
        self.relay = MpRelay("127.0.0.1", 0, **options)
        self.relay.start()
        self.clients: list[MpClient] = []

    def join(self, name: str, host: bool = False, wait: bool = True, **options) -> MpClient:
        options.setdefault("secret_id", f"{name:x<64}")
        client = MpClient("127.0.0.1", self.relay.port, name, name.title(),
                          host_token=lambda: self.relay.host_token if host else None, **options)
        self.clients.append(client)
        client.start()
        if wait:
            wait_for(lambda: client.connected or client.refused)
        return client

    def names(self) -> set[str]:
        return {player["name"] for player in self.relay.roster()}

    def __enter__(self) -> "Room":
        return self

    def __exit__(self, *_error) -> None:
        for client in self.clients:
            client.stop()
        self.relay.stop()


class OldClient:
    """The first messages of SDK 0.2.90, word for word: no password, no secret ID."""

    def __init__(self, port: int, player_id: str) -> None:
        self.sock = socket.create_connection(("127.0.0.1", port), timeout=5)
        self.file = self.sock.makefile("rwb")
        self.send(schema="bis.mp.v2", type="hello", player_id=player_id, name=player_id.title(), wire=3)

    def send(self, **message) -> None:
        self.file.write((json.dumps(message) + "\n").encode())
        self.file.flush()

    def until(self, kind: str) -> dict:
        for line in self.file:
            if (message := json.loads(line))["type"] == kind:
                return message
        raise AssertionError(f"closed before {kind}")

    def close(self) -> None:
        self.file.close()
        self.sock.close()


def test_room_tells_its_name_and_a_wrong_password_stops_the_client() -> None:
    with Room(name="Večerní směna", password="heslo", max_players=5) as room:
        eva = room.join("eva", password="heslo")
        assert eva.room() == {"name": "Večerní směna", "max_players": 5, "password": True}
        petr, karel = room.join("petr", password="jine"), room.join("karel")
        assert petr.refused_reason == "wrong_password" and karel.refused_reason == "password_needed"
        assert "heslo" in petr.refused.lower() and room.names() == {"Eva"}
        # The host is let in without it.
        assert room.join("host", host=True).connected


def test_nothing_of_the_room_reaches_those_at_the_door() -> None:
    with Room(password="heslo") as room:
        waiting = socket.create_connection(("127.0.0.1", room.relay.port), timeout=5)
        waiting.sendall(b'{"type":"hello","player_id":"spy","name":"Spy","rooms":1}\n')
        lines = waiting.makefile("rb")
        assert json.loads(lines.readline())["type"] == "challenge"
        room.join("eva", password="heslo")
        waiting.sendall(b'{"type":"state","player_id":"spy","name":"Spy"}\n')
        last = json.loads(lines.readline())
        assert last["type"] == "refused" and lines.readline() == b""
        assert room.names() == {"Eva"}
        lines.close()
        waiting.close()


def test_old_client_joins_a_room_without_a_password_only() -> None:
    with Room(name="Místnost") as room:
        old = OldClient(room.relay.port, "stary")
        assert old.until("welcome")["player_id"] == "stary"
        room.join("eva")
        assert old.until("join")["name"] == "Eva"
        # It understands that it was sent away, and an old player can be blocked too.
        assert room.relay.room_action("block", "stary")
        assert old.until("refused")["reason"] == "blocked"
        old.close()
        old = OldClient(room.relay.port, "stary")
        assert old.until("refused")["reason"] == "blocked"
        old.close()
    with Room(password="heslo") as room:
        old = OldClient(room.relay.port, "stary")
        assert old.until("refused")["reason"] == "password_needed"
        old.close()


def test_new_client_joins_an_old_relay() -> None:
    server = socket.create_server(("127.0.0.1", 0))
    client = MpClient("127.0.0.1", server.getsockname()[1], "eva", "Eva", password="heslo", secret_id="s" * 64)
    client.start()
    try:
        relay, _ = server.accept()
        hello = json.loads(relay.makefile("rb").readline())
        assert hello["type"] == "hello" and "heslo" not in json.dumps(hello) and "host_token" not in hello
        relay.sendall(b'{"type":"welcome","player_id":"eva","peers":[],"players":[],"selected_world_host_id":"eva","world_epoch":0}\n')
        wait_for(lambda: client.connected)
        # It knows nothing of kicking, so nothing is offered.
        assert client.is_world_authority() and client.room() is None and client.role() is None
        assert not client.room_action("kick", "petr")
        relay.close()
    finally:
        client.stop()
        server.close()


def test_full_room() -> None:
    with Room(max_players=2) as room:
        room.join("eva")
        petr = room.join("petr")
        assert room.join("karel").refused_reason == "full"
        petr.stop()
        wait_for(lambda: room.names() == {"Eva"})
        assert room.join("karel").connected
        assert room.join("host", host=True).connected


def test_administrator_kicks_the_host_blocks_and_nobody_touches_the_host() -> None:
    with Room() as room:
        admin = room.join("eva")
        host, petr, karel = room.join("host", host=True), room.join("petr"), room.join("karel")
        assert [client.role() for client in (admin, host, petr)] == ["admin", "host", None]
        assert "Host" in {player["name"] for player in petr.players() if player.get("host")}
        # The buttons are missing, but a changed client could still ask.
        with petr._state_lock:
            petr._pending_notices.append({"type": "room_action", "action": "kick", "target": "karel"})
        admin.room_action("block", "karel")
        admin.room_action("kick", "host")
        admin.room_action("kick", "petr")
        wait_for(lambda: petr.refused)
        assert petr.refused_reason == "kicked" and "60" in petr.refused
        assert host.connected and karel.connected and room.relay.blocked() == []
        assert room.join("petr").refused_reason == "kicked"
        wait_for(lambda: any("Petr byl vyhozen" in notice["text"] for notice in karel.notices()))
        assert not any("Petr se odpojil" in notice["text"] for notice in karel.notices())

        host.room_action("block", "karel")
        wait_for(lambda: karel.refused_reason == "blocked")
        wait_for(lambda: [item["name"] for item in host.blocked()] == ["Karel"])
        assert admin.blocked() == []
        # A new nickname and a new public ID do not help.
        again = MpClient("127.0.0.1", room.relay.port, "novy", "Nový", secret_id=f"{'karel':x<64}")
        room.clients.append(again)
        again.start()
        wait_for(lambda: again.refused)
        assert again.refused_reason == "blocked"
        host.room_action("unblock", host.blocked()[0]["id"])
        wait_for(lambda: not host.blocked())
        assert room.join("karel").connected


def test_kicked_administrator_hands_the_room_over() -> None:
    with Room() as room:
        eva, petr = room.join("eva"), room.join("petr")
        assert room.relay.room_action("kick", "eva")
        wait_for(lambda: petr.is_world_authority())
        assert eva.refused and room.names() == {"Petr"}
        assert not room.relay.room_action("kick", "nobody") and not room.relay.room_action("explode", "petr")


def test_nobody_comes_under_the_public_id_of_another_player() -> None:
    with Room() as room:
        eva = room.join("eva")
        thief = MpClient("127.0.0.1", room.relay.port, "eva", "Zloděj", secret_id="t" * 64)
        room.clients.append(thief)
        thief.start()
        wait_for(lambda: thief.refused)
        assert thief.refused_reason == "id_taken" and eva.connected
        # Eva herself returns while her old connection is still open.
        assert room.join("eva").connected


def test_secret_id_never_reaches_another_player() -> None:
    with Room() as room:
        eva = room.join("eva", secret_id="5ec4e7" * 11)
        heard = OldClient(room.relay.port, "stary")
        welcome = heard.until("welcome")
        room.join("petr")
        roster = heard.until("roster")
        assert eva.connected and "5ec4e7" not in json.dumps([welcome, roster, room.relay.roster()])
        assert "key" not in json.dumps(roster) and room.relay.host_token not in json.dumps([welcome, roster])
        heard.close()


def test_game_gets_the_name_of_the_room() -> None:
    admin = {"player_id": "a", "name": "Eva"}
    assert room_info(admin, "a", name="Směna")["name"] == "Směna" and "name" not in room_info(admin, "a")
    # And whether it is open to everybody; an older relay without a name says nothing about it.
    assert room_info(admin, "a", name="Směna")["password"] is False and "password" not in room_info(admin, "a")
    assert room_info(admin, "a", name="Směna", password=True)["password"] is True


# Dashboard and launcher --------------------------------------------------------

def _post(url: str, body: object, headers: dict[str, str]) -> int:
    request = urllib.request.Request(url, json.dumps(body).encode(), headers, method="POST")
    try:
        with urllib.request.urlopen(request, timeout=3) as response:
            return response.status
    except urllib.error.HTTPError as error:
        return error.code


def test_only_the_dashboard_of_this_computer_can_send_players_away() -> None:
    done = []
    store = TelemetryStore(lambda: mock_snapshot(now=1_700_000_000.0))
    payload = {"schema": "bis.mp.v2", "players": [], "role": "host", "blocked": [{"id": "1", "name": "Karel"}]}
    httpd = serve(store, "127.0.0.1", 0, lambda: payload, lambda *action: not done.append(action))
    base = f"http://127.0.0.1:{httpd.server_address[1]}"
    own = {"X-BIS-SDK": "1", "Content-Type": "application/json"}
    kick = {"action": "kick", "target": "petr"}
    try:
        assert _post(f"{base}/mp/room", kick, {**own, "Origin": base}) == 200 and done == [("kick", "petr")]
        for headers in ({}, {**own, "Origin": "https://example.com"}, {**own, "Origin": "null"},
                        {**own, "Host": "example.com"}, {**own, "Host": "127.0.0.1.example.com"}):
            assert _post(f"{base}/mp/room", kick, headers) == 403, headers
        for body in ([], {"action": "kick"}, {"action": 5, "target": "x"}, {"action": "kick", "target": "x" * 5000}):
            assert _post(f"{base}/mp/room", body, own) == 400
        assert len(done) == 1

        def read(headers: dict[str, str]) -> dict:
            with urllib.request.urlopen(urllib.request.Request(f"{base}/mp", headers=headers), timeout=3) as response:
                return json.load(response)

        assert read({})["blocked"] and "blocked" not in read({"Origin": "https://example.com"})
    finally:
        httpd.shutdown()
        httpd.server_close()


def test_runtime_offers_only_what_the_relay_allows(monkeypatch) -> None:
    runtime = BridgeRuntime()
    monkeypatch.setattr(runtime, "_update_status_feed", lambda: None)
    assert runtime.mp_payload()["role"] is None and not runtime.room_action("kick", "eva")
    runtime.start_relay("127.0.0.1", 0, room_name="Směna", max_players=3)
    port = runtime.relay.port
    host = MpClient("127.0.0.1", port, "host", "Host", secret_id="h" * 64, host_token=lambda: runtime._host_token("127.0.0.1", port))
    eva = MpClient("127.0.0.1", port, "eva", "Eva", secret_id="e" * 64)
    try:
        host.start()
        eva.start()
        wait_for(lambda: host.connected and eva.connected)
        payload = runtime.mp_payload()
        assert payload["role"] == "host" and payload["room"]["name"] == "Směna"
        assert {player["name"]: player["rights"] for player in payload["players"]} == {"Host": [], "Eva": ["kick", "block"]}
        # The token is for the relay here, never for another address or port.
        assert runtime._host_token("127.0.0.1", port + 1) is None and runtime._host_token("192.0.2.1", port) is None
        assert runtime.room_action("block", "eva")
        assert [item["name"] for item in runtime.mp_payload()["blocked"]] == ["Eva"]
    finally:
        host.stop()
        eva.stop()
        runtime.stop_relay()


def test_launcher_limit_and_passwords() -> None:
    assert parse_limit("") is None and parse_limit(" 35 ") == 35
    for wrong in ("0", "36", "pět"):
        with pytest.raises(RuntimeError):
            parse_limit(wrong)
    app = LauncherApp()
    try:
        app.room_name_var.set("Směna")
        app.room_limit_var.set("12")
        app.room_password_var.set("tajneheslo")
        app.client_password_var.set("jineheslo")
        app._save_preferences()
        assert "heslo" not in launcher_settings_path().read_text(encoding="utf-8")
        app.destroy()
        app = LauncherApp()
        assert app.room_name_var.get() == "Směna" and app.room_limit_var.get() == "12"
        if sys.platform == "win32":
            assert app.room_password_var.get() == "tajneheslo" and app.client_password_var.get() == "jineheslo"
    finally:
        app.destroy()


def test_window_with_players_offers_what_is_allowed() -> None:
    class Fake:
        role = "host"
        done: list[tuple[str, str]] = []

        def mp_payload(self) -> dict:
            host = self.role == "host"
            return {"role": self.role, "blocked": [{"id": "b1", "name": "Karel"}] if host else [], "players": [
                {"player_id": "me", "name": "Host", "self": True, "host": True, "rights": []},
                {"player_id": "eva", "name": "Eva", "admin": True, "rights": ["kick", "block"] if host else ["kick"]}]}

        def room_action(self, action: str, target: str) -> bool:
            self.done.append((action, target))
            return True

    root, fake = tk.Tk(), Fake()
    try:
        window = PlayersWindow(root, fake)
        assert window.players.item("me", "values") == ("Host", "ty, zakladatel") and "disabled" in window.kick_btn.state()
        window.players.selection_set("eva")
        window._sync_buttons()
        assert "disabled" not in window.kick_btn.state() and "disabled" not in window.block_btn.state()
        window.block_btn.invoke()
        window.blocked.selection_set("b1")
        window._sync_buttons()
        window.unblock_btn.invoke()
        assert fake.done == [("block", "eva"), ("unblock", "b1")]
        fake.role = "admin"
        window._refresh()
        assert "disabled" not in window.kick_btn.state() and "disabled" in window.block_btn.state()
        assert not window.blocked_group.winfo_ismapped() and window.players.selection() == ("eva",)
    finally:
        root.destroy()


def test_equal_nicknames_are_told_apart_in_the_window_of_the_administrator() -> None:
    names = PlayersWindow.distinct_names([("p3", "karel", 7), ("p1", "Karel", 2), ("p2", "Jana", 0), ("p4", "Karel", 9)])
    assert names == {"p2": "Jana", "p1": "Karel", "p3": "karel (2)", "p4": "Karel (3)"}
