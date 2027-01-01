"""Turns the tracks of the game into the diagram of the dispatcher's hall.

    python _analysis/build_dispatch_lua.py

Writes ue4ss/BisGhost/Scripts/ghost_dispatch_data.lua from data/prague_metro.json. Every track gets
a place along the line (``s``, metres of the map from the depot side of Skalka) and a lane of the
diagram: 0 is the track towards Skalka, 1 the one towards Dejvicka, the rest lies beside or between.
Which track belongs to which lane was read by hand from the switches and signals of the game.
Run it again after every change of prague_metro.json.
"""
from __future__ import annotations

import json
import math
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "data" / "prague_metro.json"
TARGET = ROOT / "ue4ss" / "BisGhost" / "Scripts" / "ghost_dispatch_data.lua"
TOLERANCE_M = 0.6
Point = tuple[float, float]

# The middle of the line: these tracks one after another, from the depot to behind Dejvicka.
AXIS = ["koleje1_C_39", "koleje1_C_24", "koleje1_C_37", "koleje1_C_4", "koleje1_C_15", "koleje1_C_31", "koleje1_C_3", "koleje1_C_11"]
LEAD = "RouteSpline_1"       # from the depot hall, the axis goes back along it
# Name of the track -> how its lane goes along the line. One number is the whole track.
LANES: dict[str, list[tuple[float, float]] | float] = {
    "koleje1_C_39": 1, "koleje1_C_40": 0,
    "koleje1_C_22": [(110, 1), (262, 0)],                                     # Skalka, crossover
    "koleje1_C_28": [(1213, 1), (1450, 0)], "koleje1_C_29": [(1213, 0), (1450, 1), (1590, 1)],
    "koleje1_C_32": [(1213, -0.45), (1360, -0.45), (1450, 0)],                # Strasnicka, track 3
    "koleje1_C_33": [(1213, 1.45), (1360, 1.45), (1450, 1)],                  # track 0
    "koleje1_C_24": 0, "koleje1_C_26": 1, "koleje1_C_37": 0, "koleje1_C_38": 1,
    "koleje1_C_18": 1, "koleje1_C_4": 0,
    "koleje1_C_23": [(2340, 0.5), (2590, 0.5), (2662, 1)],                    # Zelivskeho, middle track
    "koleje1_C_25": [(2340, 0.5), (2590, 0.5), (2662, 0)],
    "koleje1_C_14": 1, "koleje1_C_15": 0,
    "koleje1_C_17": [(5209, 1), (5365, 0)],                                   # Namesti Miru, crossover
    "koleje1_C_16": [(5490, 0), (5570, -0.45), (5740, -0.45)], "koleje1_C_19": [(5463, 1), (5570, 1.45), (5840, 1.45)],
    "koleje1_C_30": 1, "koleje1_C_31": 0, "koleje1_C_3": 0, "koleje1_C_6": 1,
    "koleje1_C_11": 0, "koleje1_C_12": [(10132, 0), (10206, 0.333)], "koleje1_C_13": [(10132, 0), (10226, 0.667)],     # Dejvicka, four tracks
    "koleje1_C_5": 1, "koleje1_C_9": [(10143, 1), (10230, 0.333)], "koleje1_C_7": [(10145, 1), (10205, 0.667)],
}
# The six tracks before the depot hall by the signals 8501 to 8506, and the one that goes around them.
FAN = {"RouteSpline_6": 1, "RouteSpline_3": 2, "RouteSpline_7": 3, "RouteSpline_9": 4, "RouteSpline_2": 5, "RouteSpline_1": 6, "RouteSpline_0": 7}
CODES = {"2": ("SK", 6, "84"), "3": ("SR", 7, "83"), "4": ("ZE", 8, "82"), "5": ("FL", 9, None), "6": ("JP", 10, None), "7": ("NM", 11, "81"),
         "8": ("MU", 12, None), "9": ("MS", 13, None), "10": ("ST", 14, None), "11": ("MA", 15, None), "12": ("HR", 16, None), "13": ("DE", 17, "80")}

# Where the middle of the platform is by the signals at its ends; the point of the station in the
# game lies at one end of these two.
PLATFORMS = {"SK": 83.0, "DE": 10098.0}


def length(points: list[Point]) -> list[float]:
    out = [0.0]
    for a, b in zip(points, points[1:]):
        out.append(out[-1] + math.dist(a, b))
    return out


