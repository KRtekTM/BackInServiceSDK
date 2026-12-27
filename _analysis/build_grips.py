"""Bends the fingers of the driver figure around what they hold and writes ghost_grip.lua.

    python _analysis/build_grips.py

The bones below were read in the game from his right hand, relative to its
bone: the place and the turn of each joint. The fingers point along -Y, the
palm looks along PALM and the thumb is on the side of THUMB. For every thing the
place of its axis in the hand is given and the joints are turned until the
fingers lie on its surface. The left hand is a mirror image.
"""
import math
import random
from pathlib import Path

FINGERS = {
    "thumb": (((1.54, -4.34, 1.59), (-0.0202, -0.8404, 0.2178, 0.4959)), ((2.15, -7.37, 2.89), (-0.1300, -0.8785, 0.0551, 0.4564)),
              ((1.44, -11.17, 3.74), (0.0659, -0.8309, 0.1647, 0.5274)), 3.00),
    "index": (((1.31, -11.42, 1.04), (-0.0838, -0.4602, -0.0229, 0.8835)), ((0.98, -14.20, 1.40), (-0.4134, -0.4201, -0.1237, 0.7983)),
              ((-0.40, -15.79, 2.81), (-0.6174, -0.3566, -0.1864, 0.6760)), 2.87),
    "middle": (((-0.35, -11.04, -1.25), (-0.1733, -0.3917, -0.0965, 0.8985)), ((-1.50, -14.47, -0.38), (-0.4535, -0.3396, -0.1958, 0.8004)),
               ((-3.33, -15.98, 1.37), (-0.6488, -0.2706, -0.2627, 0.6610)), 2.90),
    "ring": (((-1.89, -10.15, -2.56), (-0.2154, -0.3718, -0.1605, 0.8886)), ((-3.34, -12.94, -1.71), (-0.4952, -0.2986, -0.2665, 0.7711)),
             ((-5.24, -13.93, -0.08), (-0.6544, -0.2301, -0.3221, 0.6442)), 2.87),
    "pinky": (((-3.74, -8.96, -3.36), (-0.1417, -0.1865, -0.2449, 0.9408)), ((-4.92, -10.90, -2.95), (-0.3798, -0.1206, -0.3252, 0.8576)),
              ((-6.01, -11.74, -1.99), (-0.5543, -0.0594, -0.3731, 0.7416)), 2.15),
}
PALM, THUMB, TIPS = (-0.66, 0.0, 0.751), (0.751, 0.0, 0.66), (0.0, -1.0, 0.0)
THICK = {"thumb": 0.95, "index": 0.8, "middle": 0.8, "ring": 0.75, "pinky": 0.65}  # half of a finger


def add(*vs): return tuple(map(sum, zip(*vs)))
def times(v, k): return tuple(x * k for x in v)
def sub(a, b): return tuple(x - y for x, y in zip(a, b))
def dot(a, b): return sum(x * y for x, y in zip(a, b))
def length(v): return math.sqrt(dot(v, v))
def unit(v): return times(v, 1 / length(v))
def cross(a, b): return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])


def mul(a, b):
    v = add(times(b[:3], a[3]), times(a[:3], b[3]), cross(a[:3], b[:3]))
    return (*v, a[3] * b[3] - dot(a[:3], b[:3]))


def inv(q): return (-q[0], -q[1], -q[2], q[3])
def rot(q, v): return mul(mul(q, (*v, 0.0)), inv(q))[:3]
def about(axis, degrees): return (*times(axis, math.sin(math.radians(degrees) / 2)), math.cos(math.radians(degrees) / 2))


def hand(thumb, tips, palm):
    """A place in the hand from centimetres towards the thumb, the fingertips and out of the palm."""
    return add(times(THUMB, thumb), times(TIPS, tips), times(PALM, palm))


# Limits of a finger's joints from the half bent ones above, and of the turn aside.
LIMITS = {"thumb": ((-35, 45), (-25, 45), (-20, 50), (-50, 50), (-50, 50)),
          "other": ((-25, 75), (-45, 65), (-35, 45), (-14, 14), (0, 0)),
          "index": ((-30, 75), (-45, 65), (-35, 45), (-38, 38), (0, 0))}


