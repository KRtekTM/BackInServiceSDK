"""Where the players of one room come to Brno, for brno_arrival.lua.

    python _analysis/build_brno_arrivals.py        (needs numpy, takes about half a minute)

The first place is the one of mista.lua, where a player alone always came. The others lie in rows
around it, all look the same way, and each of them is tried against the collisions and against what
is seen in both variants of the square, see check(). Writes brno_arrival_places.lua.
Run it again whenever the square or the ways of its people change (test_brno_arrival.py tells).
"""

import math
import re
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
import build_brno_walls as walls  # noqa: E402

SCRIPTS = walls.SQUARE.parents[3] / "ue4ss" / "BisGhost" / "Scripts"
TARGET = SCRIPTS / "brno_arrival_places.lua"
COUNT = 35                      # the most players a room can have
ROW, NEXT = 130.0, 130.0        # cm between the rows and in them
APART = 100.0
CLEAR = 85.0                    # 50 cm from everything, and the player himself is 35 cm wide to a side
PEOPLE = 100.0                  # from who stands there or walks by
FARTHEST = 1200.0               # from the first place; the nearest rail is 15.8 m from it, so nobody comes to the track
LOW, HIGH = 25.0, 210.0         # above the floor: what is in the way of a player
PORTAL = 330.0                  # from the middle of the mushroom of "Brno teleportem", people stand at it, too
SINK = 4.0                      # how much the seen paving may differ from the floor he stands on


def rows(text):
    return [tuple(map(float, row)) for row in re.findall(r"\{x=([-\d.]+),y=([-\d.]+),z=([-\d.]+),yaw=([-\d.]+)\}", text)]


def written():
    return rows(TARGET.read_text(encoding="utf-8"))


def first():
    text = (walls.SQUARE / "mista.lua").read_text(encoding="utf-8")
    return tuple(map(float, re.search(r"prilet=\{point=\{x=([-\d.]+),y=([-\d.]+),z=([-\d.]+)\},yaw=([-\d.]+)\}", text).groups()))


def mushroom():
    text = (walls.SQUARE / "hrib" / "mista.lua").read_text(encoding="utf-8")
    return tuple(map(float, re.search(r"portal=\{center=\{x=([-\d.]+),y=([-\d.]+)", text).groups()))


def people():
    """Everybody of the square: who walks as points of his way, who stands as one."""
    text = (SCRIPTS / "brno_routes.lua").read_text(encoding="utf-8")
    found = []
    for way in re.findall(r"p=\{([^}]*)\}", text):
        p = np.array(way.split(","), float).reshape(-1, 3)[:, :2]
        for part in (0, .25, .5, .75):
            found.append(p + (np.roll(p, -1, 0) - p) * part)
    for kind in ("listeners", "shoppers"):
        found.append(np.array(re.search(kind + r" = \{([^}]*)\}", text)[1].split(","), float).reshape(-1, 4)[:, :2])
    crew = (SCRIPTS / "brno_crew_places.lua").read_text(encoding="utf-8")
    found.append(np.array(re.findall(r"\{x=([-\d.]+),y=([-\d.]+)", crew), float))
    found.append(np.array(re.findall(r"\{([-\d.]+),([-\d.]+),[-\d.]+\}", crew.split("bins =")[1]), float))
    act = (SCRIPTS / "brno_act_plan.lua").read_text(encoding="utf-8")
    for way in re.findall(r"p = \{([^}]*)\}", act):
        found.append(np.array(way.strip(", \n").split(","), float).reshape(-1, 3)[:, :2])
    return np.concatenate(found)


def between(corners, low, high):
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


def flat_distance(x, y, corners):
    best, inside = math.inf, [False, False]
    for a, b in zip(corners, corners[1:] + corners[:1]):
        ax, ay, bx, by = a[0] - x, a[1] - y, b[0] - x, b[1] - y
        wx, wy = bx - ax, by - ay
        size = wx * wx + wy * wy
        t = max(0, min(1, -(ax * wx + ay * wy) / size)) if size else 0
        best = min(best, math.hypot(ax + t * wx, ay + t * wy))
        inside[int(ax * by - ay * bx > 0)] = True
    return best if all(inside) else 0.0


def nearest(mesh, x, y, low, high, reach):
    """How far the nearest thing between two heights is, ``reach`` when nothing is so near."""
    ok = (mesh.lo[:, 0] < x + reach) & (mesh.hi[:, 0] > x - reach) & (mesh.lo[:, 1] < y + reach) & (mesh.hi[:, 1] > y - reach)
    ok &= (mesh.lo[:, 2] < high) & (mesh.hi[:, 2] > low)
    best = reach
    for n in np.nonzero(ok)[0]:
        part = between([mesh.a[n], mesh.a[n] + mesh.e1[n], mesh.a[n] + mesh.e2[n]], low, high)
        if part:
            best = min(best, flat_distance(x, y, part))
    return best


