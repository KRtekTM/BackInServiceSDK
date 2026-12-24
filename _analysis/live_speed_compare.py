import struct
import sys
import time

sys.path.insert(0, r"H:\_projects\BackInServiceSDK\src")
from bis_telemetry.live import LiveReader

reader = LiveReader()
snap = reader.snapshot()
print("t0", snap.train.speed, snap.train.speedometer, snap.train.current_speed, snap.train.speed_limit)

pc = reader._uobj(reader.player_controller)
props = reader._class_props(pc["class_ptr"])
pawn = reader.u64(reader.player_controller + props["AcknowledgedPawn"][0])
parsed = reader._uobj(pawn)
tprops = reader._class_props(parsed["class_ptr"])


def f64(name):
    return reader.f64(pawn + tprops[name][0]) if name in tprops else None


def hud_texts():
    out = {}
    if "HUDtrain" not in tprops:
        return out
    hud = reader.u64(pawn + tprops["HUDtrain"][0])
    hud_obj = reader._uobj(hud) if hud else None
    if not hud_obj:
        return out
    hprops = reader._class_props(hud_obj["class_ptr"])
    for key in ("Speed", "Limit", "stanice_name", "passengers", "ars_text"):
        if key not in hprops:
            continue
        widget = reader.u64(hud + hprops[key][0])
        wobj = reader._uobj(widget) if widget else None
        if not wobj:
            continue
        wprops = reader._class_props(wobj["class_ptr"])
        if "Text" in wprops:
            out[key] = reader._ftext_value(widget + wprops["Text"][0])
    return out


root = reader.u64(pawn + tprops["RootComponent"][0])
rprops = reader._class_props(reader._uobj(root)["class_ptr"])
loc_off = rprops["RelativeLocation"][0]

for i in range(6):
    loc = struct.unpack("<ddd", reader.read(root + loc_off, 24))
    vel = None
    if "ComponentVelocity" in rprops:
        vel = struct.unpack("<ddd", reader.read(root + rprops["ComponentVelocity"][0], 24))
    speed = f64("Speed")
    speedo = f64("Speedometer")
    current = f64("current_speed")
    abs_speed = f64("AbsoluteSpeed")
    fake = f64("Speed Fake")
    limit = f64("speedLIMIT")
    multiply = f64("Pawn Speed Multiply")
    print(
        f"sample {i}",
        "Speed", speed,
        "Speedometer", speedo,
        "current_speed", current,
        "AbsoluteSpeed", abs_speed,
        "Speed Fake", fake,
        "limit", limit,
        "multiply", multiply,
        "vel", vel,
        "hud", hud_texts(),
        "loc", loc,
    )
    if speed and speedo:
        print("  Speed/Speedometer", speed / speedo if speedo else None)
        print("  Speed*3.6", speed * 3.6)
        print("  Speed*0.036", speed * 0.036)
        print("  Speed/100", speed / 100)
    time.sleep(1)

reader.close()
