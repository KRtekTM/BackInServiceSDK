import struct
import sys

sys.path.insert(0, r"H:\_projects\BackInServiceSDK\src")
from bis_telemetry.live import LiveReader

reader = LiveReader()
snap = reader.snapshot()
print("=== trains ===")
for t in snap.trains:
    print(
        t.name,
        "spd", None if t.speed is None else round(t.speed, 1),
        "st", t.station_id,
        "last", t.last_station,
        "dest", t.destination,
        "pos", None if t.position.x is None else (round(t.position.x, 1), round(t.position.y, 1)),
        "spline", t.spline_name,
    )

print("StaniceTable idx", reader.name_to_index.get("StaniceTable"))
print("DataTable idx", reader.name_to_index.get("DataTable"))

# find objects named StaniceTable
wanted = {}
for name in ("StaniceTable", "stanice"):
    idx = reader.name_to_index.get(name)
    if idx is not None:
        wanted[idx] = name
print("wanted", wanted)

# scan a few station actors for vector properties
from bis_telemetry.live import MEMORY_BASIC_INFORMATION, MEM_COMMIT, PAGE_GUARD
import ctypes, time, struct as st

idx = reader.name_to_index.get("Rint_NAI_station_C")
needle = st.pack("<I", idx)
found = []
deadline = time.time() + 25
addr = 0
chunk = 2 * 1024 * 1024
while addr < 0x00007FFFFFFFFFFF and time.time() < deadline and len(found) < 8:
    info = MEMORY_BASIC_INFORMATION()
    if not reader.k32.VirtualQueryEx(reader.handle, addr, ctypes.byref(info), ctypes.sizeof(info)):
        break
    writable = info.Protect & 0xCC
    if info.State == MEM_COMMIT and writable and not (info.Protect & PAGE_GUARD) and info.RegionSize:
        offset = 0
        while offset < info.RegionSize and len(found) < 8:
            size = min(chunk, info.RegionSize - offset)
            data = reader.read(info.BaseAddress + offset, size)
            if data:
                start = 0
                while len(found) < 8:
                    pos = data.find(needle, start)
                    if pos < 0:
                        break
                    abs_i = info.BaseAddress + offset + pos
                    if abs_i % 4 == 0 and pos >= 0x18:
                        obj = abs_i - 0x18
                        parsed = reader._uobj(obj)
                        if parsed and parsed["class_name"] == "Rint_NAI_station_C" and parsed["name"].startswith("Rint_NAI_station_C"):
                            found.append(obj)
                    start = pos + 4
            offset += size
    nxt = info.BaseAddress + info.RegionSize
    if nxt <= addr:
        break
    addr = nxt

if found:
    props = reader._class_props(reader._uobj(found[0])["class_ptr"])
    print("station prop count", len(props))
    for name, (off, size) in sorted(props.items(), key=lambda kv: kv[1][0]):
        if size in (8, 12, 16, 24) or "loc" in name.lower() or "pos" in name.lower() or "map" in name.lower():
            extra = ""
            if size == 24:
                extra = str(struct.unpack("<ddd", reader.read(found[0] + off, 24)))
            elif size == 8:
                extra = f"fname={reader._fname_value(found[0]+off)}"
            print(f"{name} off=0x{off:x} size={size} {extra}")

reader.close()
