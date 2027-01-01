import json
import math
import re
import sys
import time
import wave
from array import array
from pathlib import Path

import pytest

from bis_telemetry import brno, brno_radio
from bis_telemetry.brno_radio import HOST, LATE_S, MANIFEST, PLACE_CM, RATE, Busy, Receiver, Trouble, as_radio, beside, decode, mix, parts, programme

FRAME = bytes((0xFF, 0xF3, 0x64, 0xC4))      # 24 kHz, 48 kb/s, one channel


def row(name: str, start: float, dur: float, kind: str = "voice") -> dict[str, object]:
    return {"id": name, "url": f"/sounds/radio/{name}.mp3", "start": start, "dur": dur, "kind": kind}


def manifest(*items: dict[str, object], loop: object = 200.0, **more: object) -> bytes:
    return json.dumps({"v": 1, "loop": loop, "duck": 0.3, "items": list(items), **more}).encode()


SONG, TALK, NEWS = row("song", 0, 70, "music"), row("talk", 60, 5), row("news", 80, 60)


def wait_for(check):
    deadline = time.monotonic() + 30        # a slow computer with the whole suite running
    while not (found := check()):
        assert time.monotonic() < deadline
        time.sleep(0.01)
    return found


def test_the_programme_is_read() -> None:
    plan = programme(manifest(NEWS, SONG))
    assert plan["loop"] == 200 and [item["music"] for item in plan["items"]] == [True, False]


@pytest.mark.parametrize("data", [
    b"", b"[]", b"null", b"<html>", b"[" * 100_000, manifest(), manifest(SONG, loop=0), manifest(SONG, loop="200"), manifest(SONG, loop=True), manifest(SONG, loop=1e9),
    manifest(SONG, duck=2), manifest(SONG, v=2), manifest(SONG, v=None), manifest(SONG, v="1"), b'{"v": 1, "loop": NaN, "items": []}', manifest(*[SONG] * 1001), json.dumps({"v": 1, "loop": 200, "items": {"a": 1}}).encode(),
    *(manifest({**SONG, **change}) for change in (
        {"url": "https://example.com/sounds/a.mp3"}, {"url": "//example.com/sounds/a.mp3"}, {"url": "/sounds/../secret.mp3"}, {"url": "/sounds/a.exe"},
        {"url": "/sounds/a.mp3?x=1"}, {"url": "/sounds/a b.mp3"}, {"url": "/sounds/a.mp3\r\nX: y"}, {"url": "/sounds/a.mp3\n"}, {"url": None},
        {"start": -1}, {"start": 201}, {"start": None}, {"dur": 0}, {"dur": 10_000}, {"dur": "7"})),
    json.dumps({"v": 1, "loop": 200, "items": [{"url": "/sounds/a.mp3"}]}).encode(),
])
def test_a_strange_programme_is_refused(data: bytes) -> None:
    with pytest.raises(Trouble):
        programme(data)


def test_the_loop_is_cut_only_where_nothing_sounds() -> None:
    plan = programme(manifest(SONG, TALK, NEWS, row("end", 140, 60)))
    found = parts(plan)
    assert [(part["start"], len(part["items"])) for part in found] == [(0, 2), (70, 2)], "the news go on right into the end"
    alike = parts(programme(manifest(row("a", 0, 60), row("b", 61, 60), row("c", 122, 60), row("d", 183, 59), loop=250.0)))
    lengths = [part["seconds"] for part in alike]
    assert len(set(lengths)) == len(lengths) > 1, "the game knows them by their length only"
    for part, following in zip(alike, alike[1:]):
        assert 0 <= part["start"] + part["seconds"] - following["start"] < 0.1


