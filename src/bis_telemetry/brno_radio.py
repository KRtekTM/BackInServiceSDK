"""The radio of the pyrotechnicians on náměstí Svobody (brno_radio.lua): what Šalina FM is broadcasting.

Šalina FM is the radio of the game Hrej Brno. Its programme is a loop of recordings on their server
and where it is follows from the time, so everybody hears the same and nothing is sent
among the players. Nothing of it comes with the SDK: only while the player is on the
square the recordings needed soon are downloaded into a temporary folder. They are joined to
parts of a few minutes that the game plays one after another, in a process of their own: Python
runs one thread at a time, and the game must hear from the SDK meanwhile. Without the internet, or
when anything about the programme is not as expected, the radio is only silent.
"""

from __future__ import annotations

import ctypes
import functools
import hashlib
import http.client
import json
import logging
import math
import os
import random
import re
import shutil
import subprocess
import sys
import threading
import time
import wave
from array import array
from pathlib import Path
from typing import Any, Callable

from .brno import ORIGIN_CM
from .paths import feed_dir, for_game
from .steam_link import helper_command
from .updates import tls_context

HOST = "hrejbrno-data.hrejbrno.workers.dev"
MANIFEST = "/sounds/radio/manifest.json"
# The crates with the radio in the world and from where its programme is prepared.
PLACE_CM, NEAR_CM = (ORIGIN_CM[0] + 435.5, ORIGIN_CM[1] + 4513.9), 6000.0
VERSION = 1                     # of the manifest; another one may mean something else, so it is silence
RATE = 24000                    # Hz, mono; the speaker of the radio had no more anyway
PART_S = 60.0                   # a part ends with the first silence after so long
UNIQUE_S = 0.004                # the game knows a recording by its length only
CHECK_S = 600.0                 # how often the server is asked whether the programme is still the same
COME_S = 60.0                   # and whoever comes to the radio asks again, unless he was here just now
AGAIN_S = (60.0, 300.0, 1800.0) # a server that answers something strange is left alone for longer and longer
LOST_S = (3.0, 5.0, 10.0, 20.0, 30.0, 60.0)     # but when only the internet is gone, it is back in a few seconds
JUMP_S = 1.0                    # the clock of the room moved by more than this: another part may be on
KEEP_S = 86400.0                # what a run that did not end well has left is deleted after a day
TIMEOUT_S = 15.0
MAKING_S = 300.0               # a part takes seconds; this is only for a process that got stuck
MAX_MANIFEST, MAX_FILE, MAX_ITEMS, MAX_LOOP_S, MAX_ITEM_S = 1_000_000, 12_000_000, 1000, 7200.0, 900.0
LATE_S = 0.35                   # by how much a recording may differ from what the programme says
_PATH = re.compile(r"/sounds/(?:[A-Za-z0-9_-][A-Za-z0-9_.-]*/)*[A-Za-z0-9_-][A-Za-z0-9_.-]*\.mp3")
_log = logging.getLogger(__name__)


class Trouble(Exception):
    """Something about the programme is not as expected."""


class Busy(Exception):
    """The server cannot answer just now. It says nothing about the programme."""


class _Left(Exception):
    """The player went away before the part was ready."""


# The programme ---------------------------------------------------------------

def programme(data: bytes) -> dict[str, Any]:
    """The programme as {"loop", "duck", "items": [{"url", "start", "dur", "music"}]}, checked."""
    try:
        told = json.loads(data)
        loop, duck, rows = told["loop"], told.get("duck", 0.3), told["items"]
        if type(told.get("v")) is not int or told["v"] != VERSION:
            raise Trouble("another version")
        if not isinstance(rows, list) or not 0 < len(rows) <= MAX_ITEMS or not _number(loop, 10, MAX_LOOP_S) or not _number(duck, 0, 1):
            raise Trouble("programme")
        items = []
        for row in rows:
            url, start, dur = row["url"], row["start"], row["dur"]
            if not isinstance(url, str) or not _PATH.fullmatch(url) or not _number(start, 0, loop) or not _number(dur, 0.05, MAX_ITEM_S):
                raise Trouble("item")
            items.append({"url": url, "start": float(start), "dur": min(float(dur), loop - start), "music": row.get("kind") == "music"})
    except (ValueError, KeyError, TypeError, AttributeError, RecursionError) as problem:
        raise Trouble("programme") from problem
    return {"loop": float(loop), "duck": float(duck), "items": sorted(items, key=lambda item: item["start"])}


