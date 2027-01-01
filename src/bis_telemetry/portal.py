"""The mushrooms of "Brno teleportem": what stands before one is seen in the other, live.

One stands in Kaprova street in Prague, one on the square in Brno. Whoever stands near a mushroom says so
to the room. The room asks one player on the other side for pictures and hands them on, only to those who
stand at the opposite mushroom. Nobody else gets or makes anything, and with nobody on the other side the
display is switched off.

The game makes the pictures (ghost_portal.lua) and leaves them in a folder; this module makes them small.
They travel as any other message of the room, so no port or permission is needed.
"""

from __future__ import annotations

import base64
import binascii
import os
import sys
import threading
import time
from pathlib import Path
from typing import Any, Callable

from .brno import SQUARE_DIR, STATIC_DIR
from .paths import feed_dir, for_game

# The middle of each mushroom in the world of the game, cm (mista.lua of both places + their origins).
SIDES = {"praha": (-952737.7, -951456.6), "brno": (948440.0, -948660.0)}
NEAR_CM = 3000.0
# The mushroom on the square; for trying it out over a release its files may lie in static/hrib.
MUSHROOM_DIR = STATIC_DIR / "hrib" if (STATIC_DIR / "hrib").is_dir() else SQUARE_DIR / "hrib"
WIDTH, HEIGHT, PER_SECOND = 320, 288, 3.0
# All the pictures the room hands on in a second; the more people look, the fewer each of them gets.
HANDED_PER_SECOND, LEAST_PER_SECOND = 9.0, 0.5
STAND_EVERY_S, STAND_LASTS_S = 1.0, 3.5
# A camera that gives nothing for so long lets another player have a turn. On a slow computer there may
# be 20 s between two pictures, see ghost_portal.lua.
SILENT_S, REST_S = 45.0, 60.0
QUALITY = 70
# Over Steam a message may hold no longer text than this, so a picture goes in pieces.
MAX_PICTURE_CHARS, PIECE_CHARS = 48_000, 4_000
FASTEST_S = 0.15
SLOTS = 12


def enabled() -> bool:
    """BIS_PORTAL=0 leaves the stored pictures in both mushrooms."""
    return os.environ.get("BIS_PORTAL") != "0"


def side_at(x: float | None, y: float | None) -> str | None:
    if x is None or y is None:
        return None
    for side, (px, py) in SIDES.items():
        if (x - px) ** 2 + (y - py) ** 2 < NEAR_CM ** 2:
            return side
    return None


class PortalDesk:
    """The part of the room: who stands where and who is the camera of each side."""

    def __init__(self) -> None:
        self._stands: dict[str, tuple[str, float]] = {}
        self._cameras: dict[str, tuple[str, float]] = {}  # side: player, since when nothing came
        self._resting: dict[str, float] = {}
        self._last: dict[str, float] = {}
        self._pictures: dict[str, tuple[object, float]] = {}  # the last one of each side
        self._came: set[str] = set()  # who has not got a picture yet

    def _at(self, side: str, now: float) -> list[str]:
        return [player for player, (where, seen) in self._stands.items() if where == side and now - seen < STAND_LASTS_S]

    def stand(self, player_id: str, side: object, now: float) -> float:
        """The player stands at the mushroom of ``side``. How many pictures a second their game is to make."""
        if side not in SIDES:
            self.leave(player_id)
            return 0.0
        # Kept in the order in which they came, so the camera does not jump between players.
        old = self._stands.get(player_id)
        if old and old[0] != side:
            self.leave(player_id)
        if not old or old[0] != side or now - old[1] >= STAND_LASTS_S:
            self._came.add(player_id)
        self._stands[player_id] = (side, now)
        looking = sum(len(self._at(other, now)) for other in SIDES if other != side)
        if not looking:
            self._cameras.pop(side, None)
            return 0.0
        here = self._at(side, now)
        camera = self._cameras.get(side)
        if camera and camera[0] in here and now - camera[1] > SILENT_S:
            self._resting[camera[0]] = now + REST_S
            camera = None
        if not camera or camera[0] not in here:
            ready = [player for player in here if self._resting.get(player, 0.0) <= now]
            if not ready:
                self._cameras.pop(side, None)
                return 0.0
            camera = self._cameras[side] = (ready[0], now)
        return max(LEAST_PER_SECOND, min(PER_SECOND, HANDED_PER_SECOND / looking)) if camera[0] == player_id else 0.0

    def live(self, player_id: str, now: float) -> bool:
        """Whether somebody stands at the mushroom opposite to this player's."""
        side = (self._stands.get(player_id) or (None,))[0]
        return side is not None and any(self._at(other, now) for other in SIDES if other != side)

    def last(self, player_id: str, now: float) -> tuple[str, object] | None:
        """The last picture for somebody who has just come, once, when it still goes on over there."""
        if player_id not in self._came:
            return None
        self._came.discard(player_id)
        for side, (picture, at) in self._pictures.items():
            if side != self._stands[player_id][0] and now - at < SILENT_S and self._at(side, now):
                return side, picture
        return None

    def leave(self, player_id: str) -> None:
        self._stands.pop(player_id, None)
        self._last.pop(player_id, None)
        self._came.discard(player_id)
        for side in [side for side, (player, _) in self._cameras.items() if player == player_id]:
            del self._cameras[side]

    def picture(self, player_id: str, value: object, now: float) -> tuple[str, list[str]] | None:
        """The side a picture shows and the players who get it, or None when it is not wanted."""
        side = (self._stands.get(player_id) or (None,))[0]
        if side is None or (self._cameras.get(side) or (None,))[0] != player_id:
            return None
        if not _pieces(value) or now - self._last.get(player_id, 0.0) < FASTEST_S:
            return None
        self._last[player_id] = now
        self._cameras[side] = (player_id, now)
        self._pictures[side] = (value, now)
        return side, [player for other in SIDES if other != side for player in self._at(other, now)]


