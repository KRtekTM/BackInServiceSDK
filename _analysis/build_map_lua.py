"""Turns data/prague_metro.json into the map drawn in the game.

    python _analysis/build_map_lua.py

Writes ue4ss/BisGhost/Scripts/ghost_map_data.lua. All places are metres on a flat
plane, X to the east and Y to the south, so the game only multiplies them by the
zoom. Run it again after every change of prague_metro.json.
"""
from __future__ import annotations

import json
import math
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "data" / "prague_metro.json"
TARGET = ROOT / "ue4ss" / "BisGhost" / "Scripts" / "ghost_map_data.lua"
TOLERANCE_M = 0.4
PLAYABLE_M = 250
NAMED_M = 4000           # river names go only this far around the stations
JOIN_M = 400

Point = tuple[float, float]


def plane(data: dict, lon: float, lat: float) -> Point:
    t = data["transform"]
    return (lon - t["lon0"]) * t["mx"], -(lat - t["lat0"]) * t["my"]


def world(data: dict, x: float, y: float) -> Point:
    t = data["transform"]
    gy = -y if t["flip_y"] else y
    return t["a"] * x - t["b"] * gy + t["tx"], -(t["b"] * x + t["a"] * gy + t["ty"])


def distance(p: Point, a: Point, b: Point) -> float:
    dx, dy = b[0] - a[0], b[1] - a[1]
    length = dx * dx + dy * dy
    t = max(0.0, min(1.0, ((p[0] - a[0]) * dx + (p[1] - a[1]) * dy) / length)) if length else 0.0
    return math.hypot(a[0] + dx * t - p[0], a[1] + dy * t - p[1])


def simplify(points: list[Point], tolerance: float = TOLERANCE_M) -> list[Point]:
    """Leaves out the points that a straight line replaces (Douglas-Peucker)."""
    if len(points) < 3:
        return points
    far, index = max((distance(p, points[0], points[-1]), i) for i, p in enumerate(points[1:-1], 1))
    if far <= tolerance:
        return [points[0], points[-1]]
    return simplify(points[: index + 1], tolerance)[:-1] + simplify(points[index:], tolerance)


def joined(segments: list[list[Point]]) -> list[Point]:
    """One line of the river, without the arms around islands."""
    rest = sorted(segments, key=lambda s: sum(map(math.dist, s, s[1:])), reverse=True)
    line = rest.pop(0)
    while True:
        # The nearest free end to either end of the line, turned the right way.
        ends = [(math.dist(line[-1 if last else 0], s[-1 if back else 0]), i, last, back)
                for i, s in enumerate(rest) for last in (True, False) for back in (True, False)]
        if not ends or min(ends)[0] > JOIN_M:
            return line
        _, index, last, back = min(ends)
        part = rest.pop(index)
        if last:
            line = line + (part[::-1] if back else part)
        else:
            line = (part if back else part[::-1]) + line


def crossings(line: list[Point], others: list[list[Point]]) -> list[float]:
    """How far along the line the others cross it."""
    out, passed = [], 0.0
    for a, b in zip(line, line[1:]):
        rx, ry = b[0] - a[0], b[1] - a[1]
        for other in others:
            for c, d in zip(other, other[1:]):
                sx, sy = d[0] - c[0], d[1] - c[1]
                turn = rx * sy - ry * sx
                if turn:
                    t = ((c[0] - a[0]) * sy - (c[1] - a[1]) * sx) / turn
                    u = ((c[0] - a[0]) * ry - (c[1] - a[1]) * rx) / turn
                    if 0 <= t <= 1 and 0 <= u <= 1:
                        out.append(passed + t * math.hypot(rx, ry))
        passed += math.hypot(rx, ry)
    return sorted(out)


def plain(name: str) -> str:
    """OpenStreetMap has a hard space in some names."""
    return " ".join(name.split())


