import time
from pathlib import Path

import pytest

from bis_telemetry.model import TelemetrySnapshot
from bis_telemetry.mp import MpClient, MpRelay
from bis_telemetry.tv_room import BUSY_S, MAX_MOVES, OFF_S, TILES, Screen, Television, game, received

GAME = {"level": 1, "run": 5, "moves": "RRD"}


def wait_for(check) -> None:
    deadline = time.monotonic() + 5
    while not check():
        assert time.monotonic() < deadline
        time.sleep(0.01)


@pytest.mark.parametrize("value", [
    None, [], {}, {**GAME, "level": 51}, {**GAME, "level": -1}, {**GAME, "level": True}, {**GAME, "level": 1.0},
    {**GAME, "run": 0}, {**GAME, "run": 2**53}, {**GAME, "moves": "RX"}, {**GAME, "moves": "R\n"}, {**GAME, "moves": None},
    {**GAME, "moves": "R" * (MAX_MOVES + 1)},
])
def test_bad_games_are_refused(value: object) -> None:
    assert game(value) is None


def test_only_known_values_of_a_game_travel() -> None:
    assert game({**GAME, "more": "x"}) == GAME
    assert game({**GAME, "level": 0, "moves": ""})["level"] == 0
    assert received(GAME) is None
    assert received({**GAME, "world_id": "map", "by": "a", "more": 1}) == {**GAME, "world_id": "map", "by": "a"}


def test_who_plays_keeps_the_television() -> None:
    tv = Television()
    assert tv.play("a", "map", GAME, 0.0, False) and not tv.play("a", "map", GAME, 1.0, True)
    other = {**GAME, "run": 6}
    assert not tv.play("b", "map", other, BUSY_S - 1, True) and tv.state(1.0)["by"] == "a"
    assert tv.play("b", "map", other, BUSY_S, True) and tv.state(BUSY_S)["by"] == "b"
    assert tv.play("a", "map", GAME, BUSY_S + 1, False), "who left does not block it"
    assert tv.busy(BUSY_S + 2) and not tv.busy(3 * BUSY_S)
    assert tv.state(BUSY_S + 1 + OFF_S) is None


def test_the_screen_of_a_player() -> None:
    screen = Screen()
    screen.show({**GAME, "world_id": "map", "by": "a"}, 0.0)
    assert screen.feed(1.0)["busy"] and not screen.feed(BUSY_S)["busy"] and screen.feed(OFF_S) is None
    screen.show("nonsense", 1.0)
    assert screen.feed(1.0) is None


def test_snapshot_and_pictures() -> None:
    assert Path(TILES).is_file() and "\\" not in TILES
    for name in ("glass.png", "snow.png"):
        assert Path(TILES).with_name(name).is_file(), "the mod looks for it next to the tiles"
    assert TelemetrySnapshot.from_dict({"tv": GAME}).tv == GAME
    assert TelemetrySnapshot.from_dict({"tv": 1}).tv is None


def test_the_whole_room_sees_one_game() -> None:
    relay = MpRelay("127.0.0.1", 0)
    relay.start()
    clients = []

    def join(player_id: str) -> MpClient:
        client = MpClient("127.0.0.1", relay.port, player_id, player_id)
        client.start()
        clients.append(client)
        wait_for(lambda: client.connected)
        return client

    try:
        first, second = join("first"), join("second")
        first.publish_tv("map", GAME)
        wait_for(lambda: first.tv() and second.tv())
        assert second.tv() == relay.tv() == {**GAME, "world_id": "map", "by": "first", "busy": True}
        second._tv.show(None, 0.0)
        second.publish_tv("map", {**GAME, "run": 6})
        wait_for(lambda: second.tv())
        assert second.tv()["run"] == 5, "refused and told what is on"
        late = join("late")
        wait_for(lambda: late.tv())
        assert late.tv()["moves"] == "RRD"
    finally:
        for client in clients:
            client.stop()
        relay.stop()
