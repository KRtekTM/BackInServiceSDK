"""The barrel organ on náměstí Svobody (brno_organ.lua): who turns its crank and where in
the music it is.

The room has one organ. As long as no player holds the crank, the organ grinder turns
it himself; he makes room for whoever comes, and when nobody turns for a minute, he goes on. The music follows from the beat where the turning began and from the time
since then, so nothing is sent while it plays.
"""

from __future__ import annotations

from typing import Any, Iterable

from .brno import ORIGIN_CM

PLAYER, GRINDER = "player", "grinder"
MAX_BEAT, LINES = 5000, 3
# The middle of the organ in the world, see flasinet.lua, and how near somebody still is at it.
PLACE_CM, NEAR_CM = (ORIGIN_CM[0] - 279.0, ORIGIN_CM[1] + 7020.0), 600.0
# Where the grinder stands when he plays, and how near to it nobody else may be.
SPOT_CM, SPOT_FREE_CM = (ORIGIN_CM[0] - 343.0, ORIGIN_CM[1] + 6974.0), 90.0
PATIENCE_S, EARLY_S = 60.0, 1.0  # the game that asks may have heard of the last change a little sooner


def organ(value: Any) -> dict[str, Any] | None:
    """A change as the game tells it. ``beat`` is where the music starts or begins to stop,
    0 is "wherever it is now"; ``line`` is what the grinder said last, so that his lines take turns."""
    if not isinstance(value, dict):
        return None
    number, who, turn, beat, line = (value.get(key) for key in ("id", "who", "turn", "beat", "line"))
    if type(number) is not int or not 0 < number < 2**53 or who not in (PLAYER, GRINDER) or type(turn) is not bool:
        return None
    if type(beat) is not int or not 0 <= beat <= MAX_BEAT or turn and beat == 0:
        return None
    if type(line) is not int or not 0 <= line <= LINES:
        return None
    return {"id": number, "who": who, "turn": turn, "beat": beat, "line": line}


def received(value: Any, now: float) -> dict[str, Any] | None:
    """The organ of a room as a relay sent it; ``at`` is when that change was, on this computer."""
    state = organ(value)
    if state is None or not isinstance(value.get("by"), str) or type(value.get("age")) not in (int, float) or not value["age"] >= 0:
        return None
    return {**state, "by": value["by"][:128], "at": now - value["age"]}


def aged(state: dict[str, Any] | None, now: float) -> dict[str, Any] | None:
    """The same for whoever has another clock: how long ago the change was."""
    if state is None:
        return None
    return {**{key: value for key, value in state.items() if key != "at"}, "age": round(max(0.0, now - state["at"]), 3)}


def beside(state: Any, place: tuple[float, float] = PLACE_CM, near: float = NEAR_CM) -> bool:
    """Whether the player with this state stands at the organ, or at another place of it. Nobody knows of him without a place."""
    avatar = state.get("player_avatar") if isinstance(state, dict) else None
    point = avatar.get("world_position") if isinstance(avatar, dict) else None
    x, y = (point.get("x"), point.get("y")) if isinstance(point, dict) else (None, None)
    return (type(x) in (int, float) and type(y) in (int, float)
            and (x - place[0]) ** 2 + (y - place[1]) ** 2 < near ** 2)


class Organ:
    """The organ of the room, on the side of the relay. The caller holds the lock."""

    def __init__(self) -> None:
        self.state: dict[str, Any] | None = None

    def _held(self) -> bool:
        return self.state is not None and self.state["who"] == PLAYER and self.state["turn"]

    def change(self, player_id: str, value: Any, now: float, players: Iterable[Any] = ()) -> bool:
        """Whether the change counts. The crank belongs to whoever took it first.

        ``players`` are the last known states of everybody in the room. The game that sends
        the grinder back may not see one of them for a while; he begins only when nobody is there, or when
        nobody has turned for a while and his place is free.
        """
        told = organ(value)
        if told is None or self._held() and self.state["by"] != player_id:
            return False
        # Nobody can let go of what he does not hold, and two games may send the grinder away or back at once.
        if told["who"] == PLAYER and not told["turn"] and not self._held():
            return False
        if told["who"] == GRINDER and self.state is not None and told["turn"] == self.state["turn"]:
            return False
        if told["who"] == GRINDER and told["turn"]:
            inside = list(players)
            waited = self.state is not None and now - self.state["at"] >= PATIENCE_S - EARLY_S
            if any(beside(state, SPOT_CM, SPOT_FREE_CM) or not waited and beside(state) for state in inside):
                return False
        number = max(told["id"], self.state["id"] + 1) if self.state else told["id"]
        self.state = {**told, "id": number, "by": player_id, "at": now}
        return True

    def leave(self, player_id: str, now: float) -> bool:
        """Whoever goes away lets go of the crank."""
        if not self._held() or self.state["by"] != player_id:
            return False
        self.state = {**self.state, "id": self.state["id"] + 1, "turn": False, "beat": 0, "at": now}
        return True
