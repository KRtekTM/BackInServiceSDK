"""Graffiti the players have painted: what the relay keeps and what the game gets.

Only the place and the name travel. ``GraffitiFiles`` draws the picture of the
name on every computer and lists the paintings for the BisGhost mod.
"""

from __future__ import annotations

import json
import math
import re
import threading
import time
from collections.abc import Iterable
from pathlib import Path
from typing import Any

from . import graffiti
from .sounds import recording

MAX_PIECES = 200
MAX_PIECES_OF_PLAYER = 40
# The game itself needs longer for one painting; this only stops a broken client.
MIN_INTERVAL_S = 0.8
MAX_NAMES = 100
# How high a painting is on the wall.
HEIGHT_CM, TAG_HEIGHT_CM = 70, 24
CAN_DIR = Path(__file__).with_name("static") / "spray"
_SAFE = re.compile(r"[A-Za-z0-9_\-]{1,128}")
_LIMITS = (1e7, 1e7, 1e7, 360.0, 360.0, 360.0)
_CAR_LIMITS = (2000.0, 2000.0, 2000.0, 360.0, 360.0, 360.0)


def place(value: Any) -> dict[str, Any] | None:
    """Where a painting is: ``at`` in the world, or in the ``car`` of player ``with``.

    ``part`` says how much of it is done, from 0 to 1, and ``marker`` that it
    was written with the marker and not sprayed.
    """
    if not isinstance(value, dict):
        return None
    at = value.get("at")
    on_train = "car" in value or "with" in value
    if not isinstance(at, list) or len(at) != 6:
        return None
    for number, limit in zip(at, _CAR_LIMITS if on_train else _LIMITS):
        if type(number) not in (int, float) or not math.isfinite(number) or abs(number) > limit:
            return None
    part = value.get("part", 1)
    if type(part) not in (int, float) or not 0 <= part <= 1:
        return None
    result: dict[str, Any] = {"at": at, "part": part}
    if value.get("marker") is True:
        result["marker"] = True
    if on_train:
        for key in ("with", "car"):
            if not isinstance(value.get(key), str) or not _SAFE.fullmatch(value[key]):
                return None
            result[key] = value[key]
    return result


class GraffitiWall:
    """All paintings of a room, the oldest first. The caller holds the lock."""

    def __init__(self) -> None:
        self.pieces: list[dict[str, Any]] = []
        # The game tells paintings apart by the number, also after the relay restarts.
        self._last_id = int(time.time() * 1000)
        self._painted_at: dict[str, float] = {}
        # The number the player's game gave to their newest painting.
        self._marks: dict[str, tuple[int, int]] = {}

    def grow(self, player_id: str, value: Any) -> dict[str, Any] | None:
        """The newest painting of the player, when more of it is done now."""
        mark, number = self._marks.get(player_id, (0, 0))
        spot = place(value)
        if spot is None or value.get("id") != mark:
            return None
        for index, item in enumerate(self.pieces):
            if item["id"] == number and spot["part"] > item["part"]:
                # Not changed in place: the list is read by other threads.
                grown = {**item, "part": spot["part"]}
                self.pieces = [*self.pieces[:index], grown, *self.pieces[index + 1:]]
                return grown
        return None

    def add(self, player_id: str, name: str, world_id: str, value: Any, now: float) -> tuple[dict[str, Any], list[int]] | None:
        """The new painting and the numbers of the old ones that had to make room."""
        spot = place(value)
        mark = value.get("id") if spot else None
        if (type(mark) is not int or mark <= self._marks.get(player_id, (0, 0))[0]
                or now - self._painted_at.get(player_id, -math.inf) < MIN_INTERVAL_S):
            return None
        self._painted_at[player_id] = now
        self._marks[player_id] = (mark, self._last_id + 1)
        self._last_id += 1
        piece = {"id": self._last_id, "player_id": player_id, "name": name, "world_id": world_id, **spot}
        own = [item for item in self.pieces if item["player_id"] == player_id]
        old = own[0] if len(own) >= MAX_PIECES_OF_PLAYER else self.pieces[0] if len(self.pieces) >= MAX_PIECES else None
        dropped = [] if old is None else [old["id"]]
        self.pieces = [item for item in self.pieces if item is not old] + [piece]
        return piece, dropped

    def scrub(self, player_id: str, value: Any) -> dict[str, Any] | None:
        """One painting washed off by the player who made it: what is left of it, 0 when it is gone."""
        if not isinstance(value, dict) or type(value.get("id")) is not int or type(value.get("part")) not in (int, float):
            return None
        number, part = value["id"], value["part"]
        for index, item in enumerate(self.pieces):
            if item["id"] == number and item["player_id"] == player_id and (part == 0 or 0 < part < item["part"]):
                left = {**item, "part": part}
                self.pieces = [*self.pieces[:index], *([left] if part > 0 else []), *self.pieces[index + 1:]]
                mark, newest = self._marks.get(player_id, (0, 0))
                if newest == number:
                    # A late word about the painting must not bring it back.
                    self._marks[player_id] = (mark, 0)
                return left
        return None

    def wash(self) -> int:
        count, self.pieces = len(self.pieces), []
        return count


