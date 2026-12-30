import time

import pytest

from bis_telemetry import brno
from bis_telemetry.brno_note import GAP_S, INKS, LETTERS, LOOKS, Panel, note, note_text, received
from bis_telemetry.model import TelemetrySnapshot
from bis_telemetry.mp import MpClient, MpRelay

SAID = {"id": 5, "text": "Ahoj Brno!", "look": "white", "ink": "red"}


def wait_for(check) -> None:
    deadline = time.monotonic() + 5
    while not check():
        assert time.monotonic() < deadline
        time.sleep(0.01)


@pytest.mark.parametrize(("typed", "shown"), [
    ("  Čau \n šalino ", "Čau šalino"), ("C\u030cau", "Čau"), ("ñandú ø", "nandú ?"), ("Привет", "??????"),
    ("1234567890123", "1234567890123"), ("12345678901234", None), ("   ", None), ("x" * 500, None), (None, None), (5, None),
])
def test_what_can_run_over_the_panel(typed: object, shown: str | None) -> None:
    assert note_text(typed) == shown
    assert shown is None or set(shown) <= LETTERS


@pytest.mark.parametrize("value", [None, [], {}, {"id": 0, "text": "a"}, {"id": True, "text": "a"}, {"id": 2**53, "text": "a"}, {"id": 1, "text": "x" * 14}])
def test_bad_messages_are_refused(value: object) -> None:
    assert note(value) is None and received(value) is None


def test_last_message_holds_and_has_its_own_number() -> None:
    panel = Panel()
    assert not panel.write("a", "A", SAID, 0.0, False) and panel.state is None, "the chat is off"
    assert panel.write("a", "A", SAID, 0.0, True)
    assert not panel.write("a", "A", {"id": 6, "text": "moc brzy"}, GAP_S - 1, True)
    assert panel.write("b", "B", {"id": 2, "text": "od B"}, 1.0, True)
    assert panel.state == {"id": 6, "text": "od B", "look": "stripes", "ink": "red", "by": "b", "name": "B"} == received(panel.state)
    assert panel.write("a", "A", {"id": 9, "text": "znovu"}, GAP_S, True)
    assert received(SAID) is None, "nobody wrote it"


def test_only_the_look_can_change() -> None:
    panel = Panel()
    assert panel.write("a", "A", {"id": 1, "text": "", "look": "off", "ink": "white"}, 0.0, True)
    assert panel.state["text"] == "" and received(panel.state) == panel.state, "the egg keeps its own words"
    assert panel.write("b", "B", SAID, 0.0, True)
    assert panel.write("c", "C", {"id": 9, "text": "", "look": "red", "ink": "white"}, 0.0, True)
    assert (panel.state["text"], panel.state["look"], panel.state["ink"], panel.state["by"]) == ("Ahoj Brno!", "red", "white", "c")
    assert note({"id": 1, "text": ""}) is None, "an older SDK sends no empty ones"
    assert note({"id": 1, "text": "a", "look": "modré", "ink": 5}) == {"id": 1, "text": "a", "look": "stripes", "ink": "red"}


def test_the_looks_are_the_same_in_the_mod() -> None:
    from pathlib import Path

    source = (Path(__file__).parents[1] / "ue4ss/BisGhost/Scripts/brno_egg.lua").read_text(encoding="utf-8")
    listed = lambda names: "{" + ", ".join(f'"{name}"' for name in names) + "}"
    assert f"egg.LOOKS, egg.INKS = {listed(LOOKS)}, {listed(INKS)}" in source
    assert all((brno.SQUARE_DIR / f"varle_{look}.png").is_file() for look in LOOKS)


def test_the_letters_are_the_same_in_the_mod() -> None:
    from pathlib import Path

    source = (Path(__file__).parents[1] / "ue4ss/BisGhost/Scripts/brno_note.lua").read_text(encoding="utf-8")
    line = next(line for line in source.splitlines() if line.startswith("local LETTERS = "))
    letters = line.removeprefix('local LETTERS = "').removesuffix('"').replace('\\"', '"').replace("\\\\", "\\")
    widths = next(line for line in source.splitlines() if line.startswith("local WIDTHS = "))
    assert set(letters) == LETTERS and len(letters) == widths.count(",") + 1
    assert (brno.SQUARE_DIR / "varle.png").is_file() and abs(brno.square()["bell"]["seconds"] - 1.5) < 0.001
    around = brno.square()["around"]
    assert set(around) == {"city"} and abs(around["city"]["seconds"] - 60) < 0.001
    assert TelemetrySnapshot.from_dict({"brno_note": SAID}).brno_note == SAID


def test_the_whole_room_sees_it() -> None:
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
        first.publish_note(SAID)
        wait_for(lambda: first.note() and second.note())
        assert second.note() == relay.note() == {**SAID, "by": "first", "name": "first"}
        late = join("late")
        wait_for(lambda: late.note())
        relay.set_radio_chat(False)
        second.publish_note({"id": 9, "text": "nejde"})
        second.publish_tv("map", {"set": "dejvicka", "level": 1, "run": 5, "moves": "R"})
        wait_for(lambda: first.tv())
        assert first.note()["text"] == "Ahoj Brno!"
    finally:
        for client in clients:
            client.stop()
        relay.stop()
