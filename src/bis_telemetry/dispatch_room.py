"""The dispatcher's hall of line A: where the game finds it, and who sits at the desk of the room.

Only one player is the dispatcher. What he has decided, which stations he has taken over by hand
and which signals hold a train, belongs to the room, so it ends with him: a desk that nobody
sits at changes nothing in the game (see ghost_dispatch_desk.lua). The held signals are closed
by the game of the administrator (ghost_dispatch_hold.lua); routes are not carried out yet.
"""

from __future__ import annotations

import os
import re
from pathlib import Path
from typing import Any, Mapping

from .paths import for_game

FOLDER = Path(__file__).with_name("static") / "dispatch"
# The turnbacks of the line; the depot and Dejvická keep the dispatcher of the game.
STATIONS = {"NM": "81", "ZE": "82", "SR": "83", "SK": "84"}
# Who loses the connection may come back to his desk, so long after the last word of him.
GONE_S = 10.0
MAX_HOLDS = 8
_SIGNAL = re.compile(r"(?:1[45]|45)\d\d")
_ROUTE = re.compile(r"\d(?:in|out)\d")


def hall() -> dict[str, Any] | None:
    """The files of the hall, or None without them or with BIS_DISPECINK=0.

    The tile in the level selection leads there, and the door of the black house by gate 11 of the
    depot. The desk can hold a train and let it go. Only for trying out: with BIS_DISPECINK=1 also
    "*" of the numeric keypad leads there and back from anywhere, and BIS_DISPECINK=2 offers routes
    too; the game does not obey them yet, they are only written to its log.
    BIS_TELEVIZE=1: the televisions change while somebody looks at them, one in 20 s; 2: all the
    time, one in 2 s. Every picture may hold the game up for a moment, so without it they stay.
    """
    wanted = os.environ.get("BIS_DISPECINK")
    if wanted == "0" or not (FOLDER / "hall.bin").is_file():
        return None
    televisions = {"1": "look", "2": "always"}.get(os.environ.get("BIS_TELEVIZE", ""))
    asked = {"folder": for_game(FOLDER).rstrip("/") + "/", "key": wanted in ("1", "2"), "orders": True, "routes": wanted == "2"}
    return {**asked, "televisions": televisions} if televisions else asked


def orders(value: Any) -> dict[str, Any] | None:
    """What a dispatcher wants, or None for anything else: ``modes`` are the stations by hand,
    ``routes`` what is set there, ``holds`` the signals that stay at Stop."""
    if not isinstance(value, dict):
        return None
    modes, routes, holds = value.get("modes", []), value.get("routes", {}), value.get("holds", [])
    if not isinstance(modes, list) or not isinstance(routes, dict) or not isinstance(holds, list) or len(holds) > MAX_HOLDS:
        return None
    if not all(isinstance(code, str) and code in STATIONS for code in modes) or len(set(modes)) != len(modes):
        return None
    if not all(code in modes and isinstance(name, str) and _ROUTE.fullmatch(name) for code, name in routes.items()):
        return None
    if not all(isinstance(signal, str) and _SIGNAL.fullmatch(signal) for signal in holds) or len(set(holds)) != len(holds):
        return None
    return {"modes": list(modes), "routes": dict(routes), "holds": list(holds)}


class Desk:
    """One desk for the whole room. The caller holds the lock."""

    def __init__(self) -> None:
        self.dispatcher: str | None = None
        self.name = ""
        self._orders: dict[str, Any] = {"modes": [], "routes": {}, "holds": []}
        self.heard: float | None = None

    def sit(self, player_id: str, name: str = "") -> bool:
        """Whether the desk is his; the first one keeps it."""
        if self.dispatcher not in (None, player_id):
            return False
        self.dispatcher, self.name, self.heard = player_id, name, None
        return True

    def leave(self, player_id: str) -> bool:
        if self.dispatcher != player_id:
            return False
        self.__init__()
        return True

    def give(self, player_id: str, value: Any) -> bool:
        """Whether his orders count now."""
        wanted = orders(value)
        if wanted is None or self.dispatcher != player_id:
            return False
        self._orders = wanted
        return True

    def hear(self, player_id: str, name: str, value: Any) -> bool:
        """What the game of a player says: his orders while he sits, None when he got up. Whether anything has changed."""
        before = self.state()
        if value is None:
            self.leave(player_id)
        elif orders(value) is not None and self.sit(player_id, name):
            self.give(player_id, value)
        return self.state() != before

    def show(self, value: Any) -> None:
        """On the side of a player: what the relay told."""
        self.__init__()
        wanted = orders(value)
        if wanted is not None and isinstance(value.get("by"), str) and isinstance(value.get("name"), str):
            self.dispatcher, self.name, self._orders = value["by"][:128], value["name"][:64], wanted

    def tick(self, connected: set[str], now: float, silent: Mapping[str, float] | None = None) -> bool:
        """No train stays held by somebody who is not there any more. Whether he has just lost the desk.

        ``silent``: for how long nothing has come from each of them. A connection may be broken for
        long before it is closed, and that time counts too.
        """
        if self.dispatcher is None:
            return False
        if self.dispatcher in connected:
            self.heard = now - (silent or {}).get(self.dispatcher, 0.0)
        elif self.heard is None:
            self.heard = now
        if now - self.heard >= GONE_S:
            self.__init__()
            return True
        return False

    def state(self) -> dict[str, Any] | None:
        """What all the games are told, or None for a desk that nobody sits at."""
        return {"by": self.dispatcher, "name": self.name, **self._orders} if self.dispatcher else None
