import re
import time
from pathlib import Path

import pytest

from bis_telemetry import brno
from bis_telemetry.brno_organ import NEAR_CM, PATIENCE_S, PLACE_CM, SPOT_CM, SPOT_FREE_CM, Organ, aged, beside, organ, received
from bis_telemetry.model import TelemetrySnapshot
from bis_telemetry.mp import MpClient, MpRelay


def told(number: int, who: str = "player", turn: bool = True, beat: int = 4, line: int = 0) -> dict[str, object]:
    return {"id": number, "who": who, "turn": turn, "beat": beat, "line": line}


def wait_for(check) -> None:
    deadline = time.monotonic() + 5
    while not check():
        assert time.monotonic() < deadline
        time.sleep(0.01)


@pytest.mark.parametrize("change", [{"id": 0}, {"id": True}, {"id": 2**53}, {"who": "cat"}, {"turn": 1}, {"beat": 0}, {"beat": -1}, {"beat": 1.5}, {"line": 4}, {"line": None}])
def test_bad_changes_are_refused(change: dict[str, object]) -> None:
    assert organ({**told(5), **change}) is None
    assert organ(None) is None and received(told(5), 0.0) is None


def test_the_crank_belongs_to_whoever_took_it() -> None:
    room = Organ()
    assert not room.change("a", told(3, turn=False), 0.0), "he does not hold it"
    assert room.change("a", told(3, "grinder", False, line=1), 1.0), "the grinder makes room"
    assert not room.change("b", told(4, "grinder", False, line=1), 1.1), "two games saw the same"
    assert room.change("a", told(5), 2.0)
    assert not room.change("b", told(9), 3.0) and not room.change("b", told(9, turn=False), 3.0)
    assert not room.change("b", told(9, "grinder"), 3.0) and not room.leave("b", 3.0)
    assert aged(room.state, 7.5) == {**told(5), "by": "a", "age": 5.5}
    assert room.change("a", told(6, turn=False, beat=9), 4.0)
    assert room.change("b", told(2), 5.0) and room.state["id"] == 7, "every change has its own number"
    assert room.leave("b", 6.0) and (room.state["turn"], room.state["beat"]) == (False, 0)
    assert received(aged(room.state, 8.0), 100.0)["at"] == 98.0
    assert aged(None, 0.0) is None


def test_who_stands_at_the_organ() -> None:
    x, y = PLACE_CM
    plan = (brno.SQUARE_DIR / "flasinet.lua").read_text(encoding="utf-8")
    middle = re.search(r"middle=\{x=([-\d.]+),y=([-\d.]+)", plan)
    assert (x - brno.ORIGIN_CM[0], y - brno.ORIGIN_CM[1]) == (float(middle[1]), float(middle[2]))
    spot = re.search(r"grinder=\{x=([-\d.]+),y=([-\d.]+)", plan)
    assert (SPOT_CM[0] - brno.ORIGIN_CM[0], SPOT_CM[1] - brno.ORIGIN_CM[1]) == (float(spot[1]), float(spot[2]))
    lua = (brno.SQUARE_DIR.parents[3] / "ue4ss" / "BisGhost" / "Scripts" / "brno_organ.lua").read_text(encoding="utf-8")
    assert re.search(r"local COME, GONE, .* = \d+, (\d+),", lua)[1] == str(int(NEAR_CM))

    assert f"local PATIENCE_S, SPOT_CM = {PATIENCE_S:.0f}, {SPOT_FREE_CM:.0f} " in lua

    def at(place) -> dict[str, object]:
        return {"player_avatar": {"mode": "onfoot", "world_position": place}}

    assert beside(at({"x": x + 590, "y": y, "z": 0})) and not beside(at({"x": x + 610, "y": y, "z": 0}))
    for nowhere in (None, {}, {"player_avatar": None}, at(None), at({}), at({"x": None, "y": y}), at({"x": "1", "y": y})):
        assert not beside(nowhere)
    room, there = Organ(), [at({"x": x, "y": y, "z": 0})]
    assert room.change("a", told(3, "grinder", False, line=1), 1.0, there), "he always makes room"
    assert not room.change("b", told(4, "grinder"), 9.0, there)
    assert room.change("a", told(5), 9.5, there), "whoever stands there may turn"
    assert room.change("a", told(6, turn=False, beat=9), 10.0, there)
    assert room.change("b", told(7, "grinder"), 20.0, [at(None)])
    # Nobody has turned for a minute, but on his place nobody may stand.
    beside_him = [at({"x": SPOT_CM[0] - 95, "y": SPOT_CM[1], "z": 0})]
    assert room.change("a", told(8, "grinder", False, line=1), 100.0, there)
    assert not room.change("b", told(9, "grinder"), 158.0, beside_him)
    assert not room.change("b", told(9, "grinder"), 160.0, [*beside_him, at({"x": SPOT_CM[0] + 80, "y": SPOT_CM[1], "z": 0})])
    assert room.change("a", told(9), 161.0, there) and not room.change("b", told(10, "grinder"), 300.0, beside_him), "somebody turns"
    assert room.leave("a", 300.0) and not room.change("b", told(20, "grinder"), 358.0, beside_him), "the minute begins anew"
    assert room.change("b", told(20, "grinder"), 360.0, beside_him)