def build(data: dict) -> str:
    def path(coordinates: list) -> list[Point]:
        return [plane(data, lon, lat) for lon, lat in coordinates]

    tracks = [path(track["coordinates"]) for track in data["game_tracks"]]
    playable_lines = {station["line"] for station in data["game_stations"]}

    def playable(point: Point, lines: list[str]) -> bool:
        return bool(playable_lines & set(lines)) and any(
            distance(point, a, b) < PLAYABLE_M for track in tracks for a, b in zip(track, track[1:]))

    def numbers(points: list[Point], tolerance: float = TOLERANCE_M) -> str:
        return "{" + ",".join(f"{value:.1f}" for p in simplify(points, tolerance) for value in p) + "}"

    def text(value: str) -> str:
        return json.dumps(plain(value), ensure_ascii=False)

    out = ["-- Made by _analysis/build_map_lua.py from data/prague_metro.json, do not edit.",
           "-- " + data["attribution"].replace("\n", " "), "return {"]
    t = data["transform"]
    sign = -1 if t["flip_y"] else 1
    # x = ax * X + ay * Y + a0 and the same for y, from the centimetres of the game.
    out.append("transform = {ax = %r, ay = %r, a0 = %r, bx = %r, by = %r, b0 = %r}," % (
        t["a"], -t["b"] * sign, t["tx"], -t["b"], -t["a"] * sign, -t["ty"]))
    out.append("rivers = {")
    out += [numbers(path(segment), 3) + "," for river in data["rivers"] for segment in river["segments"]]
    # The names are written along the river, clear of the lines over it.
    out.append("},\nriver_names = {")
    places = [plane(data, s["lon"], s["lat"]) for s in data["metro_stations"]]
    low, high = [[pick(p[axis] for p in places) for axis in (0, 1)] for pick in (min, max)]
    metro = [path(line["coordinates"]) for line in data["metro_lines"]] + tracks
    metro += [path(track) for line in data["metro_lines"] for track in line.get("tracks") or []]
    for river in data["rivers"]:
        line = joined([path(segment) for segment in river["segments"]])
        inside = [i for i, p in enumerate(line) if all(low[k] - NAMED_M < p[k] < high[k] + NAMED_M for k in (0, 1))]
        line = simplify(line[inside[0]: inside[-1] + 1], 3)
        out.append(f"{{name = {text(river['name'])}, points = {numbers(line, 0)}, "
                   f"crossings = {{{','.join(f'{at:.0f}' for at in crossings(line, metro))}}}}},")
    out.append("},\nlines = {")
    for line in data["metro_lines"]:
        points = path(line["coordinates"])
        # Only the line with the tracks of the game is playable, from where they begin.
        start = line.get("track_start", 0) if line.get("tracks") else len(points) - 1
        out.append(f"{{ref = {text(line['ref'])}, closed = {numbers(points[: start + 1]) if start else 'nil'}, "
                   f"tracks = {{{','.join(numbers(path(track)) for track in line.get('tracks') or [])}}}}},")
    out.append("},\ntracks = {")
    out += [numbers(track) + "," for track in tracks]
    out.append("},\nstations = {")
    names = {plain(station["name"]) for station in data["game_stations"]}
    for station in data["game_stations"]:
        x, y = plane(data, station["lon"], station["lat"])
        # 80 is the sidings end of Dejvicka, not a station of its own.
        out.append(f"{{{x:.1f},{y:.1f},{text(station['name'])},id = {text(station['id'])}"
                   f"{', part = true' if station['id'] == '80' else ''}}},")
    out.append("},\nother_stations = {")
    for station in data["metro_stations"]:
        point = plane(data, station["lon"], station["lat"])
        if plain(station["name"]) in names:
            continue
        near = playable(point, station["lines"])
        out.append(f"{{{point[0]:.1f},{point[1]:.1f},{text(station['name'])}{', near = true' if near else ''}}},")
    out.append("},\nsignals = {")
    for signal in data["game_signals"]:
        x, y = world(data, signal["world_x"], signal["world_y"])
        course = signal.get("heading")
        axis = math.radians(course if course is not None else signal["axis"])
        ahead = world(data, signal["world_x"] + 1e4 * math.cos(axis), signal["world_y"] + 1e4 * math.sin(axis))
        angle = math.atan2(ahead[1] - y, ahead[0] - x)
        out.append(f"{{{x:.1f},{y:.1f},{angle:.3f},{text(signal['key'])},{signal['id']},{'true' if course is not None else 'false'}}},")
    out.append("},\n}")
    return "\n".join(out) + "\n"


if __name__ == "__main__":
    TARGET.write_text(build(json.loads(SOURCE.read_text(encoding="utf-8"))), encoding="utf-8", newline="\n")
    print(TARGET)
