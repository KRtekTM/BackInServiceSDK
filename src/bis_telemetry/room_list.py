"""The rooms a player can choose from: the permanent ones and those of other players.

Only data and rules, no window and no network, so that the game menu and the
launcher can show the same list.
"""

from __future__ import annotations

import json
import re
import unicodedata
from collections.abc import Iterable, Mapping
from dataclasses import dataclass, field
from functools import cache
from pathlib import Path
from typing import Any

from . import SDK_VERSION
from .i18n import text
from .roomrules import MAX_PLAYERS, MAX_ROOM_NAME, clean_line

# Raise it when players of an older SDK could not play in the same room.
ROOM_PROTOCOL = 2
# The order is part of the protocol: a room announces its rules as ones and zeros.
RULES = ("disable_ai_trains", "train_collisions", "tunnel_lights", "ars_limits", "shared_passengers", "buy_equipment", "radio_chat",
         "radio_actions")
# In this order a player reads the rules of a room, and three of them have an own column in the table.
_READ = ("disable_ai_trains", "train_collisions", "ars_limits", "tunnel_lights", "shared_passengers", "buy_equipment", "radio_chat",
         "radio_actions")
_CELLS = _READ[:3]
_ROOM_ID = re.compile(r"[0-9a-f]{32}")
OWNER_WIDTH = 24
# They print as nothing although they count as letters or symbols.
_BLANK = dict.fromkeys(map(ord, "\u115f\u1160\u2800\u3164\uffa0"), " ")
_PEER = re.compile(r"[a-z]{1,16}:[0-9A-Za-z]{1,64}")
_HALF = re.compile(r"([0-9]{1,3})\.([0-9]{1,6})")


@dataclass(frozen=True)
class PermanentRoom:
    id: str
    name: str
    max_players: int
    rules: dict[str, bool]


@cache
def permanent_rooms() -> tuple[PermanentRoom, ...]:
    """The rooms that are always offered, in this order. The first player opens them."""
    items = json.loads(Path(__file__).with_name("permanent_rooms.json").read_text(encoding="utf-8"))
    return tuple(PermanentRoom(item["id"], item["name"], item["max_players"],
                               {rule: bool(item["rules"][rule]) for rule in RULES}) for item in items)


def permanent_room(room_id: object) -> PermanentRoom | None:
    return next((room for room in permanent_rooms() if room.id == room_id), None)


def local_name(name: str) -> str:
    """The name of a permanent room in the language of the player; the players name the others themselves."""
    room = next((room for room in permanent_rooms() if room.name == name), None)
    return text(f"room.{room.id}") if room else name


def shown_name(value: object, width: int) -> str:
    """A name a stranger wrote, never wider than its place in a row; empty when nothing is to be seen.

    A letter of the Far East takes two places, an accent on its own none.
    """
    text, used, marks = "", 0, 0
    value = value.translate(_BLANK) if isinstance(value, str) else ""
    for char in clean_line(value, 2 * width):
        marks = marks + 1 if unicodedata.combining(char) else 0
        if marks > 2:  # towers of accents would cover the rows around
            continue
        used += 0 if marks else 2 if unicodedata.east_asian_width(char) in "WF" else 1
        if used > width:
            text = text.rstrip() + "…"
            break
        text += char
    return text if any(unicodedata.category(char)[0] in "LNPS" for char in text) else ""


def player_name(value: object) -> str:
    """A nickname from Steam as it is shown everywhere: in the list, in the room and in the game."""
    return shown_name(value, OWNER_WIDTH) or text("rooms.no_owner")


@dataclass(frozen=True)
class RoomAd:
    """What an open room says about itself in the public list. Never a password."""

    room_id: str
    name: str
    players: int
    max_players: int
    host: str  # where to connect; for the program only, never shown
    password: bool = False
    rules: dict[str, bool] = field(default_factory=dict)
    permanent: str = ""
    term: int = 1  # grows with every new administrator of the same room
    protocol: int = ROOM_PROTOCOL
    sdk: str = SDK_VERSION
    ad_id: int = 0
    owner: str = ""  # the name on Steam of whoever keeps the room, only read, see steam_helper
    here: int = 0  # who can be reached now, without those who are only expected back; 0 when it is not said
    apart: int = 0  # grows in the half of a room that has lost the administrator in a dropout

    @property
    def compatible(self) -> bool:
        return self.protocol == ROOM_PROTOCOL

    def to_data(self) -> dict[str, str]:
        return {
            "room": self.room_id, "name": self.name, "players": str(self.players), "max": str(self.max_players),
            "host": self.host, "password": "1" if self.password else "0", "permanent": self.permanent,
            "rules": "".join("1" if self.rules.get(rule) else "0" for rule in RULES),
            "term": str(self.term), "protocol": str(self.protocol), "sdk": self.sdk,
            "half": f"{self.here}.{self.apart}",
        }

    @classmethod
    def from_data(cls, data: Mapping[str, str], ad_id: int = 0) -> RoomAd | None:
        """Strangers wrote it: ``None`` when it makes no sense."""
        try:
            players, limit, term, protocol = (int(data[key]) if len(data[key]) < 10 else -1
                                              for key in ("players", "max", "term", "protocol"))
            room_id, host, rules, permanent = data["room"], data["host"], data["rules"], data["permanent"]
        except (KeyError, ValueError):
            return None
        name = shown_name(data.get("name"), MAX_ROOM_NAME)
        fixed = permanent_room(permanent) if permanent else None
        if (not _ROOM_ID.fullmatch(room_id) or not _PEER.fullmatch(host) or not 1 <= limit <= MAX_PLAYERS
                or not 0 <= players <= limit or term < 1 or protocol < 1 or permanent and fixed is None
                or len(rules) < len(RULES) or not name and fixed is None):
            return None
        half = _HALF.fullmatch(data.get("half") or "")
        return cls(
            room_id, fixed.name if fixed else name, players, limit, host, data.get("password") == "1" and not fixed,
            dict(fixed.rules) if fixed else {rule: value == "1" for rule, value in zip(RULES, rules)},
            permanent, term, protocol, clean_line(data.get("sdk"), 32), ad_id,
            "" if fixed else shown_name(data.get("owner"), OWNER_WIDTH),
            *map(int, half.groups() if half else (0, 0)),
        )


