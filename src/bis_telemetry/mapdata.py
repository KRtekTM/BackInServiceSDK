from __future__ import annotations

import json
import math
from functools import lru_cache
from pathlib import Path
from typing import Any


def map_file() -> Path | None:
    here = Path(__file__).resolve()
    for parent in here.parents:
        candidate = parent / "data" / "prague_metro.json"
        if candidate.exists():
            return candidate
    return None


@lru_cache(maxsize=1)
def load_map() -> dict[str, Any]:
    path = map_file()
    if path is None:
        return {}
    return json.loads(path.read_text(encoding="utf-8"))


def world_to_lonlat(x: float | None, y: float | None) -> tuple[float, float] | None:
    if x is None or y is None:
        return None
    payload = load_map()
    transform = payload.get("transform") or {}
    try:
        lat0 = float(transform["lat0"])
        lon0 = float(transform["lon0"])
        mx = float(transform["mx"])
        my = float(transform["my"])
        a = float(transform["a"])
        b = float(transform["b"])
        tx = float(transform["tx"])
        ty = float(transform["ty"])
        flip_y = bool(transform.get("flip_y"))
    except (KeyError, TypeError, ValueError):
        return None
    gx = float(x)
    gy = -float(y) if flip_y else float(y)
    east = a * gx - b * gy + tx
    north = b * gx + a * gy + ty
    return (lon0 + east / mx, lat0 + north / my)


def lonlat_to_world(lon: float | None, lat: float | None) -> tuple[float, float] | None:
    if lon is None or lat is None:
        return None
    payload = load_map()
    transform = payload.get("transform") or {}
    try:
        lat0 = float(transform["lat0"])
        lon0 = float(transform["lon0"])
        mx = float(transform["mx"])
        my = float(transform["my"])
        a = float(transform["a"])
        b = float(transform["b"])
        tx = float(transform["tx"])
        ty = float(transform["ty"])
        flip_y = bool(transform.get("flip_y"))
    except (KeyError, TypeError, ValueError):
        return None
    east = (float(lon) - lon0) * mx - tx
    north = (float(lat) - lat0) * my - ty
    det = a * a + b * b
    if det == 0:
        return None
    if flip_y:
        # east = a*x + b*y, north = b*x - a*y
        x = (a * east + b * north) / det
        y = (b * east - a * north) / det
    else:
        # east = a*x - b*y, north = b*x + a*y
        x = (a * east + b * north) / det
        y = (-b * east + a * north) / det
    return (x, y)


def station_name(station_id: str | None) -> str | None:
    if not station_id:
        return None
    for item in load_map().get("game_stations") or []:
        if str(item.get("id")) == str(station_id):
            name = item.get("name")
            return str(name) if name else None
    return None


def _track_world_points(track: dict[str, Any]) -> list[tuple[float, float]]:
    points: list[tuple[float, float]] = []
    for item in track.get("coordinates") or []:
        if not isinstance(item, (list, tuple)) or len(item) < 2:
            continue
        mapped = lonlat_to_world(item[0], item[1])
        if mapped:
            points.append(mapped)
    return points


def _polyline_length(points: list[tuple[float, float]]) -> float:
    return sum(math.dist(start, end) for start, end in zip(points, points[1:]))


def _point_at_distance(
    points: list[tuple[float, float]], distance: float
) -> tuple[float, float] | None:
    if not points:
        return None
    if distance <= 0:
        return points[0]
    travelled = 0.0
    for start, end in zip(points, points[1:]):
        segment = math.dist(start, end)
        if travelled + segment >= distance:
            t = 0.0 if segment == 0 else (distance - travelled) / segment
            return (start[0] + (end[0] - start[0]) * t, start[1] + (end[1] - start[1]) * t)
        travelled += segment
    return points[-1]


def _closest_distance_along(
    points: list[tuple[float, float]], x: float, y: float
) -> float | None:
    if len(points) < 2:
        return None
    best_dist = None
    best_along = 0.0
    travelled = 0.0
    for start, end in zip(points, points[1:]):
        vx = end[0] - start[0]
        vy = end[1] - start[1]
        segment = math.hypot(vx, vy)
        if segment == 0:
            continue
        t = ((x - start[0]) * vx + (y - start[1]) * vy) / (segment * segment)
        t = 0.0 if t < 0 else 1.0 if t > 1 else t
        px = start[0] + vx * t
        py = start[1] + vy * t
        dist = math.hypot(x - px, y - py)
        if best_dist is None or dist < best_dist:
            best_dist = dist
            best_along = travelled + segment * t
        travelled += segment
    return best_along


def world_on_game_track(
    spline_name: str | None,
    lon: float | None,
    lat: float | None,
    offset_cm: float,
) -> tuple[float, float] | None:
    world = lonlat_to_world(lon, lat)
    if world is None:
        return None
    tracks = list(load_map().get("game_tracks") or [])
    chosen = None
    if spline_name:
        chosen = next((item for item in tracks if item.get("name") == spline_name), None)
    if chosen is None:
        best = None
        best_dist = None
        for track in tracks:
            points = _track_world_points(track)
            along = _closest_distance_along(points, world[0], world[1])
            if along is None:
                continue
            point = _point_at_distance(points, along)
            if point is None:
                continue
            dist = math.dist(world, point)
            if best_dist is None or dist < best_dist:
                best_dist = dist
                best = track
        chosen = best
    if chosen is None:
        return None
    points = _track_world_points(chosen)
    along = _closest_distance_along(points, world[0], world[1])
    if along is None:
        return None
    length = _polyline_length(points)
    target = along + float(offset_cm)
    if target > length:
        target = along - float(offset_cm)
    target = 0.0 if target < 0 else length if target > length else target
    return _point_at_distance(points, target)