def test_the_files_of_the_organ_fit_together() -> None:
    text = (brno.SQUARE_DIR / "flasinet-doby.lua").read_text(encoding="utf-8")
    value = {name: float(number) for name, number in re.findall(r"(long|stop|start)=([\d.]+)", text)}
    beats, run = (re.search(name + r"=\{([^}]*)\}", text)[1].split(",") for name in ("beats", "run"))
    files = brno.square()["organ"]
    assert "organ_room" not in brno.square(), "how the crank stands comes beside the recordings"
    assert len(beats) == len(run) and float(beats[-1]) < value["long"]
    assert abs(files["music"]["seconds"] - value["long"]) < 0.01
    assert abs(files["stop"]["seconds"] - value["stop"] * len(beats)) < 0.01
    assert abs(files["start"]["seconds"] - value["start"] * len(beats)) < 0.01
    assert not any(name.startswith("flasinetar") for name in brno.square()["lines"])
    assert TelemetrySnapshot.from_dict({"brno_organ": told(5)}).brno_organ == told(5)


def test_the_whole_room_hears_it() -> None:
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
        first.publish_organ(told(5))
        wait_for(lambda: first.organ() and second.organ())
        assert second.organ()["by"] == "first" and second.organ()["age"] < 2 and relay.organ()["turn"]
        time.sleep(0.2)
        late = join("late")
        wait_for(lambda: late.organ())
        assert late.organ()["age"] >= 0.2, "whoever comes later starts in the middle"
        first.stop()
        wait_for(lambda: not second.organ()["turn"])
        assert second.organ()["beat"] == 0
    finally:
        for client in clients:
            client.stop()
        relay.stop()


def test_no_sound_of_the_square_is_heard_farther_than_it_should() -> None:
    """Full up to the first number and silent beyond the second one, in centimetres."""
    scripts = Path(__file__).parents[1] / "ue4ss" / "BisGhost" / "Scripts"

    def told(name: str, pattern: str) -> tuple[float, ...]:
        return tuple(map(float, re.search(pattern, (scripts / f"{name}.lua").read_text(encoding="utf-8")).groups()))

    assert told("brno_organ", r"organ\.near, organ\.far = [\d.]+, (\d+), (\d+)") == (250, 2200)
    assert told("brno_radio", r"radio\.near, radio\.far = [\d.]+, (\d+), (\d+)") == (600, 1600)
    assert told("brno_sounds", r"near = (\d+), far = (\d+)") == (180, 1700)
    # The songs and the sketches on the stage belong to the whole square, as the guitarist does.
    for name in ("sketchA", "sketchB", "song"):
        assert told("brno_evening", name + r" = \{[^}]*near = (\d+), far = (\d+)") == (900, 6500)
    assert told("brno_evening", r"snore = \{[^}]*near = (\d+), far = (\d+)") == (400, 3000)