def chain(name, angles, held):
    """The joints' places, the tip, and the turns of the bones."""
    *bones, tip = FINGERS[name]
    axis = unit(mul(bones[1][1], inv(bones[0][1]))[:3])
    if name != "thumb" and mul(bones[1][1], inv(bones[0][1]))[3] < 0:
        axis = times(axis, -1)
    if name == "thumb":  # closes over what is held
        near = add(held["point"], times(held["axis"], away(bones[1][0], held)[1]))
        axis = unit(cross(sub(bones[1][0], bones[0][0]), sub(near, bones[1][0])))
    turned = mul(about(PALM, angles[3]), about(THUMB if name == "thumb" else PALM, angles[4]))
    places, turns, at = [], [], bones[0][0]
    for index, (_, rest) in enumerate(bones):
        turned = mul(turned, about(axis, angles[index]))
        turns.append(mul(turned, rest))
        places.append(at)
        if index < 2:
            step = sub(bones[index + 1][0], bones[index][0])
        else:
            step = times(unit(rot(rest, rot(inv(bones[1][1]), sub(bones[2][0], bones[1][0])))), tip)
        at = add(at, rot(turned, step))
    return places + [at], turns


def away(point, thing):
    from_axis = sub(point, thing["point"])
    along = dot(from_axis, thing["axis"])
    return length(sub(from_axis, times(thing["axis"], along))), along


def surface(point, thing):
    """How far a point is from the surface of the thing around its axis."""
    if "box" not in thing:
        return away(point, thing)[0] - thing["radius"]
    from_axis, (deep, wide, corner) = sub(point, thing["point"]), thing["box"]
    x = abs(dot(from_axis, thing["front"])) - deep + corner
    y = abs(dot(from_axis, cross(thing["axis"], thing["front"]))) - wide + corner
    return math.hypot(max(x, 0), max(y, 0)) + min(max(x, y), 0) - corner


def cost(name, angles, thing):
    places, _ = chain(name, angles, thing)
    limits = LIMITS.get(name, LIMITS["other"])
    total = sum(0.0006 * a * a for a in angles[:3]) * 0.15 + sum(0.0005 * a * a for a in angles[3:])
    goal = thing.get("tips", {}).get(name)
    for index in range(3):
        for part in (0.25, 0.5, 0.75, 1.0):
            point = add(times(places[index], 1 - part), times(places[index + 1], part))
            _, along = away(point, thing)
            if not thing["from"] - 0.5 < along < thing["to"] + 0.5:
                continue
            gap = surface(point, thing) - THICK[name]
            total += 60 * gap * gap if gap < 0 else 0 if goal else (0.2, 1, 1.5)[index] * gap * gap
    if goal:
        total += 6 * dot(sub(places[3], goal), sub(places[3], goal))
    return total + sum(1000 for a, (low, high) in zip(angles, limits) if not low <= a <= high)


def bend(name, thing):
    rng, best = random.Random(5), None
    limits = LIMITS.get(name, LIMITS["other"])
    for attempt in range(14):
        angles = [0.0] * 5 if attempt == 0 else [rng.uniform(*limit) for limit in limits]
        value, step = cost(name, angles, thing), 20.0
        while step > 0.15:
            better = False
            for _ in range(40):
                other = [max(low, min(high, a + rng.gauss(0, step))) for a, (low, high) in zip(angles, limits)]
                score = cost(name, other, thing)
                if score < value:
                    angles, value, better = other, score, True
            if not better:
                step *= 0.6
        if best is None or value < best[0]:
            best = (value, angles)
    return best[1]


# ``point`` is on the axis, ``zero`` how far from there the thing has its own
# zero along the axis, ``from`` and ``to`` its ends seen from the point.
def thing(point, axis, radius, zero, length_cm, tips=None):
    return {"point": point, "axis": unit(axis), "radius": radius, "zero": zero, "from": -zero, "to": length_cm - zero, "tips": tips or {}}


CAN_AXIS = unit(hand(1, -0.08, 0))
CAN_POINT = hand(0, 10.4, 4.6)
NOZZLE = 2.8
PEN_AXIS = unit(hand(-0.22, 1, 0.42))
PEN_POINT = hand(1.5, 12.2, 5.6)


