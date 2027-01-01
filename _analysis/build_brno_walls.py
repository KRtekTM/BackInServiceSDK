"""Where in Brno the plain decal of a painting is not seen, for brno_wall.lua.

    python _analysis/build_brno_walls.py        (needs numpy, takes about two minutes)
    python _analysis/build_brno_walls.py --near x y cm      after a change in one place only

The places are drawn by chance, so another wall anywhere moves all of them a little. With --near
only what lies so near to x, y is written anew and the rest of malby.lua stays as it was.

What stops the player are plain walls (kolize.lua), what he sees are the pieces. From every
place one can stand at, the walls in reach of the marker and the can are tried: what is seen
behind them, how deep and of what material. Writes static/brno/malby.lua:
  skla    triangles that shine by themselves or are of glass, where no decal is seen,
  hloubky places where what is seen lies deeper than the decal reaches: x, y, z, normal, depth,
  prazdno places with nothing to see behind them: x, y, z, normal, 1 for the marker + 2 for the can,
          and 0 for those next to them where something is. The nearest one decides, see wall.empty().
Both variants of the square give one table, so that nobody is punished for what another one
does not see: a place is empty when it is so in at least one of them.
Run it again whenever kolize.lua, the pieces or materialy.lua change (test_brno_walls.py tells).
"""

import collections
import hashlib
import re
import struct
import sys
import time
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

try:
    import numpy as np
except ImportError:
    np = None       # the test wants only fingerprint()

SQUARE = Path(__file__).resolve().parents[1] / "src" / "bis_telemetry" / "static" / "brno"
CELL, STEP = 50.0, 80.0             # cm
START = (-1900.0, 600.0, 148.9)     # mista.lua, prilet
REACH, DEEP = 30.0, 200.0           # how deep the decal of ghost_graffiti.lua reaches, and how deep it may be moved
AROUND = 240.0
EYES, ARM = 165.0, 345.0            # how high the eyes are and how far the can reaches, see REACH_CM in ghost_spray.lua
BEFORE = 14.0
# Half the width and height of a usual tag and graffiti, and how many rays go through them.
TAG, SPRAY = (30, 12, 8, 5), (80, 35, 10, 6)
SOMETHING = 0.05                    # less than this part of it on the edge of something is nothing
WORKERS = 4
GRID, SPARSE, NEXT = 25, 50, 60     # cm between the places, inside of empty walls, and around them
# Single bulbs, hairs and the like: nobody can read a letter on them.
TINY = re.compile(r"zarovk|svetylko|hadice|led_|cocka|chlup|girlanda|nb_tecka")


