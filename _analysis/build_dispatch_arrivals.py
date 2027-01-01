"""Where the players of one room come to in the dispatcher's house, for ghost_dispatch_places.lua.

    python _analysis/build_dispatch_arrivals.py        (needs numpy)

By every way in and out there is one place where a player alone always came. The others lie around
it, look the same way, and are tried against everything that is made there, see free(). Run it
again whenever the hall or its house change (test_dispatch.py tells).
"""

import math
import re
import struct
import sys
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[1]
SCRIPTS = ROOT / "ue4ss" / "BisGhost" / "Scripts"
STATIC = ROOT / "src" / "bis_telemetry" / "static" / "dispatch"
TARGET = SCRIPTS / "ghost_dispatch_places.lua"
BODY = 95.0                     # the middle of a player above the floor
GRID = 5.0
APART = 100.0
CLEAR = 50.0                    # the player himself is 35 cm wide to a side
LOW, HIGH = 25.0, 200.0         # above the floor: what is in the way of a player
SEAT = 200.0                    # from the chair of the dispatcher
DESKS = -150.0                  # nobody comes behind this line of the hall: there are the desks

# way: file, x, y and floor of the first place, how many at most, how far, the least x, y and the most x, y
WAYS = {
    "hall": ("hall.bin", 0, 450, 0, 35, 700, (-640, DESKS, 640, 640)),
    "hall_terrace": ("hall.bin", 485 * math.cos(math.radians(345)), -485 * math.sin(math.radians(345)), 0, 8, 400, (-640, DESKS, 640, 640)),
    "stairs_out": ("stairs.bin", -205, 877, 54, 8, 400, (-400, -140, 1400, 1150)),
    "stairs_hall": ("stairs.bin", 1235, 140, 640, 8, 400, (-400, -140, 1400, 1150)),
    "out_stairs": ("entrance.bin", -425, 877, 54, 8, 400, (-1000, 500, -300, 1200)),
    "out_hall": ("entrance.bin", 490, -560, 716, 12, 700, (-700, -1050, 900, -400)),
}


def triangles(name: str, only: str | None = None) -> np.ndarray:
    data, at, found = (STATIC / name).read_bytes(), 0, []
    while at < len(data):
        long = data[at]
        section = data[at + 1:at + 1 + long].decode()
        count, corners = struct.unpack_from("<II", data, at + 1 + long)
        at += 1 + long + 24
        raw = np.frombuffer(data, np.uint8, count * 16, at).reshape(count, 16)[:, :9].reshape(count, 3, 3).astype(np.int32)
        points = raw[:, :, 0] | raw[:, :, 1] << 8 | raw[:, :, 2] << 16
        points = np.where(points >= 1 << 23, points - (1 << 24), points) / 100
        at += count * 16
        if only in (None, section):
            found.append(points[np.frombuffer(data, "<u2", corners, at)].reshape(-1, 3, 3))
        at += corners * 2
    return np.concatenate(found)


def cut(corners, low, high):
    """The part of a triangle between two heights."""
    for sign, limit in ((1, low), (-1, -high)):
        out = []
        for a, b in zip(corners, corners[1:] + corners[:1]):
            da, db = sign * a[2] - limit, sign * b[2] - limit
            if da >= 0:
                out.append(a)
            if (da >= 0) != (db >= 0):
                out.append(a + (b - a) * (da / (da - db)))
        corners = out
        if not corners:
            break
    return corners


def distance(x, y, corners):
    """From points to a flat shape, 0 inside of it."""
    best, left, right = np.full(x.shape, np.inf), np.zeros(x.shape, bool), np.zeros(x.shape, bool)
    for a, b in zip(corners, corners[1:] + corners[:1]):
        ax, ay, wx, wy = a[0] - x, a[1] - y, b[0] - a[0], b[1] - a[1]
        size = wx * wx + wy * wy
        t = np.clip(-(ax * wx + ay * wy) / size, 0, 1) if size else 0
        best = np.minimum(best, np.hypot(ax + t * wx, ay + t * wy))
        side = ax * wy - ay * wx
        left, right = left | (side > 0), right | (side < 0)
    area = sum(a[0] * b[1] - a[1] * b[0] for a, b in zip(corners, corners[1:] + corners[:1]))
    return np.where(left & right | (abs(area) < 1), best, 0.0)


