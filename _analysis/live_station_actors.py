import struct
import sys

sys.path.insert(0, r"H:\_projects\BackInServiceSDK\src")
from bis_telemetry.live import LiveReader

reader = LiveReader()
snap = reader.snapshot()
print("player", snap.train.position, snap.hud.station_text, snap.train.station_id)

wanted_names = [
    "station_activator_C",
    "Rint_NAI_station_C",
    "koleje1_C",
    "RINT_zastaveni_C",
]
wanted = {}
for name in wanted_names:
    index = reader.name_to_index.get(name)
    print("fname", name, index)
    if index is not None:
        wanted[index] = name

# temporarily raise scan caps by calling internal scan with our own loop
found = {name: [] for name in wanted_names}
needles = {__import__("struct").pack("<I", index): name for index, name in wanted.items()}
import time
from bis_telemetry.live import MEMORY_BASIC_INFORMATION, MEM_COMMIT, PAGE_GUARD

deadline = time.time() + 35.0
addr = 0
chunk = 2 * 1024 * 1024
limits = {name: 80 for name in wanted_names}
while addr < 0x00007FFFFFFFFFFF and time.time() < deadline:
    info = MEMORY_BASIC_INFORMATION()
    if not reader.k32.VirtualQueryEx(reader.handle, addr, __import__("ctypes").byref(info), __import__("ctypes").sizeof(info)):
        break
    writable = info.Protect & 0xCC
    if info.State == MEM_COMMIT and writable and not (info.Protect & PAGE_GUARD) and info.RegionSize:
        offset = 0
        while offset < info.RegionSize:
            size = min(chunk, info.RegionSize - offset)
            data = reader.read(info.BaseAddress + offset, size)
            if data:
                for needle, name in needles.items():
                    if len(found[name]) >= limits[name]:
                        continue
                    start = 0
                    while len(found[name]) < limits[name]:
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

for name, addrs in found.items():
    print("===", name, "count", len(addrs), "===")
    for addr in addrs[:12]:
        parsed = reader._uobj(addr)
        props = reader._class_props(parsed["class_ptr"])
        interesting = []
        for key, (off, size) in props.items():
            low = key.lower()
            if any(tok in low for tok in ("stanic", "station", "name", "id", "loc", "spline", "st.", "kolej")):
                interesting.append((key, off, size))
        root_loc = None
        if "RootComponent" in props:
            root = reader.u64(addr + props["RootComponent"][0])
            robj = reader._uobj(root) if root else None
            if robj:
                rprops = reader._class_props(robj["class_ptr"])
                if "RelativeLocation" in rprops:
                    root_loc = struct.unpack("<ddd", reader.read(root + rprops["RelativeLocation"][0], 24))
        print(parsed["name"], "root", root_loc)
        for key, off, size in interesting[:20]:
            extra = ""
            if size == 8:
                extra = f" fname={reader._fname_value(addr+off)} ptr={hex(reader.u64(addr+off))}"
            elif size == 16:
                extra = f" text={reader._ftext_value(addr+off)}"
            elif size == 24:
                extra = f" xyz={struct.unpack('<ddd', reader.read(addr+off, 24))}"
            elif size == 4:
                extra = f" i={reader.i32(addr+off)}"
            print("  ", key, hex(off), size, extra)

reader.close()
