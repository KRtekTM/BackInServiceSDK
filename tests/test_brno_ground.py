"""What one walks on in Brno is not seen, so it must lie where the paving is seen."""

import importlib.util
import re
import struct
from collections import defaultdict
from pathlib import Path

from bis_telemetry import brno

PAVED = {"dlazba", "dlazba_s", "pas", "kostka", "pasaz_podlaha"}
CELL = 100


def walked(text: str) -> list[tuple]:
    """The triangles of the ground, cm from the middle of the square."""
    points, corners = re.search(r'jm="zem",p=\{([^}]*)\},t=\{([^}]*)\}', text).groups()
    values, order = [float(v) for v in points.split(",")], [int(v) for v in corners.split(",")]
    spots = list(zip(values[::3], values[1::3], values[2::3]))
    return [tuple(spots[n] for n in order[at:at + 3]) for at in range(0, len(order), 3)]


def paved(folder: Path) -> list[tuple]:
    found = []
    for file in folder.glob("*.bin"):
        data, at = file.read_bytes(), 0
        while at < len(data):
            start = at + 1 + data[at]
            name = data[at + 1:start].decode()
            count, corners = struct.unpack_from("<II", data, start)
            ends = start + 24 + count * 16
            if name in PAVED:
                spots = [tuple(int.from_bytes(data[p + k:p + k + 3], "little", signed=True) / 10 for k in (0, 3, 6))
                         for p in range(start + 24, ends, 16)]
                order = struct.unpack_from(f"<{corners}H", data, ends)
                found += [tuple(spots[n] for n in order[n3:n3 + 3]) for n3 in range(0, corners, 3)]
            at = ends + corners * 2
    return found


def turn(one) -> float:
    (ax, ay, _), (bx, by, _), (cx, cy, _) = one
    return (bx - ax) * (cy - ay) - (cx - ax) * (by - ay)


class Heights:
    def __init__(self, triangles) -> None:
        self.cells = defaultdict(list)
        for one in triangles:
            if abs(turn(one)) < 1e-6:
                continue
            xs, ys = [c[0] for c in one], [c[1] for c in one]
            if max(xs) < -10000 or min(xs) > 7200 or max(ys) < -8000 or min(ys) > 12400:
                continue        # the hills far away
            for i in range(int(max(min(xs), -10000) // CELL), int(min(max(xs), 7200) // CELL) + 1):
                for j in range(int(max(min(ys), -8000) // CELL), int(min(max(ys), 12400) // CELL) + 1):
                    self.cells[i, j].append(one)

    def at(self, x: float, y: float) -> list[float]:
        found = []
        for one in self.cells.get((int(x // CELL), int(y // CELL)), ()):
            (ax, ay, az), (bx, by, bz), (cx, cy, cz) = one
            whole = turn(one)
            u = ((x - ax) * (cy - ay) - (cx - ax) * (y - ay)) / whole
            v = ((bx - ax) * (y - ay) - (x - ax) * (by - ay)) / whole
            if u >= -1e-6 and v >= -1e-6 and u + v <= 1 + 1e-6:
                found.append(az + u * (bz - az) + v * (cz - az))
        return found


def pits(ground: Heights, seen: Heights, xs: range, ys: range, most: float) -> list[tuple]:
    """Places where paving is seen and nothing to stand on is near its height."""
    found = []
    for x in xs:
        for y in ys:
            heights = seen.at(x + 0.3, y + 0.3)
            if heights and not any(abs(a - b) <= most for a in ground.at(x + 0.3, y + 0.3) for b in heights):
                found.append((x, y))
    return found


def test_ground_lies_under_the_paving() -> None:
    triangles = walked((brno.SQUARE_DIR / "kolize.lua").read_text(encoding="utf-8"))
    ground = Heights(triangles)
    assert not [one for one in triangles if turn(one) > 1], "all of it has to face the same way"
    for folder in (brno.SQUARE_DIR, brno.SQUARE_DIR / "lehce"):
        seen = Heights(paved(folder))
        mouth = range(-6800, -6140, 20), range(-900, 20, 20)     # behind y 20 is the wall of the house
        assert sum(bool(seen.at(x + 0.3, y + 0.3)) for x in mouth[0] for y in mouth[1]) > 500, folder.name
        assert not pits(ground, seen, *mouth, 5), f"{folder.name}: a pit before the passage"


def test_heights_belong_to_the_ground() -> None:
    """Below them ghost_landing.lua takes the player for one who is in a pit and puts him back."""
    path = Path(__file__).resolve().parents[1] / "_analysis" / "build_brno_heights.py"
    spec = importlib.util.spec_from_file_location("build_brno_heights", path)
    build = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(build)
    text = (brno.SQUARE_DIR / "vyska.lua").read_text(encoding="utf-8")
    assert build.fingerprint() in text.split("\n", 1)[0], "the ground has changed, run _analysis/build_brno_heights.py"
    rows = re.findall(r'^(?:return .*)?"([^"]{100,})"', text, re.M)
    assert len(rows) == (build.HIGH[1] - build.LOW[1]) // build.CELL
    seen = Heights(paved(brno.SQUARE_DIR))
    known = 0
    for x in range(build.LOW[0], build.HIGH[0], 100):
        for y in range(build.LOW[1], build.HIGH[1], 100):
            place = (x - build.LOW[0]) // build.CELL * 2
            code = rows[(y - build.LOW[1]) // build.CELL][place:place + 2]
            if code == "--":
                continue
            level = build.SIGNS.index(code[0]) * 64 + build.SIGNS.index(code[1]) - build.BELOW
            for z in seen.at(x + 40.3, y + 40.3):
                known += 1
                assert z > level - 20, f"who stands on the paving at {x}, {y} would be taken for one in a pit"
    assert known > 10000
