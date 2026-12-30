"""The outside sound of a train on its way from the game of its driver to the others."""

from __future__ import annotations

import json
import struct
from pathlib import Path

import pytest

from bis_telemetry.live import LiveReader
from bis_telemetry.mock import mock_snapshot
from bis_telemetry.model import TelemetrySnapshot
from bis_telemetry.mp import GhostFeed, extract_local_state, make_dynamic_state, merge_peer_state
from bis_telemetry.wire import StatePacker, expand_state


def snapshot_with(sound: list[float] | None) -> TelemetrySnapshot:
    raw = mock_snapshot(now=1_700_000_000.0).to_dict()
    raw["train"]["sound"] = sound
    raw["train"]["speed_cm_s"] = 1200.0
    return TelemetrySnapshot.from_dict(raw)


def sent(packer: StatePacker, state: dict) -> dict:
    return expand_state(json.loads(json.dumps(packer.pack(state))))


def feed_line(feed: GhostFeed, path: Path, peer: dict) -> dict:
    feed.publish([peer])
    return json.loads(path.read_text(encoding="utf-8"))["peers"][0]


def test_sound_reaches_the_game_of_the_other_player(tmp_path: Path) -> None:
    path = tmp_path / "feed.json"
    feed, packer = GhostFeed(path), StatePacker()
    peer = sent(packer, extract_local_state(snapshot_with([0.7, -12.5, 0.3, 0, 0, 5]), "p", "P"))
    row = feed_line(feed, path, peer)
    assert row["sound"] == [1200.0, 0.7, -12.5, 0.3, 0.0, 0.0, 5.0]
    # They change all the time, so they stay out of the part the game decodes slowly.
    assert "sound" not in row["train"] and "speed_cm_s" not in row["train"]

    # The horn is a movement and does not wait for a full state.
    update = make_dynamic_state(extract_local_state(snapshot_with([0.7, -12.5, 0.3, 1, 2.0, 4096]), "p", "P"))
    peer = merge_peer_state({**peer, "seq": 1}, {**sent(packer, update), "seq": 2})
    assert feed_line(feed, path, peer)["sound"][4:] == [1.0, 2.0, 4096.0]
    feed.stop()


def test_older_version_sends_only_the_speed(tmp_path: Path) -> None:
    path = tmp_path / "feed.json"
    feed = GhostFeed(path)
    state = extract_local_state(snapshot_with(None), "p", "P")
    del state["train"]["sound"]
    assert feed_line(feed, path, sent(StatePacker(), state))["sound"] == [1200.0, 1e9, 1e9, 1e9, 1e9, 1e9, 1e9]
    # Nor may a broken value break the whole line.
    state["train"]["sound"] = ["x", None]
    assert feed_line(feed, path, {**sent(StatePacker(), state), "seq": 5})["sound"][1:] == [1e9] * 6
    del state["train"]["speed_cm_s"]
    assert "sound" not in feed_line(feed, path, {**sent(StatePacker(), state), "seq": 6})
    feed.stop()


@pytest.mark.parametrize("raw", [None, [1, 2], ["x", 0, 0, 0], {"horn": 1}, "loud"])
def test_unknown_sound_is_ignored(raw) -> None:
    assert snapshot_with(raw).train.sound is None


class Reader:
    """A train at 1000 with the components of its horn at 5000 and 6000."""

    _train_sound, _sounding, _hiss = LiveReader._train_sound, LiveReader._sounding, LiveReader._hiss
    _cab_sounds, _cab_sound = LiveReader._cab_sounds, LiveReader._cab_sound
    flag_bits = {(7, "bIsActive"): (0x8A, 0x08)}
    props = {
        "desired zrychleni/zpomaleni": (0, 8), "zrychleni/zpomaleni": (8, 8), "parkovaci_brzda": (16, 8),
        "pneumaticka_brzda": (24, 8), "BoogieTurnAngle": (32, 8), "houkacka_released": (40, 1),
        "houkacka_entry": (48, 8), "houkacka_loop": (56, 8), "hiss": (64, 8),
    }

    def __init__(self, wanted: float, *, released: int = 1, entry: int = 0, loop: int = 0, hiss: int = 0, pitch: float = 1.0) -> None:
        self.memory = bytearray(struct.pack("<5d", wanted, -10.0, 2.0, 1.5, 0.2) + bytes([released]))
        self.hooted, self.cab_sounds = {}, {}
        self.active, self.pitch = {5000: entry, 6000: loop, 7000: hiss}, pitch

    def f64(self, address: int) -> float:
        return struct.unpack_from("<d", self.memory, address - 1000)[0]

    def u8(self, address: int) -> int:
        return self.memory[40] if address == 1040 else self.active[address - 0x8A]

    def u64(self, address: int) -> int:
        return {1048: 5000, 1056: 6000, 1064: 7000}[address]

    def f32(self, address: int) -> float:
        assert address == 7300
        return self.pitch

    def _uobj(self, _address: int) -> dict:
        return {"name": "horn", "class_name": "AudioComponent", "class_ptr": 7}

    def _class_props(self, _class_ptr: int) -> dict:
        return {"PitchMultiplier": (300, 4)}

    def sound(self) -> list[float] | None:
        return self._train_sound(1000, self.props)


