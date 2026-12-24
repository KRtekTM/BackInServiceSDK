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

# get class ptr from a train's current spline
class_ptr = 0
for addr in reader.train_actors:
    parsed = reader._uobj(addr)
    if not parsed:
        continue
    props = reader._class_props(parsed["class_ptr"])
    if "current_splineBP_actor_front" not in props:
        continue
    spline_actor = reader.u64(addr + props["current_splineBP_actor_front"][0])
    sobj = reader._uobj(spline_actor) if spline_actor else None
    if sobj and sobj.get("class_name") == "koleje1_C":
        class_ptr = sobj["class_ptr"]
        print("sample", sobj["name"], hex(class_ptr))
        break

if not class_ptr:
    raise SystemExit("no koleje class ptr")

found = []
seen = set()
needle = struct.pack("<Q", class_ptr)
deadline = time.time() + 45
addr = 0
chunk = 2 * 1024 * 1024
while addr < 0x00007FFFFFFFFFFF and time.time() < deadline and len(found) < 250:
    info = MEMORY_BASIC_INFORMATION()
    if not reader.k32.VirtualQueryEx(reader.handle, addr, ctypes.byref(info), ctypes.sizeof(info)):
        break
    writable = info.Protect & 0xCC
    if info.State == MEM_COMMIT and writable and not (info.Protect & PAGE_GUARD) and info.RegionSize:
        offset = 0
        while offset < info.RegionSize and len(found) < 250:
            size = min(chunk, info.RegionSize - offset)
            data = reader.read(info.BaseAddress + offset, size)
            if data:
                start = 0
                while len(found) < 250:
                    pos = data.find(needle, start)
                    if pos < 0:
                        break
                    abs_i = info.BaseAddress + offset + pos
                    if abs_i % 8 == 0 and pos >= 0x10:
                        obj = abs_i - 0x10
                        if obj not in seen:
                            parsed = reader._uobj(obj)
                            if parsed and parsed["class_ptr"] == class_ptr and not (parsed["flags"] & 0x10):
                                seen.add(obj)
                                found.append(obj)
                    start = pos + 8
            offset += size
    nxt = info.BaseAddress + info.RegionSize
    if nxt <= addr:
        break
    addr = nxt

print("instances", len(found))
tracks = []
for obj in found:
    parsed = reader._uobj(obj)
    props = reader._class_props(parsed["class_ptr"])
    if "RootComponent" not in props or "Spline" not in props:
        print("skip", parsed["name"])
        continue
    root = reader.u64(obj + props["RootComponent"][0])
    robj = reader._uobj(root) if root else None
    spline = reader.u64(obj + props["Spline"][0])
    sobj = reader._uobj(spline) if spline else None
    if not robj or not sobj:
        print("skip empty", parsed["name"])
        continue
    rprops = reader._class_props(robj["class_ptr"])
    loc = struct.unpack("<ddd", reader.read(root + rprops["RelativeLocation"][0], 24))
    rot = struct.unpack("<ddd", reader.read(root + rprops["RelativeRotation"][0], 24))
    spprops = reader._class_props(sobj["class_ptr"])
    if "SplineCurves" not in spprops:
        print("skip curves", parsed["name"])
        continue
    off, size = spprops["SplineCurves"]
    curves = reader.read(spline + off, size)
    ptr, num, _ = struct.unpack_from("<Qii", curves, 0)
    pts = []
    if ptr and 0 < num < 800:
        for i in range(num):
            chunkb = reader.read(ptr + i * 88, 88)
            if len(chunkb) < 32:
                break
            pts.append(struct.unpack_from("<ddd", chunkb, 8))
    # Detect world-space points: large coordinates while local-style tracks start near origin.
    max_abs = max((max(abs(p[0]), abs(p[1])) for p in pts), default=0)
    localish = max_abs < 500000 and (not pts or math.hypot(pts[0][0], pts[0][1]) < 200000)
    # Prefer transform when root is far from origin or first point is near origin.
    use_local = math.hypot(loc[0], loc[1]) > 1000 or (pts and math.hypot(pts[0][0], pts[0][1]) < 5000)
    if math.hypot(loc[0], loc[1]) < 1000 and max_abs > 50000:
        use_local = False
    yaw = math.radians(rot[1])
    world = []
    for lx, ly, lz in pts:
        if use_local:
            wx = loc[0] + lx * math.cos(yaw) - ly * math.sin(yaw)
            wy = loc[1] + lx * math.sin(yaw) + ly * math.cos(yaw)
            wz = loc[2] + lz
        else:
            wx, wy, wz = lx, ly, lz
        world.append((wx, wy, wz))
    tracks.append({
        "name": parsed["name"],
        "root": loc,
        "rot": rot,
        "use_local": use_local,
        "world": world,
    })
    print(parsed["name"], "pts", len(pts), "local", use_local, "root", tuple(round(v, 1) for v in loc),
          "w0", None if not world else tuple(round(v, 1) for v in world[0]))

with open(r"H:\_projects\BackInServiceSDK\_analysis\track_dump_all.json", "w", encoding="utf-8") as fh:
    json.dump({"tracks": tracks}, fh)
print("wrote", len(tracks))
reader.close()
