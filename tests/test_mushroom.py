import json
import re
import time
import wave
from pathlib import Path

from bis_telemetry import mushroom
from bis_telemetry.graffiti_room import GraffitiFiles
from bis_telemetry.mock import mock_snapshot
from bis_telemetry.model import TelemetrySnapshot
from bis_telemetry.mp import (
    GhostFeed,
    MpClient,
    MpRelay,
    MpSession,
    extract_local_state,
    is_dynamic_state,
    make_dynamic_state,
    merge_peer_state,
    state_static_signature,
)
from bis_telemetry import brno
from bis_telemetry.brno import square
from bis_telemetry.mushroom import PICTURES, RoomTime, Transformation, pictures, voices


def wait_for(condition, seconds: float = 5.0) -> None:
    deadline = time.monotonic() + seconds
    while not condition():
        assert time.monotonic() < deadline, "timed out"
        time.sleep(0.01)


def read_feed(path: Path) -> dict:
    """The file is written in place, so it can be caught half written."""
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}


def test_pictures_are_in_the_package() -> None:
    found = pictures()
    assert set(found) == set(PICTURES)
    for path in found.values():
        assert "\\" not in path and Path(path).read_bytes().startswith(b"\x89PNG")


def test_every_recorded_line_is_a_line_he_says(tmp_path: Path) -> None:
    talk = (Path(__file__).resolve().parents[1] / "ue4ss/BisGhost/Scripts/ghost_forager_talk.lua").read_text(encoding="utf-8")
    lines = {f"{kind}{number + 1}" for kind, body in re.findall(r"(\w+) = \{(.*?)\n    \}", talk, re.S)
             for number in range(body.count('",'))}
    assert set(voices()) <= lines
    # The game knows a sound by its length, exact to a millisecond (SAME_S in ghost_forager_voice.lua).
    lengths = sorted(voice["seconds"] for voice in voices().values())
    assert all(after - before > 0.002 for before, after in zip(lengths, lengths[1:]))
    for name, seconds, rate in (("offer1", 2, 24000), ("other", 1, 24000)):
        with wave.open(str(tmp_path / f"{name}.wav"), "wb") as sound:
            sound.setnchannels(1)
            sound.setsampwidth(2)
            sound.setframerate(rate)
            sound.writeframes(bytes(2 * rate * seconds))
    (tmp_path / "eaten1.wav").write_bytes(b"broken")
    voices.cache_clear()
    before, mushroom.VOICES_DIR = mushroom.VOICES_DIR, tmp_path
    try:
        assert voices() == {"offer1": {"file": str((tmp_path / "offer1.wav").resolve()).replace("\\", "/"), "seconds": 2.0}}
    finally:
        mushroom.VOICES_DIR = before
        voices.cache_clear()


def test_the_can_has_its_sounds(tmp_path: Path) -> None:
    can = GraffitiFiles(tmp_path).can()
    # As long as in _analysis/build_spray_sounds.py; the shaking takes SHAKE_MS and fades.
    assert (can["hiss"]["seconds"], can["shake"]["seconds"]) == (6.0, 2.5)
    assert Path(can["hiss"]["file"]).is_file()


def test_room_time_trusts_the_quickest_answer() -> None:
    clock = RoomTime()
    assert clock.offset_ms == 0
    clock.answered(5_000, 1_000)  # nobody asked
    assert clock.offset_ms == 0
    clock.asked(1_000)
    clock.answered(8_300, 1_400)
    assert clock.offset_ms == 7_100
    clock.asked(2_000)
    clock.answered(9_010, 2_020)
    assert clock.offset_ms == 7_000
    clock.asked(3_000)
    clock.answered(99_000, 6_000)  # too long ago
    clock.asked(7_000)
    clock.answered("14000", 7_001)
    assert clock.offset_ms == 7_000


def test_transformation_lasts_until_the_player_joins_again() -> None:
    session = Transformation()
    assert not session.update(None)
    assert session.update(17) and session.active
    # The second mushroom leads to Brno and turns him back, the third one is like the first.
    assert not session.update(None) and session.update(19)
    # The game still tells about the meal of the session before.
    again = Transformation()
    assert not again.update(None, heard=False), "the game has not said anything yet"
    assert not again.update(17)
    assert again.update(18)


def test_snapshot_reads_the_meal() -> None:
    assert TelemetrySnapshot.from_dict({"mushroom": 1700000000123}).mushroom == 1700000000123
    for wrong in (None, True, "1", 1.5):
        assert TelemetrySnapshot.from_dict({"mushroom": wrong}).mushroom is None


