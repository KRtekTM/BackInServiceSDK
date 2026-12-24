import struct
import sys

sys.path.insert(0, r"H:\_projects\BackInServiceSDK\src")
from bis_telemetry.live import LiveReader, TRAIN_CLASSES

reader = LiveReader()
snap = reader.snapshot()
print("connected", snap.connected, "hud", snap.hud)
print("train pos", snap.train.position, "rot", snap.train.rotation)
print("consist", [(c.name, c.position) for c in snap.consist])
print("trains", len(snap.trains))
print("timetable actor", hex(reader.timetable_actor) if reader.timetable_actor else 0)

pawn = reader._possessed_pawn()
parsed = reader._uobj(pawn)
tprops = reader._class_props(parsed["class_ptr"])
print("pawn", parsed["name"], "props", len(tprops))

print("=== timetable pointer ===")
if "timetable" in tprops:
    table = reader.u64(pawn + tprops["timetable"][0])
    print("train.timetable", hex(table) if table else 0, reader._uobj(table) if table else None)

print("=== extra cab values ===")
for name in [
    "Current Loco Location",
    "CalcDistance",
    "Spline Detect Distance",
    "ampermetry",
    "passenger",
    "passengers",
    "Poradove_cislo",
    "stupen",
    "Pawn Max Speed",
    "Max Speed",
    "Speed Fake",
    "Move_Train_rotator",
    "edited_Train_rotator",
    "New Rotation",
]:
    if name not in tprops:
        print(name, "MISSING")
        continue
    off, size = tprops[name]
    raw = reader.read(pawn + off, min(size, 24))
    extra = ""
    if size == 8:
        extra = f" d={struct.unpack('<d', raw)[0]} fname={reader._fname_value(pawn + off)}"
    elif size == 4:
        extra = f" i={struct.unpack('<i', raw)[0]} f={struct.unpack('<f', raw)[0]}"
    elif size == 1:
        extra = f" u8={raw[0]}"
    elif size >= 24:
        extra = f" xyz={struct.unpack('<ddd', raw[:24])}"
    print(f"{name} off=0x{off:x} size={size}{extra}")

print("=== HUD widgets ===")
hud = reader.u64(pawn + tprops["HUDtrain"][0]) if "HUDtrain" in tprops else 0
print("hud obj", reader._uobj(hud) if hud else None)
if hud:
    hprops = reader._class_props(reader._uobj(hud)["class_ptr"])
    for key in ("Speed", "Limit", "stanice_name", "passengers", "ars_text"):
        if key not in hprops:
            print(key, "MISSING")
            continue
        widget = reader.u64(hud + hprops[key][0])
        wobj = reader._uobj(widget) if widget else None
        print(key, wobj)
        if not wobj:
            continue
        wprops = reader._class_props(wobj["class_ptr"])
        if "Text" not in wprops:
            print("  no Text", [n for n in wprops if "text" in n.lower() or "Text" in n][:20])
            continue
        addr = widget + wprops["Text"][0]
        blob = reader.read(addr, 16)
        print("  Text blob", blob.hex(), "decoded", reader._ftext_value(addr))
        pointer = reader.u64(addr)
        print("  ITextData", hex(pointer) if pointer else 0)
        if pointer:
            data = reader.read(pointer, 0x80)
            print("  ITextData bytes", data.hex())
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
                    print(f"  cand +{history_off:x} num={num} max={maximum} text={text!r}")

print("=== consist vehicles detail ===")
for vehicle in snap.consist:
    # find actor by scanning train_actors
    pass
for addr in reader.train_actors:
    obj = reader._uobj(addr)
    if not obj:
        continue
    if obj["name"] not in {c.name for c in snap.consist}:
        continue
    props = reader._class_props(obj["class_ptr"])
    loc = None
    if "train_location" in props:
        loc = struct.unpack("<ddd", reader.read(addr + props["train_location"][0], 24))
    root_loc = None
    if "RootComponent" in props:
        root = reader.u64(addr + props["RootComponent"][0])
        if root:
            rprops = reader._class_props(reader._uobj(root)["class_ptr"])
            if "RelativeLocation" in rprops:
                root_loc = struct.unpack("<ddd", reader.read(root + rprops["RelativeLocation"][0], 24))
    print(obj["name"], obj["class_name"], "train_location", loc, "root", root_loc)

print("=== interesting remaining names ===")
keys = (
    "loc", "pos", "spline", "dist", "map", "stanic", "station", "rot", "speed",
    "door", "brake", "time", "route", "kolej", "track", "km", "progress",
    "head", "passeng", "amp", "volt", "cam", "power", "vykon", "stupen",
    "ars", "limit", "wagon", "vagon", "evc", "dest", "konec", "smer",
)
for name, (off, size) in sorted(tprops.items(), key=lambda kv: kv[1][0]):
    low = name.lower()
    if any(k in low for k in keys):
        print(f"{name} off=0x{off:x} size={size}")

reader.close()