def simplify(points: list[tuple[float, ...]], tolerance: float) -> list[tuple[float, ...]]:
    """Leaves out what a straight line replaces, in the place and along the line."""
    if len(points) < 3:
        return points
    a, b = points[0], points[-1]
    whole = math.dist(a[:2], b[:2]) or 1.0

    def off(p: tuple[float, ...]) -> float:
        t = max(0.0, min(1.0, ((p[0] - a[0]) * (b[0] - a[0]) + (p[1] - a[1]) * (b[1] - a[1])) / whole**2))
        return max(math.hypot(a[0] + (b[0] - a[0]) * t - p[0], a[1] + (b[1] - a[1]) * t - p[1]), abs(a[2] + (b[2] - a[2]) * t - p[2]) / 4)

    far, index = max((off(p), i) for i, p in enumerate(points[1:-1], 1))
    if far <= tolerance:
        return [a, b]
    return simplify(points[: index + 1], tolerance)[:-1] + simplify(points[index:], tolerance)


class Line:
    def __init__(self, data: dict) -> None:
        self.t = data["transform"]
        self.tracks: dict[str, list[Point]] = {}
        for track in data["game_tracks"]:
            self.tracks.setdefault(track["name"], [self.plane(*point) for point in track["coordinates"]])
        # RouteSpline_1 is there twice; the one to the line begins in the hall and ends by the first track.
        end = self.tracks[AXIS[0]][0]
        self.tracks[LEAD] = min((points for track in data["game_tracks"] if track["name"] == LEAD
                                 for points in [[self.plane(*point) for point in track["coordinates"]]]), key=lambda p: math.dist(p[-1], end))
        axis: list[Point] = []
        for name in AXIS:
            axis += self.tracks[name]
        axis = self._forward(axis)
        lead = self.tracks[LEAD]
        near = min(range(len(lead)), key=lambda i: math.dist(lead[i], axis[0]))
        self.axis = self._forward(lead[: near + 1] + axis)
        along = length(self.axis)
        self.along = along
        # The lanes above are counted from the first track of Skalka, whose far end is at 1338.
        shift = self.s(self.tracks[AXIS[0]][-1])[0] - 1338
        self.along = [value - shift for value in along]

    def plane(self, lon: float, lat: float) -> Point:
        return (lon - self.t["lon0"]) * self.t["mx"], -(lat - self.t["lat0"]) * self.t["my"]

    def world(self, x: float, y: float) -> Point:
        gy = -y if self.t["flip_y"] else y
        return self.t["a"] * x - self.t["b"] * gy + self.t["tx"], -(self.t["b"] * x + self.t["a"] * gy + self.t["ty"])

    @staticmethod
    def _forward(points: list[Point]) -> list[Point]:
        out = [points[0]]
        for p in points[1:]:
            if math.dist(out[-1], p) <= 1:
                continue
            if len(out) > 1:
                a, b = out[-2], out[-1]
                if (b[0] - a[0]) * (p[0] - b[0]) + (b[1] - a[1]) * (p[1] - b[1]) < 0:
                    continue
            out.append(p)
        return out

    def s(self, p: Point) -> tuple[float, float]:
        """The place along the line and the way the line goes there."""
        best = (math.inf, 0.0, 0.0)
        for i, (a, b) in enumerate(zip(self.axis, self.axis[1:])):
            dx, dy = b[0] - a[0], b[1] - a[1]
            u = max(0.0, min(1.0, ((p[0] - a[0]) * dx + (p[1] - a[1]) * dy) / (dx * dx + dy * dy)))
            far = math.hypot(a[0] + dx * u - p[0], a[1] + dy * u - p[1])
            if far < best[0]:
                best = (far, self.along[i] + u * math.hypot(dx, dy), math.atan2(dy, dx))
        return best[1], best[2]


def fan(name: str, slot: int) -> list[tuple[float, float]]:
    """From its place in the fan to the one track that leads out, and then up or down to the line."""
    lane = -0.75 + 2.5 * (slot - 1) / 5 if slot <= 6 else 2.1
    first, both, apart = -570.0, -530.0, -470.0
    out = [(-940.0, lane), (first - 90, lane), (first, 0.5), (both, 0.5)]
    if name == "RouteSpline_1":
        out += [(apart, 0.5), (apart + 50, 1.0)]
    if name == "RouteSpline_0":
        out += [(apart, 0.5), (apart + 50, 0.0)]
    return out


def lane_at(profile: list[tuple[float, float]], s: float) -> float:
    if s <= profile[0][0]:
        return profile[0][1]
    for (a, x), (b, y) in zip(profile, profile[1:]):
        if s <= b:
            return x + (y - x) * (s - a) / (b - a) if b > a else y
    return profile[-1][1]