def test_mushroom_is_kept_between_full_states() -> None:
    state = extract_local_state(mock_snapshot(now=1_700_000_000.0), "aaa", "Hřib")
    plain = state_static_signature(state)
    state["player_avatar"]["mushroom"] = True
    assert state_static_signature(state) != plain
    dynamic = make_dynamic_state(state)
    assert is_dynamic_state(dynamic) and "mushroom" not in dynamic["player_avatar"]
    merged = merge_peer_state(state, dynamic)
    assert merged is not None and merged["player_avatar"]["mushroom"] is True
    # Turned back in Brno: a whole state goes out, and an older one that comes late changes nothing.
    late = {**merged, "seq": 7}
    back = extract_local_state(mock_snapshot(now=1_700_000_001.0), "aaa", "Hřib")
    assert state_static_signature(back) == plain and "mushroom" not in back["player_avatar"]
    figure = merge_peer_state(late, {**back, "seq": 9})
    assert figure is not None and "mushroom" not in figure["player_avatar"]
    assert merge_peer_state(figure, {**late, "seq": 8}) is None


def test_feed_tells_the_game_about_mushrooms(tmp_path: Path) -> None:
    path = tmp_path / "feed.json"
    feed = GhostFeed(path)
    peer = extract_local_state(mock_snapshot(now=time.time()), "bbb", "Hřib")
    peer.update(received_ms=int(time.time() * 1000), connected=True)
    peer["player_avatar"]["mushroom"] = True
    feed.publish([peer], room={"admin": True}, clock_offset_ms=250)
    data = json.loads(path.read_text(encoding="utf-8"))
    assert data["peers"][0]["player_avatar"]["mushroom"] is True
    assert data["forager"] == {"clock_offset_ms": 250, **pictures(), "voices": voices(), "brno": square()}
    # Alone in the game nobody walks around the depot.
    alone = tmp_path / "alone.json"
    GhostFeed(alone).publish([])
    assert "forager" not in json.loads(alone.read_text(encoding="utf-8"))


def test_player_without_further_data_meets_others_from_there(tmp_path: Path, monkeypatch) -> None:
    """The others may have the data or another version of them; here only what needs them is left out."""
    monkeypatch.setattr(brno, "SQUARE_DIR", tmp_path / "nothing")
    path = tmp_path / "feed.json"
    peer = extract_local_state(mock_snapshot(now=time.time()), "bbb", "Hřib")
    peer.update(received_ms=int(time.time() * 1000), connected=True)
    peer["player_avatar"]["position"] = {"x": brno.ORIGIN_CM[0], "y": brno.ORIGIN_CM[1], "z": 0.0}
    GhostFeed(path).publish([peer], room={"admin": True}, clock_offset_ms=0, note={"text": "x"}, organ={"player": "bbb"})
    data = json.loads(path.read_text(encoding="utf-8"))
    assert [seen["player_id"] for seen in data["peers"]] == ["bbb"]
    assert "voices" in data["forager"] and "brno" not in data["forager"]


def test_others_see_the_mushroom_until_reconnecting(tmp_path: Path) -> None:
    relay = MpRelay("127.0.0.1", 0)
    relay.start()
    watcher = MpClient("127.0.0.1", relay.port, "watcher", "Divák")
    snapshot = mock_snapshot(now=time.time())
    snapshot.world_id = "Metromap_03_23"
    session = None

    def join(number: int) -> MpSession:
        joined = MpSession(lambda: snapshot, relay_host="127.0.0.1", relay_port=relay.port, name="Hřib",
                           keep_name=True, remote_path=tmp_path / f"feed{number}.json")
        joined.start()
        return joined

    def seen():
        return next((peer["player_avatar"].get("mushroom") for peer in watcher.peers().values()
                     if peer.get("name") == "Hřib"), "nobody")

    try:
        watcher.start()
        session = join(1)
        wait_for(lambda: seen() is None)
        snapshot.mushroom = 5
        wait_for(lambda: seen() is True)
        # The game hears it a moment later, once the room has an administrator.
        wait_for(lambda: (read_feed(tmp_path / "feed1.json").get("room") or {}).get("mushroom") is True)
        session.stop()
        session = None
        wait_for(lambda: seen() == "nobody")
        session = join(2)
        wait_for(lambda: seen() is None)
    finally:
        if session:
            session.stop()
        watcher.stop()
        relay.stop()