def test_talk_is_louder_than_the_music_under_it() -> None:
    part = parts(programme(manifest(row("song", 0, 10, "music"), row("talk", 4, 2), loop=20.0)))[0]
    whole = mix(part, 0.3, lambda item: array("h", [1000 if item["music"] else 0] * round(item["dur"] * RATE)))
    assert len(whole) == round(part["seconds"] * RATE)
    assert [whole[round(at * RATE)] for at in (1, 5, 8, 15)] == [1000, 300, 1000, 0]
    loud = mix(part, 1.0, lambda item: array("h", [30000] * round(item["dur"] * RATE)))
    assert max(loud) == 32767, "two loud sounds must not turn over"


def test_it_sounds_as_from_a_small_radio() -> None:
    def loud(hertz: float, high: int = 8000) -> float:
        tone = array("h", [round(high * math.sin(2 * math.pi * hertz * n / RATE)) for n in range(RATE)])
        out = as_radio(tone)
        assert len(out) == len(tone), "the game knows it by its length"
        return math.sqrt(sum(value * value for value in out[2400:]) / (RATE - 2400))

    plain = 8000 / math.sqrt(2)
    assert loud(80) < plain / 8 and loud(9000) < plain / 5, "nothing deep and nothing high"
    assert plain < loud(1000) < loud(2600) < 2.5 * plain, "tinny"
    assert loud(2600, 32000) < 32768, "it is squeezed, not broken"
    assert 100 < loud(1000, 0) < 300, "a quiet hiss"
    quiet = array("h", bytes(RATE * 2))
    assert as_radio(quiet) == as_radio(quiet), "everybody hears the same"


def test_only_who_stands_near_listens() -> None:
    x, y = PLACE_CM
    assert beside(x + 500, y) and not beside(x + 7000, y) and not beside(None, None)
    assert abs(x - brno.ORIGIN_CM[0]) < 10_000


def test_the_radio_is_not_heard_at_the_barrel_organ() -> None:
    """It stands on the crates of the pyrotechnicians, where its programme is prepared too."""
    radio, organ = ((brno.SQUARE_DIR / f"{name}.lua").read_text(encoding="utf-8") for name in ("radio", "flasinet"))
    place = [float(value) for value in re.match(r"return \{point=\{x=([\d.-]+),y=([\d.-]+)", radio).groups()]
    assert [PLACE_CM[axis] - brno.ORIGIN_CM[axis] for axis in (0, 1)] == pytest.approx(place)
    scripts = Path(__file__).parents[1] / "ue4ss" / "BisGhost" / "Scripts"
    loud, near, far = map(float, re.search(r"radio\.loud, radio\.near, radio\.far = ([\d.]+), (\d+), (\d+)", (scripts / "brno_radio.lua").read_text(encoding="utf-8")).groups())
    away = math.dist(place, [float(value) for value in re.search(r"middle=\{x=([\d.-]+),y=([\d.-]+)", organ).groups()])
    assert loud <= 1 and near < far <= away - 400


def test_the_radio_faces_the_pyrotechnicians_inside_of_the_fence() -> None:
    text = (brno.SQUARE_DIR / "radio.lua").read_text(encoding="utf-8")
    x, y, yaw = map(float, re.match(r"return \{point=\{x=([\d.-]+),y=([\d.-]+),z=[\d.-]+\},yaw=([\d.-]+)", text).groups())
    # The scale looks along x of the model.
    scale = re.search(r'\{m="dom_stupnice",v=\{([^}]*)\}', text).group(1).split(",")
    assert all(float(value) == 1 for value in scale[3::8])
    crew = (Path(__file__).parents[1] / "ue4ss" / "BisGhost" / "Scripts" / "brno_crew_places.lua").read_text(encoding="utf-8")
    people = [(float(a), float(b)) for a, b, who in re.findall(r'\{x=([\d.-]+),y=([\d.-]+),[^}]*who="(\w+)"', crew) if who != "guard"]
    assert len(people) == 4
    aside = sorted(abs((math.degrees(math.atan2(b - y, a - x)) - yaw + 180) % 360 - 180) for a, b in people)
    assert aside[2] < 30 and aside[3] < 70, "three are in front of it and nobody behind it"


