"""Nobody who stands on the square hovers above the pavement or sinks into it."""
import json
import math
import re
import struct
from pathlib import Path

import pytest

np = pytest.importorskip("numpy")

ROOT = Path(__file__).parents[1]
SCRIPTS = ROOT / "ue4ss" / "BisGhost" / "Scripts"
SQUARE = ROOT / "src" / "bis_telemetry" / "static" / "brno"
# Three points of each sole (heel, middle, toe) as the figure stands in its animation: x, y, z in cm
# from its origin. Measured from the models and the animations of the game.
SOLES = json.loads((Path(__file__).parent / "brno_soles.json").read_text(encoding="utf-8"))
LOWEST, HIGHEST = -0.9, 2.2      # the pavement under both feet of one person differs by up to 2.6 cm


def read(path):
    return path.read_text(encoding="utf-8")


def numbers(text):
    return [float(n) for n in re.findall(r"-?\d+(?:\.\d+)?", text)]


@pytest.fixture(scope="module")
def ground():
    found = []
    for path in sorted(SQUARE.glob("[dv]*.bin")):
        data, at = path.read_bytes(), 0
        while at < len(data):
            name = data[at + 1:at + 1 + data[at]]
            at += 1 + data[at]
            count, corners = struct.unpack_from("<II", data, at)
            at += 24
            raw = np.frombuffer(data, np.uint8, count * 16, at).reshape(count, 16).astype(np.int64)
            order = np.frombuffer(data, "<u2", corners, at + count * 16)
            at += count * 16 + corners * 2
            if name == b"kabel":      # one steps over a cable
                continue
            axes = [raw[:, i] | raw[:, i + 1] << 8 | raw[:, i + 2] << 16 for i in (0, 3, 6)]
            points = np.stack([np.where(a >= 1 << 23, a - (1 << 24), a) / 10 for a in axes], 1)
            corner = points[order.reshape(-1, 3)]
            normal = np.cross(corner[:, 1] - corner[:, 0], corner[:, 2] - corner[:, 0])
            found.append(corner[np.abs(normal[:, 2]) > 0.5 * np.linalg.norm(normal, axis=1)])
    faces = np.concatenate(found)
    low, high = faces[:, :, :2].min(1), faces[:, :, :2].max(1)

    def height(x, y, near):
        f = faces[(low[:, 0] <= x) & (high[:, 0] >= x) & (low[:, 1] <= y) & (high[:, 1] >= y)]
        a, b, c = f[:, 0], f[:, 1], f[:, 2]
        d = (b[:, 0] - a[:, 0]) * (c[:, 1] - a[:, 1]) - (c[:, 0] - a[:, 0]) * (b[:, 1] - a[:, 1])
        d = np.where(d == 0, 1e-9, d)
        u = ((x - a[:, 0]) * (c[:, 1] - a[:, 1]) - (c[:, 0] - a[:, 0]) * (y - a[:, 1])) / d
        w = ((b[:, 0] - a[:, 0]) * (y - a[:, 1]) - (x - a[:, 0]) * (b[:, 1] - a[:, 1])) / d
        z = (a[:, 2] + u * (b[:, 2] - a[:, 2]) + w * (c[:, 2] - a[:, 2]))[(u >= -1e-6) & (w >= -1e-6) & (u + w <= 1 + 1e-6)]
        z = z[np.abs(z - near) < 12]
        return z.max() if len(z) else None

    return height


def gaps(ground, x, y, z, yaw, soles, feet="lr"):
    turn = math.radians(yaw - 90)
    result = []
    for foot in feet:
        p = soles[foot]
        there = []
        for i in range(0, len(p), 3):
            under = ground(x + p[i] * math.cos(turn) - p[i + 1] * math.sin(turn), y + p[i] * math.sin(turn) + p[i + 1] * math.cos(turn), z)
            if under is not None:
                there.append(z + p[i + 2] - under)
        result.append(min(there))
    return result


def check(found):
    wrong = {name: [round(float(g), 1) for g in list_] for name, list_ in found.items() if min(list_) < LOWEST or max(list_) > HIGHEST}
    assert not wrong


