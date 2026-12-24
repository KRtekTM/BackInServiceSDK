import sys

sys.path.insert(0, r"H:\_projects\BackInServiceSDK\src")
from bis_telemetry.live import LiveReader

reader = LiveReader()
snap = reader.snapshot()
print("possessed max", snap.train.max_speed, "speed", snap.train.speed, "hud", snap.hud.speed_text)
near_origin = 0
for item in snap.trains:
    if item.position.x is not None and abs(item.position.x) < 5 and abs(item.position.y) < 30:
        near_origin += 1
print("trains", len(snap.trains), "near_origin", near_origin)
print("max_speed values", sorted({round(t.max_speed or 0, 1) for t in snap.trains}))

for addr in reader.train_actors:
    obj = reader._uobj(addr)
    if not obj or obj["class_name"] not in {"BP_Train_8171_C", "BP_Train_Master_TM_NewOVRDRW_V2_C"}:
        continue
    props = reader._class_props(obj["class_ptr"])
    max_speed = reader.f64(addr + props["Max Speed"][0]) if "Max Speed" in props else None
    pawn_max = reader.f64(addr + props["Pawn Max Speed"][0]) if "Pawn Max Speed" in props else None
    ai_max = reader.f64(addr + props["AI Max Speed"][0]) if "AI Max Speed" in props else None
    converted = None
    src = max_speed if max_speed else pawn_max
    if src:
        converted = src * 0.036
    if converted and converted > 100:
        print(obj["name"], obj["class_name"], "Max", max_speed, "PawnMax", pawn_max, "AIMax", ai_max, "kmh", converted)

reader.close()
