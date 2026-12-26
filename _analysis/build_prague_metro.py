import json
import math
import urllib.request
from pathlib import Path

ROOT = Path(r"H:\_projects\BackInServiceSDK")
STATIONS_URL = "https://metroteca.com/data/cities/prague/stations.geojson"
LINES_URL = "https://metroteca.com/data/cities/prague/lines.geojson"
RIVERS_URL = (
    "https://nominatim.openstreetmap.org/search"
    "?q=Vltava&format=json&polygon_geojson=1&limit=3&accept-language=cs"
)
# Clip extent for the river geometry: far beyond the metro bbox, so the Vltava
# flows well past Prague borders on the live map.
RIVER_LON_MIN, RIVER_LON_MAX = 13.90, 14.90
RIVER_LAT_MIN, RIVER_LAT_MAX = 49.70, 50.40
RIVER_LABEL_TARGET = (14.415, 50.087)

STATION_NAMES = {
    "2": "Skalka",
    "3": "Strašnická",
    "4": "Želivského",
    "5": "Flora",
    "6": "Jiřího z Poděbrad",
    "7": "Náměstí Míru",
    "8": "Muzeum",
    "9": "Můstek",
    "10": "Staroměstská",
    "11": "Malostranská",
    "12": "Hradčanská",
    "13": "Dejvická",
    "80": "Dejvická",
}

WGS = {
    "Dejvická": (14.3930646, 50.1004626),
    "Hradčanská": (14.4031773, 50.097441),
    "Malostranská": (14.4093203, 50.0915233),
    "Staroměstská": (14.417628, 50.0882161),
    "Můstek": (14.4243604, 50.0836872),
    "Muzeum": (14.4316586, 50.0794841),
    "Náměstí Míru": (14.4390755, 50.0752993),
    "Jiřího z Poděbrad": (14.4507304, 50.0777115),
    "Flora": (14.461236111111, 50.077630555556),
    "Želivského": (14.4759414, 50.078171),
    "Strašnická": (14.4907502, 50.072965),
    "Skalka": (14.5079667, 50.0684647),
}

ORDER = ["13", "12", "11", "10", "9", "8", "7", "6", "5", "4", "3", "2"]
LAT0 = 50.08
LON0 = 14.45
MX = 111320 * math.cos(math.radians(LAT0))
MY = 110540.0


def fetch_json(url: str):
    request = urllib.request.Request(url, headers={"User-Agent": "BackInServiceSDK/0.1 (map underlay)"})
    with urllib.request.urlopen(request, timeout=30) as response:
        return json.loads(response.read().decode("utf-8"))


def to_m(lon, lat):
    return ((lon - LON0) * MX, (lat - LAT0) * MY)


def fit(pairs):
    src = [(gx, -gy) for _, _, gx, gy, _, _ in pairs]
    dst = [(px, py) for _, _, _, _, px, py in pairs]
    n = len(src)
    sx = sum(p[0] for p in src) / n
    sy = sum(p[1] for p in src) / n
    dx = sum(p[0] for p in dst) / n
    dy = sum(p[1] for p in dst) / n
    num_a = num_b = den = 0.0
    for (x, y), (u, v) in zip(src, dst):
        x -= sx
        y -= sy
        u -= dx
        v -= dy
        num_a += x * u + y * v
        num_b += x * v - y * u
        den += x * x + y * y
    a = num_a / den
    b = num_b / den
    tx = dx - (a * sx - b * sy)
    ty = dy - (b * sx + a * sy)
    return a, b, tx, ty


def _in_river_bbox(lon, lat):
    return RIVER_LON_MIN <= lon <= RIVER_LON_MAX and RIVER_LAT_MIN <= lat <= RIVER_LAT_MAX


def _river_crossing(a, b):
    candidates = []
    (x1, y1), (x2, y2) = a, b
    dx, dy = x2 - x1, y2 - y1
    if dx:
        for bound in (RIVER_LON_MIN, RIVER_LON_MAX):
            t = (bound - x1) / dx
            if 0 < t < 1:
                candidates.append((t, (bound, y1 + t * dy)))
    if dy:
        for bound in (RIVER_LAT_MIN, RIVER_LAT_MAX):
            t = (bound - y1) / dy
            if 0 < t < 1:
                candidates.append((t, (x1 + t * dx, bound)))
    if not candidates:
        return None
    candidates.sort(key=lambda item: item[0])
    return candidates[0][1]


def _clip_river_linestring(points):
    segments = []
    current = []
    prev = None
    for pt in points:
        lon, lat = pt[0], pt[1]
        if _in_river_bbox(lon, lat):
            if prev is not None and not _in_river_bbox(*prev):
                mid = _river_crossing(prev, (lon, lat))
                if mid is not None and current and current[-1] != list(mid):
                    current.append([round(mid[0], 7), round(mid[1], 7)])
            current.append([round(lon, 7), round(lat, 7)])
        elif prev is not None and _in_river_bbox(*prev):
            mid = _river_crossing(prev, (lon, lat))
            if mid is not None:
                current.append([round(mid[0], 7), round(mid[1], 7)])
            if len(current) >= 2:
                segments.append(current)
            current = []
        prev = (lon, lat)
    if len(current) >= 2:
        segments.append(current)
    return segments


