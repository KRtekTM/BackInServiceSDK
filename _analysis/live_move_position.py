import struct
import sys
import time

sys.path.insert(0, r"H:\_projects\BackInServiceSDK\src")
from bis_telemetry.live import LiveReader

reader = LiveReader()
reader.snapshot()
pc = reader._uobj(reader.player_controller)
props = reader._class_props(pc["class_ptr"])
pawn = reader.u64(reader.player_controller + props["AcknowledgedPawn"][0])
parsed = reader._uobj(pawn)
tprops = reader._class_props(parsed["class_ptr"])
root = reader.u64(pawn + tprops["RootComponent"][0])
rprops = reader._class_props(reader._uobj(root)["class_ptr"])


def vec(addr):
    return struct.unpack("<ddd", reader.read(addr, 24))


def f64(name):
    return reader.f64(pawn + tprops[name][0])


print("Max Speed", f64("Max Speed"), "Pawn Max Speed", f64("Pawn Max Speed"), "limit", f64("speedLIMIT"))
print("Speed Fake", f64("Speed Fake"), "Speed", f64("Speed"))

for i in range(5):
    print(
        i,
        "Speed", f64("Speed"),
        "train_location", vec(pawn + tprops["train_location"][0]),
        "root", vec(root + rprops["RelativeLocation"][0]),
        "wheelF", f64("Front Whell Distance"),
        "wheelB", f64("Back Whell Distance"),
        "locoLoc", f64("Current Loco Location"),
        "calc", f64("CalcDistance"),
        "splineLen", f64("current_spline_length_front"),
    )
    # Loco component?
    if "Loco" in tprops:
        loco = reader.u64(pawn + tprops["Loco"][0])
        lobj = reader._uobj(loco) if loco else None
        print("  Loco", lobj)
        if lobj:
            lp = reader._class_props(lobj["class_ptr"])
            if "RelativeLocation" in lp:
                print("  Loco RelativeLocation", vec(loco + lp["RelativeLocation"][0]))
    time.sleep(1)

reader.close()