def _number(value: Any, low: float, high: float) -> bool:
    return type(value) in (int, float) and math.isfinite(value) and low <= value <= high


def parts(plan: dict[str, Any]) -> list[dict[str, Any]]:
    """The loop cut in silences: {"start", "seconds", "items"}; no two are equally long.

    Where nothing is silent for long, a part is longer. ``seconds`` is up to a tenth of a second more than
    what is left to the next part, which is silent and by which the game tells them apart.
    """
    cuts, end = [0.0], 0.0
    for item in plan["items"]:
        if item["start"] > end and end - cuts[-1] >= PART_S and plan["loop"] - end >= PART_S / 2:
            cuts.append(end)
        end = max(end, item["start"] + item["dur"])
    found, lengths = [], set()
    for start, stop in zip(cuts, [*cuts[1:], plan["loop"]]):
        steps = math.ceil((stop - start) / UNIQUE_S)
        while steps in lengths:
            steps += 1
        lengths.add(steps)
        found.append({"start": start, "seconds": round(steps * UNIQUE_S, 3),
                      "items": [item for item in plan["items"] if start <= item["start"] < stop]})
    return found


# Sound -----------------------------------------------------------------------

_BITRATES = {True: (0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320), False: (0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160)}


def _first_frame(data: bytes) -> tuple[int, int, int, int]:
    """Where the sound of an MP3 begins, and its rate, channels and kilobits."""
    at = 0
    if data[:3] == b"ID3" and len(data) > 10:
        at = 10 + (data[6] << 21 | data[7] << 14 | data[8] << 7 | data[9])
    end = min(len(data) - 4, at + 4096)
    while at < end:
        a, b, c, d = data[at:at + 4]
        version, bits, rate = b >> 3 & 3, c >> 4, c >> 2 & 3
        if a == 0xFF and b & 0xE0 == 0xE0 and b >> 1 & 3 == 1 and version != 1 and 0 < bits < 15 and rate < 3:
            hertz, kilobits = (44100, 48000, 32000)[rate] // {3: 1, 2: 2, 0: 4}[version], _BITRATES[version == 3][bits]
            length = _frame(hertz, kilobits) + (c >> 1 & 1)
            # The first frame may only tell about the rest, and at another bitrate than that has.
            if any(mark in data[at:at + 48] for mark in (b"Xing", b"Info")):
                at += length
                continue
            return at, hertz, 1 if d >> 6 == 3 else 2, kilobits
        at += 1
    raise Trouble("no MP3")


def _frame(hertz: int, kilobits: int) -> int:
    return (144 if hertz >= 32000 else 72) * kilobits * 1000 // hertz


class _Format(ctypes.Structure):
    _pack_ = 1
    _layout_ = "ms"
    _fields_ = [("tag", ctypes.c_ushort), ("channels", ctypes.c_ushort), ("rate", ctypes.c_uint32), ("bytes", ctypes.c_uint32), ("block", ctypes.c_ushort),
                ("bits", ctypes.c_ushort), ("more", ctypes.c_ushort), ("id", ctypes.c_ushort), ("flags", ctypes.c_uint32), ("size", ctypes.c_ushort),
                ("frames", ctypes.c_ushort), ("delay", ctypes.c_ushort)]


class _Header(ctypes.Structure):
    _fields_ = [("struct", ctypes.c_uint32), ("status", ctypes.c_uint32), ("user", ctypes.c_size_t), ("source", ctypes.c_void_p), ("length", ctypes.c_uint32),
                ("used", ctypes.c_uint32), ("source_user", ctypes.c_size_t), ("target", ctypes.c_void_p), ("room", ctypes.c_uint32), ("made", ctypes.c_uint32),
                ("target_user", ctypes.c_size_t), ("reserved", ctypes.c_uint32 * (15 if ctypes.sizeof(ctypes.c_void_p) == 8 else 10))]


def _pcm(rate: int, channels: int) -> _Format:
    return _Format(1, channels, rate, rate * channels * 2, channels * 2, 16, 0)


