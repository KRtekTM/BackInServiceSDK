import json
import math
import struct
import sys
import time
import ctypes

sys.path.insert(0, r"H:\_projects\BackInServiceSDK\src")
from bis_telemetry.live import LiveReader, MEMORY_BASIC_INFORMATION, MEM_COMMIT, PAGE_GUARD

reader = LiveReader()
snap = reader.snapshot()
print("player", snap.train.name, snap.hud.station_text, snap.train.station_id, snap.train.spline_name)
print("wheel", snap.train.wheel_distance_front, "len", snap.train.spline_length_front)
print("train_location", snap.train.position)

pawn = reader._possessed_pawn()
tprops = reader._class_props(reader._uobj(pawn)["class_ptr"])
print("=== player spline-related props ===")
for key, (off, size) in sorted(tprops.items(), key=lambda item: item[0].lower()):
    low = key.lower()
    if any(tok in low for tok in ("spline", "wheel", "whell", "distance", "location", "route")):
        extra = ""
        if size == 8:
            extra = f" f64={reader.f64(pawn+off)} ptr={hex(reader.u64(pawn+off))}"
        elif size == 4:
            extra = f" f32={reader.f32(pawn+off)}"
        elif size == 24:
            extra = f" xyz={struct.unpack('<ddd', reader.read(pawn+off, 24))}"
        print(key, hex(off), size, extra)


def scan(class_names, limits, deadline_s=40.0):
    wanted = {}
    for name in class_names:
        index = reader.name_to_index.get(name)
        print("fname", name, index)
        if index is not None:
            wanted[index] = name
    found = {name: [] for name in class_names}
    needles = {struct.pack("<I", index): name for index, name in wanted.items()}
    deadline = time.time() + deadline_s
    addr = 0
    chunk = 2 * 1024 * 1024
    while addr < 0x00007FFFFFFFFFFF and time.time() < deadline:
        info = MEMORY_BASIC_INFORMATION()
        if not reader.k32.VirtualQueryEx(reader.handle, addr, ctypes.byref(info), ctypes.sizeof(info)):
            break
        writable = info.Protect & 0xCC
        if info.State == MEM_COMMIT and writable and not (info.Protect & PAGE_GUARD) and info.RegionSize:
            offset = 0
            while offset < info.RegionSize:
                size = min(chunk, info.RegionSize - offset)
                data = reader.read(info.BaseAddress + offset, size)
                if data:
                    for needle, name in needles.items():
                        if len(found[name]) >= limits.get(name, 80):
                            continue
                        start = 0
                        while len(found[name]) < limits.get(name, 80):
                            pos = data.find(needle, start)
                            if pos < 0:
                                break
                            abs_i = info.BaseAddress + offset + pos
                            if abs_i % 4 == 0 and pos >= 0x18:
                                obj = abs_i - 0x18
                                parsed = reader._uobj(obj)
                                if (
                                    parsed
                                    and parsed["class_name"] == name
                                    and not (parsed["flags"] & 0x10)
                                    and parsed["name"].startswith(name)
                                ):
                                    found[name].append(obj)
                            start = pos + 4
                offset += size
        nxt = info.BaseAddress + info.RegionSize
        if nxt <= addr:
            break
        addr = nxt
    return found


def root_transform(actor, props):
    if "RootComponent" not in props:
        return None
    root = reader.u64(actor + props["RootComponent"][0])
    robj = reader._uobj(root) if root else None
    if not robj:
        return None
    rprops = reader._class_props(robj["class_ptr"])
    loc = rot = None
    if "RelativeLocation" in rprops:
        loc = struct.unpack("<ddd", reader.read(root + rprops["RelativeLocation"][0], 24))
    if "RelativeRotation" in rprops:
        rot = struct.unpack("<ddd", reader.read(root + rprops["RelativeRotation"][0], 24))
    return loc, rot, rprops, root


def spline_points(actor, props):
    if "Spline" not in props:
        return []
    spline = reader.u64(actor + props["Spline"][0])
    sobj = reader._uobj(spline) if spline else None
    if not sobj:
        return []
    spprops = reader._class_props(sobj["class_ptr"])
    if "SplineCurves" not in spprops:
        return []
    off, size = spprops["SplineCurves"]
    curves = reader.read(spline + off, size)
    ptr, num, _ = struct.unpack_from("<Qii", curves, 0)
    pts = []
    if ptr and 0 < num < 800:
        for i in range(num):
            chunk = reader.read(ptr + i * 88, 88)
            if len(chunk) < 32:
                break
            pts.append(struct.unpack_from("<ddd", chunk, 8))
    return pts


