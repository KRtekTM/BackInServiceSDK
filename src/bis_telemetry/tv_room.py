"""The games on the televisions of the stations: every television has one game for the whole room.

A game is given by its level and the moves so far, so only those travel and
every BisGhost mod plays them back (see ghost_vlak.lua).
"""

from __future__ import annotations

import re
from collections.abc import Callable
from pathlib import Path
from typing import Any

MAX_LEVEL = 50
MAX_MOVES = 4000
# Who plays keeps the television until nothing has moved for this long.
BUSY_S = 10.0
# Then nobody watches any more and the television goes off.
OFF_S = 180.0
TILES = str((Path(__file__).with_name("static") / "vlak" / "tiles.png").resolve()).replace("\\", "/")
# More televisions than this are not in the game.
MAX_SETS = 64
_SET = re.compile(r"[a-z0-9_]{1,32}")
_MOVES = re.compile(r"[RULD]*")


def game(value: Any) -> dict[str, Any] | None:
    """``run`` is a number that grows with every new start; level 0 is a television switched off."""
    if not isinstance(value, dict):
        return None
    name, level, run, moves = value.get("set"), value.get("level"), value.get("run"), value.get("moves")
    if not isinstance(name, str) or not _SET.fullmatch(name):
        return None
    if type(level) is not int or not 0 <= level <= MAX_LEVEL or type(run) is not int or not 0 < run < 2**53:
        return None
    if not isinstance(moves, str) or len(moves) > MAX_MOVES or not _MOVES.fullmatch(moves):
        return None
    return {"set": name, "level": level, "run": run, "moves": moves}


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


    def show(self, state: dict[str, Any], now: float) -> None:
        self._state, self._changed = state, now


class Televisions:
    """All of them, on the side of the relay and of a player. The caller holds the lock."""

    def __init__(self) -> None:
        self._sets: dict[str, Television] = {}

    def _clean(self, now: float) -> None:
        self._sets = {name: item for name, item in self._sets.items() if item.state(now) is not None}

    def play(self, player_id: str, world_id: str, value: Any, now: float, here: Callable[[str], bool]) -> bool:
        """Whether the move counts. ``here`` says whether a player is still in the room."""
        state = game(value)
        if state is None:
            return False
        self._clean(now)
        item = self._sets.get(state["set"]) or Television()
        if state["set"] not in self._sets and len(self._sets) >= MAX_SETS:
            return False
        current = item.state(now)
        if not item.play(player_id, world_id, state, now, current is not None and here(current["by"])):
            return False
        self._sets[state["set"]] = item
        return True

    def state(self, name: Any, now: float) -> dict[str, Any] | None:
        item = self._sets.get(name) if isinstance(name, str) else None
        return item.state(now) if item else None

    def states(self, now: float) -> list[dict[str, Any]]:
        self._clean(now)
        return [item.state(now) for item in self._sets.values()]

    def show(self, value: Any, now: float) -> None:
        """What the relay told about one of them."""
        state = received(value)
        if state and (state["set"] in self._sets or len(self._sets) < MAX_SETS):
            self._sets.setdefault(state["set"], Television()).show(state, now)

    def show_all(self, values: Any, now: float) -> None:
        self._sets = {}
        for value in values if isinstance(values, list) else []:
            self.show(value, now)

    def feed(self, now: float) -> list[dict[str, Any]]:
        """For the mod."""
        return [{**state, "busy": self._sets[state["set"]].busy(now)} for state in self.states(now)]
