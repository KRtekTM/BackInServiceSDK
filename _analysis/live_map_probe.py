import struct
import sys

sys.path.insert(0, r"H:\_projects\BackInServiceSDK\src")
from bis_telemetry.live import LiveReader

reader = LiveReader()
snap = reader.snapshot()
pawn = reader._possessed_pawn()
tprops = reader._class_props(reader._uobj(pawn)["class_ptr"])

print("=== passengers FText ===")
addr = pawn + tprops["passengers"][0]
blob = reader.read(addr, 16)
print("blob", blob.hex())
pointer = reader.u64(addr)
print("ptr", hex(pointer), reader.read(pointer, 0x80).hex() if pointer else None)
if pointer:
    for history_off in range(0, 0x70, 8):
        chunk = reader.read(pointer + history_off, 16)
        if len(chunk) != 16:
            continue
        data_ptr, num, maximum = struct.unpack("<Qii", chunk)
        if data_ptr and 0 < num <= 64 and maximum >= num:
            raw = reader.read(data_ptr, num * 2)
            try:
                text = raw.decode("utf-16le").rstrip("\x00")
            except UnicodeDecodeError:
                text = None
            print(f" cand +{history_off:x} num={num} max={maximum} text={text!r}")

print("=== LCD child actor ===")
child = reader.u64(pawn + tprops["BP_LCDClock_edit"][0])
cprops = reader._class_props(reader._uobj(child)["class_ptr"])
print("child props", {k: cprops[k] for k in cprops if "Child" in k or "Actor" in k or "Class" in k})
for key in ("ChildActor", "ChildActorClass"):
    if key in cprops:
        ptr = reader.u64(child + cprops[key][0])
        print(key, hex(ptr) if ptr else 0, reader._uobj(ptr) if ptr else None)
        if ptr and key == "ChildActor":
            aprops = reader._class_props(reader._uobj(ptr)["class_ptr"])
            print(" actor prop count", len(aprops))
            for name in sorted(aprops):
                low = name.lower()
                if any(x in low for x in ("time", "clock", "text", "hour", "min")):
                    off, size = aprops[name]
                    print(" ", name, hex(off), size)

print("=== timetable widget ===")
widget = reader.u64(pawn + tprops["timetable_cabin_widget"][0])
wprops = reader._class_props(reader._uobj(widget)["class_ptr"])
print("Widget", wprops.get("Widget"), wprops.get("WidgetClass"))
if "Widget" in wprops:
    ui = reader.u64(widget + wprops["Widget"][0])
    print(" ui", hex(ui) if ui else 0, reader._uobj(ui) if ui else None)
    if ui:
        uprops = reader._class_props(reader._uobj(ui)["class_ptr"])
        print(" ui class props", len(uprops))
        for name in sorted(uprops):
            print(" ", name)

print("=== spline component ===")
spline = reader.u64(pawn + tprops["Spline_front"][0])
sobj = reader._uobj(spline)
print(sobj)
sprops = reader._class_props(sobj["class_ptr"])
for name in sorted(sprops):
    low = name.lower()
    if any(x in low for x in ("spline", "point", "duration", "length", "curve", "closed")):
        print(name, sprops[name])

print("=== trains positions sample ===")
for item in snap.trains[:12]:
    print(item.name, item.possessed, item.speed, item.position, item.destination, item.spline_name)

print("=== fname extra classes present ===")
for name in ("timetable_C", "Metromap_03_C", "Timetable_HUD_C", "StaniceTable", "koleje1_C"):
    print(name, reader.name_to_index.get(name))

reader.close()
