"""The launcher's side of the Steam helper: a transport for ``peer_room.PeerRoom``.

A transport carries messages between players and shows a room in the public
list. ``PeerRoom`` uses only these methods, so another one can replace Steam:
``poll``, ``wait``, ``connect``, ``close``, ``send``, ``advertise``,
``withdraw``, ``list`` and ``stop``. Players are strings such as ``steam:…``,
vouched for by the transport. ``poll`` returns events:

``("ready", me)``, ``("failed", text)``, ``("online", bool)``, ``("up", peer)``,
``("down", peer)``, ``("name", peer, name)``, ``("data", peer, bytes)``, ``("ad", number)`` and
``("rooms", [RoomAd, …] or None)``. ``("restarting",)`` says that all connections are gone and a
new ``ready`` or ``failed`` comes.
"""

from __future__ import annotations

import os
import struct
import subprocess
import sys
import threading
import time
from collections import deque
from pathlib import Path
from typing import Any

from .i18n import language, text
from .paths import sdk_home
from .room_list import RoomAd, player_name
from .steam_helper import read_frame, write_data, write_json

_PREFIX = "steam:"
# The helper that has ended by itself starts again after these pauses, together sooner than a
# player gives up looking for the room. One that then runs for a while has all of them again.
PAUSES_S = (0.0, 1.0, 2.0, 4.0, 8.0, 15.0)
STEADY_S = 60.0
LOG_LINES = 100


def _peer(account: object) -> str:
    return f"{_PREFIX}{account}"


def _account(peer: str) -> int:
    return int(peer.removeprefix(_PREFIX))


def helper_command(module: str = "bis_telemetry.steam_helper") -> list[str]:
    # Python that comes with the SDK takes no paths from the environment.
    source = str(Path(__file__).resolve().parents[1])
    return [sys.executable, "-c", f"import runpy, sys; sys.path.insert(0, {source!r}); "
            f"runpy.run_module({module!r}, run_name='__main__')"]


def helper_log() -> Path:
    return sdk_home() / "steam_helper.log"


def _note(line: str) -> None:
    """Why the helper has ended, on this computer only. Nothing about players, rooms or passwords.

    Only for tests: a player has no such file unless ``BIS_STEAM_LOG`` asks for it.
    """
    if not os.environ.get("BIS_STEAM_LOG"):
        return
    try:
        path = helper_log()
        path.parent.mkdir(parents=True, exist_ok=True)
        before = path.read_text(encoding="utf-8", errors="replace").splitlines() if path.exists() else []
        kept = [*before, f"{time.strftime('%Y-%m-%d %H:%M:%S')} {line[:300]}"][-LOG_LINES:]
        path.write_text("\n".join(kept) + "\n", encoding="utf-8")
    except OSError:
        pass


