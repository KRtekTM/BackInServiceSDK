"""The parts of Šalina FM are made in a process of their own, so the game never waits for the SDK."""
import json
import subprocess
import sys
import time
import wave
from pathlib import Path

import pytest

from bis_telemetry import brno_radio
from bis_telemetry.brno_radio import MANIFEST, RATE, Receiver
from bis_telemetry.steam_link import helper_command

pytestmark = pytest.mark.skipif(sys.platform != "win32", reason="the codec comes with Windows")
FRAME = bytes((0xFF, 0xF3, 0x64, 0xC4)) + bytes(140)      # 24 ms of silence: 24 kHz, 48 kb/s, one channel
ITEMS = [{"url": f"/sounds/radio/{name}.mp3", "start": start, "dur": dur, "kind": kind}
         for name, start, dur, kind in (("song", 0, 72, "music"), ("talk", 60, 6, "voice"), ("news", 84, 60, "voice"))]
AT_MS = 1_000_010_000.0


def fetch(path: str, most: int, etag: str | None = None):
    if path == MANIFEST:
        return json.dumps({"v": 1, "loop": 200, "duck": 0.3, "items": ITEMS}).encode(), "mark", "application/json"
    seconds = next(item["dur"] for item in ITEMS if item["url"] == path)
    return FRAME * round(seconds / 0.024), None, "audio/mpeg"


def wait_for(check, seconds: float = 30.0):
    until = time.monotonic() + seconds
    while not (found := check()):
        assert time.monotonic() < until
        time.sleep(0.02)
    return found


@pytest.fixture
def started(monkeypatch):
    """Every process the radio has started."""
    found, start = [], subprocess.Popen
    monkeypatch.setattr(subprocess, "Popen", lambda *args, **more: found.append(start(*args, **more)) or found[-1])
    return found


@pytest.fixture
def radio(tmp_path: Path):
    radio = Receiver(tmp_path / "radio", fetch)
    yield radio
    radio.stop()


def test_a_part_takes_no_time_from_the_sdk(radio: Receiver, started, monkeypatch) -> None:
    def here(*_):
        raise AssertionError("Python runs one thread at a time: what is made here holds the game up")

    monkeypatch.setattr(brno_radio, "mix", here)
    monkeypatch.setattr(brno_radio, "as_radio", here)
    monkeypatch.setattr(brno_radio, "decode", here)
    both = wait_for(lambda: (on := radio.update(True, AT_MS)) and len(on["parts"]) == 2 and on)
    for part in both["parts"]:
        with wave.open(part["file"]) as file:
            assert abs(file.getnframes() / RATE - part["seconds"]) < 1e-6
    assert len(started) == 2 and all(process.poll() == 0 for process in started)


def test_it_ends_with_the_sdk_and_when_the_player_leaves(radio: Receiver, started) -> None:
    radio.update(True, AT_MS)
    wait_for(lambda: started)
    radio.update(False, AT_MS)
    wait_for(lambda: started[0].poll() is not None)
    # The SDK that was killed says nothing, only the pipe is gone.
    process = subprocess.Popen(helper_command("bis_telemetry.brno_radio"), stdin=subprocess.PIPE, stderr=subprocess.DEVNULL)
    process.stdin.write(json.dumps({"part": {"start": 0, "seconds": 3000, "items": []}, "duck": 0.3, "out": "never.wav"}).encode() + b"\n")
    process.stdin.flush()
    time.sleep(1.0)
    assert process.poll() is None
    process.stdin.close()
    assert process.wait(5.0) == 1 and not Path("never.wav").exists()


@pytest.mark.parametrize("command", [[sys.executable, "-c", "raise SystemExit(3)"], ["there is no such program"]])
def test_without_the_process_only_the_radio_is_silent(command: list[str], radio: Receiver, started, monkeypatch) -> None:
    asked = []
    monkeypatch.setattr(brno_radio, "helper_command", lambda module: asked.append(module) or command)
    radio.update(True, AT_MS)
    wait_for(lambda: asked)
    time.sleep(0.5)
    assert radio.update(True, AT_MS) is None and radio._thread.is_alive() and len(asked) == 1, "and it does not try all the time"