def build(data: dict) -> str:
    line = Line(data)
    profiles = {name: ([(-1e4, float(value))] if isinstance(value, (int, float)) else [(s, float(lane)) for s, lane in value]) for name, value in LANES.items()}
    profiles.update({name: fan(name, slot) for name, slot in FAN.items()})
    out = ["-- Made by _analysis/build_dispatch_lua.py from data/prague_metro.json, do not edit.",
           "-- Herní koleje, ID stanic a návěstidla: živé čtení Back in Service 24. a 26. 12. 2026.", "return {",
           "-- Places of the tracks: x, y in metres of the map, s along the line, lane of the diagram.", "tracks = {"]
    ends: dict[str, tuple[float, float]] = {}
    for name, profile in profiles.items():
        points = []
        dense: list[Point] = []
        for a, b in zip(line.tracks[name], line.tracks[name][1:]):
            count = max(1, int(math.dist(a, b) // 15))
            dense += [(a[0] + (b[0] - a[0]) * i / count, a[1] + (b[1] - a[1]) * i / count) for i in range(count)]
        dense.append(line.tracks[name][-1])
        for p in dense:
            points.append((*p, line.s(p)[0]))
        kept = simplify(points, TOLERANCE_M)
        values = [value for x, y, s in kept for value in (x, y, s, lane_at(profile, s))]
        ends[name] = min(p[2] for p in points), max(p[2] for p in points)
        out.append(f'{{name = "{name}", points = {{{",".join(f"{v:.1f}" if i % 4 < 3 else f"{v:.3f}".rstrip("0").rstrip(".") for i, v in enumerate(values))}}}}},')
    out.append("},\n-- What is drawn: s and lane of every bend.\nlines = {")
    first, last = line.along[0], line.along[-1]
    out += [f"{{-420,0,{last:.0f},0}},", f"{{-420,1,{last:.0f},1}},"]
    for name, profile in profiles.items():
        if len(profile) == 1:
            continue
        low, high = max(ends[name][0], first), ends[name][1]
        shape = [(s, lane) for s, lane in profile if low - 30 <= s <= high + 30]
        if name in FAN:
            shape = [(max(s, -900.0), lane) for s, lane in profile]
        elif profile[-1][0] < high - 5:
            shape.append((high, profile[-1][1]))
        out.append("{" + ",".join(f"{s:.0f},{lane:g}" for s, lane in shape) + "},")
    out.append("},\n-- code, number of the real station, s of the platform, layout of its switches (routes.py)\nstations = {")
    for station in data["game_stations"]:
        if station["id"] not in CODES:
            continue
        code, number, layout = CODES[station["id"]]
        s = PLATFORMS.get(code) or line.s(line.world(station["world_x"], station["world_y"]))[0]
        out.append(f'{{id = "{station["id"]}", code = "{code}", number = "{number:02d}", name = {json.dumps(station["name"], ensure_ascii=False)}, large = {json.dumps(station["name"].upper(), ensure_ascii=False)}, s = {s:.0f}'
                   + (f', layout = "{layout}"' if layout else "") + "},")
    out.append("},\n-- number, s, lane, way (1 towards Dejvicka, -1 towards Skalka), key of the live state\nsignals = {")
    rows, seen = [], set()
    for signal in data["game_signals"]:
        number = signal["id"]
        if number in (1, 808080):         # buffers and one that belongs to nothing
            continue
        p = line.world(signal["world_x"], signal["world_y"])
        s, course = line.s(p)
        turn = signal["heading"] if signal.get("heading") is not None else signal["axis"]
        ahead = line.world(signal["world_x"] + 1e4 * math.cos(math.radians(turn)), signal["world_y"] + 1e4 * math.sin(math.radians(turn)))
        way = 1 if (ahead[0] - p[0]) * math.cos(course) + (ahead[1] - p[1]) * math.sin(course) > 0 else -1
        lane = SIGNAL_LANES.get(number)
        if lane is None:
            lane = 0.0 if 4500 <= number < 4600 else 1.0
        if 8501 <= number <= 8506:
            lane, way = -0.75 + 2.5 * (number - 8501) / 5, 1
        elif 8551 <= number <= 8555:
            slot = number - 8550 + (1 if number > 8551 or signal["world_y"] > 873000 else 0)
            lane, way = -0.75 + 2.5 * (slot - 1) / 5, -1
        way = WAYS.get(number, way)
        if (number, round(lane, 2)) not in seen:
            seen.add((number, round(lane, 2)))
            rows.append((s, number, lane, way, signal["key"]))
    for s, number, lane, way, key in sorted(rows):
        out.append(f'{{{number},{s:.0f},{lane:.3g},{way},"{key}"}},')
    out.append("},\n}")
    return "\n".join(out) + "\n"


SIGNAL_LANES = {8401: 1, 8571: 0, 8521: 0.5, 8520: 0.5, 8395: 1, 8320: 0, 8340: -0.45, 8370: 1.45, 8380: 1, 8390: 0, 8201: 0.5, 8209: 0.5, 8250: 1, 8260: 0,
                8160: 0, 8009: 0, 8001: 1, 8002: 0.667, 8003: 0.333, 8004: 0}
# Without a direction in the live reading: out of the depot, or into it.
WAYS = {8520: -1, 8521: 1, 8571: -1}

if __name__ == "__main__":
    TARGET.write_text(build(json.loads(SOURCE.read_text(encoding="utf-8"))), encoding="utf-8", newline="\n")
    print(TARGET)