def free(way: str):
    """The grid around the first place and how far everything is from each of its points; infinite where there
    is no floor of this height. A point counts only when he could walk there from the first place."""
    file, x0, y0, floor, _, far, area = WAYS[way]
    xs = np.arange(max(area[0], x0 - far), min(area[2], x0 + far) + 1, GRID)
    ys = np.arange(max(area[1], y0 - far), min(area[3], y0 + far) + 1, GRID)
    x, y = np.meshgrid(xs, ys)
    clear, ground = np.full(x.shape, 60.0), np.zeros(x.shape, bool)
    for t in triangles(file):
        if t[:, 2].max() < floor + LOW or t[:, 2].min() > floor + HIGH:
            continue
        part = cut(list(t), floor + LOW, floor + HIGH)
        if part:
            low, high = np.min(part, 0)[:2] - 60, np.max(part, 0)[:2] + 60       # further away nothing matters
            n, m = (slice(*np.searchsorted(line, (low[k], high[k]))) for k, line in ((1, ys), (0, xs)))
            if clear[n, m].size:
                clear[n, m] = np.minimum(clear[n, m], distance(x[n, m], y[n, m], part))
    for t in triangles(file, "solid"):
        if np.ptp(t[:, 2]) < 1 and abs(t[0, 2] - floor) < 5:
            ground |= distance(x, y, list(t)) == 0
    # The whole foot of him stands on it.
    wide = int(35 / GRID)
    padded = np.pad(ground, wide)
    for dx, dy in ((wide, 0), (-wide, 0), (0, wide), (0, -wide)):
        ground = ground & padded[wide + dy:wide + dy + x.shape[0], wide + dx:wide + dx + x.shape[1]]
    reach = np.zeros(x.shape, bool)
    todo = [(int(round((y0 - ys[0]) / GRID)), int(round((x0 - xs[0]) / GRID)))]
    open_ = ground & (clear > 36)
    while todo:
        n, m = todo.pop()
        if 0 <= n < x.shape[0] and 0 <= m < x.shape[1] and open_[n, m] and not reach[n, m]:
            reach[n, m] = True
            todo += [(n + 1, m), (n - 1, m), (n, m + 1), (n, m - 1)]
    return x, y, np.where(reach, clear, 0.0)


def places(way: str) -> list[tuple[float, float]]:
    file, x0, y0, floor, count, far, _ = WAYS[way]
    x, y, clear = free(way)
    away = np.hypot(x - x0, y - y0)
    good = (clear >= CLEAR) & (away <= far)
    if file == "hall.bin":
        good &= np.hypot(x, y + 365) > SEAT
    found = [(round(x0, 1), round(y0, 1))]
    while len(found) < count:
        for a, b in found[-1:]:
            good &= np.hypot(x - a, y - b) >= APART
        if not good.any():
            break
        n = np.unravel_index(np.argmin(np.where(good, away, np.inf)), x.shape)
        found.append((round(float(x[n]), 1), round(float(y[n]), 1)))
    return found


def written() -> dict[str, list[tuple[float, float, float]]]:
    text = TARGET.read_text(encoding="utf-8")
    return {name: [tuple(map(float, p)) for p in re.findall(r"\{x=([-\d.]+),y=([-\d.]+),z=([-\d.]+)\}", rows)]
            for name, rows in re.findall(r"^(\w+) = \{(.*)\},$", text, re.M)}


def main() -> None:
    lines = ["-- Made by _analysis/build_dispatch_arrivals.py from what is built there: where the players of a room",
             "-- come to by every way, in the part of the house itself. The first one is where one alone comes.", "return {"]
    for way, (_, _, _, floor, *_rest) in WAYS.items():
        found = places(way)
        print(way, len(found), "farthest", round(max(math.dist(p, found[0]) for p in found)))
        lines.append(f"{way} = {{" + ",".join(f"{{x={a:g},y={b:g},z={floor + BODY:g}}}" for a, b in found) + "},")
    TARGET.write_text("\n".join([*lines, "}", ""]), encoding="utf-8", newline="\n")


if __name__ == "__main__":
    sys.exit(main())
