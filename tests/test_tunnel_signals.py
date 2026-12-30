"""No lit tube of the tunnels may stand between a driver and a signal.

``data/signal_views.json`` was measured in the game: for every signal the points to be seen
(four lights, corners of the board), the eyes of a driver up to 300 m before it, and every
tube of the game that comes near one of those sight lines. Centimetres of the map.
"""
import json
import math
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / "ue4ss/BisGhost/Scripts/ghost_tunnel.lua").read_text(encoding="utf-8")
DATA = json.loads((ROOT / "tests/data/signal_views.json").read_text(encoding="utf-8"))
TUBE_RADIUS_CM = 22
NEAR_M = 80      # from here on nothing may cover the signal
LONGEST_M = 30   # further away a tube in a curve may cross the sight for a moment


def places(name):
    body = re.search(rf"^local {name} = \{{\n(.*?)^\}}", SOURCE, re.S | re.M).group(1)
    found = [(int(x), int(y)) for x, y in re.findall(r"\{(-?\d+), (-?\d+)\}", body)]
    assert found
    return found


def lit_tubes(gap, dark):
    z, yaw = map(int, re.search(r"GAP_Z, GAP_YAW, GAP_MESH = (\d+), (\d+)", SOURCE).groups())
    tubes = [t for t in DATA["tubes"] if all(math.dist(t[:2], d) > 100 for d in dark)]
    return tubes + [[x, y, z, yaw] for x, y in gap]


def distance(eye, target, tube):
    """The smallest distance of the tube from the line between the eye and the target."""
    line = [b - a for a, b in zip(eye, target)]
    length = sum(v * v for v in line)
    c, s = math.cos(math.radians(tube[3])), math.sin(math.radians(tube[3]))
    best = math.inf
    for step in range(-100, 101, 20):
        point = (tube[0] + c * step, tube[1] + s * step, tube[2])
        share = sum((p - e) * v for p, e, v in zip(point, eye, line)) / length
        if 0.01 < share < 1:
            best = min(best, math.dist(point, [e + v * share for e, v in zip(eye, line)]))
    return best


def covered(tubes):
    bad = set()
    for view in DATA["views"]:
        signal, eyes = view["targets"][0], view["eyes"]
        for tube in tubes:
            if math.dist(tube[:2], signal[:2]) < 130 and abs(tube[2] - signal[2]) < 150:
                bad.add((view["signal"], *tube[:2]))
            if math.dist(tube[:2], signal[:2]) > 30500:
                continue
            hidden = [eye[0] for eye in eyes
                      if any(distance(eye[1:], target, tube) < TUBE_RADIUS_CM for target in view["targets"])]
            if hidden and (min(hidden) < NEAR_M or len(hidden) * 5 > LONGEST_M):
                bad.add((view["signal"], *tube[:2]))
    return bad


def test_no_lit_tube_covers_a_signal():
    assert len({view["signal"] for view in DATA["views"]}) > 90
    assert covered(lit_tubes(places("GAP"), places("DARK"))) == set()


def test_the_check_finds_the_tubes_that_did():
    bad = covered(lit_tubes([(-221024, 547093), (-222895, 550854)], []))
    assert {signal for signal, *_ in bad} >= {8250, 1491, 1485, 8160, 1503, 8260, 1515}
