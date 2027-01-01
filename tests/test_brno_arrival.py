"""Where the players of a room come to Brno, see _analysis/build_brno_arrivals.py."""

import importlib.util
import math
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[1]


def test_every_place_to_come_to_is_free_in_both_variants() -> None:
    pytest.importorskip("numpy")
    spec = importlib.util.spec_from_file_location("build_brno_arrivals", ROOT / "_analysis" / "build_brno_arrivals.py")
    build = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(build)
    square, places = build.Square(), build.written()
    assert set(square.seen) == {"full", "light"}
    assert len(places) == build.COUNT == 35
    assert places[0] == build.first(), "who is alone comes to where everybody always came"
    for number, (x, y, z, yaw) in enumerate(places):
        wrong, floor = square.check(x, y)
        # People have always walked by the first one, and they go around whoever stands there.
        assert [what for what in wrong if number or what != "people"] == [], (number + 1, wrong)
        assert abs(z - square.lift - floor) < 0.2 and yaw == places[0][3]
        assert all(math.dist((x, y), other[:2]) >= build.APART for other in places[:number])
    # The check does see something: the mushroom and the big letters stand near.
    assert "the mushroom" in square.check(*square.portal)[0]
    assert any("something stands there" in what for what in square.check(-987, 2142)[0])
