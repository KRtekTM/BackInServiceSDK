import os
import re
import struct
import subprocess
import sys
import time
from pathlib import Path

import pytest

from bis_telemetry import dispatch_room
from bis_telemetry.dispatch_room import GONE_S, STATIONS, Desk, hall, orders

ROOT = Path(__file__).resolve().parents[1]
SCRIPTS = ROOT / "ue4ss" / "BisGhost" / "Scripts"
GIVEN = {"modes": ["ZE", "SR"], "routes": {"ZE": "2in3"}, "holds": ["1487"]}


def test_the_hall_in_lua() -> None:
    lua_runtime = os.environ.get("BIS_LUA_RUNTIME")
    if not lua_runtime or not Path(lua_runtime).is_file():
        pytest.skip("set BIS_LUA_RUNTIME to the supplied Lua runtime")
    result = subprocess.run([lua_runtime, str(ROOT / "tests" / "lua" / "ghost_dispatch_harness.lua"), str(SCRIPTS / "main.lua")],
                            cwd=ROOT, capture_output=True, text=True, timeout=180, check=False)
    assert result.returncode == 0, f"{result.stdout}\n{result.stderr}"
    assert "BisGhost dispatch harness passed" in result.stdout


def test_everybody_gets_the_hall_but_not_what_is_for_trials(monkeypatch) -> None:
    monkeypatch.delenv("BIS_DISPECINK", raising=False)
    monkeypatch.delenv("BIS_TELEVIZE", raising=False)
    assert hall()["orders"] is True and hall()["key"] is False and hall()["routes"] is False and "televisions" not in hall()
    monkeypatch.setenv("BIS_DISPECINK", "0")
    assert hall() is None
    monkeypatch.setenv("BIS_DISPECINK", "1")
    asked = hall()
    assert asked["key"] is True and asked["orders"] is True and asked["routes"] is False and asked["folder"].endswith("/dispatch/") and "\\" not in asked["folder"]
    monkeypatch.setenv("BIS_DISPECINK", "2")
    assert hall()["routes"] is True and "televisions" not in hall()
    monkeypatch.setenv("BIS_TELEVIZE", "1")
    assert hall()["televisions"] == "look"
    monkeypatch.setenv("BIS_TELEVIZE", "2")
    assert hall()["televisions"] == "always"
    monkeypatch.setattr(dispatch_room, "FOLDER", ROOT / "nowhere")
    assert hall() is None


def sections(file: str) -> dict[str, tuple[int, int]]:
    data, at, found = (dispatch_room.FOLDER / file).read_bytes(), 0, {}
    while at < len(data):
        long = data[at]
        name = data[at + 1:at + 1 + long].decode()
        points, corners = struct.unpack_from("<II", data, at + 1 + long)
        at += 1 + long + 24 + points * 16
        assert points <= 65535 and corners % 3 == 0
        assert max(struct.unpack_from(f"<{corners}H", data, at)) < points
        at += corners * 2
        found[name] = points, corners
    assert at == len(data)
    return found


@pytest.mark.parametrize("file, most", [("hall.bin", 51000), ("entrance.bin", 5000), ("stairs.bin", 8000)])
def test_a_part_of_the_house_is_whole_and_has_its_pictures(file: str, most: int) -> None:
    found = sections(file)
    script = (SCRIPTS / "ghost_dispatch_hall.lua").read_text(encoding="utf-8")
    glow = set(re.findall(r"(\w+) = \{", script.split("glow = {", 1)[1].split("\n}", 1)[0]))
    plain = set(re.findall(r"(\w+) = true", (SCRIPTS / "ghost_dispatch_kit.lua").read_text(encoding="utf-8").split("local FLAT = {", 1)[1].split("}", 1)[0]))
    for name in {name.removesuffix("_small") for name in found} - {"solid"} - glow:
        for picture in (f"{name}.png" if name == "palette" else f"{name}.jpg", f"{name}_orm.png", "flat.png" if name in plain else f"{name}_normal.jpg"):
            assert (dispatch_room.FOLDER / picture).is_file(), picture
    for picture in ("white.png", "signs.jpg", "televisions.jpg", "plan.png", "entrance.jpg", "letters-small.png", "letters-large.png", "Liberation-OFL.txt"):
        assert (dispatch_room.FOLDER / picture).is_file(), picture
    assert "solid" in found and sum(corners for _, corners in found.values()) // 3 < most