def around(mesh, x, y, reach=2500.0):
    """Only what is near the first place, the whole square takes minutes."""
    ok = (mesh.lo[:, 0] < x + reach) & (mesh.hi[:, 0] > x - reach) & (mesh.lo[:, 1] < y + reach) & (mesh.hi[:, 1] > y - reach)
    ok &= mesh.lo[:, 2] < 1000
    for name in ("a", "e1", "e2", "n", "area", "lo", "hi", "section"):
        setattr(mesh, name, getattr(mesh, name)[ok])
    return mesh.index()


class Square:
    def __init__(self):
        x, y = first()[:2]
        self.solid = around(walls.solid(), x, y)
        self.seen = {"full": around(walls.seen(), x, y), "light": around(walls.seen(walls.SQUARE / "lehce"), x, y)}
        self.people, self.start, self.portal = people(), first(), mushroom()
        self.lift = self.start[2] - self.floor(self.start[0], self.start[1], self.start[2])

    def floor(self, x, y, z, mesh=None):
        hits = (mesh or self.solid).ray((x, y, z + 20), (x, y, z - 250))
        return z + 20 - 270 * hits[0][0] if hits else None

    def way(self, x, y):
        """Nothing solid between here and the first place, no edge and no hole."""
        sx, sy = self.start[:2]
        steps = max(1, math.ceil(math.hypot(x - sx, y - sy) / 20))
        last = self.floor(*self.start[:3])
        for n in range(1, steps + 1):
            a, b = sx + (x - sx) * n / steps, sy + (y - sy) * n / steps
            floor = self.floor(a, b, last + self.lift)
            if floor is None or abs(floor - last) > 20:
                return False
            last = floor
        low = self.floor(*self.start[:3])
        return not any(self.solid.ray((sx, sy, low + h), (x, y, last + h)) for h in (50, 100, 150))

    def check(self, x, y):
        """What is wrong with a place, empty when nothing is, and its floor."""
        wrong, floor = [], self.floor(x, y, self.start[2])
        if floor is None:
            return ["no floor"], None
        ring = [self.floor(x + a, y + b, floor + self.lift) for a, b in ((35, 0), (-35, 0), (0, 35), (0, -35), (200, 0), (-200, 0), (0, 200), (0, -200))]
        if any(z is None for z in ring) or max(abs(z - floor) for z in ring[:4]) > 12:
            wrong.append("no even floor around")
        if nearest(self.solid, x, y, floor + LOW, floor + HIGH, CLEAR) < CLEAR:
            wrong.append("a wall")
        for name, mesh in self.seen.items():
            paving = self.floor(x, y, floor + self.lift, mesh)
            if paving is None or abs(paving - floor) > SINK:
                wrong.append(f"{name}: the paving is elsewhere")
            if nearest(mesh, x, y, floor + LOW, floor + HIGH, CLEAR) < CLEAR:
                wrong.append(f"{name}: something stands there")
        if np.hypot(self.people[:, 0] - x, self.people[:, 1] - y).min() < PEOPLE:
            wrong.append("people")
        if math.dist((x, y), self.start[:2]) > FARTHEST:
            wrong.append("too near to the rails")
        if math.dist((x, y), self.portal) < PORTAL:
            wrong.append("the mushroom")
        if not self.way(x, y):
            wrong.append("no way to the first place")
        return wrong, floor


def main() -> None:
    square = Square()
    x, y, z, yaw = square.start
    print("the first place:", square.check(x, y), "lift", round(square.lift, 1), "people", round(np.hypot(square.people[:, 0] - x, square.people[:, 1] - y).min()))
    r, spots = math.radians(yaw), []
    for row in range(-12, 13):
        for column in range(-12, 13):
            ahead, aside = row * ROW, (column + (row % 2) / 2) * NEXT
            if (row, column) != (0, 0):
                spots.append((math.hypot(ahead, aside), x + ahead * math.cos(r) - aside * math.sin(r), y + ahead * math.sin(r) + aside * math.cos(r)))
    lines, why = [square.start], {}
    for _, a, b in sorted(spots):
        a, b = round(a, 1), round(b, 1)
        wrong, floor = square.check(a, b)
        for what in wrong:
            why[what] = why.get(what, 0) + 1
        if not wrong:
            lines.append((a, b, round(floor + square.lift, 1), yaw))
        if len(lines) == COUNT:
            break
    print(len(lines), "places, the farthest", round(max(math.dist(p[:2], (x, y)) for p in lines)), "cm away, left out:", why)
    assert len(lines) == COUNT
    text = "-- Made by _analysis/build_brno_arrivals.py from the collisions and pieces of the square: where the\n" \
           "-- players of a room come to it. The first one is ``prilet`` of mista.lua.\nreturn {\n"
    TARGET.write_text(text + "".join(f"{{x={p[0]},y={p[1]},z={p[2]},yaw={p[3]}}},\n" for p in lines) + "}\n", encoding="utf-8", newline="\n")


if __name__ == "__main__":
    main()
