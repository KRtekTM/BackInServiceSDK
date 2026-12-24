import struct
import sys
import time

sys.path.insert(0, r"H:\_projects\BackInServiceSDK\src")
from bis_telemetry.live import LiveReader, MEMORY_BASIC_INFORMATION, MEM_COMMIT, PAGE_GUARD
import ctypes

reader = LiveReader()
snap = reader.snapshot()
pawn = reader._possessed_pawn()
parsed = reader._uobj(pawn)
tprops = reader._class_props(parsed["class_ptr"])
print("train_location", snap.train.position)
print("hud", snap.hud.station_text, "id", snap.train.station_id, "spline", snap.train.spline_name)

root = reader.u64(pawn + tprops["RootComponent"][0])
rprops = reader._class_props(reader._uobj(root)["class_ptr"])
print("root props loc", rprops.get("RelativeLocation"), "ctw", rprops.get("ComponentToWorld"), "world", rprops.get("ComponentVelocity"))
print("root RelativeLocation", struct.unpack("<ddd", reader.read(root + rprops["RelativeLocation"][0], 24)))
for key in sorted(rprops):
    if "World" in key or "Transform" in key or "Location" in key:
        print(" root key", key, rprops[key])

print("--- wait 2s ---")
time.sleep(2)
print("train_location", struct.unpack("<ddd", reader.read(pawn + tprops["train_location"][0], 24)))
print("root RelativeLocation", struct.unpack("<ddd", reader.read(root + rprops["RelativeLocation"][0], 24)))

spline_actor = reader.u64(pawn + tprops["current_splineBP_actor_front"][0])
sparsed = reader._uobj(spline_actor)
print("spline actor", sparsed)
sprops = reader._class_props(sparsed["class_ptr"])
spline = reader.u64(spline_actor + sprops["Spline"][0])
sp = reader._uobj(spline)
print("spline comp", sp)
spprops = reader._class_props(sp["class_ptr"])
print("SplineCurves", spprops.get("SplineCurves"), "Duration", spprops.get("Duration"))
if "SplineCurves" in spprops:
    off, size = spprops["SplineCurves"]
    blob = reader.read(spline + off, size)
    print("curves hex", blob[:64].hex(), "size", size)
    # try interpret first TArray of Position curve
    ptr, num, maximum = struct.unpack_from("<Qii", blob, 0)
    print("pos curve", hex(ptr), num, maximum)
    if ptr and 0 < num < 500:
        # guess point stride: InVal float + 3 vec3 doubles? UE5 FVector is double
        raw = reader.read(ptr, min(num, 8) * 80)
        print("first bytes", raw[:80].hex())
        for stride in (56, 64, 72, 80, 88, 96):
            print(" stride", stride)
            for i in range(min(num, 3)):
                chunk = reader.read(ptr + i * stride, stride)
                if len(chunk) < 28:
                    continue
                inval = struct.unpack_from("<f", chunk, 0)[0]
                # try OutVal at +4 as doubles
                try:
                    x, y, z = struct.unpack_from("<ddd", chunk, 8)
                except struct.error:
                    x = y = z = None
                print("  ", i, "in", inval, "xyz8", x, y, z)

# scan stations fully
wanted = {}
for name in ("Rint_NAI_station_C", "StaniceTable"):
    idx = reader.name_to_index.get(name)
    print("fname", name, idx)
    if idx is not None:
        wanted[idx] = name

found = {n: [] for n in ("Rint_NAI_station_C",)}
needles = {struct.pack("<I", index): name for index, name in wanted.items() if name == "Rint_NAI_station_C"}
deadline = time.time() + 30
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
                    start = 0
                    while len(found[name]) < 120:
                        pos = data.find(needle, start)
                        if pos < 0:
                            break
                        abs_i = info.BaseAddress + offset + pos
                        if abs_i % 4 == 0 and pos >= 0x18:
                            obj = abs_i - 0x18
                            parsed_obj = reader._uobj(obj)
                            if (
                                parsed_obj
                                and parsed_obj["class_name"] == name
                                and not (parsed_obj["flags"] & 0x10)
                                and parsed_obj["name"].startswith(name)
                            ):
                                found[name].append(obj)
                        start = pos + 4
            offset += size
    nxt = info.BaseAddress + info.RegionSize
    if nxt <= addr:
        break
    addr = nxt

print("stations", len(found["Rint_NAI_station_C"]))
rows = []
for addr in found["Rint_NAI_station_C"]:
    obj = reader._uobj(addr)
    props = reader._class_props(obj["class_ptr"])
    sid = reader._fname_value(addr + props["Station ID"][0]) if "Station ID" in props else None
    root_loc = None
    if "RootComponent" in props:
        r = reader.u64(addr + props["RootComponent"][0])
        if r:
            rp = reader._class_props(reader._uobj(r)["class_ptr"])
            if "RelativeLocation" in rp:
                root_loc = struct.unpack("<ddd", reader.read(r + rp["RelativeLocation"][0], 24))
    rows.append((sid, obj["name"], root_loc, reader.u8(addr + props["smer1?"][0]) if "smer1?" in props else None))

for sid, name, loc, smer in sorted(rows, key=lambda item: (item[0] or "zz", item[1])):
    print(f"id={sid} smer1={smer} {name} {loc}")

# DataTable
print("StaniceTable fname", reader.name_to_index.get("StaniceTable"))
print("stanice fname", reader.name_to_index.get("stanice"))
reader.close()
