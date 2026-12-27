"""The game on the television of the station: one game for the whole room.

A game is given by its level and the moves so far, so only those travel and
every BisGhost mod plays them back (see ghost_vlak.lua).
"""

from __future__ import annotations

import re
from pathlib import Path
from typing import Any

MAX_LEVEL = 50
MAX_MOVES = 4000
# Who plays keeps the television until nothing has moved for this long.
BUSY_S = 10.0
# Then nobody watches any more and the television goes off.
OFF_S = 180.0
TILES = str((Path(__file__).with_name("static") / "vlak" / "tiles.png").resolve()).replace("\\", "/")
_MOVES = re.compile(r"[RULD]*")


def game(value: Any) -> dict[str, Any] | None:
    """``run`` is a number that grows with every new start; level 0 is a television switched off."""
    if not isinstance(value, dict):
        return None
    level, run, moves = value.get("level"), value.get("run"), value.get("moves")
    if type(level) is not int or not 0 <= level <= MAX_LEVEL or type(run) is not int or not 0 < run < 2**53:
        return None
    if not isinstance(moves, str) or len(moves) > MAX_MOVES or not _MOVES.fullmatch(moves):
        return None
    return {"level": level, "run": run, "moves": moves}


def received(value: Any) -> dict[str, Any] | None:
    """The game of a room as a relay sent it."""
    state = game(value)
    if state is None or not isinstance(value.get("world_id"), str) or not isinstance(value.get("by"), str):
        return None
    return {**state, "world_id": value["world_id"][:128], "by": value["by"][:128]}


class Television:
    """What is on and who plays. The caller holds the lock."""

    def __init__(self) -> None:
        self._state: dict[str, Any] | None = None
        self._changed = 0.0

    def play(self, player_id: str, world_id: str, value: Any, now: float, holder_here: bool) -> bool:
        """Whether the move counts. ``holder_here`` says that the last player is still in the room."""
        state, current = game(value), self.state(now)
        if state is None:
            return False
        if current and current["by"] != player_id and holder_here and now - self._changed < BUSY_S:
            return False
        state |= {"world_id": world_id, "by": player_id}
        if state == current:
            return False
        self._state, self._changed = state, now
        return True

    def state(self, now: float) -> dict[str, Any] | None:
        if self._state is not None and now - self._changed >= OFF_S:
            self._state = None
        return self._state

    def busy(self, now: float) -> bool:
        return self._state is not None and now - self._changed < BUSY_S


class Screen(Television):
    """The same on the side of a player: the game last told by the relay."""

    def show(self, value: Any, now: float) -> None:
        self._state, self._changed = received(value), now

    def feed(self, now: float) -> dict[str, Any] | None:
        state = self.state(now)
        return None if state is None else {**state, "busy": self.busy(now)}