def _pieces(value: object) -> bool:
    return (isinstance(value, list) and 0 < len(value) <= MAX_PICTURE_CHARS // PIECE_CHARS
            and all(isinstance(piece, str) and 0 < len(piece) <= PIECE_CHARS for piece in value))


def packed(jpeg: bytes) -> list[str] | None:
    text = base64.b64encode(jpeg).decode("ascii")
    pieces = [text[at:at + PIECE_CHARS] for at in range(0, len(text), PIECE_CHARS)]
    return pieces if jpeg[:2] == b"\xff\xd8" and _pieces(pieces) else None


def unpacked(value: object) -> bytes | None:
    """Only a small JPEG gets on the disk, whatever somebody sends."""
    if not _pieces(value):
        return None
    try:
        data = base64.b64decode("".join(value), validate=True)
    except (binascii.Error, ValueError):
        return None
    size = jpeg_size(data)
    return data if size and 16 <= size[0] <= 1024 and 16 <= size[1] <= 1024 else None


def jpeg_size(data: bytes) -> tuple[int, int] | None:
    if data[:2] != b"\xff\xd8" or data[-2:] != b"\xff\xd9":
        return None
    at = 2
    while at + 9 < len(data) and data[at] == 0xFF:
        mark, length = data[at + 1], int.from_bytes(data[at + 2:at + 4], "big")
        if mark in (0xC0, 0xC1, 0xC2):
            return int.from_bytes(data[at + 7:at + 9], "big"), int.from_bytes(data[at + 5:at + 7], "big")
        if length < 2 or mark == 0xDA:
            return None
        at += 2 + length
    return None


class _GdiJpeg:
    """Makes a JPEG with gdiplus.dll, which every Windows has."""

    def __init__(self) -> None:
        import ctypes
        from ctypes import wintypes

        class Guid(ctypes.Structure):
            _fields_ = [("a", ctypes.c_uint32), ("b", ctypes.c_uint16), ("c", ctypes.c_uint16), ("d", ctypes.c_uint8 * 8)]

        class Startup(ctypes.Structure):
            _fields_ = [("version", ctypes.c_uint32), ("callback", ctypes.c_void_p), ("no_thread", wintypes.BOOL), ("no_codecs", wintypes.BOOL)]

        class Parameter(ctypes.Structure):
            _fields_ = [("guid", Guid), ("count", ctypes.c_uint32), ("type", ctypes.c_uint32), ("value", ctypes.c_void_p)]

        class Parameters(ctypes.Structure):
            _fields_ = [("count", ctypes.c_uint32), ("item", Parameter)]

        pointer = ctypes.c_void_p
        self._ctypes, self._dll = ctypes, ctypes.WinDLL("gdiplus")
        self._dll.GdiplusStartup.argtypes = [ctypes.POINTER(pointer), ctypes.POINTER(Startup), pointer]
        self._dll.GdipLoadImageFromFile.argtypes = [ctypes.c_wchar_p, ctypes.POINTER(pointer)]
        self._dll.GdipSaveImageToFile.argtypes = [pointer, ctypes.c_wchar_p, ctypes.POINTER(Guid), ctypes.POINTER(Parameters)]
        self._dll.GdipDisposeImage.argtypes = [pointer]
        token = pointer()
        self._check(self._dll.GdiplusStartup(ctypes.byref(token), ctypes.byref(Startup(1, None, False, False)), None))
        self._encoder = Guid(0x557CF401, 0x1A04, 0x11D3, (ctypes.c_uint8 * 8)(0x9A, 0x73, 0, 0, 0xF8, 0x1E, 0xF3, 0x2E))
        self._quality = ctypes.c_uint32(QUALITY)
        quality = Guid(0x1D5BE4B5, 0xFA4A, 0x452D, (ctypes.c_uint8 * 8)(0x9C, 0xDD, 0x5D, 0xB3, 0x51, 0x05, 0xE7, 0xEB))
        self._parameters = Parameters(1, Parameter(quality, 1, 4, ctypes.cast(ctypes.byref(self._quality), pointer)))

    @staticmethod
    def _check(status: int) -> None:
        if status:
            raise OSError(f"gdiplus returned {status}")

    def __call__(self, source: Path, target: Path) -> None:
        image = self._ctypes.c_void_p()
        self._check(self._dll.GdipLoadImageFromFile(str(source), self._ctypes.byref(image)))
        try:
            self._check(self._dll.GdipSaveImageToFile(image, str(target), self._ctypes.byref(self._encoder), self._ctypes.byref(self._parameters)))
        finally:
            self._dll.GdipDisposeImage(image)


