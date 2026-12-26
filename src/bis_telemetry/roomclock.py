"""The game time of a multiplayer room.

The administrator chooses the time, but does not carry it: a paused or loading
game stands still, and with it would stand the clocks of everybody else. The
relay therefore lets the time run by itself from what the administrator set.
"""

from __future__ import annotations

DAY_S = 86400.0
# Reports come about twice a second. A longer silence means that the
# administrator was in the menu or loaded a map.
SILENCE_S = 5.0
JUMP_S = 3.0
BEHIND_S = 2.5


def difference(later: float, earlier: float) -> float:
    """Seconds between two times of day, across midnight if that is nearer."""
    return (later - earlier + DAY_S / 2) % DAY_S - DAY_S / 2


class RoomClock:
    def __init__(self) -> None:
        self.reset()

    def reset(self) -> None:
        self._start: tuple[float, float] | None = None
        self._report: tuple[float | None, float] | None = None
        # The administrator's own game has to catch up with the room.
        self.behind = False

    def time(self, now: float) -> float | None:
        if self._start is None:
            return None
        seconds, since = self._start
        return (seconds + (now - since)) % DAY_S  # this order returns a fresh report exactly

    def new_admin(self, now: float) -> None:
        """The time goes on; the next report only shows where the new one is."""
        self._report, self.behind = (None, now), False

    def report(self, seconds: float, now: float, alone: bool) -> None:
        """The time in the administrator's game."""
        previous, self._report = self._report, (seconds, now)
        room = self.time(now)
        if alone or room is None or previous is None or self._chosen(seconds, now, previous):
            self._start, self.behind = (seconds, now), False
        else:
            self.behind = abs(difference(room, seconds)) >= BEHIND_S

    @staticmethod
    def _chosen(seconds: float, now: float, previous: tuple[float | None, float]) -> bool:
        """Whether the time was set, and did not just run or stand still."""
        before, at = previous
        if now - at > SILENCE_S:
            return True
        return before is not None and not -JUMP_S <= difference(seconds, before) <= now - at + JUMP_S
