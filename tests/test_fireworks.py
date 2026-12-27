import json
import re
import time
import wave
from pathlib import Path

from bis_telemetry.fireworks import ASSETS, LOCK_MS, Launches, assets
from bis_telemetry.mock import mock_snapshot
from bis_telemetry.model import TelemetrySnapshot
from bis_telemetry.mp import GhostFeed, MpClient, MpRelay, MpSession

SCRIPTS = Path(__file__).resolve().parents[1] / "ue4ss/BisGhost/Scripts"
NOW = 1_800_000_000_000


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


def test_assets_are_in_the_package() -> None:
    found = assets()
    assert set(found) == set(ASSETS)
    for path in found.values():
        assert "\\" not in path and Path(path).stat().st_size > 1000


def test_game_and_sdk_agree_on_the_times() -> None:
    script = (SCRIPTS / "ghost_fireworks.lua").read_text(encoding="utf-8")
    match = re.search(r"LOCK_S, SOUND_S = ([\d.]+), ([\d.]+)", script)
    assert match and float(match[1]) * 1000 == LOCK_MS
    for course in range(3):
        with wave.open(assets()[f"sound{course + 1}"], "rb") as sound:
            # The game knows its sounds by their length.
            assert abs(sound.getnframes() / sound.getframerate() - float(match[2]) - 0.1 * course) < 0.001


def test_everybody_chooses_the_same_launch() -> None:
    launches = Launches()
    assert launches.update([None, "5", True, NOW - LOCK_MS, NOW + 60_000], NOW) is None
    # Two players pressed the button together: the earlier one is valid.
    assert launches.update([NOW + 400], NOW) == NOW + 400
    assert launches.update([NOW + 400, NOW], NOW + 500) == NOW
    assert Launches().update([NOW, NOW + 400], NOW + 500) == NOW
    # Another one cannot start before the first is over, even if its player has left.
    assert launches.update([NOW + 30_000], NOW + 30_100) == NOW
    assert launches.update([], NOW + LOCK_MS - 1) == NOW
    assert launches.update([NOW], NOW + LOCK_MS) is None
    assert launches.update([NOW + 400, NOW + 30_000], NOW + LOCK_MS + 60) is None
    assert launches.update([NOW, NOW + LOCK_MS + 50], NOW + LOCK_MS + 100) == NOW + LOCK_MS + 50


def test_snapshot_reads_the_launch() -> None:
    assert TelemetrySnapshot.from_dict({"fireworks": NOW}).fireworks == NOW
    for wrong in (None, True, "1", 1.5):
        assert TelemetrySnapshot.from_dict({"fireworks": wrong}).fireworks is None


def test_feed_has_fireworks_only_in_a_room(tmp_path: Path) -> None:
    GhostFeed(tmp_path / "room.json").publish([], room={"admin": True}, fireworks_start=NOW)
    data = json.loads((tmp_path / "room.json").read_text(encoding="utf-8"))
    assert data["fireworks"] == {"start": NOW, **assets()}
    GhostFeed(tmp_path / "alone.json").publish([])
    assert "fireworks" not in json.loads((tmp_path / "alone.json").read_text(encoding="utf-8"))


def test_launch_of_one_player_reaches_the_others(tmp_path: Path) -> None:
    relay = MpRelay("127.0.0.1", 0)
    relay.start()
    watcher = MpClient("127.0.0.1", relay.port, "watcher", "Divák")
    snapshot = mock_snapshot(now=time.time())
    session = MpSession(lambda: snapshot, relay_host="127.0.0.1", relay_port=relay.port, name="Pyrotechnik",
                        keep_name=True, remote_path=tmp_path / "feed.json")

    def seen():
        return next((peer["player_avatar"].get("fireworks") for peer in watcher.peers().values()
                     if peer.get("name") == "Pyrotechnik"), "nobody")

    def told():
        return (read_feed(tmp_path / "feed.json").get("fireworks") or {}).get("start")

    try:
        watcher.start()
        session.start()
        wait_for(lambda: seen() is None)
        snapshot.fireworks = launch = int(time.time() * 1000)
        wait_for(lambda: seen() == launch)
        wait_for(lambda: told() == launch)
        # An old one is not worth telling.
        snapshot.fireworks = launch - 2 * LOCK_MS
        wait_for(lambda: seen() is None)
        wait_for(lambda: told() == launch)
    finally:
        session.stop()
        watcher.stop()
        relay.stop()
