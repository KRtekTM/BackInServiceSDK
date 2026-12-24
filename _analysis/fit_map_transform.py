import json
import math

stations_wgs = {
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

dump = json.load(open(r"H:\_projects\BackInServiceSDK\_analysis\map_geometry_dump.json", encoding="utf-8"))
by_id = {}
for rec in dump["stations"]:
    if rec["id"] and rec["x"] is not None:
        by_id.setdefault(rec["id"], []).append(rec)

print("station ids:")
centroids = {}
for sid, items in sorted(by_id.items(), key=lambda kv: int(kv[0]) if kv[0].isdigit() else 999):
    xs = [i["x"] for i in items]
    ys = [i["y"] for i in items]
    cx, cy = sum(xs) / len(xs), sum(ys) / len(ys)
    centroids[sid] = (cx, cy)
    print(sid, "n", len(items), "centroid", round(cx, 1), round(cy, 1), "smer", [i["smer1"] for i in items])

# assumed order 13 -> 2
order = [
    ("13", "Dejvická"),
    ("12", "Hradčanská"),
    ("11", "Malostranská"),
    ("10", "Staroměstská"),
    ("9", "Můstek"),
    ("8", "Muzeum"),
    ("7", "Náměstí Míru"),
    ("6", "Jiřího z Poděbrad"),
    ("5", "Flora"),
    ("4", "Želivského"),
    ("3", "Strašnická"),
    ("2", "Skalka"),
]

lat0 = 50.08
lon0 = 14.45
mx = 111320 * math.cos(math.radians(lat0))
my = 110540

def to_m(lon, lat):
    return ((lon - lon0) * mx, (lat - lat0) * my)

pairs = []
for sid, name in order:
    if sid not in centroids:
        print("missing id", sid)
        continue
    gx, gy = centroids[sid]
    lon, lat = stations_wgs[name]
    px, py = to_m(lon, lat)
    pairs.append((sid, name, gx, gy, px, py))

# similarity: [px] = [a -b; b a] [gx] + [tx]
# or with y flip
def fit(flip_y=False):
    src = []
    dst = []
    for _, _, gx, gy, px, py in pairs:
        src.append((gx, -gy if flip_y else gy))
        dst.append((px, py))
    n = len(src)
    sx = sum(p[0] for p in src) / n
    sy = sum(p[1] for p in src) / n
    dx = sum(p[0] for p in dst) / n
    dy = sum(p[1] for p in dst) / n
    num_a = num_b = den = 0.0
    for (x, y), (u, v) in zip(src, dst):
        x -= sx; y -= sy; u -= dx; v -= dy
        num_a += x * u + y * v
        num_b += x * v - y * u
        den += x * x + y * y
    a = num_a / den
    b = num_b / den
    tx = dx - (a * sx - b * sy)
    ty = dy - (b * sx + a * sy)
    errs = []
    for sid, name, gx, gy, px, py in pairs:
        x, y = gx, (-gy if flip_y else gy)
        u = a * x - b * y + tx
        v = b * x + a * y + ty
        err = math.hypot(u - px, v - py)
        errs.append((err, sid, name, u, v, px, py))
    return a, b, tx, ty, errs

for flip in (False, True):
    a, b, tx, ty, errs = fit(flip)
    scale = math.hypot(a, b)
    rot = math.degrees(math.atan2(b, a))
    print("\nflip_y", flip, "scale", scale, "rot_deg", rot)
    for err, sid, name, u, v, px, py in errs:
        print(f"  {sid} {name}: err_m {err:.1f}")
    print("  mean", sum(e[0] for e in errs) / len(errs), "max", max(e[0] for e in errs))

# nearest name without assuming order
print("\nnearest after flip fit")
a, b, tx, ty, errs = fit(True)
for sid, (gx, gy) in centroids.items():
    x, y = gx, -gy
    u = a * x - b * y + tx
    v = b * x + a * y + ty
    best = min(stations_wgs.items(), key=lambda kv: math.hypot(*(to_m(*kv[1])[i] - (u, v)[i] for i in (0, 1))))
    print(sid, "->", best[0], "game", round(gx,1), round(gy,1))