def _convert(data: bytes, source: _Format, target: _Format) -> bytes:
    """One format of sound to another by the codecs Windows has."""
    acm = ctypes.WinDLL("msacm32")
    acm.acmStreamOpen.argtypes = (ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p, ctypes.c_size_t, ctypes.c_size_t, ctypes.c_uint32)
    acm.acmStreamSize.argtypes = (ctypes.c_void_p, ctypes.c_uint32, ctypes.c_void_p, ctypes.c_uint32)
    acm.acmStreamClose.argtypes = (ctypes.c_void_p, ctypes.c_uint32)
    for function in (acm.acmStreamPrepareHeader, acm.acmStreamConvert, acm.acmStreamUnprepareHeader):
        function.argtypes = (ctypes.c_void_p, ctypes.c_void_p, ctypes.c_uint32)
    stream = ctypes.c_void_p()
    if acm.acmStreamOpen(ctypes.byref(stream), None, ctypes.byref(source), ctypes.byref(target), None, 0, 0, 4):       # not in real time
        raise Trouble("no codec")
    try:
        room = ctypes.c_uint32()
        if acm.acmStreamSize(stream, len(data), ctypes.byref(room), 0) or not 0 < room.value <= 400_000_000:
            raise Trouble("no size")
        given, made = ctypes.create_string_buffer(data, len(data)), ctypes.create_string_buffer(room.value)
        header = _Header(ctypes.sizeof(_Header), 0, 0, ctypes.addressof(given), len(data), 0, 0, ctypes.addressof(made), room.value, 0, 0)
        if acm.acmStreamPrepareHeader(stream, ctypes.byref(header), 0):
            raise Trouble("no header")
        failed = acm.acmStreamConvert(stream, ctypes.byref(header), 0x30)          # from the beginning to the end
        length = header.made
        # They must be of the size they were prepared with.
        header.length, header.room = len(data), room.value
        acm.acmStreamUnprepareHeader(stream, ctypes.byref(header), 0)
        if failed or not 0 < length <= room.value:
            raise Trouble("no sound")
        return ctypes.string_at(made, length)
    finally:
        acm.acmStreamClose(stream, 0)


