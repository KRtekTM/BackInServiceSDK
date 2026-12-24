import struct
import sys

sys.path.insert(0, r"H:\_projects\BackInServiceSDK\src")
from bis_telemetry.live import LiveReader

reader = LiveReader()
snap = reader.snapshot()

print("=== LCD clock values ===")
pawn = reader._possessed_pawn()
tprops = reader._class_props(reader._uobj(pawn)["class_ptr"])
child = reader.u64(pawn + tprops["BP_LCDClock_edit"][0])
actor = reader.u64(child + reader._class_props(reader._uobj(child)["class_ptr"])["ChildActor"][0])
aprops = reader._class_props(reader._uobj(actor)["class_ptr"])
for name in ("CustomHours", "CustomMinutes", "CustomTimeCacheHour", "CustomTimeCacheMinute", "CustomTimeCacheSecond", "DisplayRealTime", "12/24Hour"):
    off, size = aprops[name]
    raw = reader.read(actor + off, size)
    if size == 4:
        print(name, struct.unpack("<i", raw)[0], struct.unpack("<f", raw)[0])
    else:
        print(name, raw[0])

print("=== passengers as FString ===")
addr = pawn + tprops["passengers"][0]
ptr, num, maximum = struct.unpack("<Qii", reader.read(addr, 16))
print("ptr", hex(ptr), "num", num, "max", maximum)
if ptr and 0 < num <= 64:
    raw = reader.read(ptr, num * 2)
    print("utf16", raw.decode("utf-16le", errors="replace"))
    print("ascii", reader.read(ptr, num).decode("utf-8", errors="replace"))

print("=== AI consist signs ===")
for addr in reader.train_actors:
    obj = reader._uobj(addr)
    if not obj or obj["class_name"] != "BP_Train_8171_C":
        continue
    if obj["name"] not in {
        "BP_Train_8171_C_2147477811",
        "BP_Train_8171_C_2147477893",
        "BP_Train_8171_C_2147476190",
        "BP_Train_8171_C_2147476110",
    }:
        continue
    props = reader._class_props(obj["class_ptr"])
    loc = struct.unpack("<ddd", reader.read(addr + props["train_location"][0], 24))
    print(obj["name"], "loc", loc, "possess", reader.u8(addr + props["isPossess?"][0]), "evc", reader._fname_value(addr + props["evidencni_cislo"][0]))
    raw = reader.read(addr + props["Vagons"][0], 16)
    ptr, num, _ = struct.unpack("<Qii", raw)
    print("  vagons", num)
    if ptr and 0 < num <= 16:
        for i in range(num):
            v = reader.u64(ptr + i * 8)
            vo = reader._uobj(v) if v else None
            if not vo:
                continue
            vp = reader._class_props(vo["class_ptr"])
            vloc = struct.unpack("<ddd", reader.read(v + vp["train_location"][0], 24)) if "train_location" in vp else None
            print("  ", vo["name"], vo["class_name"], vloc)

print("=== desired_speed on moving AI ===")
for addr in reader.train_actors:
    obj = reader._uobj(addr)
    if not obj or obj["name"] != "BP_Train_8171_C_2147477893":
        continue
    props = reader._class_props(obj["class_ptr"])
    for name in ("Speed", "desired_speed", "current_speed", "AbsoluteSpeed", "Speed Fake", "Positive Speed"):
        if name in props:
            print(name, reader.f64(addr + props[name][0]))

reader.close()
