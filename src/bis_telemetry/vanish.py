"""Whose train has vanished from the room together with its driver.

Decided here and nowhere else: on the relay, or on the computer of the
administrator. The games only carry it out, see ``ghost_vanish.lua``: they move
the passengers to a station and take the train away, and a driver who comes back
after a dropout loses the train as well, and so does who enters with one from playing
alone. The same rules hold for one player and for many. ``key`` says which train it was, so that
nobody loses another one they have taken since.
"""

from __future__ import annotations

import threading
import time
from collections.abc import Iterable, Mapping
from dataclasses import dataclass
from typing import Any

from .i18n import text
from .roomrules import clean_line

VANISH_S = 10.0  # who dropped out, or whose game has crashed, may come back
SETTLE_S = 20.0  # so long after somebody dropped out with a train nobody gets a new route
AWAKE_S = 2.0  # a longer pause means that this computer slept, not that the others are gone
FORGET_S = 60.0
MAX_KEPT = 200
LEFT, LOST, MENU, ENTRY = "left", "lost", "menu", "entry"
REASONS = (LEFT, LOST, MENU, ENTRY)
THEIRS = (LOST, ENTRY)  # the driver's own game has to take the train away as well
STATIONS = ("skalka", "strasnicka", "zelivskeho", "flora", "jiriho_z_podebrad", "namesti_miru", "muzeum", "mustek",
            "staromestska", "malostranska", "hradcanska", "dejvicka")


@dataclass
class Seen:
    """What the room knows of somebody connected; without ``state`` they have only just come."""

    name: str
    silent: float
    state: Mapping[str, Any] | None = None
    menu: bool = False


def train_key(state: Mapping[str, Any]) -> str | None:
    """Which train a player has, ``None`` without one; an older SDK says only that there is one."""
    train = state.get("train")
    if not isinstance(train, dict) or not train.get("class_name"):
        return None
    key = train.get("key")
    return key if isinstance(key, str) else ""


def vanished_trains(value: object) -> dict[str, dict[str, Any]] | None:
    """What a room says; it can be a stranger's computer."""
    if not isinstance(value, dict):
        return None
    return {player: {"reason": item["reason"], "no": item["no"], "name": clean_line(item.get("name"), 48),
                     "key": item["key"] if isinstance(item.get("key"), str) else ""}
            for player, item in list(value.items())[:MAX_KEPT * 2]
            if isinstance(player, str) and isinstance(item, dict) and item.get("reason") in REASONS and type(item.get("no")) is int}


