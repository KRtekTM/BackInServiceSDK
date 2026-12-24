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


def scan(class_name, limit, deadline_s=40.0):
    index = reader.name_to_index.get(class_name)
    print("fname", class_name, index)
    if index is None:
        return []
    found = []
    needle = struct.pack("<I", index)
    deadline = time.time() + deadline_s
    addr = 0
    chunk = 2 * 1024 * 1024
    while addr < 0x00007FFFFFFFFFFF and time.time() < deadline and len(found) < limit:
        info = MEMORY_BASIC_INFORMATION()
        if not reader.k32.VirtualQueryEx(reader.handle, addr, ctypes.byref(info), ctypes.sizeof(info)):
            break
        writable = info.Protect & 0xCC
        if info.State == MEM_COMMIT and writable and not (info.Protect & PAGE_GUARD) and info.RegionSize:
            offset = 0
            while offset < info.RegionSize and len(found) < limit:
                size = min(chunk, info.RegionSize - offset)
                data = reader.read(info.BaseAddress + offset, size)
                if data:
                    start = 0
                    while len(found) < limit:
                        pos = data.find(needle, start)
                        if pos < 0:
                            break
                        abs_i = info.BaseAddress + offset + pos
                        if abs_i % 4 == 0 and pos >= 0x18:
                            obj = abs_i - 0x18
                            parsed = reader._uobj(obj)
                            if (
                                parsed
                                and parsed["class_name"] == class_name
                                and not (parsed["flags"] & 0x10)
                                and parsed["name"].startswith(class_name)
                            ):
                                found.append(obj)
                        start = pos + 4
                offset += size
        nxt = info.BaseAddress + info.RegionSize
        if nxt <= addr:
            break
        addr = nxt
    return found


def root_transform(actor, props):
    root = reader.u64(actor + props["RootComponent"][0])
    rprops = reader._class_props(reader._uobj(root)["class_ptr"])
    loc = struct.unpack("<ddd", reader.read(root + rprops["RelativeLocation"][0], 24))
    rot = struct.unpack("<ddd", reader.read(root + rprops["RelativeRotation"][0], 24))
    return loc, rot


def spline_points(actor, props):
    spline = reader.u64(actor + props["Spline"][0])
    spprops = reader._class_props(reader._uobj(spline)["class_ptr"])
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


def local_to_world(pt, loc, rot):
    yaw = math.radians(rot[1])
    lx, ly, lz = pt
    wx = loc[0] + lx * math.cos(yaw) - ly * math.sin(yaw)
    wy = loc[1] + lx * math.sin(yaw) + ly * math.cos(yaw)
    return (wx, wy, loc[2] + lz)


def interp_distance(pts, distance):
    if not pts:
        return None
    if distance <= 0:
        return pts[0]
    travelled = 0.0
    for a, b in zip(pts, pts[1:]):
        seg = math.dist(a, b)
        if travelled + seg >= distance:
            t = 0 if seg == 0 else (distance - travelled) / seg
            return tuple(a[i] + (b[i] - a[i]) * t for i in range(3))
        travelled += seg
    return pts[-1]


tracks = []
for addr in scan("koleje1_C", 120):
    parsed = reader._uobj(addr)
    props = reader._class_props(parsed["class_ptr"])
    loc, rot = root_transform(addr, props)
    pts = spline_points(addr, props)
    world = [local_to_world(p, loc, rot) for p in pts]
    tracks.append({
        "name": parsed["name"],
        "root": loc,
        "rot": rot,
        "local": pts,
        "world": world,
    })
    print(parsed["name"], "pts", len(pts), "pitch/roll", round(rot[0], 2), round(rot[2], 2),
          "world0", None if not world else tuple(round(v, 1) for v in world[0]),
          "worldN", None if not world else tuple(round(v, 1) for v in world[-1]))

print("tracks", len(tracks))

# station name props from first few stations
stations = scan("Rint_NAI_station_C", 8, 25)
for addr in stations[:4]:
    parsed = reader._uobj(addr)
    props = reader._class_props(parsed["class_ptr"])
    print("station", parsed["name"], "id", reader._fname_value(addr + props["Station ID"][0]) if "Station ID" in props else None)
    for key in ("station", "Type"):
        if key in props:
            off, size = props[key]
            print(" ", key, size, "fname", reader._fname_value(addr + off) if size >= 8 else None, "i32", reader.i32(addr + off) if size == 4 else None)

print("=== trains world ===")
for train in snap.trains:
    print(train.name, "pos", train.position.x, train.position.y, "wheel", train.wheel_distance_front, "spline", train.spline_name, "station", train.station_id, "dest", train.destination, "speed", train.speed)

# compute world for possessed and a few others using live actors
for addr in reader.train_actors:
    parsed = reader._uobj(addr)
    if not parsed or parsed["class_name"] not in {"BP_Train_8171_C", "BP_Train_Master_TM_NewOVRDRW_V2_C"}:
        continue
    props = reader._class_props(parsed["class_ptr"])
    spline_actor = reader.u64(addr + props["current_splineBP_actor_front"][0]) if "current_splineBP_actor_front" in props else 0
    sobj = reader._uobj(spline_actor) if spline_actor else None
    wheel = reader.f64(addr + props["Front Whell Distance"][0]) if "Front Whell Distance" in props else None
    world = None
    if sobj and "Spline" in reader._class_props(sobj["class_ptr"]):
        sprops = reader._class_props(sobj["class_ptr"])
        loc, rot = root_transform(spline_actor, sprops)
        pts = spline_points(spline_actor, sprops)
        local = interp_distance(pts, wheel or 0.0)
        if local:
            world = local_to_world(local, loc, rot)
    print("world", parsed["name"], "spline", None if not sobj else sobj["name"], "wheel", None if wheel is None else round(wheel, 1), "world", None if not world else tuple(round(v, 1) for v in world))

out = {"tracks": tracks}
with open(r"H:\_projects\BackInServiceSDK\_analysis\track_dump.json", "w", encoding="utf-8") as fh:
    json.dump(out, fh)
print("wrote tracks", len(tracks))
reader.close()
