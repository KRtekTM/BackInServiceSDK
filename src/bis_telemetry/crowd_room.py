"""The people waiting in the stations, shared by the players of one room.

The game makes passengers only in the station where its player is. With several
players in one station, the one who has been there the longest makes them and
the others see the same people. The relay only decides who that is and passes
the lists on; who owns which person is settled between the games.
"""

from __future__ import annotations

import re
from typing import Any

MAX_PEOPLE = 120
FIELDS = 8  # id, revision, look, x, y, z, yaw, state
_STATION = re.compile(r"-?\d{1,7}:-?\d{1,7}")
_LOOK = re.compile(r"\w{1,32}", re.ASCII)


def crowd(value: Any, people: Any) -> dict[str, Any] | None:
    """What a game says about the station of its player, or nothing usable."""
    if not isinstance(value, dict):
        return None
    station = value.get("station")
    if not isinstance(station, str) or not _STATION.fullmatch(station):
        return {"station": "", "looks": [], "people": []}
    looks = value.get("looks") if isinstance(value.get("looks"), list) else []
    if len(looks) > MAX_PEOPLE or not all(isinstance(look, str) and _LOOK.fullmatch(look) for look in looks):
        return None
    people = people if isinstance(people, list) else []
    if len(people) % FIELDS or len(people) > MAX_PEOPLE * FIELDS:
        return None
    if not all(type(number) is int and abs(number) < 2**32 for number in people):
        return None
    return {"station": station, "looks": list(looks), "people": list(people)}


class Crowds:
    """The stations of one room. The relay calls it under its lock."""

    def __init__(self) -> None:
        self._players: dict[str, dict[str, Any]] = {}
        self._arrivals = 0

    def update(self, player_id: str, world_id: str, told: dict[str, Any]) -> tuple[bool, set[str]]:
        """Whether the player has just come, and who else was in the station they left."""
        before = self._players.get(player_id)
        place = (world_id, told["station"])
        if before and before["place"] == place:
            before["told"] = told
            return False, set()
        left = self.leave(player_id)
        if told["station"]:
            self._arrivals += 1
            self._players[player_id] = {"place": place, "arrival": self._arrivals, "told": told}
        return bool(told["station"]), left

    def leave(self, player_id: str) -> set[str]:
        """Forgets the player; those who stay in the station have to hear about it."""
        others = self.others(player_id)
        self._players.pop(player_id, None)
        return others

    def others(self, player_id: str) -> set[str]:
        here = self._players.get(player_id)
        return set() if here is None else {key for key, item in self._players.items()
                                           if item["place"] == here["place"] and key != player_id}

    def host(self, player_id: str) -> str | None:
        """Who makes the people in the station of this player."""
        here = self._players.get(player_id)
        if here is None:
            return None
        return min((item["arrival"], key) for key, item in self._players.items() if item["place"] == here["place"])[1]

    def state(self, player_id: str) -> dict[str, Any]:
        """The station of this player and the people the others have there."""
        here = self._players.get(player_id)
        return {"station": here["place"][1] if here else "", "host": self.host(player_id),
                "crowds": {key: self._players[key]["told"] for key in self.others(player_id)}}

    def clear(self) -> None:
        self._players.clear()


class CrowdView:
    """What one player knows about the people in their station."""

    def __init__(self) -> None:
        self.clear()

    def clear(self) -> None:
        self.station: str = ""
        self.host: str | None = None
        self._crowds: dict[str, dict[str, Any]] = {}
        self._revision = 0

    def _add(self, player_id: str, value: Any) -> None:
        told = crowd(value, value.get("people") if isinstance(value, dict) else None)
        if told and told["station"] and told["station"] == self.station:
            self._revision += 1
            self._crowds[player_id] = {**told, "revision": self._revision}

    def show(self, message: dict[str, Any]) -> None:
        crowds = message.get("crowds")
        if isinstance(crowds, dict):
            self.station, self.host = str(message.get("station") or ""), message.get("host")
            self._crowds = {}
            for player_id, value in crowds.items():
                self._add(player_id, value)
        elif isinstance(message.get("player_id"), str):
            self._add(message["player_id"], message.get("crowd"))

    def place(self) -> dict[str, Any] | None:
        return {"station": self.station, "host": self.host} if self.station and self.host else None

    def with_people(self, peers: list[dict[str, Any]]) -> list[dict[str, Any]]:
        return [{**peer, "crowd": told} if (told := self._crowds.get(str(peer.get("player_id")))) else peer
                for peer in peers]