def test_sound_is_made_from_the_same_numbers_as_in_the_game() -> None:
    assert Reader(22.5).sound() == [1.0, -5.5, 0.3, 0, 0, 0]
    assert Reader(-40.0).sound()[0] == 1.0
    assert Reader(-8.75).sound()[0] == 0.25
    assert Reader(float("nan")).sound()[0] == 0.28
    assert Reader(0)._train_sound(1000, {}) is None


def test_horn_sounds_only_while_it_is_held() -> None:
    assert Reader(0, released=0, entry=0x08).sound()[3] == 1
    assert Reader(0, released=0, loop=0xFF).sound()[3] == 1
    assert Reader(0, released=1, entry=0x08).sound()[3] == 0  # its end
    assert Reader(0, released=0, entry=0xF7).sound()[3] == 0  # never used yet


def test_air_is_told_with_its_pitch_while_it_hisses() -> None:
    assert Reader(0, hiss=0x08, pitch=2.0).sound()[4] == 2.0  # the parking brake lets go
    assert Reader(0, hiss=0x08, pitch=0.93).sound()[4] == 0.93  # a stop
    assert Reader(0, hiss=0, pitch=2.0).sound()[4] == 0
    assert Reader(0, hiss=0x08, pitch=float("nan")).sound()[4] == 1.0