def pinch(along, thumb, palm, thick):
    """A fingertip on the marker, from the side given towards the thumb and out of the palm."""
    way = hand(thumb, 0, palm)
    way = unit(sub(way, times(PEN_AXIS, dot(way, PEN_AXIS))))
    return add(PEN_POINT, times(PEN_AXIS, along), times(way, 0.95 + thick))


# The hand-held radio has corners: halves of its depth and width and the radius of
# its edges, see ghost_handset_shape.lua. Its back leans on the palm.
RADIO_AXIS = unit(hand(1, 0.05, 0))
RADIO_FRONT = sub(hand(0, -math.cos(math.radians(52)), math.sin(math.radians(52))), (0, 0, 0))
RADIO_FRONT = unit(sub(RADIO_FRONT, times(RADIO_AXIS, dot(RADIO_FRONT, RADIO_AXIS))))
RADIO_LEFT = cross(RADIO_AXIS, RADIO_FRONT)
RADIO_POINT = hand(-1.6, 8.6, 4.1)


THINGS = {
    "handset": {**thing(RADIO_POINT, RADIO_AXIS, 2.4, 5.7, 12, {"thumb": add(RADIO_POINT, times(RADIO_AXIS, 2.9), times(RADIO_LEFT, -3.1), times(RADIO_FRONT, 1.6))}),
                "front": RADIO_FRONT, "box": (1.7, 2.8, 0.9)},
    "torch": thing(hand(-1.4, 9.3, 3.2), hand(1, 0.45, 0), 1.9, 7.5, 25),
    "can": thing(CAN_POINT, CAN_AXIS, 3.2, 18.9 - NOZZLE, 15.8,
                 {"index": add(CAN_POINT, times(CAN_AXIS, NOZZLE + 1.4), times(TIPS, 0.2)),
                  "thumb": add(CAN_POINT, times(CAN_AXIS, -1.6), times(TIPS, -3.1), times(PALM, 2.75))}),
    "marker": thing(PEN_POINT, PEN_AXIS, 0.9, 8.6, 13, {
        "index": pinch(2.4, 0.45, -0.9, 0.8), "middle": pinch(2.2, -1, -0.1, 0.8), "thumb": pinch(1.0, 0.3, 0.95, 0.95),
        "ring": hand(-3, 9.0, 2.4), "pinky": hand(-4.8, 7.6, 2.0)}),
}


def main():
    lines = ["-- Made by _analysis/build_grips.py: how the fingers of the right hand lie on what",
             "-- it holds, as turns relative to the bone of the hand, and the axis of the thing.",
             "return {"]
    for what, held in THINGS.items():
        p, a = held["point"], held["axis"]
        front = "front = {{x = {:.4f}, y = {:.4f}, z = {:.4f}}}, ".format(*held["front"]) if "front" in held else ""
        lines.append(f"    {what} = {{{front}point = {{x = {p[0]:.3f}, y = {p[1]:.3f}, z = {p[2]:.3f}}}, axis = {{x = {a[0]:.4f}, y = {a[1]:.4f}, z = {a[2]:.4f}}}, zero = {held['zero']:.2f}, bones = {{")
        for name in FINGERS:
            angles = bend(name, held)
            places, turns = chain(name, angles, held)
            gaps = [surface(point, held) - THICK[name] for point in places]
            print(what, name, [round(a) for a in angles], "gaps", [round(g, 1) for g in gaps], "along", round(away(places[3], held)[1], 1))
            for index, q in enumerate(turns, 1):
                lines.append(f'        {{"{name}_0{index}", {{x = {q[0]:.4f}, y = {q[1]:.4f}, z = {q[2]:.4f}, w = {q[3]:.4f}}}}},')
        lines.append("    }},")
    lines.append("}")
    target = Path(__file__).resolve().parents[1] / "ue4ss/BisGhost/Scripts/ghost_grip.lua"
    target.write_text("\n".join(lines) + "\n", encoding="utf-8", newline="\n")


if __name__ == "__main__":
    main()