class Mesh:
    def __init__(self, points, triangles, section, names):
        self.a = points[triangles[:, 0]]
        self.e1, self.e2 = points[triangles[:, 1]] - self.a, points[triangles[:, 2]] - self.a
        normal = np.cross(self.e1, self.e2)
        size = np.linalg.norm(normal, axis=1)
        ok = size > 1e-6
        self.a, self.e1, self.e2, self.section, self.names = self.a[ok], self.e1[ok], self.e2[ok], section[ok], names
        # The front of a triangle of the game is on the other side than this.
        self.n, self.area = normal[ok] / size[ok][:, None], size[ok] / 2
        corners = np.stack([self.a, self.a + self.e1, self.a + self.e2])
        self.lo, self.hi = corners.min(0), corners.max(0)

    def index(self):
        """Cells of the plan and the triangles above them."""
        first, last = (np.floor(side[:, :2] / CELL).astype(np.int64) for side in (self.lo, self.hi))
        wide = last - first + 1
        count = wide.prod(1)
        of = np.repeat(np.arange(len(count)), count)
        nth = np.arange(count.sum()) - np.repeat(np.cumsum(count) - count, count)
        x, y = first[of, 0] + nth // wide[of, 1], first[of, 1] + nth % wide[of, 1]
        middle = np.stack([x + .5, y + .5], 1) * CELL - self.a[of, :2]
        # An upright wall goes only through the cells along it.
        keep = (np.abs((middle * self.n[of, :2]).sum(1)) < CELL) | (np.hypot(*self.n[of, :2].T) < .999)
        key = (x[keep] + 100000) * 1000000 + y[keep] + 100000
        order = np.argsort(key, kind="stable")
        self.keys, self.of = key[order], of[keep][order]
        return self

    def cells(self, x, y):
        key = (np.asarray(x) + 100000) * 1000000 + np.asarray(y) + 100000
        a, b = np.searchsorted(self.keys, key), np.searchsorted(self.keys, key, "right")
        found = [self.of[i:j] for i, j in zip(a, b) if j > i]
        return np.unique(np.concatenate(found)) if found else np.zeros(0, int)

    def through(self, p, n, right, down, spots):
        """How deep behind the wall at p the first thing seen is for each spot (right, down) of a picture."""
        # At first everything that touches the box behind the picture.
        far = np.abs(spots).max(0)
        side = np.abs(right) * far[0] + np.abs(down) * far[1]
        lo, hi = np.minimum(p + n * BEFORE, p - n * DEEP) - side, np.maximum(p + n * BEFORE, p - n * DEEP) + side
        x, y = np.meshgrid(*(np.arange(int(lo[k] // CELL), int(hi[k] // CELL) + 1) for k in (0, 1)))
        c = self.cells(x.ravel(), y.ravel())
        c = c[(self.lo[c] <= hi).all(1) & (self.hi[c] >= lo).all(1)]
        c = c[self.n[c] @ n < -.05]
        depth = np.full(len(spots), np.inf)
        if not len(c):
            return depth
        a, e1, e2 = self.a[c] - p, self.e1[c], self.e2[c]
        ax, ay, bx, by, cx, cy = a @ right, a @ down, e1 @ right, e1 @ down, e2 @ right, e2 @ down
        with np.errstate(all="ignore"):
            f = 1 / (bx * cy - by * cx)
            sx, sy = spots[:, :1] - ax, spots[:, 1:] - ay
            u, v = (sx * cy - sy * cx) * f, (sy * bx - sx * by) * f
            d = -(a @ n + u * (e1 @ n) + v * (e2 @ n))
            hit = (u >= -1e-6) & (v >= -1e-6) & (u + v <= 1 + 1e-6) & (d >= -BEFORE)
        return np.where(hit, d, np.inf).min(1)

    def ray(self, start, end):
        """Everything between two points: how far (0 to 1) and which triangle."""
        start, way = np.asarray(start, float), np.subtract(end, start)
        steps = np.linspace(0, 1, max(2, int(np.hypot(*way[:2]) / 10) + 2))[:, None]
        x, y = np.unique(np.floor((start + way * steps)[:, :2] / CELL).astype(np.int64), axis=0).T
        c = self.cells(x, y)
        if not len(c):
            return []
        e1, e2 = self.e1[c], self.e2[c]
        h = np.cross(way, e2)
        a = (e1 * h).sum(1)
        with np.errstate(all="ignore"):
            f, s = 1 / a, start - self.a[c]
            u, q = f * (s * h).sum(1), np.cross(s, e1)
            v, t = f * (q @ way), f * (e2 * q).sum(1)
            hit = (np.abs(a) > 1e-9) & (u >= -1e-6) & (v >= -1e-6) & (u + v <= 1 + 1e-6) & (t >= 0) & (t <= 1)
        return sorted(zip(t[hit].tolist(), c[hit].tolist()))


def joined(parts):
    points, triangles, section, names, count = [], [], [], [], 0
    for name, p, t in parts:
        points.append(p)
        triangles.append(t + count)
        section.append(np.full(len(t), len(names)))
        names.append(name)
        count += len(p)
    return Mesh(np.concatenate(points), np.concatenate(triangles), np.concatenate(section), names)


def solid():
    text = (SQUARE / "kolize.lua").read_text(encoding="utf-8")
    return joined((name, np.array(p.split(","), float).reshape(-1, 3), np.array(t.split(","), int).reshape(-1, 3))
                  for name, p, t in re.findall(r'jm="([^"]*)",p=\{([^}]*)\},t=\{([^}]*)\}', text)).index()


def seen(folder=SQUARE):
    def parts():
        for piece in re.findall(r'"([^"]+)"', (folder / "dily.lua").read_text(encoding="utf-8")):
            if piece == "kolize" or piece.startswith("stin_"):
                continue
            data, at = (folder / f"{piece}.bin").read_bytes(), 0
            while at < len(data):
                start = at + 1 + data[at]
                name = data[at + 1:start].decode()
                count, corners = struct.unpack_from("<II", data, start)
                raw = np.frombuffer(data, np.uint8, count * 16, start + 24).reshape(-1, 16)[:, :9].reshape(-1, 3, 3).astype(np.int32)
                raw = raw[..., 0] | raw[..., 1] << 8 | raw[..., 2] << 16
                at = start + 24 + count * 16
                yield name, np.where(raw >= 1 << 23, raw - (1 << 24), raw) / 10, np.frombuffer(data, "<u2", corners, at).reshape(-1, 3).astype(int)
                at += corners * 2
    return joined(parts())


def without_decals():
    """The looks that are not a lit solid surface by day and by night."""
    found = set()
    for name, rest in re.findall(r'\["([^"]+)"\]=(\{.*)', (SQUARE / "materialy.lua").read_text(encoding="utf-8")):
        if re.search(r'"(sviti|sklo)",\{', rest) and not TINY.search(name):
            found.add(name)
    return found


def fingerprint():
    """Of all that malby.lua was made from."""
    names = re.findall(r'"([^"]+)"', (SQUARE / "dily.lua").read_text(encoding="utf-8"))
    total = hashlib.sha256("\n".join(sorted(without_decals())).encode())
    for name in names:
        total.update((SQUARE / f"{name}.lua").read_bytes().replace(b"\r", b"") if name == "kolize" else (SQUARE / f"{name}.bin").read_bytes())
    return total.hexdigest()[:16]


def walk(walls):
    """The places one can stand at, from the arrival on."""
    def ground(x, y, z):
        hits = walls.ray((x, y, z + 90), (x, y, z - 150))
        return z + 90 - 240 * hits[0][0] if hits else None
    known, open_ = {(0, 0): ground(*START)}, collections.deque([(0, 0)])
    while open_:
        i, j = open_.popleft()
        x, y, z = START[0] + i * STEP, START[1] + j * STEP, known[i, j]
        for di, dj in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            if (i + di, j + dj) in known:
                continue
            a, b = x + di * STEP, y + dj * STEP
            floor = ground(a, b, z)
            if floor is not None and abs(floor - z) <= 45 and not any(walls.ray((x, y, z + h), (a, b, floor + h)) for h in (60, 130)):
                known[i + di, j + dj] = floor
                open_.append((i + di, j + dj))
    return np.array([(START[0] + i * STEP, START[1] + j * STEP, z) for (i, j), z in known.items()])


def candidates(walls, places, per_cm2=250, seed=7):
    """Both sides of random points of the walls near enough to somebody, about GRID from each other."""
    random = np.random.default_rng(seed)
    lo, hi = places.min(0) - ARM, places.max(0) + ARM
    wanted = np.nonzero((np.abs(walls.n[:, 2]) < .8) & (walls.lo[:, :2] < hi[:2]).all(1) & (walls.hi[:, :2] > lo[:2]).all(1)
                        & (walls.section != walls.names.index("zem")))[0]
    area = walls.area[wanted]
    chosen = random.choice(wanted, int(area.sum() / per_cm2), p=area / area.sum())
    u, v = random.random(len(chosen)), random.random(len(chosen))
    over = u + v > 1
    u[over], v[over] = 1 - u[over], 1 - v[over]
    points = walls.a[chosen] + walls.e1[chosen] * u[:, None] + walls.e2[chosen] * v[:, None]
    floors = {}
    for x, y, z in places:
        for a in range(-5, 6):
            for b in range(-5, 6):
                key = int((x - START[0]) // STEP) + a, int((y - START[1]) // STEP) + b
                low, high = floors.get(key, (z, z))
                floors[key] = min(low, z), max(high, z)
    keys = np.stack([(points[:, 0] - START[0]) // STEP, (points[:, 1] - START[1]) // STEP], 1).astype(int).tolist()
    bounds = np.array([floors.get(tuple(key), (np.inf, -np.inf)) for key in keys])
    ok = (points[:, 2] > bounds[:, 0] - 20) & (points[:, 2] < bounds[:, 1] + EYES + ARM)
    points, chosen = points[ok], chosen[ok]
    points, chosen = np.concatenate([points, points]), np.concatenate([chosen, chosen])
    normals = walls.n[chosen]
    normals[len(normals) // 2:] *= -1
    _, first = np.unique(np.concatenate([points // GRID, normals.round()], 1).astype(int), axis=0, return_index=True)
    first.sort()
    return points[first], normals[first]


def reachable(job):
    """Which of them somebody can write on, with nothing solid between."""
    P, N, places = job
    walls, cells, out = solid(), collections.defaultdict(list), []
    for k, (x, y, _) in enumerate(places):
        cells[int(x // ARM), int(y // ARM)].append(k)
    for p, n in zip(P, N):
        near = [k for a in (-1, 0, 1) for b in (-1, 0, 1) for k in cells.get((int(p[0] // ARM) + a, int(p[1] // ARM) + b), ())]
        eyes = places[near] + (0, 0, EYES) if near else places[:0]
        eyes = eyes[(((eyes - p) ** 2).sum(1) < ARM ** 2) & (eyes[:, 2] - EYES < p[2] + 20) & ((eyes - p)[:, :2] @ n[:2] > 15)]
        order = np.argsort(-((eyes - p)[:, :2] @ n[:2]))
        out.append(any(not any(t < .99 for t, _ in walls.ray(eyes[o], p))
                       for o in {*order[:2].tolist(), *order[len(order) // 2:][:2].tolist(), *order[-2:].tolist()}))
    return np.array(out)


def trimmed(mesh, P):
    low = (mesh.lo[:, 2] < P[:, 2].max() + 300) & (mesh.lo[:, :2] < P[:, :2].max(0) + 500).all(1) & (mesh.hi[:, :2] > P[:, :2].min(0) - 500).all(1)
    for name in ("a", "e1", "e2", "section", "n", "area", "lo", "hi"):
        setattr(mesh, name, getattr(mesh, name)[low])
    return mesh


def spots_of(half, height, across, down):
    x, y = np.meshgrid((np.arange(across) + .5) / across * 2 - 1, (np.arange(down) + .5) / down * 2 - 1)
    return np.stack([x.ravel() * half, y.ravel() * height], 1)


def looked_at(job):
    """For every place: how much of a tag and of a graffiti would be seen, and how deep."""
    folder, P, N = job
    mesh = trimmed(seen(folder), P).index()
    tag, spray = spots_of(*TAG), spots_of(*SPRAY)
    rays, out = np.concatenate([[(0, 0)], tag, spray]), []
    for p, n in zip(P, N):
        right = np.array([n[1], -n[0], 0]) / np.hypot(n[0], n[1])
        depth = mesh.through(p, n, right, np.cross(n, right), rays)
        there = depth <= DEEP
        deep = depth[0] if there[0] else max(depth[there], default=0)
        out.append((deep, there[1:len(tag) + 1].mean(), there[len(tag) + 1:].mean()))
    return np.array(out)


def blank(P, N, flags):
    """The empty places, fewer of them inside of an empty wall, and what is next to them."""
    cells = collections.defaultdict(list)
    for k, key in enumerate((P // NEXT).astype(int).tolist()):
        cells[tuple(key)].append(k)
    kept, taken, border = set(), set(), set()
    for k in np.nonzero(flags)[0].tolist():
        x, y, z = (P[k] // NEXT).astype(int).tolist()
        near = np.array([i for a in (-1, 0, 1) for b in (-1, 0, 1) for c in (-1, 0, 1) for i in cells.get((x + a, y + b, z + c), ())])
        near = near[(np.linalg.norm(P[near] - P[k], axis=1) < NEXT) & (N[near] @ N[k] > .9)]
        if (flags[near] == flags[k]).all():
            key = (*(P[k] // SPARSE).astype(int).tolist(), *N[k].round().astype(int).tolist())
            if key not in taken:
                taken.add(key)
                kept.add(k)
        else:
            border.update(near.tolist())
    return sorted(kept | border)


def beside(line, near):
    """Whether one line of malby.lua, a place or a triangle, is not near the change."""
    v = [float(value) for value in line.strip("{},").split(",")]
    x, y = (sum(v[0::3]) / 3, sum(v[1::3]) / 3) if len(v) == 9 else v[:2]
    return np.hypot(x - near[0], y - near[1]) > near[2]


def kept(text, near):
    """The three lists of an older malby.lua without what is near the change."""
    lists = [[]]
    for line in text.splitlines()[2:]:
        if line.startswith("{"):
            lists[-1].append(line.rstrip(","))
        else:
            lists.append([])
    return [[line for line in part if beside(line, near)] for part in lists[:3]]


def main():
    near = [float(value) for value in sys.argv[2:5]] if sys.argv[1:2] == ["--near"] else None
    began = time.time()
    walls = solid()
    places = walk(walls)
    P, N = candidates(walls, places)
    print(f"{len(places)} places, {len(P)} candidates, {time.time() - began:.0f} s", flush=True)
    with ProcessPoolExecutor(WORKERS) as pool:
        ok = np.empty(len(P), bool)
        for k, one in enumerate(pool.map(reachable, [(P[k::WORKERS], N[k::WORKERS], places) for k in range(WORKERS)])):
            ok[k::WORKERS] = one
        P, N = P[ok], N[ok]
        print(f"{len(P)} spots, {time.time() - began:.0f} s", flush=True)
        full, light = np.empty((len(P), 3)), np.empty((len(P), 3))
        jobs = [(folder, P[k::2], N[k::2]) for folder in (SQUARE, SQUARE / "lehce") for k in (0, 1)]
        for n, one in enumerate(pool.map(looked_at, jobs)):
            (full, light)[n // 2][n % 2::2] = one
    if len(sys.argv) > 1 and not near:       # to look at the numbers
        np.savez(sys.argv[1], P=P, N=N, full=full, light=light)
    seen_part = np.minimum(full, light)[:, 1:]
    flags = (seen_part[:, 0] < SOMETHING) + 2 * (seen_part[:, 1] < SOMETHING)
    empty = [(*P[k].round().astype(int), *N[k].round(2), flags[k]) for k in blank(P, N, flags)]
    depth = np.maximum(full[:, 0], light[:, 0])
    deep = [(*P[k].round().astype(int), *N[k].round(2), round(depth[k])) for k in np.nonzero((depth > REACH - 2) & (flags < 3))[0]]

    pieces = seen()
    bad = np.isin(pieces.section, [i for i, name in enumerate(pieces.names) if name in without_decals()])
    cells = collections.defaultdict(list)
    for k, p in enumerate(P):
        cells[int(p[0] // AROUND), int(p[1] // AROUND)].append(k)
    glass = []
    for i in np.nonzero(bad & (np.abs(pieces.n[:, 2]) < .8) & (pieces.area > 1))[0]:
        x0, y0, x1, y1 = (int(value // AROUND) for value in (*pieces.lo[i, :2], *pieces.hi[i, :2]))
        near = [k for x in range(x0 - 1, x1 + 2) for y in range(y0 - 1, y1 + 2) for k in cells.get((x, y), ())]
        if not near:
            continue
        q = P[near]
        box = (q > pieces.lo[i] - (DEEP, DEEP, 40)).all(1) & (q < pieces.hi[i] + (DEEP, DEEP, 40)).all(1)
        # Seen by somebody who writes there, and not from its side.
        if (box & (-(N[near] @ pieces.n[i]) > .3)).any():
            glass.append(np.stack([pieces.a[i], pieces.a[i] + pieces.e1[i], pieces.a[i] + pieces.e2[i]]).round(1).ravel())

    old = kept((SQUARE / "malby.lua").read_text(encoding="utf-8"), near) if near else [[], [], []]
    lists = []
    for before, items in zip(old, (glass, deep, empty)):
        lines = ["{" + ",".join(f"{value:g}" for value in item) + "}" for item in items]
        lists.append(",\n".join(before + [line for line in lines if not (near and beside(line, near))]))
    (SQUARE / "malby.lua").write_text("-- Made by _analysis/build_brno_walls.py from {}.\nreturn {{skla={{\n{}\n}},hloubky={{\n{}\n}},prazdno={{\n{}\n}}}}\n".format(fingerprint(), *lists),
                                      encoding="utf-8", newline="\n")
    print(f"{len(glass)} triangles, {len(deep)} deep, {len(empty)} empty or next to it, {time.time() - began:.0f} s")


if __name__ == "__main__":
    sys.exit(main())