def unfinished(pieces: Iterable[dict[str, Any]]) -> dict[str, float]:
    return {str(piece["id"]): round(piece["part"], 3) for piece in pieces if piece["part"] < 1}


def received(value: Any) -> list[dict[str, Any]]:
    """The valid paintings of a list sent by a relay."""
    result = []
    for item in value if isinstance(value, list) else []:
        spot = place(item)
        if (spot is not None and type(item.get("id")) is int and isinstance(item.get("name"), str)
                and isinstance(item.get("world_id"), str)):
            painter = {"player_id": item["player_id"][:128]} if isinstance(item.get("player_id"), str) else {}
            result.append({"id": item["id"], "name": item["name"][:128], "world_id": item["world_id"], **painter, **spot})
    return result[-MAX_PIECES:]


class GraffitiFiles:
    """Pictures and their list next to the feed the game reads.

    A picture takes up to half a second to draw, so a thread does it, as soon
    as the player is known and not only when they paint.
    """

    def __init__(self, folder: Path) -> None:
        self.list_file = folder / "graffiti.json"
        self.pictures = folder / "graffiti"
        # Number of the list the file has, for the game to notice a change.
        self.revision: int | None = None
        self._condition = threading.Condition()
        self._thread: threading.Thread | None = None
        self._stopped = False
        self._wanted: tuple[tuple[dict[str, Any], ...], tuple[str, ...]] | None = None
        self._ready: dict[tuple[str, bool], dict[str, Any]] = {}

    def update(self, pieces: Iterable[dict[str, Any]], names: Iterable[str]) -> None:
        # How much of a painting is done goes in the feed itself.
        wanted = (tuple({key: value for key, value in piece.items() if key != "part"} for piece in pieces), tuple(sorted(set(names))))
        with self._condition:
            if wanted == self._wanted or self._stopped:
                return
            self._wanted = wanted
            if self._thread is None:
                self._thread = threading.Thread(target=self._loop, daemon=True)
                self._thread.start()
            self._condition.notify()

    def paint(self, name: str | None) -> str | None:
        """The picture with the color of this player's can, once it is there."""
        ready = self._ready.get((name or "", False))
        return ready["paint"] if ready else None

    def can(self) -> dict[str, Any]:
        return {"base": _path(CAN_DIR / "can.png"), "orm": _path(CAN_DIR / "can_orm.png"),
                "normal": _path(CAN_DIR / "flat_normal.png"), "plastic": _path(CAN_DIR / "plastic_orm.png"),
                "marker": _path(CAN_DIR / "marker.png"), "marker_orm": _path(CAN_DIR / "marker_orm.png"),
                "hiss": recording(CAN_DIR / "hiss.wav"), "shake": recording(CAN_DIR / "shake.wav")}

    def stop(self) -> None:
        with self._condition:
            self._stopped = True
            self._condition.notify()
        if self._thread is not None:
            self._thread.join(2.0)

    def _loop(self) -> None:
        done = None
        while True:
            with self._condition:
                while self._wanted is done and not self._stopped:
                    self._condition.wait()
                if self._stopped:
                    return
                wanted = self._wanted
            assert wanted is not None
            try:
                self._write(*wanted)
                done = wanted
            except OSError:
                time.sleep(0.2)  # the game is just reading the list

    def _write(self, pieces: tuple[dict[str, Any], ...], names: tuple[str, ...]) -> None:
        self.pictures.mkdir(parents=True, exist_ok=True)
        for name, marker in dict.fromkeys((*((piece["name"], "marker" in piece) for piece in pieces),
                                           *((name, marker) for marker in (False, True) for name in names))):
            if (name, marker) not in self._ready:
                self._ready[name, marker] = self._draw_tag(name) if marker else self._draw(name)
        listed = []
        for piece in pieces:
            ready = self._ready[piece["name"], "marker" in piece]
            listed.append({**{key: piece[key] for key in ("id", "world_id", "player_id", "at", "with", "car") if key in piece},
                           "image": ready["image"], "width": ready["width"], "stages": graffiti.STAGES,
                           "height": TAG_HEIGHT_CM if "marker" in piece else HEIGHT_CM})
        revision = max(int(time.time() * 1000), (self.revision or 0) + 1)
        temporary = self.list_file.with_suffix(".tmp")
        temporary.write_text(json.dumps({"revision": revision, "pieces": listed}, ensure_ascii=False), encoding="utf-8")
        temporary.replace(self.list_file)
        self.revision = revision

    def _draw(self, name: str) -> dict[str, Any]:
        picture = self.pictures / graffiti.file_name(name)
        paint = picture.with_name(picture.stem + "-can.png")
        try:
            width = graffiti.picture_size(picture.read_bytes())[0]
            known = paint.is_file()
        except (OSError, ValueError):
            known = False
        if not known:
            self._make_room()
            images, color = graffiti.draw_stages(name)
            width = _save(picture, images)
            _save(paint, [graffiti.plain(color)])
        return {"image": _path(picture), "paint": _path(paint), "width": width}

    def _draw_tag(self, name: str) -> dict[str, Any]:
        picture = self.pictures / graffiti.file_name(name)
        picture = picture.with_name(picture.stem + "-tag.png")
        try:
            width = graffiti.picture_size(picture.read_bytes())[0]
        except (OSError, ValueError):
            width = _save(picture, graffiti.draw_tag_stages(name))
        return {"image": _path(picture), "width": width}

    def _make_room(self) -> None:
        """The oldest pictures go when many players have been here."""
        used = {Path(item["image"]).stem.removesuffix("-tag") + "-can.png" for item in self._ready.values()}
        cans = sorted(self.pictures.glob("*-can.png"), key=lambda path: path.stat().st_mtime)
        for can in cans[: max(0, len(cans) - MAX_NAMES)]:
            if can.name not in used:
                for path in self.pictures.glob(can.name.removesuffix("-can.png") + "*.png"):
                    path.unlink(missing_ok=True)


def _save(picture: Path, stages: list[bytes]) -> int:
    """The complete picture is saved last: with it all of them are there."""
    files = [(picture.with_name(f"{picture.stem}-{index}.png"), data) for index, data in enumerate(stages[:-1], 1)]
    for path, data in (*files, (picture, stages[-1])):
        temporary = path.with_suffix(".tmp")
        temporary.write_bytes(data)
        temporary.replace(path)
    return graffiti.picture_size(stages[-1])[0]


def _path(path: Path) -> str:
    return str(path.resolve()).replace("\\", "/")
