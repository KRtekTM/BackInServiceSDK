import json
import time
from pathlib import Path

import pytest

from bis_telemetry import graffiti, mp
from bis_telemetry.graffiti_room import MAX_PIECES, MAX_PIECES_OF_PLAYER, GraffitiFiles, GraffitiWall, place, received, unfinished
from bis_telemetry.mp import MpClient, MpRelay

WALL = [100.0, 200.0, 300.0, 0.0, 90.0, 90.0]


def painted(mark: int, **more: object) -> dict[str, object]:
    return {"id": mark, "at": WALL, "part": 0.0, **more}


def wait_for(check) -> None:
    deadline = time.monotonic() + 60  # drawing one name takes seconds on a busy computer
    while not check():
        assert time.monotonic() < deadline
        time.sleep(0.01)


def test_the_same_name_has_always_the_same_graffiti() -> None:
    stages, color = graffiti.draw_stages("Strojvedoucí")
    assert (stages, color) == graffiti.draw_stages("Strojvedoucí")
    assert len(stages) == graffiti.STAGES == len(set(stages))
    assert graffiti.draw("Strojvedoucí") == stages[-1] != graffiti.draw("Strojvedouci")
    sizes = {graffiti.picture_size(stage) for stage in stages}
    assert len(sizes) == 1 and next(iter(sizes))[1] == 256


def test_a_tag_is_another_drawing_of_the_same_name() -> None:
    stages = graffiti.draw_tag_stages("Strojvedoucí")
    assert stages == graffiti.draw_tag_stages("Strojvedoucí") and len(stages) == graffiti.STAGES == len(set(stages))
    assert len({graffiti.picture_size(stage) for stage in stages}) == 1
    assert stages[-1] != graffiti.draw("Strojvedoucí") and stages[-1] != graffiti.draw_tag_stages("Strojvedouci")[-1]


@pytest.mark.parametrize("name", ["", "ěščřžýáíéúůďťňó ĚŠČŘŽ", "x" * 80, "漢字", "A\u0301 b", "../..\\:*?"])
def test_any_name_can_be_painted(name: str) -> None:
    assert graffiti.picture_size(graffiti.draw(name))[1] == 256
    assert Path(graffiti.file_name(name)).name == graffiti.file_name(name)
    assert graffiti.picture_size(graffiti.draw_tag_stages(name)[-1])[0] > 0
    text, _font = graffiti.drawable(name)
    assert text and len(text) <= graffiti.MAX_LETTERS


@pytest.mark.parametrize("value", [
    None, [], {}, {"at": WALL[:5]}, {"at": [*WALL[:5], float("nan")]}, {"at": [*WALL[:5], "1"]}, {"at": [1e9, *WALL[1:]]},
    {"at": WALL, "part": 2}, {"at": WALL, "part": float("nan")}, {"at": WALL, "with": "guest"},
    {"at": WALL, "with": "guest", "car": 'a"b'}, {"at": [5000, *WALL[1:]], "with": "guest", "car": "Car_1"},
])
def test_bad_places_are_refused(value: object) -> None:
    assert place(value) is None


def test_only_a_true_marker_is_a_marker() -> None:
    assert place(painted(1, marker=True))["marker"] is True
    for value in (False, 1, "yes", None):
        assert "marker" not in place(painted(1, marker=value))
    good = {"id": 3, "name": "A", "world_id": "map", "at": WALL, "marker": True}
    assert received([good])[0]["marker"] is True


def test_wall_keeps_the_newest_paintings() -> None:
    wall, now = GraffitiWall(), 0.0
    for mark in range(1, MAX_PIECES_OF_PLAYER + 3):
        now += 10
        added = wall.add("a", "A", "map", painted(mark), now)
        assert added is not None
    assert added[1] == [wall.pieces[0]["id"] - 1] and len(wall.pieces) == MAX_PIECES_OF_PLAYER
    assert wall.add("a", "A", "map", painted(1), now + 10) is None, "sent twice"
    assert wall.add("a", "A", "map", painted(1000), now + 0.1) is None, "too fast"
    for player in range(10):
        for mark in range(1, 31):
            now += 10
            assert wall.add(f"p{player}", "P", "map", painted(mark), now)
    numbers = [piece["id"] for piece in wall.pieces]
    assert len(numbers) == MAX_PIECES and numbers == sorted(set(numbers))
    wall.wash()
    assert wall.pieces == []