@pytest.mark.skipif(sys.platform != "win32", reason="the codec comes with Windows")
def test_what_is_no_sound_is_refused() -> None:
    for data in (b"", b"ID3", b"<html>" * 100, FRAME, b"\xff" * 5000):
        with pytest.raises(Trouble):
            decode(data)


class Server:
    def __init__(self, data: bytes) -> None:
        self.data, self.asked, self.broken, self.kind = data, [], None, "audio/mpeg"

    def fetch(self, path: str, most: int, etag: str | None = None):
        self.asked.append(path)
        if self.broken:
            raise self.broken
        if path == MANIFEST:
            return self.data, "mark", "application/json"
        return FRAME + path.encode(), None, self.kind


DUR = {"song": 70, "talk": 5, "news": 60}


def sound(data: bytes) -> array:
    return array("h", [100]) * round(DUR[re.search(rb"/(\w+)\.mp3", data)[1].decode()] * RATE)


@pytest.fixture
def server(tmp_path: Path):
    server = Server(manifest(SONG, TALK, NEWS))
    server.radio = Receiver(tmp_path / "radio", server.fetch, sound)
    yield server
    server.radio.stop()


def test_the_radio_plays_what_is_on(server: Server, tmp_path: Path) -> None:
    assert server.radio.update(False, 10_000.0) is None
    time.sleep(0.05)
    assert not server.asked, "nobody is near"
    on = wait_for(lambda: server.radio.update(True, 1_000_010_000.0))
    assert on["loop"] == 200 and on["parts"][0]["start"] == 0, "what is on is prepared first"
    with wave.open(on["parts"][0]["file"]) as file:
        assert (file.getnchannels(), file.getframerate()) == (1, RATE)
        assert abs(file.getnframes() / RATE - on["parts"][0]["seconds"]) < 1e-6
    server.radio.update(False, 1_000_010_000.0)
    server.radio.stop()
    wait_for(lambda: not (tmp_path / "radio").exists())      # nothing stays on the disk


def test_the_next_part_is_ready_in_time(server: Server) -> None:
    both = wait_for(lambda: (on := server.radio.update(True, 1_000_001_000.0)) and len(on["parts"]) == 2 and on)
    assert [part["start"] for part in both["parts"]] == [0, 70]
    assert server.asked.count(MANIFEST) == 1 and len(set(server.asked)) == len(server.asked), "nothing is asked for twice"


@pytest.mark.parametrize("trouble", ["offline", "kind", "length", "programme"])
def test_in_trouble_it_is_only_silent(trouble: str, server: Server, monkeypatch) -> None:
    server.broken = OSError("no internet") if trouble == "offline" else None
    server.kind = "text/html" if trouble == "kind" else server.kind
    server.data = b"oops" if trouble == "programme" else server.data
    if trouble == "length":
        monkeypatch.setitem(DUR, "song", 70 + 2 * LATE_S)
    server.radio.update(True, 1_000_010_000.0)
    wait_for(lambda: server.asked)
    time.sleep(0.15)
    asked = len(server.asked)
    for near in (False, True) * 5:
        assert server.radio.update(near, 1_000_010_000.0) is None
        time.sleep(0.01)
    # The programme, and with a wrong length also the recordings of one part: the length is
    # known only when they are joined.
    assert len(server.asked) == asked <= (3 if trouble == "length" else 2), "a server in trouble is left alone for a while"


def ready(server: Server, room_ms: float) -> list[float]:
    return [part["start"] for part in (server.radio.update(True, room_ms) or {"parts": []})["parts"]]