def test_the_desk_has_the_layouts_of_the_room() -> None:
    from bis_telemetry.routes import SIGNALS
    data = (SCRIPTS / "ghost_dispatch_data.lua").read_text(encoding="utf-8")
    layouts = dict(re.findall(r'code = "(\w\w)".*?layout = "(\d\d)"', data))
    assert layouts.pop("DE") == "80" and layouts == STATIONS and set(STATIONS.values()) < set(SIGNALS)
    lease = (SCRIPTS / "ghost_lease.lua").read_text(encoding="utf-8")
    desk = (SCRIPTS / "ghost_dispatch_desk.lua").read_text(encoding="utf-8")
    routes = {layout: re.findall(r'code = "(\w+)"', line) for layout, line in re.findall(r'\["(8\d)"\] = \{(\{code.+?\}\}),', desk, re.S)}
    assert set(routes) == {"81", "82", "83", "84"}
    targets = lease.split("local TARGETS = {", 1)[1].split("\n}", 1)[0]
    known = {layout: set(re.findall(r'\["(\w+)"\] = \d+', body)) for layout, body in re.findall(r'\["(8\d)"\] = \{(.+?)\},\n', targets + "\n", re.S)}
    for layout, codes in routes.items():
        assert set(codes) <= known[layout], layout


@pytest.mark.parametrize("value", [
    None, [], {"modes": "ZE"}, {"modes": ["DE"]}, {"modes": [1]}, {"modes": ["ZE", "ZE"]}, {**GIVEN, "routes": {"NM": "2in1"}},
    {**GIVEN, "routes": {"ZE": "x"}}, {**GIVEN, "routes": {"ZE": 1}}, {**GIVEN, "holds": ["8501"]}, {**GIVEN, "holds": ["1487", "1487"]},
    {**GIVEN, "holds": [str(1480 + number) for number in range(9)]}, {**GIVEN, "holds": [1487]}, {**GIVEN, "routes": []},
])
def test_bad_orders_are_refused(value: object) -> None:
    assert orders(value) is None


def test_one_dispatcher_and_nothing_stays_after_him() -> None:
    desk = Desk()
    assert desk.state() is None and not desk.give("a", GIVEN)
    assert desk.sit("a") and desk.sit("a") and not desk.sit("b")
    assert desk.give("a", {**GIVEN, "more": 1}) and not desk.give("b", {}) and not desk.give("a", None)
    assert desk.state() == {"by": "a", "name": "", **GIVEN}
    desk.tick({"b"}, 0.0)
    desk.tick({"a", "b"}, GONE_S)
    desk.tick({"b"}, GONE_S + 1)
    desk.tick({"b"}, 2 * GONE_S - 0.5)
    assert desk.state() is not None, "who comes back finds his desk"
    desk.tick({"b"}, 2 * GONE_S)
    assert desk.state() is None and desk.sit("b") and desk.state() == {"by": "b", "name": "", "modes": [], "routes": {}, "holds": []}
    assert not desk.leave("a") and desk.leave("b") and desk.state() is None
    # A broken connection is closed only later, and the time before that counts.
    assert desk.sit("a") and not desk.tick({"a"}, 100.0, {"a": 0.2}) and not desk.tick({"a"}, 109.0, {"a": 9.0})
    assert desk.tick({"a"}, 110.1, {"a": 10.1}) and desk.state() is None
    assert desk.sit("a") and not desk.tick({"a"}, 200.0, {"a": 7.0}) and not desk.tick(set(), 202.0)
    assert desk.tick(set(), 203.0) and desk.state() is None
    assert desk.sit("a") and not desk.tick({"a"}, 300.0, {"a": 9.0}) and not desk.tick({"a"}, 302.0, {"a": 0.1}), "he is back"