def test_painting_only_grows_and_only_by_its_painter() -> None:
    wall = GraffitiWall()
    piece, _ = wall.add("a", "A", "map", painted(5), 0.0) or pytest.fail("not painted")
    assert wall.grow("b", painted(5, part=0.5)) is None and wall.grow("a", painted(4, part=0.5)) is None
    assert wall.grow("a", painted(5, part=0.5))["part"] == 0.5
    assert wall.grow("a", painted(5, part=0.4)) is None
    assert unfinished(wall.pieces) == {str(piece["id"]): 0.5}
    wall.grow("a", painted(5, part=1))
    assert unfinished(wall.pieces) == {}
    wall.wash()
    assert wall.grow("a", painted(5, part=1)) is None


def test_a_painter_washes_only_his_own() -> None:
    wall = GraffitiWall()
    first, _ = wall.add("a", "A", "map", painted(5), 0.0) or pytest.fail("not painted")
    second, _ = wall.add("b", "B", "map", painted(5), 0.0) or pytest.fail("not painted")
    number = first["id"]
    wall.grow("a", painted(5, part=1))
    for bad in (None, {}, {"id": number}, {"id": number, "part": -1}, {"id": number, "part": 1}, {"id": number, "part": float("nan")},
                {"id": True, "part": 0}, {"id": number, "part": "0"}, {"id": second["id"], "part": 0}):
        assert wall.scrub("a", bad) is None
    assert wall.scrub("a", {"id": number, "part": 0.4})["part"] == 0.4
    assert wall.scrub("a", {"id": number, "part": 0.6}) is None
    assert wall.grow("a", painted(5, part=1)) is None, "a late word does not bring it back"
    assert wall.scrub("a", {"id": number, "part": 0})["part"] == 0
    assert [piece["id"] for piece in wall.pieces] == [second["id"]]
    assert received(wall.pieces)[0]["player_id"] == "b"


def test_graffiti_reaches_everybody_and_is_washed(tmp_path: Path) -> None:
    clients = []

    def join(relay: MpRelay, player_id: str, name: str) -> MpClient:
        client = MpClient("127.0.0.1", relay.port, player_id, name)
        client.start()
        clients.append(client)
        wait_for(lambda: client.connected)
        return client

    relay = MpRelay("127.0.0.1", 0)
    relay.start()
    try:
        painter, other = join(relay, "painter", "Malíř"), join(relay, "other", "Kolega")
        painter.publish_graffiti("map", painted(1))
        wait_for(lambda: len(other.graffiti()) == len(painter.graffiti()) == 1)
        painter.publish_graffiti("map", painted(1, part=0.5))
        wait_for(lambda: other.graffiti()[0]["part"] == 0.5)
        late = join(relay, "late", "Pozdní")
        wait_for(lambda: len(late.graffiti()) == 1)
        assert late.graffiti()[0]["part"] == 0.5 and late.graffiti()[0]["name"] == "Malíř"
        painter.publish_graffiti("map", painted(1, part=1))
        wait_for(lambda: late.graffiti()[0]["part"] == 1)
        time.sleep(0.9)
        painter.publish_graffiti("map", painted(2, marker=True))
        wait_for(lambda: len(late.graffiti()) == 2)
        assert [piece.get("marker") for piece in late.graffiti()] == [None, True]
        number = late.graffiti()[0]["id"]
        other.publish_scrub({"id": number, "part": 0})
        painter.publish_scrub({"id": number, "part": 0.5})
        wait_for(lambda: late.graffiti()[0]["part"] == 0.5)
        painter.publish_scrub({"id": number, "part": 0})
        wait_for(lambda: all(len(client.graffiti()) == 1 for client in clients))
        assert relay.wash_graffiti() == 1
        wait_for(lambda: not any(client.graffiti() for client in clients))
    finally:
        for client in clients:
            client.stop()
        relay.stop()


