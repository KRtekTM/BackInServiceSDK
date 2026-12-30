"""The places of the own train belong to one frame of the game and carry its time."""

from __future__ import annotations

import bisect
import random
import struct

import pytest

from bis_telemetry import train_poses
from bis_telemetry.live import world_time_offset
from bis_telemetry.model import ConsistVehicle, TelemetrySnapshot, Vec3
from bis_telemetry.train_poses import GameClock, TrainPoses

START, POLL_MS = 1_700_000_000_000.0, 4.0
TRAIN = 0x20000


class Game:
    """A game with uneven frames, in which the clock and the train go together."""

    def __init__(self, per_second: float, place, seconds: float = 12, clock: bool = True) -> None:
        shaky, game_s = random.Random(3), 100.0
        self.place, self.clock, self.now, self.frames, self.names = place, clock, 0.0, [], ["front", "middle", "back"]
        while game_s < 100 + seconds:
            game_s += shaky.uniform(0.7, 1.3) / per_second
            # The train is moved some time after the frame has begun.
            self.frames.append(((game_s - 100) * 1000 + shaky.uniform(0, 300 / per_second), game_s))
        self.starts = [seen for seen, _ in self.frames]

    def car_poses(self, address: int):
        assert address == TRAIN
        game_s = self.frames[max(0, bisect.bisect(self.starts, self.now) - 1)][1]
        x = self.place(game_s - 100)
        return game_s if self.clock else None, [(name, Vec3(x - 2050 * index, 0.0, 7650.0), Vec3(0.0, 0.0, 0.0))
                                                 for index, name in enumerate(self.names)]


@pytest.fixture(autouse=True)
def no_waiting(monkeypatch) -> None:
    monkeypatch.setattr(train_poses.time, "sleep", lambda _: None)


def states(game: Game, seconds: float = 11) -> list[tuple[int, float]]:
    poses, out = TrainPoses(game), []
    while game.now < seconds * 1000:
        poses.poll(TRAIN, START + game.now)
        at, cars = poses._latest
        if not out or out[-1] != (at, cars[0][1].x):
            out.append((at, cars[0][1].x))
        game.now += POLL_MS
    assert all(b[0] > a[0] or b[0] == a[0] and b[1] == a[1] for a, b in zip(out, out[1:]))
    return out


@pytest.mark.parametrize("per_second", [15, 20, 30, 60])
def test_time_and_place_give_the_speed_of_the_train(per_second: int) -> None:
    moving = states(Game(per_second, lambda t: 1250 * t))[10:]
    speeds = [(b[1] - a[1]) / (b[0] - a[0]) * 1000 for a, b in zip(moving, moving[1:]) if b[0] - a[0] > 8]
    # The time is sent in whole milliseconds, more must not be lost.
    assert all(abs(speed / 1250 - 1) < 0.14 for speed in speeds)
    first, last = moving[0], moving[-1]
    assert (last[1] - first[1]) / (last[0] - first[0]) == pytest.approx(1.25, rel=0.01)


def test_a_standing_train_goes_on_sending_and_sets_off_without_a_jump() -> None:
    out = states(Game(20, lambda t: 300 * max(0.0, t - 5) ** 2 / 10))
    standing = [at for at, x in out if x == 0]
    assert standing[-1] - standing[0] > 4500
    assert max(b - a for a, b in zip(standing, standing[1:])) < 400
    first = next(index for index, (_, x) in enumerate(out) if x > 0)
    assert 0 < out[first][0] - out[first - 1][0] < 160


def test_without_the_clock_of_the_game_the_time_of_the_change_counts() -> None:
    out = states(Game(20, lambda t: 1250 * t, clock=False))[10:]
    assert (out[-1][1] - out[0][1]) / (out[-1][0] - out[0][0]) == pytest.approx(1.25, rel=0.02)


def test_the_clock_follows_only_slowly_but_a_stopped_game_at_once() -> None:
    clock = GameClock()
    assert clock.at(10.0, 50_000) == 50_000
    assert clock.at(10.05, 50_080) == pytest.approx(50_050.6)
    assert clock.at(10.1, 55_000) == 55_000
    assert clock.at(None, 7.0) == 7.0


def test_one_long_frame_does_not_move_the_clock_but_a_lasting_shift_does() -> None:
    clock = GameClock()
    clock.at(10.0, 50_000)
    assert clock.at(10.07, 50_250) == 50_070
    assert clock.at(10.21, 50_215) == pytest.approx(50_210, abs=1)
    times = [clock.at(10.3 + index * 0.05, 50_450 + index * 50) for index in range(6)]
    assert times[0] == pytest.approx(50_300, abs=1) and times[-1] == 50_700


class Slow(Game):
    """The other cars are moved some time after the first one, so the first may be already a frame ahead."""

    late_ms = 12.0

    def car_poses(self, address: int):
        game_s, cars = super().car_poses(address)
        frame = max(0, bisect.bisect(self.starts, self.now - self.late_ms) - 1)
        old = self.place(self.frames[frame][1] - 100)
        return game_s, cars[:1] + [(name, Vec3(old - 2050 * index, 0.0, 7650.0), turn)
                                   for index, (name, _, turn) in enumerate(cars[1:], 1)]