def test_guards_and_crew(ground):
    found = {}
    for x, y, z, yaw, who, does in re.findall(r'\{x=([-\d.]+),y=([-\d.]+),z=([-\d.]+),yaw=([-\d.]+),who="(\w+)",does="(\w+)"\}', read(SCRIPTS / "brno_crew_places.lua")):
        # The one with the wrench kneels, only his front foot is flat.
        found[f"{who} {x} {y}"] = gaps(ground, float(x), float(y), float(z), float(yaw), SOLES["does"][does], "l" if does == "wrench" else "lr")
    assert len(found) == 8
    check(found)
    # The body hangs on the middle of the person, 95 cm down; the figure is made 97 - 2 above the ground.
    assert "local HALF_CM, FEET_CM = 97, 2" in read(SCRIPTS / "brno_crew.lua")


def test_police(ground):
    shapes = dict(re.findall(r'(\w+) = "\w+/([\w-]+)"', re.search(r"police\.shapes = \{([^}]*)\}", read(SCRIPTS / "brno_police.lua"))[1]))
    found = {}
    for x, y, z, yaw, who in re.findall(r'\{x=([-\d.]+),y=([-\d.]+),z=([-\d.]+),yaw=([-\d.]+),who="(\w+)"\}', read(SQUARE / "policie.lua")):
        found[who] = gaps(ground, float(x), float(y), float(z), float(yaw), SOLES["shapes"][shapes[who]])
    assert len(found) == 4
    check(found)


def test_listeners_and_shoppers(ground):
    people, routes = read(SCRIPTS / "brno_people.lua"), read(SCRIPTS / "brno_routes.lua")
    names = [s.split("/")[1] for s in re.findall(r'"([^"]+)"', re.search(r"people\.shapes = \{([^}]*)\}", people)[1])]
    models = [name for name in names if name in SOLES["shapes"]]
    assert len(models) == 20
    number, found = len(re.findall(r"\bp *= *\{", routes)), {}
    for kind in ("listeners", "shoppers"):
        places = numbers(re.search(kind + r" *= *\{([^}]*)\}", routes)[1])
        for i in range(0, len(places), 4):
            number += 1
            # The same choice as in brno_people.lua.
            model = models[number * 7 % len(models)]
            found[f"{kind} {number} {model}"] = gaps(ground, *places[i:i + 4], SOLES["shapes"][model])
    assert len(found) == 16
    check(found)


def test_pyrotechnicians_and_the_grinder(ground):
    plan, act, organ = read(SCRIPTS / "brno_act_plan.lua"), read(SCRIPTS / "brno_act.lua"), read(SQUARE / "flasinet.lua")
    launch = numbers(re.search(r"launch *= *(\{[^}]*\})", plan)[1])
    found = {}
    for way, shape, rest in re.findall(r'\{way = "(\w+)".*?shape = "\w+/([\w-]+)", (.*?)\}', act):
        up = re.search(r"\bup = ([\d.]+)", rest)
        p = numbers(re.search(way + r" = \{.*?p = \{([^}]*)\}", plan, re.S)[1])
        up = float(up[1]) if up else 0
        x, y, z = p[:3]
        found[way + " at home"] = gaps(ground, x, y, z + up, math.degrees(math.atan2(launch[1] - y, launch[0] - x)), SOLES["shapes"][shape])
        x, y, z = p[-3:]
        found[way + " on the stage"] = gaps(ground, x, y, z + up, math.degrees(math.atan2(y - p[-5], x - p[-6])), SOLES["shapes"][shape])
    assert len(found) == 4
    middle = numbers(re.search(r"middle=(\{[^}]*\})", organ)[1])
    for name in ("grinder", "aside"):
        x, y, z = numbers(re.search(name + r"=(\{[^}]*\})", organ)[1])
        found["grinder " + name] = gaps(ground, x, y, z, math.degrees(math.atan2(middle[1] - y, middle[0] - x)), SOLES["shapes"]["casual-m-0059"])
    check(found)