def test_paintings_on_each_other_are_all_washed() -> None:
    """The game tells what is washed in turns and again until it is gone from the list."""
    relay = MpRelay("127.0.0.1", 0)
    relay.start()
    clients = [MpClient("127.0.0.1", relay.port, name, name) for name in ("painter", "other")]
    try:
        for client in clients:
            client.start()
            wait_for(lambda: client.connected)
        painter, other = clients
        for mark in (1, 2, 3):
            painter.publish_graffiti("map", painted(mark, part=1))
            wait_for(lambda: len(other.graffiti()) == len(painter.graffiti()) == mark)
            time.sleep(0.9)     # MIN_INTERVAL_S
        first, second, third = (piece["id"] for piece in other.graffiti())
        sent = []

        class Seen:
            connected = True

            def publish_scrub(self, scrub):
                sent.append((scrub["id"], scrub["part"]))
                if len(sent) > 1:       # the first word gets lost
                    painter.publish_scrub(scrub)

        class Session:
            _client = Seen()
            _sent_scrub, _scrub_sent_at, _washed_sent_at = (None, None), 0.0, {}

        class Report:
            connected, world_id, paint = True, "map", None

            def __init__(self, number, part):
                self.scrub = {"id": number, "part": part}

            @property
            def tv(self):
                raise StopIteration     # the rest of the report does not matter here

        session, now = Session(), 100.0

        def told(number, part):
            nonlocal now
            now += 0.125
            with pytest.raises(StopIteration):
                mp.MpSession._publish_world(session, Report(number, part), now)

        for _ in range(2):
            told(first, 0)
        assert sent == [(first, 0)], "not in every report"
        for _ in range(3):
            for number, part in ((first, 0), (second, 0), (third, 0.5)):
                for _ in range(2):
                    told(number, part)
        assert len(sent) <= 8, "in turns, but not all the time"
        wait_for(lambda: [(piece["id"], piece["part"]) for piece in other.graffiti()] == [(third, 0.5)])
        assert [piece["id"] for piece in painter.graffiti()] == [third]
        # The same words once more change nothing, neither does a painting made at the same place.
        painter.publish_graffiti("map", painted(4, part=1))
        wait_for(lambda: len(other.graffiti()) == 2)
        now += 5
        told(first, 0)
        painter.publish_scrub({"id": third, "part": 0.4})
        wait_for(lambda: other.graffiti()[0]["part"] == 0.4)
        assert len(other.graffiti()) == 2 and other.graffiti()[1]["part"] == 1
    finally:
        for client in clients:
            client.stop()
        relay.stop()


def test_received_list_is_checked() -> None:
    good = {"id": 3, "player_id": "a", "name": "A", "world_id": "map", "at": WALL, "part": 1}
    assert [piece["id"] for piece in received([good, {**good, "at": 1}, None, {**good, "id": "x"}])] == [3]
    assert received("x") == []


def test_files_for_the_game(tmp_path: Path) -> None:
    files = GraffitiFiles(tmp_path)
    try:
        wall = GraffitiWall()
        piece, _ = wall.add("a", "Strojvedoucí", "map", painted(1), 0.0) or pytest.fail("not painted")
        files.update(wall.pieces, ["Kolega"])
        wait_for(lambda: files.paint("Kolega") and files.revision)
        listed = json.loads((tmp_path / "graffiti.json").read_text(encoding="utf-8"))
        assert listed["revision"] == files.revision
        row = listed["pieces"][0]
        assert row["id"] == piece["id"] and row["at"] == WALL and "part" not in row
        image = Path(row["image"])
        assert image.is_file() and all(image.with_name(f"{image.stem}-{stage}.png").is_file() for stage in range(1, row["stages"]))
        assert all(Path(path).is_file() for path in files.can().values() if isinstance(path, str))
        # A tag is a smaller picture of its own over the older one.
        wall.add("b", "Strojvedoucí", "map", painted(1, marker=True), 10.0)
        before = files.revision
        files.update(wall.pieces, ["Kolega"])
        wait_for(lambda: files.revision != before)
        sprayed, tag = json.loads((tmp_path / "graffiti.json").read_text(encoding="utf-8"))["pieces"]
        assert sprayed["image"] == row["image"] != tag["image"] and Path(tag["image"]).is_file()
        assert tag["height"] < sprayed["height"] and sprayed["id"] < tag["id"]
        # Growing does not write the list again.
        before = files.revision
        wall.grow("a", painted(1, part=0.5))
        files.update(wall.pieces, ["Kolega"])
        time.sleep(0.1)
        assert files.revision == before
        files.update([], [])
        wait_for(lambda: files.revision != before)
        assert json.loads((tmp_path / "graffiti.json").read_text(encoding="utf-8"))["pieces"] == []
    finally:
        files.stop()