class Cab(LiveReader):
    """A train at 1000 with one component for each sound of the cab, from 5000 on."""

    names = ["ARSalert", "bzucak_aler", "hasler_bern", "air", "crash_sound", "lever_sound",
             "pneumatic_lever_sound", "button_press", "button_press_out", "sitdown_sound"]
    props = {name: (8 * index, 8) for index, name in enumerate(names)}
    flag_bits = {(7, "bIsActive"): (0x8A, 0x08)}

    def __init__(self) -> None:
        self.cab_sounds, self.active, self.recording, self.volume = {}, set(), "", 1.0

    def u64(self, address: int) -> int:
        return 5000 + 1000 * ((address - 1000) // 8) if address < 5000 else 90000

    def u8(self, address: int) -> int:
        return 0x08 if self.names[(address - 0x8A - 5000) // 1000] in self.active else 0

    def f32(self, _address: int) -> float:
        return self.volume

    def _uobj(self, address: int) -> dict:
        return {"name": self.recording if address == 90000 else "component", "class_ptr": 7}

    def _class_props(self, _class_ptr: int) -> dict:
        return {"Sound": (512, 8), "VolumeMultiplier": (520, 4)}

    def look(self, *active: str, recording: str = "", volume: float = 1.0) -> int:
        self.active, self.recording, self.volume = set(active), recording, volume
        return self._cab_sounds(1000, self.props)


def test_sounds_of_the_cab_are_told_by_bits(monkeypatch) -> None:
    now = [100.0]
    monkeypatch.setattr("bis_telemetry.live.time.monotonic", lambda: now[0])
    cab = Cab()
    assert cab.look("ARSalert") == 0, "the flag may be there before the first use"
    assert cab.look() == 0
    assert cab.look("ARSalert", "bzucak_aler", "hasler_bern") == 7
    assert cab.look() == 0
    # A click is short, it lasts until everybody has it.
    assert cab.look("lever_sound", "button_press_out") == 128 + 512
    now[0] += 0.2
    assert cab.look() == 128 + 512
    now[0] += 0.1
    assert cab.look() == 0
    assert cab.look("air", recording="SemiTruckAirBrakes_BW_20363", volume=3.0) == 8
    assert cab.look("air", recording="Sound_air_suction_loop") == 16
    assert cab.look("air", recording="Sound_air_suction_loop", volume=2.0) == 4096
    assert cab.look("air", recording="Sound_air_release_loop") == 32
    assert cab.look("pneumatic_lever_sound", recording="pneumatic_lever_click") == 256
    assert cab.look("pneumatic_lever_sound", recording="pneumatic_lever_click_inverse") == 2048
    now[0] += 1
    assert cab.look("sitdown_sound", "crash_sound") == 1024 + 64
    assert Cab()._cab_sounds(1000, {}) == 0


def test_shortest_hoot_lasts_long_enough_for_players_far_away(monkeypatch) -> None:
    now = [100.0]
    monkeypatch.setattr("bis_telemetry.live.time.monotonic", lambda: now[0])
    train = Reader(0, released=0, entry=0x08)
    assert train.sound()[3] == 1
    train.memory[40] = 1
    now[0] += 0.2
    assert train.sound()[3] == 1
    now[0] += 0.1
    assert train.sound()[3] == 0
    assert Reader(0).sound()[3] == 0


class Speaker(LiveReader):
    """A train at 1000: its speaker at 5000 and two recordings the game has loaded."""

    props = {"Hlasic": (0, 8), "current_hlaseni": (8, 8), "Soundpack Out": (16, 80)}
    flag_bits = {(7, "bIsActive"): (0x8A, 0x08)}

    def __init__(self) -> None:
        self.speakers, self.fnames = {}, {3: "1005", 4: "x"}
        self.wave, self.active, self.original = 0, 0, 0

    def play(self, wave: int, original: int = 0) -> list | None:
        self.wave, self.active, self.original = wave, 0x08 if wave else 0, original
        return self.look()

    def look(self, actor: int = 1000) -> list | None:
        return self._announcement(actor, self.props)

    def u8(self, _address: int) -> int:
        return self.active

    def u64(self, address: int) -> int:
        return {0: 5000, 8: self.original}[address % 1000] if address < 5000 else self.wave

    def read(self, address: int, _size: int) -> bytes:
        if address % 1000 == 16:
            return struct.pack("<Qii", 8000, 2, 4)
        return struct.pack("<IIQii", 3, 0, 111, -1, 0) + struct.pack("<IIQii", 4, 13, 222, -1, 1)

    def _uobj(self, address: int) -> dict:
        return {"name": "GONG" if address == 9000 else "ImportedSoundWave_5", "class_ptr": 7}

    def _class_props(self, _class_ptr: int) -> dict:
        return {"Sound": (512, 8)}


def test_announcement_is_told_by_its_name_once_for_every_playback(monkeypatch) -> None:
    clock = iter(range(1_700_000_000, 1_700_000_100))
    monkeypatch.setattr("bis_telemetry.live.time.time", lambda: next(clock))
    train = Speaker()
    assert train.look() is None and train.play(9000)[0] == "GONG"
    gong = train.look()
    assert train.look() == gong, "still the same one"
    said = train.play(9100, 111)
    assert said[0] == "1005" and said[1] > gong[1]
    assert train.play(0) == said, "its end changes nothing"
    again = train.play(9200, 111)
    assert again[0] == "1005" and again[1] > said[1]
    assert train.play(9300, 222)[0] == "x_12"
    assert train.play(9400, 333)[0] == "x_12", "an unknown recording is not told"
    # Another cab in the middle of an announcement: nobody knows how long it plays. The
    # trains are read in turns and do not mix.
    assert train.look(2000) is None
    assert train.look()[0] == "x_12"


def test_announcement_reaches_the_game_of_the_other_player(tmp_path: Path) -> None:
    from bis_telemetry.sources import merge_live_snapshot

    path = tmp_path / "feed.json"
    feed, packer = GhostFeed(path), StatePacker()
    live = snapshot_with([0.7, -12.5, 0.3, 0, 0])
    live.train.announcement = ["1005", 1_700_000_000_123]
    snapshot = merge_live_snapshot(snapshot_with(None), live)
    peer = sent(packer, extract_local_state(snapshot, "p", "P"))
    assert feed_line(feed, path, peer)["train"]["announcement"] == ["1005", 1_700_000_000_123]
    snapshot.train.announcement = ["401", 1_700_000_009_000]
    peer = merge_peer_state({**peer, "seq": 1}, {**sent(packer, make_dynamic_state(extract_local_state(snapshot, "p", "P"))), "seq": 2})
    assert feed_line(feed, path, peer)["train"]["announcement"] == ["401", 1_700_000_009_000]
    for seq, wrong in enumerate((["x" * 65, 1], ["401", "1"], ["401"], 5, ["", 1], ["401", -1]), 3):
        peer = {**peer, "seq": seq, "train": {**peer["train"], "announcement": wrong}}
        assert "announcement" not in feed_line(feed, path, peer)["train"]
    feed.stop()
