"""The name a player chose: who sees it and who else may use it."""

import time

import pytest

from bis_telemetry.launcher import LauncherApp
from bis_telemetry.mp import MpClient, extract_local_state
from bis_telemetry.nickname import same_player_name
from bis_telemetry.runtime import BridgeRuntime
from bis_telemetry.sources import mock_snapshot


@pytest.fixture(autouse=True)
def _own_home(monkeypatch, tmp_path) -> None:
    monkeypatch.setenv("BIS_TELEMETRY_HOME", str(tmp_path / "home"))
    monkeypatch.setenv("BIS_SAVE_DIR", str(tmp_path / "saves"))


@pytest.fixture
def host():
    runtime = BridgeRuntime()
    runtime.start_relay("127.0.0.1", 0)
    yield runtime
    runtime.stop()
    runtime.stop_relay()


def _wait(check, timeout: float = 5.0) -> bool:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if check():
            return True
        time.sleep(0.02)
    return False


def _client(host, player_id: str, name: str) -> MpClient:
    client = MpClient("127.0.0.1", host.relay.port, player_id, name)
    client.start()
    assert _wait(lambda: client.connected or client.refused)
    return client


def _names(host) -> list[str]:
    return [player["name"] for player in host.relay.roster()]


@pytest.mark.parametrize(("chosen", "shown"), [("Můj nick", "Můj nick"), ("", "Mock")])
def test_chosen_name_wins_over_the_game(host, chosen, shown) -> None:
    player = BridgeRuntime()
    player.start(source="mock", port=0, multiplayer=True, name=chosen,
                 relay_host="127.0.0.1", relay_port=host.relay.port)
    try:
        # With a state, so the name from the game had its chance.
        assert _wait(lambda: any(item["has_state"] and item["name"] == shown for item in host.relay.roster()))
        time.sleep(0.3)
        assert _names(host) == [shown]
        assert host.relay.peer_states()[0]["name"] == shown
        assert player.mp_payload()["name"] == shown
        assert player.store.latest().player_name == "Mock"  # telemetry stays as read
    finally:
        player.stop()


def test_same_name_ignores_case_and_spacing() -> None:
    assert same_player_name("Žofie  Nová", " žofie nová")
    assert not same_player_name("Zofie", "Žofie")


def test_taken_name_is_refused_and_free_after_leaving(host) -> None:
    first = _client(host, "a", "Ondra")
    second = _client(host, "b", "ONDRA")
    try:
        assert first.connected and not second.connected
        assert "Ondra".casefold() in second.refused.casefold() and "už používá jiný hráč" in second.refused
        assert _wait(lambda: not second._thread.is_alive())  # it does not try again
        assert _names(host) == ["Ondra"]
        first.stop()
        assert _wait(lambda: not _names(host))
        third = _client(host, "b", "Ondra")
        assert third.connected
        third.stop()
    finally:
        first.stop()
        second.stop()


def test_returning_player_is_not_refused_by_the_old_connection(host) -> None:
    old = _client(host, "a", "Ondra")
    new = _client(host, "a", "Ondra")
    try:
        assert old.connected and new.connected and new.refused is None
    finally:
        old.stop()
        new.stop()


def test_rename_during_the_game_cannot_take_a_name(host) -> None:
    first = _client(host, "a", "Ondra")
    second = _client(host, "b", "Karel")
    try:
        state = extract_local_state(mock_snapshot(), "b", "Ondra")

        def sent() -> bool:
            second.publish(state)
            return any(item["player_id"] == "b" and item["has_state"] for item in host.relay.roster())

        assert _wait(sent)
        assert sorted(_names(host)) == ["Karel", "Ondra"]
    finally:
        first.stop()
        second.stop()


def test_launcher_reports_a_taken_name_and_opens_the_fields(host, monkeypatch) -> None:
    first = _client(host, "a", "Ondra")
    errors: list[str] = []
    monkeypatch.setattr("bis_telemetry.launcher.messagebox.showerror", lambda _title, text, **_kw: errors.append(text))
    monkeypatch.setattr("bis_telemetry.launcher.parse_http_port",
                        lambda value: 0 if value == "0" else int(value))
    app = LauncherApp()
    try:
        app.source_var.set("mock")
        app.port_var.set("0")
        app.client_port_var.set(str(host.relay.port))
        app.name_var.set("ondra")
        app._connect_client()

        def refused() -> bool:
            app.update()
            return bool(errors)

        assert _wait(refused, 8)
        assert errors == ["Přezdívku ondra už používá jiný hráč v místnosti. Zvolte si jinou."]
        assert app.mp_var.get() is False and app.runtime.running
        assert "přezdívka je obsazená" in app.client_var.get()

        app.name_var.set("Karel")
        app._connect_client()

        def joined() -> bool:
            app.update()
            return "připojen k" in app.client_var.get()

        assert _wait(joined, 8)
        assert "Karel (vlastní, ve hře Mock)" in app.nick_var.get()
        assert sorted(_names(host)) == ["Karel", "Ondra"]
        assert len(errors) == 1
    finally:
        app._on_close()
        first.stop()
