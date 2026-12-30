"""Where the cars of the own train are and when exactly the game put them there.

Reading everything about a train takes 30 ms. Meanwhile a slow game moves the train once
or twice, so neither the time of the reading nor the cars in it belong together: in the
games of the others the train twitched. Here only the places are read, every few
milliseconds, together with the clock of the game they belong to.
"""

from __future__ import annotations

import dataclasses
import math
import threading
import time
from typing import Any

from .model import TelemetrySnapshot, Vec3

POLL_S = 0.003
# One long frame is seen late and the next ones catch up. Only a lasting shift is a new time.
RESET_MS, RESET_FRAMES, RESET_AT_ONCE_MS = 100.0, 5, 700.0
# A train stands when so many whole frames of the game have not moved it.
STANDING_FRAMES, STANDING_MIN_MS, STANDING_MAX_MS = 3, 80.0, 400.0
# The cars go equally far. More of a difference means that some are a frame ahead.
SAME_CM, SAME_SHARE = 1.0, 0.1
MOST_LEFT_OUT = 4
MOST_HALFWAY = 15
# After a longer time without a look it is not known in which frame the train was moved.
BLIND_MS = 20.0

Pose = tuple[str, Vec3, Vec3]


class GameClock:
    """Turns the clock of the game into the time of this computer.

    The clock of the game says how far the train has moved. The time at which the change is
    seen trembles by tens of milliseconds, so it only leads the difference slowly.
    """

    def __init__(self) -> None:
        self._offset: float | None = None
        self._away = 0

    def at(self, game_s: float | None, seen_ms: float) -> float:
        if game_s is None:
            return seen_ms
        measured = seen_ms - game_s * 1000
        away = RESET_AT_ONCE_MS + 1 if self._offset is None else abs(measured - self._offset)
        self._away = self._away + 1 if away > RESET_MS else 0
        if away > RESET_AT_ONCE_MS or self._away >= RESET_FRAMES:
            self._offset, self._away = measured, 0
        elif not self._away:
            self._offset += (measured - self._offset) * 0.02
        return game_s * 1000 + self._offset


def moved_together(before: list[Pose], after: list[Pose]) -> bool:
    ways = [math.dist((a.x, a.y, a.z), (b.x, b.y, b.z)) for (_, a, _), (_, b, _) in zip(before, after)]
    return max(ways) - min(ways) <= SAME_CM + SAME_SHARE * min(ways)


class TrainPoses:
    """The game moves the cars one after another somewhere in its frame.

    A place counts only when all cars have got to it within one frame. Otherwise the frame
    is left out: a missing place does no harm, a place with the time of another one does.
    """

    def __init__(self, reader: Any) -> None:
        self._reader = reader
        self._lock = threading.Lock()
        self._address: int | None = None
        self._latest: tuple[int, list[Pose]] | None = None
        self._clock = GameClock()
        self._moved_ms = 0.0
        self._frame: tuple[float | None, float] = (None, 0.0)  # the clock of the game and our time for it
        self._first: list[Pose] = []  # as the frame began, and at the last look
        self._last: list[Pose] = []
        self._seen_ms, self._sure = 0.0, True
        self._still = 0  # whole frames without a move
        self._left_out = 0

    def forget(self) -> None:
        with self._lock:
            self._address, self._latest = None, None

    def poll(self, address: int, seen_ms: float | None = None) -> None:
        """One look at the train. ``seen_ms`` is the time of this computer."""
        game_s, poses = self._reader.car_poses(address)
        seen_ms = time.time() * 1000 if seen_ms is None else seen_ms
        if not poses or any(position.x is None for _, position, _ in poses):
            self.forget()
            return
        if address != self._address or [pose[0] for pose in self._latest[1]] != [pose[0] for pose in poses]:
            self._frame = game_s, self._clock.at(game_s, seen_ms)
            self._first = self._last = poses
            self._seen_ms, self._sure = seen_ms, True
            self._still = self._left_out = 0
            self._move(address, self._frame[1], poses)
            return
        frame, last, sure = self._frame, self._last, self._sure or self._last != self._first
        blind = seen_ms - self._seen_ms > BLIND_MS
        self._last, self._seen_ms = poses, seen_ms
        if game_s is not None and game_s == frame[0]:
            if poses != self._first:  # so this frame has moved them, it is not a rest of the one before
                self._arrive(address, frame[1], poses)
            return
        # The time of a frame is that of its first look.
        self._frame, self._first, self._sure = (game_s, self._clock.at(game_s, seen_ms)), poses, not blind
        if last != self._latest[1]:  # what the last frame has left
            if sure or self._left_out >= MOST_LEFT_OUT:
                self._arrive(address, frame[1], last)
            self._left_out += last != self._latest[1]
        elif poses == last:
            self._still += 1
            quiet = self._frame[1] - self._moved_ms
            if quiet > STANDING_MAX_MS if game_s is None else self._still > STANDING_FRAMES and quiet > STANDING_MIN_MS:
                # It may set off in the frame that has just begun, so only the one before is sure.
                self._send(address, max(self._latest[0], frame[1]), poses)

    def _arrive(self, address: int, at: float, poses: list[Pose]) -> None:
        before_ms, before = self._latest
        if at < before_ms + 2:  # this frame has been sent, the game only puts the cars right
            return
        if poses != before and (moved_together(before, poses) or self._left_out >= MOST_HALFWAY):
            self._still = self._left_out = 0
            self._move(address, at, poses)

    def _move(self, address: int, at: float, poses: list[Pose]) -> None:
        self._moved_ms = at
        self._send(address, at, poses)

    def _send(self, address: int, at: float, poses: list[Pose]) -> None:
        with self._lock:
            self._address, self._latest = address, (int(round(at)), poses)

    def apply(self, live: TelemetrySnapshot, address: Any) -> TelemetrySnapshot:
        """The slowly read snapshot with the exact places and their time."""
        with self._lock:
            latest = self._latest if address == self._address else None
        if latest is None or [car.name for car in live.consist] != [pose[0] for pose in latest[1]]:
            return live
        if abs(live.timestamp_ms - latest[0]) > 1000:
            return live
        cars = [dataclasses.replace(car, render_position=dataclasses.replace(position), render_rotation=dataclasses.replace(rotation))
                for car, (_, position, rotation) in zip(live.consist, latest[1])]
        train = live.train
        own = next((car for car in cars if car.name == train.name), None)
        if own is not None:
            train = dataclasses.replace(train, render_position=own.render_position, render_rotation=own.render_rotation)
        return dataclasses.replace(live, timestamp_ms=latest[0], consist=cars, train=train)