def rule_states(rules: Mapping[str, bool]) -> list[str]:
    """How every rule of a room is set, in words. All places that show the rules take them from here."""
    return [text(f"rule.{rule}.{'on' if rules.get(rule) else 'off'}") for rule in _READ]


def rule_rows(rules: Mapping[str, bool]) -> list[list[str]]:
    """Pairs of a name and a value for the table in the welcome."""
    def value(rule: str) -> str:
        return text(f"rule.{rule}.{'cell' if rule in _CELLS else 'row'}_{'on' if rules.get(rule) else 'off'}")

    return [[text(f"rule.{rule}.row"), value(rule)] for rule in _READ]


def rule_cells(rules: Mapping[str, bool]) -> list[str]:
    """The three rules with an own column in the table of rooms, short because the name stands over them."""
    return [text(f"rule.{rule}.cell_{'on' if rules.get(rule) else 'off'}") for rule in _CELLS]


def rules_text(rules: Mapping[str, bool]) -> str:
    """All rules in two lines, for the panel under the table of rooms."""
    states = rule_states(rules)
    return ", ".join(states[:4]) + "\n" + ", ".join(states[4:])


def better(ad: RoomAd, other: RoomAd) -> bool:
    """Which of two copies of one room stays, the same one for everybody. Who comes from the other one has dropped out.

    It is the one with more players, of two equal ones the one that has kept its administrator.
    """
    return _order(ad) < _order(other)


def _order(ad: RoomAd) -> tuple[Any, ...]:
    return -(ad.here or ad.players), ad.room_id, ad.apart, -ad.term, ad.ad_id


def copies(ads: Iterable[RoomAd], room_id: str, permanent: str) -> list[RoomAd]:
    """Everything that is the same room for the players, the best first."""
    return sorted((ad for ad in ads if ad.compatible and (ad.permanent == permanent if permanent else ad.room_id == room_id)), key=_order)


def room_rows(ads: Iterable[RoomAd]) -> list[dict[str, Any]]:
    """The list as the player sees it: the permanent rooms, then the others, most players first.

    ``key`` is what to join, see ``find_room``. Nothing in a row tells the
    account of a player.
    """
    ads = list(ads)
    rows = []
    for room in permanent_rooms():
        found = copies(ads, "", room.id)
        rows.append({"key": room.id, "permanent": True, "name": local_name(room.name), "password": False,
                     "players": found[0].players if found else 0, "max_players": room.max_players,
                     "rules": dict(room.rules), "cells": rule_cells(room.rules), "about": rules_text(room.rules), "compatible": True})
    own = {ad.room_id: ad for ad in ads if not ad.permanent and not ad.compatible}
    for room_id in {ad.room_id for ad in ads if not ad.permanent and ad.compatible}:
        own[room_id] = copies(ads, room_id, "")[0]
    for ad in sorted(own.values(), key=lambda ad: (-ad.players, ad.name.casefold(), ad.room_id)):
        rows.append({"key": ad.room_id, "permanent": False, "name": ad.name, "password": ad.password,
                     "players": ad.players, "max_players": ad.max_players, "rules": dict(ad.rules),
                     "cells": rule_cells(ad.rules) if ad.compatible else [],
                     "about": rules_text(ad.rules) if ad.compatible else text("rooms.other_sdk"), "compatible": ad.compatible,
                     "older": ad.protocol < ROOM_PROTOCOL,
                     "owner": player_name(ad.owner)})
    return rows


def find_room(ads: Iterable[RoomAd], key: str) -> list[RoomAd]:
    """The open copies of the chosen row, the best first; none for a permanent room nobody is in."""
    return copies(ads, key, key if permanent_room(key) else "")