def decode(data: bytes) -> array:
    """An MP3 as samples: one channel, RATE of them in a second."""
    if sys.platform != "win32":
        raise Trouble("no codec")
    at, rate, channels, kilobits = _first_frame(data)
    try:
        sound = _convert(data[at:], _Format(0x55, channels, rate, kilobits * 125, 1, 0, 12, 1, 2, _frame(rate, kilobits), 1, 0), _pcm(rate, channels))
        if rate != RATE:
            sound = _convert(sound, _pcm(rate, channels), _pcm(RATE, channels))
    except OSError as problem:
        raise Trouble("no codec") from problem
    samples = array("h", sound[:len(sound) // (2 * channels) * 2 * channels])
    if channels == 1:
        return samples
    # Windows would only add the two together, which is too loud.
    one = array("h")
    for at in range(0, len(samples), RATE):
        one.extend([(left + right) >> 1 for left, right in zip(samples[at:at + RATE:2], samples[at + 1:at + RATE:2])])
    return one


def mix(part: dict[str, Any], duck: float, sound_of: Callable[[dict[str, Any]], array]) -> array:
    """The part as samples. Under the talk the music is quieter, as in their own player."""
    total = round(part["seconds"] * RATE)
    whole = array("h", bytes(total * 2))
    ramp, step = round(0.25 * RATE), 2400
    talks = []
    for item in part["items"]:
        if not item["music"]:
            first = round((item["start"] - part["start"]) * RATE)
            talks.append((first, first + round(item["dur"] * RATE)))

    def level(at: int) -> float:
        near = min((max(first - at, at - last, 0) for first, last in talks), default=ramp)
        return duck + (1 - duck) * min(1.0, near / ramp)

    for item in sorted(part["items"], key=lambda item: not item["music"]):
        sound, first = sound_of(item), round((item["start"] - part["start"]) * RATE)
        sound = sound[:max(0, min(len(sound), round((item["dur"] + LATE_S) * RATE), total - first))]
        for at in range(0, len(sound), step):
            piece, here = sound[at:at + step], first + at
            if item["music"]:
                a, b = level(here), level(here + len(piece))
                if a < 1 or b < 1:
                    slope = (b - a) / len(piece)
                    piece = array("h", [int(value * (a + slope * n)) for n, value in enumerate(piece)])
            under = whole[here:here + len(piece)]
            if any(under):
                piece = array("h", [max(-32768, min(32767, x + y)) for x, y in zip(piece, under)])
            whole[here:here + len(piece)] = piece
        time.sleep(0)
    return whole


# The little speaker: nothing deep, nothing high, a bit too much of what is between, and a quiet hiss.
LOW_HZ, HIGH_HZ, TINNY, GAIN, HISS = 320.0, 3000.0, 1.7, 1.25, 260.0
HISS_S = 11                     # then the hiss repeats, which nobody can tell


def _filter(hertz: float, q: float, high: bool) -> tuple[float, float, float, float]:
    """A filter of the second order that lets through what is above (``high``) or below ``hertz``: b0, b1, a1, a2; b2 is b0."""
    turn = 2 * math.pi * hertz / RATE
    cos, alpha = math.cos(turn), math.sin(turn) / (2 * q)
    side = (1 + cos if high else 1 - cos) / 2 / (1 + alpha)
    return side, -2 * side if high else 2 * side, -2 * cos / (1 + alpha), (1 - alpha) / (1 + alpha)


@functools.cache
def _hiss() -> list[float]:
    """The same for everybody, as all the rest."""
    chance = random.Random(1961)
    return [chance.gauss(0.0, HISS) for _ in range(HISS_S * RATE)]


def as_radio(samples: array) -> array:
    """The sound as it comes out of the radio, exactly as long as it was."""
    hiss, whole, step = _hiss(), array("h"), 2400
    b0, b1, a1, a2 = _filter(LOW_HZ, 0.7, True)
    d0, d1, c1, c2 = _filter(HIGH_HZ, TINNY, False)
    s1 = s2 = t1 = t2 = 0.0
    for at in range(0, len(samples), step):
        begin, out = at % len(hiss), []
        for value, noise in zip(samples[at:at + step], hiss[begin:begin + step]):
            value = value * GAIN + noise
            y = b0 * value + s1
            s1, s2 = b1 * value - a1 * y + s2, b0 * value - a2 * y
            z = d0 * y + t1
            t1, t2 = d1 * y - c1 * z + t2, d0 * y - c2 * z
            # What is too loud is only squeezed.
            out.append(int(z) if -20000 < z < 20000 else int(math.copysign(32000 - 144e6 / (abs(z) - 8000), z)))
        whole.extend(out)
        if at % (8 * step) == 0:
            time.sleep(0.001)   # the rest of the SDK has its turn
    return whole


def _recording(file: Path, seconds: float, decoder: Callable[[bytes], array]) -> array:
    """A downloaded recording as samples. One that is wrong is deleted."""
    try:
        sound = decoder(file.read_bytes())
        if abs(len(sound) / RATE - seconds) > LATE_S:
            raise Trouble("another length")
    except Trouble:
        file.unlink(missing_ok=True)
        raise
    return sound


def compose(order: dict[str, Any], decoder: Callable[[bytes], array] = decode) -> None:
    """Makes one part: {"part", "duck", "out"}, where every item has its "file"."""
    samples = as_radio(mix(order["part"], order["duck"], lambda item: _recording(Path(item["file"]), item["dur"], decoder)))
    with wave.open(order["out"], "wb") as out:
        out.setnchannels(1)
        out.setsampwidth(2)
        out.setframerate(RATE)
        out.writeframes(samples.tobytes())


def _composer() -> None:
    """The process that makes one part. It reads the order as one line and ends when the SDK does."""
    line = b""
    while not line.endswith(b"\n"):
        piece = os.read(0, 65536)
        if not piece:
            return
        line += piece

    def watch() -> None:
        while os.read(0, 1):
            pass
        os._exit(1)         # the SDK is gone, however it ended

    threading.Thread(target=watch, daemon=True).start()
    code = 1
    try:
        compose(json.loads(line))
        code = 0
    finally:
        os._exit(code)      # the thread above still reads


# The receiver ----------------------------------------------------------------

class _Line:
    """The connection with their server, kept open while there is more to ask. Nobody sends us elsewhere."""

    def __init__(self) -> None:
        self._connection: http.client.HTTPSConnection | None = None

    def fetch(self, path: str, most: int, etag: str | None = None) -> tuple[bytes | None, str | None, str]:
        """What the server has there, its mark and kind; None when it is still the one with ``etag``."""
        headers = {"User-Agent": "BackInServiceSDK", **({"If-None-Match": etag} if etag else {})}
        fresh = self._connection is None
        if fresh:
            self._connection = http.client.HTTPSConnection(HOST, timeout=TIMEOUT_S, context=tls_context())
        try:
            self._connection.request("GET", path, headers=headers)
            response = self._connection.getresponse()
            data = response.read(most + 1)
            if response.status == 304 and etag:
                return None, etag, ""
            if response.status == 429 or response.status >= 500:
                raise Busy(f"answer {response.status}")
            if response.status != 200 or len(data) > most:
                raise Trouble(f"answer {response.status}")
            return data, response.headers.get("ETag"), response.headers.get_content_type()
        except (OSError, http.client.HTTPException):
            self.close()
            if fresh:
                raise
            return self.fetch(path, most, etag)     # it was only closed meanwhile
        except (Trouble, Busy):
            self.close()
            raise

    def close(self) -> None:
        if self._connection:
            self._connection.close()
            self._connection = None


def beside(x: float | None, y: float | None) -> bool:
    """Whether the player is so near that the radio should be ready."""
    return x is not None and y is not None and (x - PLACE_CM[0]) ** 2 + (y - PLACE_CM[1]) ** 2 < NEAR_CM ** 2


class Receiver:
    """Prepares what the radio plays now and next. Everything slow happens in its own thread."""

    def __init__(self, folder: Path | None = None, fetch: Callable[..., tuple[bytes | None, str | None, str]] | None = None,
                 sound: Callable[[bytes], array] | None = None) -> None:
        """``sound`` is for tests: with it the parts are made here and not in a process."""
        self._line = _Line()
        self._folder, self._fetch, self._decode = folder, fetch or self._line.fetch, sound
        self._lock = threading.Lock()
        self._wake = threading.Event()
        self._near, self._stopped, self._ahead_s = False, False, 0.0
        self._thread: threading.Thread | None = None
        self._ready: dict[int, dict[str, Any]] = {}
        self._loop = 0.0
        self._plan: dict[str, Any] | None = None
        self._parts: list[dict[str, Any]] = []
        self._etag: str | None = None
        self._checked = -math.inf
        self._series = 0

    def update(self, near: bool, room_ms: float) -> dict[str, Any] | None:
        """For the game: {"loop", "parts": [{"file", "seconds", "start"}]}, or None while there is nothing.

        ``room_ms`` is the clock all players of the room share; the position is that time modulo ``loop``.
        """
        with self._lock:
            ahead = room_ms / 1000 - time.monotonic()
            jumped, self._ahead_s = abs(ahead - self._ahead_s) > JUMP_S, ahead
            changed, self._near = near != self._near, near
            if changed and near and time.monotonic() - self._checked >= COME_S:
                self._checked = -math.inf
            if near and self._thread is None and not self._stopped:
                self._thread = threading.Thread(target=self._run, name="brno-radio", daemon=True)
                self._thread.start()
            ready = [self._ready[index] for index in sorted(self._ready)]
            loop = self._loop
        if changed or jumped:
            self._wake.set()
        return {"loop": loop, "parts": ready} if near and ready else None

    def stop(self) -> None:
        with self._lock:
            self._stopped, self._near = True, False
            thread = self._thread
        self._wake.set()
        if thread:
            thread.join(2.0)        # a download in progress is not waited for, what it leaves goes next time

    def _home(self) -> Path:
        return self._folder or feed_dir() / "brno-radio"

    def _run(self) -> None:
        failures = 0
        try:
            self._tidy()
            while not self._stopped:
                self._wake.clear()
                if not self._near:
                    self._wake.wait()
                    continue
                troubled = False
                try:
                    wait = self._step()
                    failures = 0
                except _Left:
                    continue
                except (Trouble, Busy, OSError, ValueError, MemoryError, http.client.HTTPException) as problem:
                    _log.debug("Šalina FM is not ready: %r", problem)
                    waits = LOST_S if isinstance(problem, (OSError, http.client.HTTPException)) else AGAIN_S
                    wait = waits[min(failures, len(waits) - 1)]
                    failures, troubled = failures + 1, True
                    self._drop_past()
                if wait:
                    self._line.close()
                self._pause(wait, troubled)
        finally:
            with self._lock:
                self._ready = {}
            shutil.rmtree(self._home(), ignore_errors=True)

    def _pause(self, seconds: float, troubled: bool) -> None:
        """Coming and going does not shorten it after trouble, so the server is not asked more often."""
        until = time.monotonic() + seconds
        while not self._stopped and (left := until - time.monotonic()) > 0:
            if self._wake.wait(left) and not troubled:
                return
            self._wake.clear()

    def _tidy(self) -> None:
        home = self._home()
        home.mkdir(parents=True, exist_ok=True)
        for file in home.iterdir():
            try:
                if file.suffix in (".mp3", ".wav") and time.time() - file.stat().st_mtime > KEEP_S:
                    file.unlink()
            except OSError:
                continue

    def _position(self) -> float:
        return (time.monotonic() + self._ahead_s) % self._plan["loop"]

    def _now(self) -> tuple[int, float]:
        """Which part it is and how many seconds are left of it."""
        at = self._position()
        index = max(index for index, part in enumerate(self._parts) if part["start"] <= at)
        stop = self._parts[index + 1]["start"] if index + 1 < len(self._parts) else self._plan["loop"]
        return index, stop - at

    def _step(self) -> float:
        """One piece of work; for how many seconds there is nothing more to do."""
        if time.monotonic() - self._checked >= CHECK_S:
            self._tune()
        index, left = self._now()
        following = (index + 1) % len(self._parts)
        self._keep({index, following})
        if index not in self._ready:
            self._make(index)
            return 0.0
        # The next one at once: it is the time for which the internet may be gone and nobody hears it.
        if following not in self._ready:
            self._make(following)
            return 0.0
        return min(left + 0.5, max(0.1, self._checked + CHECK_S - time.monotonic()))

    def _tune(self) -> None:
        """The programme as it is now. One that is gone or strange silences the radio at once."""
        try:
            data, etag, _ = self._fetch(MANIFEST, MAX_MANIFEST, self._etag)
            plan = programme(data) if data is not None else self._plan
        except Trouble:
            self._forget()
            self._plan, self._etag = None, None
            raise
        except (Busy, OSError, http.client.HTTPException):
            if not self._plan:
                raise
            # Nobody said that the programme has changed, so it goes on and the question is repeated soon.
            self._checked = time.monotonic() - CHECK_S + min(CHECK_S, COME_S)
            return
        if data is not None:
            if plan != self._plan:
                self._forget()
                self._plan, self._parts = plan, parts(plan)
                self._series += 1
                with self._lock:
                    self._loop = plan["loop"]
            self._etag = etag
        self._checked = time.monotonic()

    def _forget(self) -> None:
        self._keep(set())

    def _drop_past(self) -> None:
        if self._plan:
            index, _ = self._now()
            self._keep({index, (index + 1) % len(self._parts)})

    def _keep(self, wanted: set[int]) -> None:
        """Forgets the other parts; the game has read them whole long ago."""
        with self._lock:
            gone = [self._ready.pop(index) for index in list(self._ready) if index not in wanted]
        for part in gone:
            try:
                (self._home() / Path(part["file"]).name).unlink(missing_ok=True)
            except OSError:
                continue

    def _download(self, item: dict[str, Any]) -> Path:
        name = hashlib.sha256(f"{item['url']} {item['dur']}".encode()).hexdigest()[:24] + ".mp3"
        file = self._home() / name
        if not file.is_file():
            data, _, kind = self._fetch(item["url"], MAX_FILE)
            if data is None or kind not in ("audio/mpeg", "audio/mp3"):
                raise Trouble("no sound")
            _first_frame(data)
            self._home().mkdir(parents=True, exist_ok=True)
            file.write_bytes(data)
        return file

    def _wanted(self) -> None:
        if self._stopped or not self._near:
            raise _Left

    def _compose(self, order: dict[str, Any]) -> None:
        """In a process of its own, after the game when the computer has too much to do."""
        flags = getattr(subprocess, "CREATE_NO_WINDOW", 0) | getattr(subprocess, "BELOW_NORMAL_PRIORITY_CLASS", 0)
        process = subprocess.Popen(helper_command(__name__), stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, creationflags=flags)
        done = False
        try:
            process.stdin.write(json.dumps(order).encode() + b"\n")
            process.stdin.flush()               # and it stays open: its end is the end of the SDK
            until = time.monotonic() + MAKING_S
            while process.poll() is None:
                self._wanted()
                if time.monotonic() > until:
                    raise Trouble("it takes too long")
                time.sleep(0.05)
            if process.returncode:
                raise Trouble("not made")
            done = True
        finally:
            if not done:
                process.kill()
                process.wait(5.0)
            try:
                process.stdin.close()
            except OSError:
                pass
            if not done:
                Path(order["out"]).unlink(missing_ok=True)

    def _make(self, index: int) -> None:
        part, items = self._parts[index], []
        for item in part["items"]:
            self._wanted()
            items.append({**item, "file": str(self._download(item))})
        file = self._home() / f"part-{self._series}-{index}-{time.time_ns() // 1_000_000}.wav"
        order = {"part": {**part, "items": items}, "duck": self._plan["duck"], "out": str(file)}
        if self._decode:
            compose(order, self._decode)
        else:
            self._compose(order)
        with self._lock:
            self._ready[index] = {"file": for_game(file), "seconds": part["seconds"], "start": round(part["start"], 3)}


if __name__ == "__main__":
    _composer()