def _pillow_jpeg(source: Path, target: Path) -> None:
    from PIL import Image  # only outside Windows, for the tests

    with Image.open(source) as image:
        image.convert("RGB").save(target, "JPEG", quality=QUALITY)


class PortalPost:
    """The part of a player: tells the room that they stand there, and carries pictures to and from the game."""

    def __init__(self, position: Callable[[], tuple[float | None, float | None]], client: Any, folder: Path | None = None) -> None:
        self._position, self._client = position, client
        self.folder = folder or feed_dir() / "portal"
        self._out, self._in = self.folder / "out", self.folder / "in"
        self._side: str | None = None
        self._told = 0.0
        self._number = 0
        self._shown = 0
        self._make: Callable[[Path, Path], None] | None = None
        self._broken = False
        self._stop = threading.Event()
        self._thread = threading.Thread(target=self._loop, daemon=True)

    def start(self) -> None:
        self._thread.start()

    def stop(self) -> None:
        self._stop.set()

    def for_game(self) -> dict[str, Any] | None:
        """What the game has to know; nothing at all away from the mushrooms."""
        if self._side is None:
            return None
        fps = 0.0 if self._broken else self._client.portal_camera()
        take = {"width": WIDTH, "height": HEIGHT, "fps": fps} if fps else None
        return {"folder": for_game(self.folder) + "/", "side": self._side, "live": self._client.portal_live(), **({"take": take} if take else {})}

    def _loop(self) -> None:
        while not self._stop.wait(0.05 if self._side else 0.5):
            try:
                self.step(time.monotonic())
            except OSError:
                continue  # a file that the game is just writing or reading

    def _clean(self) -> None:
        for folder in (self._out, self._in):
            folder.mkdir(parents=True, exist_ok=True)
            for file in folder.iterdir():
                file.unlink(missing_ok=True)

    def step(self, now: float) -> None:
        side = side_at(*self._position())
        if side != self._side:
            if side:
                self._clean()
            self._side, self._told = side, 0.0
            if side is None:
                self._client.publish_portal(None)
        if side is None:
            return
        if now - self._told >= STAND_EVERY_S:
            self._told = now
            self._client.publish_portal(side)
        self._send()
        self._show()

    def _send(self) -> None:
        ready = sorted(self._out.glob("[0-9]*.*"))
        if not ready:
            return
        newest = ready[-1]
        try:
            if self._client.portal_camera() and not self._broken:
                small = self._out / "small.jpg"
                try:
                    self._make = self._make or (_GdiJpeg() if sys.platform == "win32" else _pillow_jpeg)
                    self._make(newest, small)
                except Exception as problem:  # noqa: BLE001 - without small pictures there is only the stored one
                    self._broken = True
                    print(f"Portal: no pictures, {problem}")
                    return
                if pieces := packed(small.read_bytes()):
                    self._client.publish_portal_picture(pieces)
        finally:
            for file in ready:
                file.unlink(missing_ok=True)

    def _show(self) -> None:
        number, value = self._client.portal_picture()
        if number == self._shown or value is None:
            return
        self._shown = number
        data = unpacked(value)
        if data is None:
            return
        self._number += 1
        # The game may be reading one of the last pictures, so each has its own file.
        (self._in / f"{self._number % SLOTS:02d}.jpg").write_bytes(data)
        draft = self._in / "number.new"
        draft.write_text(f"{self._number} {self._number % SLOTS:02d}.jpg\n", encoding="ascii")
        os.replace(draft, self._in / "number.txt")


def portal(post: PortalPost | None) -> dict[str, Any] | None:
    """All that the game has to know: where the mushroom for Brno is, and what goes on at the nearest one."""
    files = {"brno": for_game(MUSHROOM_DIR) + "/"} if enabled() and (MUSHROOM_DIR / "dily.lua").is_file() else {}
    return {**files, **((post and post.for_game()) or {})} or None
