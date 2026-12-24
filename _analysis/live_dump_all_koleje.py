import json
import math
import struct
import sys
import time
import ctypes

sys.path.insert(0, r"H:\_projects\BackInServiceSDK\src")
from bis_telemetry.live import LiveReader, MEMORY_BASIC_INFORMATION, MEM_COMMIT, PAGE_GUARD

reader = LiveReader()
reader.snapshot()
index = reader.name_to_index["koleje1_C"]
found = []
seen = set()
needle = struct.pack("<I", index)
deadline = time.time() + 40
addr = 0
chunk = 2 * 1024 * 1024
while addr < 0x00007FFFFFFFFFFF and time.time() < deadline and len(found) < 200:
    info = MEMORY_BASIC_INFORMATION()
    if not reader.k32.VirtualQueryEx(reader.handle, addr, ctypes.byref(info), ctypes.sizeof(info)):
        break
    writable = info.Protect & 0xCC
    if info.State == MEM_COMMIT and writable and not (info.Protect & PAGE_GUARD) and info.RegionSize:
        offset = 0
        while offset < info.RegionSize and len(found) < 200:
            size = min(chunk, info.RegionSize - offset)
            data = reader.read(info.BaseAddress + offset, size)
            if data:
                start = 0
                while len(found) < 200:
                    pos = data.find(needle, start)
                    if pos < 0:
                        break
                    abs_i = info.BaseAddress + offset + pos
                    if abs_i % 4 == 0 and pos >= 0x18:
                        obj = abs_i - 0x18
                        if obj not in seen:
                            parsed = reader._uobj(obj)
                            if parsed and parsed["class_name"] == "koleje1_C" and not (parsed["flags"] & 0x10):
                                seen.add(obj)
                                found.append(obj)
                    start = pos + 4
            offset += size
    nxt = info.BaseAddress + info.RegionSize
    if nxt <= addr:
        break
    addr = nxt

print("koleje1_C instances", len(found))
tracks = []
for addr in found:
    parsed = reader._uobj(addr)
    props = reader._class_props(parsed["class_ptr"])
    if "RootComponent" not in props or "Spline" not in props:
        print("skip", parsed["name"], "missing props")
        continue
    root = reader.u64(addr + props["RootComponent"][0])
    rprops = reader._class_props(reader._uobj(root)["class_ptr"])
    loc = struct.unpack("<ddd", reader.read(root + rprops["RelativeLocation"][0], 24))
    rot = struct.unpack("<ddd", reader.read(root + rprops["RelativeRotation"][0], 24))
    spline = reader.u64(addr + props["Spline"][0])
    spprops = reader._class_props(reader._uobj(spline)["class_ptr"])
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
    yaw = math.radians(rot[1])
    world = []
    for lx, ly, lz in pts:
        wx = loc[0] + lx * math.cos(yaw) - ly * math.sin(yaw)
        wy = loc[1] + lx * math.sin(yaw) + ly * math.cos(yaw)
        world.append((wx, wy, loc[2] + lz))
    tracks.append({"name": parsed["name"], "root": loc, "rot": rot, "world": world})
    print(parsed["name"], "pts", len(pts), "root", tuple(round(v, 1) for v in loc))

with open(r"H:\_projects\BackInServiceSDK\_analysis\track_dump_all.json", "w", encoding="utf-8") as fh:
    json.dump({"tracks": tracks}, fh)
print("wrote", len(tracks))
reader.close()