def steps(game: Game, seconds: float) -> list[tuple[float, float]]:
    """The speed between each two places that are sent, and the time between them."""
    poses, out = TrainPoses(game), []
    while game.now < seconds * 1000:
        poses.poll(TRAIN, START + game.now)
        at, cars = poses._latest
        assert cars[0][1].x - cars[1][1].x == pytest.approx(2050)
        if not out or out[-1] != (at, cars[0][1].x):
            out.append((at, cars[0][1].x))
        game.now += POLL_MS
    return [((b[1] - a[1]) / (b[0] - a[0]) * 1000, b[0] - a[0]) for a, b in zip(out[5:], out[6:])]


@pytest.mark.parametrize(("per_second", "late_ms"), [(15, 12), (20, 12), (20, 30), (30, 20), (60, 10)])
def test_a_car_that_is_a_frame_ahead_never_gives_a_wrong_speed(per_second: int, late_ms: float) -> None:
    game = Slow(per_second, lambda t: 1250 * t)
    game.late_ms = late_ms
    moving = steps(game, 10)
    assert len(moving) > per_second * 10 / 4
    assert all(abs(speed / 1250 - 1) < 0.14 for speed, gap in moving if gap > 8)
    assert min(gap for _, gap in moving) > 5


@pytest.mark.parametrize("late_ms", [2, 6, 15, 25])
def test_places_of_the_frame_before_do_not_get_the_time_of_the_new_one(late_ms: float) -> None:
    class Behind(Game):  # the clock goes on at once, the train only later in the frame, sometimes in the next one
        def car_poses(self, address: int):
            game_s, _ = super().car_poses(address)
            now, self.now = self.now, max(0.0, self.now - late_ms)
            _, cars = super().car_poses(address)
            self.now = now
            return game_s, cars

    moving = steps(Behind(20, lambda t: 500 * t + 90 * t * t), 10)
    speeds = [speed for speed, gap in moving if gap > 8]
    assert len(moving) > 60
    assert all(abs(b / a - 1) < 0.2 for a, b in zip(speeds[10:], speeds[11:]))


def test_a_long_frame_is_not_a_stop() -> None:
    game = Game(20, lambda t: 1250 * t)
    long = [(seen, game_s) for seen, game_s in game.frames if not 4.0 < game_s - 100 < 4.2]
    game.frames, game.starts = long, [seen for seen, _ in long]
    moving = steps(game, 8)
    assert max(gap for _, gap in moving) > 180
    assert all(abs(speed / 1250 - 1) < 0.14 for speed, gap in moving if gap > 8)


def test_after_a_pause_without_looks_no_place_gets_the_time_of_a_later_frame() -> None:
    game, poses, out = Slow(20, lambda t: 1250 * t), None, []
    game.late_ms, poses = 8.0, TrainPoses(game)
    while game.now < 10_000:
        poses.poll(TRAIN, START + game.now)
        if not out or out[-1] != (poses._latest[0], poses._latest[1][0][1].x):
            out.append((poses._latest[0], poses._latest[1][0][1].x))
        game.now += 170 if 0 < game.now % 700 < POLL_MS + 0.1 else POLL_MS
    moving = [((b[1] - a[1]) / (b[0] - a[0]) * 1000, b[0] - a[0]) for a, b in zip(out[5:], out[6:])]
    assert len(moving) > 80
    assert all(abs(speed / 1250 - 1) < 0.14 for speed, gap in moving if gap > 8)


def test_cars_that_never_agree_are_sent_anyway() -> None:
    class Loose(Game):
        def car_poses(self, address: int):
            game_s, cars = super().car_poses(address)
            return game_s, [(name, Vec3(place.x * (1 + index), 0.0, 0.0), turn)
                            for index, (name, place, turn) in enumerate(cars)]

    assert len(states(Loose(20, lambda t: 1250 * t))) > 10


def test_exact_places_replace_the_slowly_read_ones() -> None:
    game = Game(20, lambda t: 1250 * t)
    game.now = 3000.0
    poses = TrainPoses(game)
    poses.poll(TRAIN, START + game.now)
    live = TelemetrySnapshot(schema="bis.telemetry.v1", source="live", timestamp_ms=int(START + 2980), connected=True)
    live.train.name = "front"
    live.consist = [ConsistVehicle(name=name, vehicle_number="7", render_position=Vec3(1.0, 2.0, 3.0)) for name in game.names]
    exact = poses.apply(live, TRAIN)
    assert exact.timestamp_ms == poses._latest[0]
    assert exact.consist[0].render_position.x - exact.consist[2].render_position.x == 4100
    assert exact.train.render_position == exact.consist[0].render_position and exact.consist[1].vehicle_number == "7"
    assert live.consist[0].render_position.x == 1.0
    assert poses.apply(live, TRAIN + 8) is live  # another train
    live.consist.pop()
    assert poses.apply(live, TRAIN) is live
    game.names = []
    poses.poll(TRAIN, START + 3100)
    assert poses._latest is None


def test_the_times_of_a_world_are_found_by_their_running() -> None:
    def world(elapsed: float) -> bytes:
        return struct.pack("<8d", 5.0, 40.0 + elapsed, 1e300, 77.1 + elapsed, 77.1 + elapsed, 80.6 + elapsed, 80.6 + elapsed, 0.0)

    assert world_time_offset(world(0), world(1.2), 1.21) == 24
    assert world_time_offset(world(0), world(0), 1.2) is None  # paused
    assert world_time_offset(world(0), b"", 1.2) is None
