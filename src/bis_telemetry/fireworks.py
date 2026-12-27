"""Fireworks in the depot Hostivař that any player can start for the whole room.

The game of the player who pressed the button says when it was in the time of the
room (ghost_fireworks.lua). It travels with the avatar as any other property, and
everybody chooses the same launch from those that arrive.
"""

from __future__ import annotations

import math
from collections.abc import Iterable
from functools import lru_cache
from pathlib import Path

ASSETS_DIR = Path(__file__).with_name("static") / "fireworks"
ASSETS = {"boxes": "boxes.jpg", "boxes_normal": "boxes_normal.png", "boxes_orm": "boxes_orm.png",
          "light": "light.png", "sparks": "sparks.png", "smoke": "smoke.png",
          "sound1": "show1.wav", "sound2": "show2.wav", "sound3": "show3.wav"}
# From a launch until the next one; the same number is in ghost_fireworks.lua.
LOCK_MS = 80_000
# Two players may press the button before they hear about each other.
TOGETHER_MS = 3_000
# Clocks do not agree exactly.
AHEAD_MS = 5_000


@lru_cache(maxsize=1)
def assets() -> dict[str, str]:
    """Where the game finds the pictures and the sound."""
    return {name: str((ASSETS_DIR / file).resolve()).replace("\\", "/") for name, file in ASSETS.items()}


def is_recent(launch: object, now_ms: float) -> bool:
    return type(launch) is int and -AHEAD_MS < now_ms - launch < LOCK_MS


class Launches:
    """The launch that is valid in the room, in the time of the room in ms."""

    def __init__(self) -> None:
        self._current: int | None = None

    def update(self, reported: Iterable[object], now_ms: float) -> int | None:
        recent = [launch for launch in reported if is_recent(launch, now_ms)]
        if not is_recent(self._current, now_ms):
            # One that was too late for the last show does not start when that is over.
            over = -math.inf if self._current is None else self._current + LOCK_MS - AHEAD_MS
            self._current = min((launch for launch in recent if launch > over), default=self._current)
        else:
            # The earliest of those pressed together is valid, later ones are not.
            self._current = min([launch for launch in recent if launch > self._current - TOGETHER_MS] + [self._current])
        return self._current if is_recent(self._current, now_ms) else None
