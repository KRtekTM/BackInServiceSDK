import struct
import sys

sys.path.insert(0, r"H:\_projects\BackInServiceSDK\src")
from bis_telemetry.live import LiveReader

reader = LiveReader()
reader.snapshot()
# reuse previously found? rescan is heavy; find one station via player proximity after scanning names only
index = reader.name_to_index.get("Rint_NAI_station_C")
print("index", index)
# walk cached? not cached. Use a short targeted scan of known dump names by searching class instances already... 
# Instead read from dump json names is not addresses. Do a limited scan.
import ctypes, time, struct as st
from bis_telemetry.live import MEMORY_BASIC_INFORMATION, MEM_COMMIT, PAGE_GUARD

wanted = {index: "Rint_NAI_station_C"}
found = []
needle = st.pack("<I", index)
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
                        if parsed and parsed["class_name"] == "Rint_NAI_station_C" and not (parsed["flags"] & 0x10) and parsed["name"].startswith("Rint_NAI_station_C"):
                            found.append(obj)
                    start = pos + 4
            offset += size
    nxt = info.BaseAddress + info.RegionSize
    if nxt <= addr:
        break
    addr = nxt

for obj in found:
    parsed = reader._uobj(obj)
    props = reader._class_props(parsed["class_ptr"])
    print("===", parsed["name"])
    for key in ("Station ID", "station", "Type", "smer1?", "stationFinal?", "obratFinal?"):
        if key not in props:
            print(" missing", key)
            continue
        off, size = props[key]
        extra = ""
        if size == 8:
            extra = f" fname={reader._fname_value(obj+off)} u64={reader.u64(obj+off)}"
        elif size == 4:
            extra = f" i32={reader.i32(obj+off)} f32={reader.f32(obj+off)}"
        elif size == 1:
            extra = f" u8={reader.u8(obj+off)}"
        elif size == 16:
            extra = f" text={reader._ftext_value(obj+off)}"
        print(" ", key, hex(off), size, extra)
reader.close()
