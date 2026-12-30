"""What brno_wall.lua knows of the square, see _analysis/build_brno_walls.py."""

import importlib.util
import math
import re
import struct
from pathlib import Path

from bis_telemetry import brno

ROOT = Path(__file__).resolve().parents[1]


def test_walls_for_paintings_fit_the_square() -> None:
    spec = importlib.util.spec_from_file_location("build_brno_walls", ROOT / "_analysis" / "build_brno_walls.py")
    build = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(build)
    first = (brno.SQUARE_DIR / "malby.lua").read_text(encoding="utf-8").split("\n", 1)[0]
    assert build.fingerprint() in first, "the square has changed, run _analysis/build_brno_walls.py"
    assert "interiery" in build.without_decals() and "zast_sklo" in build.without_decals() and "plna" not in build.without_decals()


def panes(folder: Path) -> set[tuple[float, ...]]:
    """Corners of the shop windows around the place in the street with the umbrellas."""
    found = set()
    for file in folder.glob("*.bin"):
        data, at = file.read_bytes(), 0
        while at < len(data):
            start = at + 1 + data[at]
            count, corners = struct.unpack_from("<II", data, start)
            if data[at + 1:start] == b"interiery":
                for point in range(start + 24, start + 24 + count * 16, 16):
                    spot = tuple(int.from_bytes(data[point + n:point + n + 3], "little", signed=True) / 10 for n in (0, 3, 6))
                    if math.dist(spot, (-6979, -3945, 279)) < 600:
                        found.add(spot)
            at = start + 24 + count * 16 + corners * 2
    return found


def test_light_variant_has_the_same_shop_windows() -> None:
    full = panes(brno.SQUARE_DIR)
    assert full and full == panes(brno.SQUARE_DIR / "lehce")
    rows = re.findall(r"^\{([-\d.,]+)\}", (brno.SQUARE_DIR / "malby.lua").read_text(encoding="utf-8"), re.M)
    known = {tuple(map(float, row.split(",")[n:n + 3])) for row in rows if row.count(",") == 8 for n in (0, 3, 6)}
    assert full & known
