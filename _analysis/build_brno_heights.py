"""How low one can stand in Brno, for landing.lua: who is deeper is in a pit of the ground.

    python _analysis/build_brno_heights.py        (needs numpy, takes about half a minute)

From the place of the arrival it goes over everything of kolize.lua that is flat enough to
walk on, by steps not higher than the game allows. Writes static/brno/vyska.lua: for every
cell of the ground the lowest such place in it and in the cells around it, so a slope or
stairs are never taken for a pit; "--" where nobody gets on foot.
Run it again whenever kolize.lua changes (test_brno_ground.py tells).
"""

import collections
import hashlib
import re
from pathlib import Path

try:
    import numpy as np
except ImportError:
    np = None       # the test wants only fingerprint()

SQUARE = Path(__file__).resolve().parents[1] / "src" / "bis_telemetry" / "static" / "brno"
CELL, STEP = 100, 25                # cm: of the table, of the search
LOW, HIGH = (-10000, -8000), (7200, 12400)
START = (-1900.0, 600.0, 148.9)     # mista.lua, prilet
UP, FLAT = 45.0, 0.71               # what the game lets one step up and how flat a floor has to be
SIGNS = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz+/"
BELOW = 1000                        # added to the heights, none is below zero then


def fingerprint() -> str:
    return hashlib.sha256((SQUARE / "kolize.lua").read_bytes()).hexdigest()[:16]


def floors(text):
    """What lies in every place of the search: column, row and height."""
    wide = (HIGH[0] - LOW[0]) // STEP
    found = collections.defaultdict(list)
    for points, corners in re.findall(r'jm="[^"]*",p=\{([^}]*)\},t=\{([^}]*)\}', text):
        p = np.array(points.split(","), float).reshape(-1, 3)
        for a, b, c in p[np.array(corners.split(","), int).reshape(-1, 3)]:
            normal = np.cross(b - a, c - a)
            if abs(normal[2]) < FLAT * np.linalg.norm(normal) or abs(normal[2]) < 1e-6:
                continue
            lo, hi = np.minimum(np.minimum(a, b), c)[:2], np.maximum(np.maximum(a, b), c)[:2]
            i = np.arange(max(0, np.ceil((lo[0] - LOW[0]) / STEP - 0.5)), min(wide - 1, np.floor((hi[0] - LOW[0]) / STEP - 0.5)) + 1)
            j = np.arange(max(0, np.ceil((lo[1] - LOW[1]) / STEP - 0.5)), min((HIGH[1] - LOW[1]) // STEP - 1, np.floor((hi[1] - LOW[1]) / STEP - 0.5)) + 1)
            if not len(i) or not len(j):
                continue
            i, j = (v.ravel() for v in np.meshgrid(i, j))
            x, y = LOW[0] + (i + 0.5) * STEP - a[0], LOW[1] + (j + 0.5) * STEP - a[1]
            e, f = b - a, c - a
            u, v = (x * f[1] - y * f[0]) / normal[2], (e[0] * y - e[1] * x) / normal[2]
            ok = (u >= -1e-6) & (v >= -1e-6) & (u + v <= 1 + 1e-6)
            for column, row, z in zip(i[ok].astype(int).tolist(), j[ok].astype(int).tolist(), (a[2] + u * e[2] + v * f[2])[ok].tolist()):
                found[column, row].append(z)
    return found


def reached(found):
    """Where one gets on foot, as (column, row): heights."""
    first = tuple(int((START[k] - LOW[k]) // STEP) for k in (0, 1))
    todo = collections.deque([(first, min(found[first], key=lambda z: abs(z - START[2])))])
    done = collections.defaultdict(set)
    done[first].add(todo[0][1])
    while todo:
        (i, j), z = todo.popleft()
        for near in ((i + 1, j), (i - 1, j), (i, j + 1), (i, j - 1)):
            for other in found.get(near, ()):
                if abs(other - z) <= UP and other not in done[near]:
                    done[near].add(other)
                    todo.append((near, other))
    return done


def table(done):
    lowest = {}
    for (i, j), heights in done.items():
        if heights:
            cell = i * STEP // CELL, j * STEP // CELL
            lowest[cell] = min(heights | {lowest.get(cell, 1e9)})
    return {(i, j): min(lowest.get((i + a, j + b), 1e9) for a in (-1, 0, 1) for b in (-1, 0, 1)) for i, j in lowest}


def main() -> None:
    cells = table(reached(floors((SQUARE / "kolize.lua").read_text(encoding="utf-8"))))
    lines = []
    for j in range((HIGH[1] - LOW[1]) // CELL):
        line = ""
        for i in range((HIGH[0] - LOW[0]) // CELL):
            code = int(np.floor(cells[i, j])) + BELOW if (i, j) in cells else None
            assert code is None or 0 <= code < 4096
            line += "--" if code is None else SIGNS[code >> 6] + SIGNS[code & 63]
        lines.append(f'"{line}"')
    head = f"-- Made by _analysis/build_brno_heights.py from {fingerprint()}.\n"
    body = f"return {{x={LOW[0]},y={LOW[1]},cell={CELL},below={BELOW},signs=\"{SIGNS}\",rows={{\n" + ",\n".join(lines) + "}}\n"
    (SQUARE / "vyska.lua").write_text(head + body, encoding="utf-8", newline="\n")
    print(len(cells), "cells, heights", min(cells.values()), max(cells.values()))


if __name__ == "__main__":
    main()