found = scan(
    ["Rint_NAI_station_C", "koleje1_C", "RouteSpline"],
    {"Rint_NAI_station_C": 80, "koleje1_C": 80, "RouteSpline": 40},
)
print("counts", {k: len(v) for k, v in found.items()})

stations = []
print("=== stations ===")
if found["Rint_NAI_station_C"]:
    sample_props = reader._class_props(reader._uobj(found["Rint_NAI_station_C"][0])["class_ptr"])
    print("station props", sorted(sample_props))
for addr in found["Rint_NAI_station_C"]:
    parsed = reader._uobj(addr)
    props = reader._class_props(parsed["class_ptr"])
    sid = reader._fname_value(addr + props["Station ID"][0]) if "Station ID" in props else None
    smer = reader.u8(addr + props["smer1?"][0]) if "smer1?" in props else None
    tf = root_transform(addr, props)
    loc = tf[0] if tf else None
    rec = {
        "name": parsed["name"],
        "id": sid,
        "smer1": smer,
        "x": None if not loc else loc[0],
        "y": None if not loc else loc[1],
        "z": None if not loc else loc[2],
    }
    stations.append(rec)
    print(rec)

print("=== koleje1 sample ===")
tracks = []
for addr in found["koleje1_C"]:
    parsed = reader._uobj(addr)
    props = reader._class_props(parsed["class_ptr"])
    tf = root_transform(addr, props)
    pts = spline_points(addr, props)
    loc = tf[0] if tf else None
    rot = tf[1] if tf else None
    rec = {
        "name": parsed["name"],
        "root": loc,
        "rot": rot,
        "n": len(pts),
        "first": pts[0] if pts else None,
        "last": pts[-1] if pts else None,
    }
    tracks.append(rec)
    print(parsed["name"], "root", None if not loc else tuple(round(v, 1) for v in loc), "yaw", None if not rot else round(rot[1], 2), "pts", len(pts), "first", None if not pts else tuple(round(v, 1) for v in pts[0]), "last", None if not pts else tuple(round(v, 1) for v in pts[-1]))

print("=== RouteSpline class scan ===")
for addr in found["RouteSpline"]:
    parsed = reader._uobj(addr)
    print(parsed)

# player world estimate
spline_actor = reader.u64(pawn + tprops["current_splineBP_actor_front"][0])
sparsed = reader._uobj(spline_actor)
sprops = reader._class_props(sparsed["class_ptr"])
tf = root_transform(spline_actor, sprops)
pts = spline_points(spline_actor, sprops)
print("player spline", sparsed["name"], "root", tf[0] if tf else None, "rot", tf[1] if tf else None, "pts", len(pts))
wheel = snap.train.wheel_distance_front
print("wheel", wheel)

# cumulative local length
if pts:
    dist = 0.0
    samples = [(0.0, pts[0])]
    for a, b in zip(pts, pts[1:]):
        dist += math.dist(a, b)
        samples.append((dist, b))
    print("approx local length", dist, "reported", snap.train.spline_length_front)
    target = wheel or 0.0
    chosen = samples[0][1]
    for (d0, p0), (d1, p1) in zip(samples, samples[1:]):
        if d0 <= target <= d1 or d1 <= target <= d0:
            t = 0 if d1 == d0 else (target - d0) / (d1 - d0)
            chosen = tuple(p0[i] + (p1[i] - p0[i]) * t for i in range(3))
            break
    else:
        chosen = samples[-1][1] if target > samples[-1][0] else samples[0][1]
    print("local at wheel", chosen)
    if tf and tf[0] and tf[1]:
        yaw = math.radians(tf[1][1])
        lx, ly, lz = chosen
        wx = tf[0][0] + lx * math.cos(yaw) - ly * math.sin(yaw)
        wy = tf[0][1] + lx * math.sin(yaw) + ly * math.cos(yaw)
        print("world estimate yaw-only", wx, wy, tf[0][2] + lz)

out = {"stations": stations, "tracks": tracks, "player": {
    "hud": snap.hud.station_text,
    "station_id": snap.train.station_id,
    "spline": snap.train.spline_name,
    "wheel": snap.train.wheel_distance_front,
    "train_location": [snap.train.position.x, snap.train.position.y, snap.train.position.z],
}}
path = r"H:\_projects\BackInServiceSDK\_analysis\map_geometry_dump.json"
with open(path, "w", encoding="utf-8") as fh:
    json.dump(out, fh, ensure_ascii=False, indent=2)
print("wrote", path)
reader.close()