def fetch_rivers():
    results = fetch_json(RIVERS_URL)
    geojson = next(
        r for r in results if r.get("name") == "Vltava" and r.get("osm_type") == "relation"
    )["geojson"]
    assert geojson["type"] == "MultiLineString"
    segments = []
    for line in geojson["coordinates"]:
        segments.extend(_clip_river_linestring(line))
    cleaned = []
    for seg in segments:
        out = []
        for pt in seg:
            if not out or out[-1] != pt:
                out.append(pt)
        if len(out) >= 2:
            cleaned.append(out)
    assert cleaned, "no Vltava geometry inside the map extent"
    label = min(
        (pt for seg in cleaned for pt in seg),
        key=lambda pt: (pt[0] - RIVER_LABEL_TARGET[0]) ** 2
        + (pt[1] - RIVER_LABEL_TARGET[1]) ** 2,
    )
    return [{"name": "Vltava", "label": label, "segments": cleaned}]


def world_to_lonlat(x, y, a, b, tx, ty):
    gx, gy = x, -y
    u = a * gx - b * gy + tx
    v = b * gx + a * gy + ty
    return (LON0 + u / MX, LAT0 + v / MY)


def main():
    stations_geo = fetch_json(STATIONS_URL)
    lines_geo = fetch_json(LINES_URL)
    dump = json.loads((ROOT / "_analysis" / "map_geometry_dump.json").read_text(encoding="utf-8"))
    tracks_dump = json.loads((ROOT / "_analysis" / "track_dump_all.json").read_text(encoding="utf-8"))

    by_id = {}
    for rec in dump["stations"]:
        if rec.get("id") and rec.get("x") is not None:
            by_id.setdefault(rec["id"], []).append(rec)

    centroids = {}
    for sid, items in by_id.items():
        centroids[sid] = (
            sum(i["x"] for i in items) / len(items),
            sum(i["y"] for i in items) / len(items),
        )

    pairs = []
    for sid in ORDER:
        name = STATION_NAMES[sid]
        gx, gy = centroids[sid]
        lon, lat = WGS[name]
        px, py = to_m(lon, lat)
        pairs.append((sid, name, gx, gy, px, py))
    a, b, tx, ty = fit(pairs)

    game_stations = []
    for sid, (gx, gy) in sorted(centroids.items(), key=lambda kv: int(kv[0]) if kv[0].isdigit() else 999):
        lon, lat = world_to_lonlat(gx, gy, a, b, tx, ty)
        game_stations.append({
            "id": sid,
            "name": STATION_NAMES.get(sid, sid),
            "world_x": gx,
            "world_y": gy,
            "lon": lon,
            "lat": lat,
            "line": "A",
        })

    game_tracks = []
    for track in tracks_dump["tracks"]:
        coords = []
        for x, y, _z in track["world"]:
            lon, lat = world_to_lonlat(x, y, a, b, tx, ty)
            coords.append([round(lon, 7), round(lat, 7)])
        if len(coords) >= 2:
            game_tracks.append({"name": track["name"], "coordinates": coords})

    metro_stations = []
    for feature in stations_geo["features"]:
        props = feature["properties"]
        lines = props.get("lines") or []
        if not lines:
            continue
        lon, lat = feature["geometry"]["coordinates"]
        metro_stations.append({
            "name": props.get("name"),
            "lines": lines,
            "lon": lon,
            "lat": lat,
        })

    metro_lines = []
    for feature in lines_geo["features"]:
        props = feature["properties"]
        metro_lines.append({
            "ref": props.get("ref"),
            "name": props.get("name"),
            "colour": props.get("colour"),
            "coordinates": feature["geometry"]["coordinates"],
        })

    rivers = fetch_rivers()

    payload = {
        "attribution": "Stanice, linky a Vltava: © OpenStreetMap contributors, ODbL 1.0 (Metroteca). Herní koleje, ID stanic a návěstidla: živé čtení Back in Service 24. a 26. 12. 2026.",
        "transform": {
            "lat0": LAT0,
            "lon0": LON0,
            "mx": MX,
            "my": MY,
            "flip_y": True,
            "a": a,
            "b": b,
            "tx": tx,
            "ty": ty,
        },
        "metro_lines": metro_lines,
        "rivers": rivers,
        "metro_stations": metro_stations,
        "game_stations": game_stations,
        "game_tracks": game_tracks,
        "game_line_ids": ORDER,
    }
    out = ROOT / "data" / "prague_metro.json"
    # The signals were read from the running game separately; keep them.
    payload["game_signals"] = json.loads(out.read_text(encoding="utf-8"))["game_signals"]
    out.write_text(json.dumps(payload, ensure_ascii=False, indent=2), encoding="utf-8")
    print("wrote", out, "stations", len(game_stations), "tracks", len(game_tracks))
    for sid, name, gx, gy, px, py in pairs:
        lon, lat = world_to_lonlat(gx, gy, a, b, tx, ty)
        err_lon, err_lat = WGS[name]
        print(sid, name, "->", round(lon, 6), round(lat, 6), "target", err_lon, err_lat)


if __name__ == "__main__":
    main()