class VanishDesk:
    def __init__(self) -> None:
        self.vanished: dict[str, dict[str, Any]] = {}
        self._trains: dict[str, tuple[str, str]] = {}  # player -> key of the train, name
        self._away: dict[str, tuple[float, str]] = {}  # player -> since when, why
        self._at: dict[str, float] = {}
        self._dropped: dict[str, float] = {}  # who dropped out with a train: when they were last heard
        self._entered: set[str] = set()  # who is in the room, also when they have just dropped out
        self._lost: set[str] = set()  # who dropped out for longer and has not come back
        self._awake: float | None = None
        self._last = 0.0
        self._no = 0

    def inherit(self, vanished: Mapping[str, dict[str, Any]], states: Iterable[Mapping[str, Any]], names: Mapping[str, str], now: float) -> None:
        """A new administrator goes on with what the room knows."""
        self.vanished = dict(vanished)
        self._at = dict.fromkeys(self.vanished, now)
        self._entered = set(names)
        self._lost = {player for player, item in self.vanished.items() if item["reason"] == LOST} - self._entered
        self._awake, self._last = now - VANISH_S, now  # this computer has been listening all the time
        self._no = max((item["no"] for item in vanished.values()), default=0)
        for state in states:
            key, player = train_key(state), state["player_id"]
            if key is not None and state.get("connected") is not False and player not in vanished:
                self._trains[player] = key, names.get(player, "")

    def enter(self, player: str) -> None:
        """Comes with the room from another administrator, so it is no new entry. But who dropped out of
        this half of the room comes back, whatever they have run on their own in the meantime."""
        if player not in self._lost:
            self._entered.add(player)

    def leave(self, player: str, reason: str, since: float) -> None:
        self._away[player] = since, reason

    def unsure(self, now: float) -> bool:
        """Whether somebody has just dropped out with a train. The connection may have split the room in
        two: each half goes on alone, and they do not lose sight of each other at the same moment. So
        nobody sets out before the trains of the others are surely gone in both."""
        self._dropped.update({player: since for player, (since, reason) in self._away.items() if reason == LOST and player in self._trains})
        self._dropped = {player: since for player, since in self._dropped.items()
                         if now - since < SETTLE_S and (player in self._away or player in self.vanished)}
        return bool(self._dropped)

    def update(self, present: Mapping[str, Seen], now: float) -> bool:
        """Tells whether the room has to hear something new."""
        if self._awake is None or now - self._last > AWAKE_S:
            self._awake = now
        self._last = now
        before = dict(self.vanished)
        for player, seen in present.items():
            state = seen.state
            gone = state is not None and state.get("gone") is True
            if gone or seen.silent > AWAKE_S:
                self._away.setdefault(player, (now - (0 if gone else seen.silent), LOST))
                continue
            self._away.pop(player, None)
            if state is None or state.get("connected") is False:
                continue  # just here, or the game is frozen or loading: the train stands where it was
            if seen.menu:
                if player in self._trains:
                    self._vanish(player, MENU, now)
                self._entered.add(player)
                continue
            key, entry = train_key(state), before.get(player)
            if entry:
                if entry["reason"] in THEIRS and key and key == entry["key"]:
                    continue  # their game is just taking it away
                del self.vanished[player]
            self._lost.discard(player)
            if player not in self._entered:
                self._entered.add(player)
                if key:
                    self._trains[player] = key, seen.name
                    self._vanish(player, ENTRY, now)
                    continue
            if key is None:
                self._trains.pop(player, None)
            else:
                self._trains[player] = key, seen.name
        for player, (since, reason) in list(self._away.items()):
            if reason != LOST or now - max(since, self._awake) >= VANISH_S:
                if reason == LOST and player in self._trains:
                    self._dropped[player] = since  # a new administrator may take over only now, and ``unsure`` has not been asked yet
                self._vanish(player, reason, now)
                self._entered.discard(player)
                if reason == LOST:
                    self._lost.add(player)
        for player in [player for player, item in self.vanished.items() if item["reason"] not in THEIRS and now - self._at[player] >= FORGET_S]:
            del self.vanished[player]
        while len(self.vanished) > MAX_KEPT:
            del self.vanished[min(self.vanished, key=lambda player: self.vanished[player]["no"])]
        self._at = {player: at for player, at in self._at.items() if player in self.vanished}
        return self.vanished != before

    def _vanish(self, player: str, reason: str, now: float) -> None:
        train = self._trains.pop(player, None)
        self._away.pop(player, None)
        if train is None:
            return
        self._no += 1
        self._at[player] = now
        self.vanished[player] = {"reason": reason, "no": self._no, "name": train[1], "key": train[0]}


class Departure:
    """The train of this player, who has left the room by their own choice. It outlives
    the room and the client: the last thing the SDK tells the game is this."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._order: dict[str, Any] | None = None
        self._ends = 0.0

    def left(self, key: str | None) -> None:
        if key:
            with self._lock:
                self._order, self._ends = {"no": time.time_ns() // 1_000_000, "key": key}, time.monotonic() + FORGET_S

    def order(self) -> dict[str, Any] | None:
        with self._lock:
            return self._order if self._order and time.monotonic() < self._ends else None


DEPARTURE = Departure()


def told_to_game(gone: Mapping[str, dict[str, Any]], own: Mapping[str, Any] | None) -> dict[str, Any]:
    """The wording for the game, which alone knows the station: it stays ``{station}`` here."""
    departed = DEPARTURE.order()
    told: dict[str, Any] = {"room": text("vanish.room"), "stations": {key: text(f"station.{key}") for key in STATIONS}}
    if gone:
        told["trains"] = {player: {"no": item["no"], "text": text(f"vanish.{item['reason']}", name=item["name"])} for player, item in gone.items() if item["reason"] != ENTRY}
    if own and own["reason"] in THEIRS and own["key"]:
        name = "own" if own["reason"] == LOST else "entry"
        told["own"] = {"no": own["no"], "key": own["key"], "text": text(f"vanish.{name}"), "short": text(f"vanish.{name}_short")}
    if departed:
        told["own"] = {**departed, "text": text("vanish.departed"), "short": text("vanish.departed_short")}
    return told