def test_the_room_knows_who_sits_at_the_desk() -> None:
    desk, shown = Desk(), Desk()
    assert desk.hear("a", "Eva", {"modes": ["SR"], "routes": {}, "holds": []})
    assert not desk.hear("a", "Eva", {"modes": ["SR"], "routes": {}, "holds": []}), "nothing new"
    assert not desk.hear("b", "Jan", {"modes": [], "routes": {}, "holds": []}) and desk.dispatcher == "a"
    assert not desk.hear("a", "Eva", {"modes": ["XX"]}) and not desk.hear("b", "Jan", None)
    shown.show(desk.state())
    assert shown.state() == desk.state() == {"by": "a", "name": "Eva", "modes": ["SR"], "routes": {}, "holds": []}
    for nonsense in (None, 5, {"by": "a"}, {"by": 1, "name": "x", "modes": [], "routes": {}, "holds": []}):
        shown.show(nonsense)
        assert shown.state() is None
    assert not desk.tick({"b"}, 0.0) and not desk.tick({"a"}, 5.0) and not desk.tick({"b"}, 14.5)
    assert desk.tick({"b"}, 15.0) and desk.state() is None
    assert desk.hear("b", "Jan", {"modes": [], "routes": {}, "holds": []}) and desk.hear("b", "Jan", None)


@pytest.mark.skipif(sys.platform != "win32", reason="the room needs Windows")
def test_one_dispatcher_over_the_relay() -> None:
    from bis_telemetry.mp import MpClient, MpRelay

    def wait_for(check) -> None:
        deadline = time.monotonic() + 5
        while not check():
            assert time.monotonic() < deadline
            time.sleep(0.01)

    relay, clients = MpRelay("127.0.0.1", 0), []
    relay.start()

    def join(player_id: str) -> MpClient:
        client = MpClient("127.0.0.1", relay.port, player_id, player_id)
        client.start()
        clients.append(client)
        wait_for(lambda: client.connected)
        return client

    try:
        first, second = join("first"), join("second")
        first.publish_dispatcher({"modes": ["SR"], "routes": {}, "holds": []})
        wait_for(lambda: first.dispatcher() and second.dispatcher())
        assert second.dispatcher() == relay.dispatcher() == {"by": "first", "name": "first", "modes": ["SR"], "routes": {}, "holds": []}
        second._hall.show(None)
        second.publish_dispatcher({"modes": [], "routes": {}, "holds": []})
        wait_for(lambda: second.dispatcher())
        assert second.dispatcher()["by"] == "first", "refused and told who sits there"
        # Only who sits there speaks as the control centre.
        first.publish_radio({"text": "Tady dispečink.", "desk": True})
        second.publish_radio({"text": "Taky dispečink.", "desk": True})
        wait_for(lambda: len(second.radio()) == 2)
        assert {item["text"]: item.get("dispatcher") or item["name"] for item in second.radio()} == {"Tady dispečink.": True, "Taky dispečink.": "second"}
        late = join("late")
        wait_for(lambda: late.dispatcher())
        first.publish_dispatcher(None)
        wait_for(lambda: not late.dispatcher() and not second.dispatcher())
    finally:
        for client in clients:
            client.stop()
        relay.stop()


def test_places_of_arrival_are_free() -> None:
    pytest.importorskip("numpy")
    sys.path.insert(0, str(ROOT / "_analysis"))
    import build_dispatch_arrivals as arrivals

    known = arrivals.written()
    assert known.keys() == arrivals.WAYS.keys()
    for way in known:
        assert [(x, y) for x, y, _ in known[way]] == arrivals.places(way), "run _analysis/build_dispatch_arrivals.py"
