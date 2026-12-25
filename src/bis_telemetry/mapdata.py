from __future__ import annotations

import json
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