@pytest.mark.parametrize("trouble", [OSError("no internet"), Busy("answer 503")])
def test_a_short_loss_of_internet_is_not_heard(trouble: Exception, server: Server, monkeypatch) -> None:
    monkeypatch.setattr(brno_radio, "CHECK_S", 0.1)
    wait_for(lambda: ready(server, 1_000_010_000.0) == [0, 70])
    server.broken = trouble
    asked = len(server.asked)
    wait_for(lambda: len(server.asked) > asked)
    time.sleep(0.05)
    assert ready(server, 1_000_010_000.0) == [0, 70], "what is ready goes on"


def test_after_a_loss_of_internet_it_soon_tries_again(server: Server, monkeypatch) -> None:
    assert sum(brno_radio.LOST_S[:4]) < brno_radio.PART_S, "several tries before the ready part ends"
    monkeypatch.setattr(brno_radio, "LOST_S", (0.05,))
    server.broken = OSError("no internet")
    server.radio.update(True, 1_000_010_000.0)
    wait_for(lambda: len(server.asked) > 2)
    server.broken = None
    wait_for(lambda: ready(server, 1_000_010_000.0) == [0, 70])


def test_a_jump_of_the_room_clock_is_followed_at_once(server: Server) -> None:
    server.data = manifest(SONG, NEWS, row("talk", 150, 5), row("song", 200, 70), row("news", 280, 60), loop=400.0)
    wait_for(lambda: ready(server, 1_000_000_010_000.0) == [0, 70])
    wait_for(lambda: 140 in ready(server, 1_000_000_210_000.0))


def test_another_programme_is_played_without_a_restart(server: Server, monkeypatch) -> None:
    monkeypatch.setattr(brno_radio, "COME_S", 0.0)
    wait_for(lambda: server.radio.update(True, 1_000_010_000.0))
    server.radio.update(False, 1_000_010_000.0)
    server.data = manifest(NEWS, row("song", 0, 70), loop=250.0)
    on = wait_for(lambda: (on := server.radio.update(True, 1_000_010_000.0)) and on["loop"] == 250 and on)
    assert len(on["parts"]) >= 1 and server.asked.count(MANIFEST) == 2


def test_a_programme_that_got_strange_is_silent_at_once(server: Server, monkeypatch) -> None:
    monkeypatch.setattr(brno_radio, "CHECK_S", 0.3)
    monkeypatch.setattr(brno_radio, "AGAIN_S", (0.05,))
    wait_for(lambda: server.radio.update(True, 1_000_010_000.0))
    good, server.data = server.data, b'{"version": 2}'
    wait_for(lambda: server.radio.update(True, 1_000_010_000.0) is None)
    server.data = good
    wait_for(lambda: server.radio.update(True, 1_000_010_000.0))


def test_the_model_comes_in_small_pieces() -> None:
    text = (brno.SQUARE_DIR / "radio.lua").read_text(encoding="utf-8")
    looks = (brno.SQUARE_DIR / "materialy.lua").read_text(encoding="utf-8")
    pieces = re.findall(r"\[\[return (.*?)\]\]", text, re.S)
    assert 10 < len(pieces) < 20
    for piece in pieces:
        parts = re.findall(r'\{m="(\w+)",v=\{([^}]*)\},t=\{([^}]*)\}\}', piece)
        assert parts and sum((points.count(",") + 1) // 8 for _, points, _ in parts) <= 1400, "one piece a frame must stay small"
        for name, points, corners in parts:
            assert name == "nerez" or f'["{name}"]' in looks, name
            assert max(map(int, corners.split(","))) < (points.count(",") + 1) // 8


def test_the_game_and_the_sdk_agree() -> None:
    root = Path(__file__).resolve().parents[1]
    assert HOST == "hrejbrno-data.hrejbrno.workers.dev"
    lua = (root / "ue4ss" / "BisGhost" / "Scripts" / "brno_radio.lua").read_text(encoding="utf-8")
    assert "local SOON_S = 100 " in lua, "the game loads the next part early enough for a second try"
    assert not [file for file in root.glob("src/bis_telemetry/static/brno/**/*") if file.suffix == ".mp3"], "their recordings do not belong to us"
