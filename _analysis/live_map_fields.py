import struct
import sys
import time

sys.path.insert(0, r"H:\_projects\BackInServiceSDK\src")

from bis_telemetry.live import LiveReader

reader = LiveReader()
snap = reader.snapshot()
print("connected", snap.connected, snap.train.class_name, snap.clock.current_time)

pc = reader._uobj(reader.player_controller)
props = reader._class_props(pc["class_ptr"])
pawn = reader.u64(reader.player_controller + props["AcknowledgedPawn"][0])
parsed = reader._uobj(pawn)
tprops = reader._class_props(parsed["class_ptr"])


def vec(addr):
    raw = reader.read(addr, 24)
    if len(raw) != 24:
        return None
    return struct.unpack("<ddd", raw)


def show(name):
    if name not in tprops:
        print(name, "MISSING")
        return
    off, size = tprops[name]
    print(f"{name} off=0x{off:x} size={size}", end=" ")
    if size == 24:
        print(vec(pawn + off))
    elif size == 8:
        raw = reader.read(pawn + off, 8)
        d = struct.unpack("<d", raw)[0]
        p = struct.unpack("<Q", raw)[0]
        fname = reader._fname_value(pawn + off)
        obj = reader._uobj(p) if p > 0x10000 else None
        print({"d": d, "fname": fname, "obj": obj})
    elif size == 16:
        print(reader._ftext_value(pawn + off), reader.read(pawn + off, 16).hex())
    elif size == 4:
        raw = reader.read(pawn + off, 4)
        print({"i": struct.unpack("<i", raw)[0], "f": struct.unpack("<f", raw)[0]})
    else:
        print(reader.read(pawn + off, min(size, 16)).hex())


for name in [
    "train_location",
    "Current Loco Location",
    "CalcDistance",
    "Spline Detect Distance",
    "current_spline_length_front",
    "current_spline_length_back",
    "Front Whell Distance",
    "Back Whell Distance",
    "Route Code",
    "Spline_front",
    "Spline_back",
    "current_splineBP_actor_front",
    "Station Type",
    "StaniceID",
    "LastStanice",
    "passenger",
    "passengers",
    "camshaft_hodnota_stupne",
    "stupen",
    "vykon",
    "ampermetry",
    "zpatecka",
    "isReverse?",
    "Route Code",
]:
    show(name)

root = reader.u64(pawn + tprops["RootComponent"][0])
robj = reader._uobj(root)
rprops = reader._class_props(robj["class_ptr"])
print("root", robj)
for key in ("RelativeLocation", "RelativeRotation", "ComponentVelocity"):
    print("root prop", key, rprops.get(key))
    if key in rprops:
        off, size = rprops[key]
        print(" ", vec(root + off) if size >= 24 else reader.read(root + off, size).hex())

print("--- sample 2s later ---")
time.sleep(2)
print("train_location", vec(pawn + tprops["train_location"][0]))
print("Current Loco Location", reader.f64(pawn + tprops["Current Loco Location"][0]))
print("CalcDistance", reader.f64(pawn + tprops["CalcDistance"][0]))
if "RelativeLocation" in rprops:
    print("root RelativeLocation", vec(root + rprops["RelativeLocation"][0]))
print("Speed", reader.f64(pawn + tprops["Speed"][0]))

reader.close()