class SteamLink:
    knows_names = True  # Steam says what a player is called, not the player

    def __init__(self, command: list[str] | None = None) -> None:
        # The helper does not hear the game, so it is told what the player speaks.
        environment = os.environ | {"BIS_LANGUAGE": language(), "PYTHONPATH": os.pathsep.join(
            filter(None, (str(Path(__file__).resolve().parents[1]), os.environ.get("PYTHONPATH"))))}
        self._events: deque[tuple[Any, ...]] = deque()
        self._arrived = threading.Event()
        self._stopped = False
        self._halt = threading.Event()
        self._lock = threading.Lock()  # so that no helper starts after ``stop``
        self._me = ""
        self._signed_in = False
        self._start = lambda: subprocess.Popen(
            command or helper_command(), stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
            env=environment, creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
        )
        self._process = self._start()
        self._reader = threading.Thread(target=self._keep, daemon=True)
        self._reader.start()

    @property
    def running(self) -> bool:
        return self._process.poll() is None

    def _keep(self) -> None:
        """Reads what the helper says, and starts a new one when it has ended by itself."""
        tries = 0
        while True:
            began = time.monotonic()
            why, code = self._read()
            if self._stopped:
                return
            if why is None:
                why = text("steam.ended")
            if not self._me:  # never signed in: the player has to see why at once
                self._add("failed", why)
                return
            if time.monotonic() - began >= STEADY_S:
                tries = 0
            if self._signed_in:
                self._signed_in = False
                self._add("restarting")
            _note(f"ended: {code}; starts again: {tries + 1 if tries < len(PAUSES_S) else 'no'}")
            if tries == len(PAUSES_S) or self._halt.wait(PAUSES_S[tries]):
                if not self._stopped:
                    self._add("failed", why)
                return
            tries += 1
            with self._lock:
                if self._stopped:
                    return
                try:
                    self._process = self._start()
                except OSError:
                    pass  # the old one is read again, which ends at once

    def _read(self) -> tuple[str | None, str]:
        """Until the helper ends: what to tell the player, and what to write down."""
        failed, code, process = None, "", self._process
        try:
            while (frame := read_frame(process.stdout)) is not None:
                if isinstance(frame, tuple):
                    self._add("data", _peer(frame[0]), frame[1])
                elif (kind := frame.get("event")) == "ready":
                    me = _peer(frame["me"])
                    if self._me and me != self._me:
                        code = "another account"  # signed in to Steam as somebody else meanwhile
                        break
                    self._me, self._signed_in = me, True
                    self._add("ready", me)
                elif kind == "failed":
                    failed, code = str(frame["text"]), f"Steam {frame.get('code')}"
                elif kind == "broken":
                    code = str(frame["why"])
                elif kind in ("up", "down", "direct"):
                    self._add("down" if kind == "direct" else kind, _peer(frame["peer"]))
                elif kind in ("renewed", "ended"):
                    _note(f"connection {kind}: " + ", ".join(f"{key} {value}" for key, value in sorted(frame.items()) if key != "event"))
                elif kind == "name":
                    self._add("name", _peer(frame["peer"]), player_name(frame["name"]))
                elif kind == "online":
                    self._add("online", bool(frame["value"]))
                elif kind == "ad":
                    self._add("ad", int(frame["id"]))
                elif kind == "rooms":
                    rooms = frame["rooms"]
                    self._add("rooms", None if rooms is None else
                              [ad for number, data in rooms if (ad := RoomAd.from_data(data, number)) is not None])
        except (OSError, ValueError, struct.error, KeyError) as error:
            code = f"unreadable, {type(error).__name__}"
        if self._stopped:
            return failed, code
        try:
            number = process.wait(2.0)
        except subprocess.TimeoutExpired:
            process.kill()  # never two of them
            process.wait(5.0)
            number = None
        return failed, f"{code or 'without a word'}, exit code {number}"

    def _add(self, *event: Any) -> None:
        self._events.append(event)
        self._arrived.set()

    def wait(self, seconds: float) -> None:
        """Until something comes, at most this long."""
        self._arrived.wait(seconds)

    def poll(self) -> list[tuple[Any, ...]]:
        self._arrived.clear()
        events = []
        while self._events:
            events.append(self._events.popleft())
        return events

    def _write(self, write: Any, *values: Any) -> None:
        try:
            write(self._process.stdin, *values)
            self._process.stdin.flush()
        except (OSError, ValueError):
            pass  # the reader notices that the helper has ended

    def connect(self, peer: str) -> None:
        self._write(write_json, {"do": "connect", "peer": str(_account(peer))})

    def close(self, peer: str) -> None:
        self._write(write_json, {"do": "close", "peer": str(_account(peer))})

    def send(self, peer: str, data: bytes, reliable: bool) -> None:
        self._write(write_data, _account(peer), data, reliable)

    def advertise(self, ad: RoomAd) -> None:
        self._write(write_json, {"do": "advertise", "data": ad.to_data()})

    def withdraw(self) -> None:
        self._write(write_json, {"do": "withdraw"})

    def list(self) -> None:
        self._write(write_json, {"do": "list"})

    def stop(self) -> None:
        """Signs out of Steam. The helper sends the last messages first."""
        with self._lock:
            self._stopped = True
        self._halt.set()
        self._write(write_json, {"do": "quit"})
        try:
            self._process.stdin.close()
        except OSError:
            pass
        try:
            self._process.wait(5.0)
        except subprocess.TimeoutExpired:
            self._process.kill()
            self._process.wait(5.0)
