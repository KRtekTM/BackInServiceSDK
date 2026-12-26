"""Leads the lines of the live map along the running tracks of the game.

Reads and rewrites data/prague_metro.json: where the game has tracks, the line
gets ``tracks`` (one polyline per direction) and its ``coordinates`` follow the
middle between them from ``track_start`` on. The rest keeps its approximate
shape from OpenStreetMap.
"""
import json
import math
from pathlib import Path

MAP = Path(__file__).resolve().parents[1] / "data" / "prague_metro.json"
LON0, LAT0, MX, MY = 14.45, 50.08, 71435.97914685917, 110540.0
STEP_M, TOLERANCE_M = 4.0, 0.25
# West to east, as the running tracks follow each other; "-" is a track the
# game leads the other way.
RUNNING = {"A": [
    ["-koleje1_C_5", "-koleje1_C_6", "-koleje1_C_30", "-koleje1_C_14", "-koleje1_C_18", "-koleje1_C_38",
     "-koleje1_C_26", "-koleje1_C_39", "-RouteSpline_1"],
    ["-koleje1_C_13", "-koleje1_C_3", "-koleje1_C_31", "-koleje1_C_15", "-koleje1_C_4", "-koleje1_C_37",
     "-koleje1_C_24", "-koleje1_C_40", "-RouteSpline_0"],
]}


def metres(coord):
    return ((coord[0] - LON0) * MX, (coord[1] - LAT0) * MY)


def degrees(point):
    return [round(LON0 + point[0] / MX, 7), round(LAT0 + point[1] / MY, 7)]


def dense(points):
    out = [points[0]]
    for a, b in zip(points, points[1:]):
        steps = max(1, math.ceil(math.dist(a, b) / STEP_M))
        out += [(a[0] + (b[0] - a[0]) * i / steps, a[1] + (b[1] - a[1]) * i / steps) for i in range(1, steps + 1)]
    return out


def closest(point, points):
    return min(range(len(points)), key=lambda index: math.dist(point, points[index]))


def joined(parts):
    """One polyline; each part is left where it comes nearest to the next one."""
    out, gaps = parts[0], []
    for part in parts[1:]:
        pairs = [(math.dist(point, part[near]), index, near)
                 for index, point in enumerate(out) for near in [closest(point, part)]]
        best = min(pairs)[0]
        # The last such place: overlapping tracks touch along a whole stretch.
        gap, index, near = max((pair for pair in pairs if pair[0] <= best + 0.3), key=lambda pair: pair[1])
        gaps.append(round(gap, 1))
        out = out[:index + 1] + part[near:]
    return out, gaps


def simplified(points):
    keep, stack = {0, len(points) - 1}, [(0, len(points) - 1)]
    while stack:
        first, last = stack.pop()
        a, b = points[first], points[last]
        length = math.dist(a, b) or 1e-9
        worst, at = 0.0, None
        for index in range(first + 1, last):
            p = points[index]
            away = abs((b[0] - a[0]) * (a[1] - p[1]) - (a[0] - p[0]) * (b[1] - a[1])) / length
            if away > worst:
                worst, at = away, index
        if at is not None and worst > TOLERANCE_M:
            keep.add(at)
            stack += [(first, at), (at, last)]
    return [points[index] for index in sorted(keep)]


def main():
    payload = json.loads(MAP.read_text(encoding="utf-8"))
    tracks = {}
    for track in payload["game_tracks"]:
        tracks.setdefault(track["name"], dense([metres(coord) for coord in track["coordinates"]]))
    for line in payload["metro_lines"]:
        if line["ref"] not in RUNNING:
            continue
        ways = []
        for names in RUNNING[line["ref"]]:
            way, gaps = joined([tracks[name.lstrip("-")][::-1 if name[0] == "-" else 1] for name in names])
            print(line["ref"], "joints [m]:", gaps, "length [m]:", round(sum(map(math.dist, way, way[1:]))))
            ways.append(way)
        middle = []
        for point in ways[0]:
            other = ways[1][closest(point, ways[1])]
            middle.append(((point[0] + other[0]) / 2, (point[1] + other[1]) / 2))
        line["tracks"] = [[degrees(point) for point in simplified(way)] for way in ways]
        # Kept from OpenStreetMap: what lies west of the first track.
        west = min(point[0] for point in middle)
        rest = [coord for coord in line["coordinates"] if metres(coord)[0] < west - 50]
        line["track_start"] = len(rest)
        line["coordinates"] = rest + [degrees(point) for point in simplified(middle)]
    MAP.write_text(json.dumps(payload, ensure_ascii=False, indent=2), encoding="utf-8", newline="\n")


if __name__ == "__main__":
    main()
