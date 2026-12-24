import struct
import sys
import time

sys.path.insert(0, r"H:\_projects\BackInServiceSDK\src")
from bis_telemetry.live import LiveReader

reader = LiveReader()
snap = reader.snapshot()
print("player speed", snap.train.speed, "pos", snap.train.position)

moving = [t for t in snap.trains if t.speed and abs(t.speed) > 5]
print("moving", [(t.name, t.speed, t.position) for t in moving[:6]])

targets = []
for addr in reader.train_actors:
    obj = reader._uobj(addr)
    if not obj:
        continue
    if obj["name"] in {t.name for t in moving[:4]} or obj["name"] == snap.train.name:
        targets.append(addr)

def root_loc(addr):
    obj = reader._uobj(addr)
    props = reader._class_props(obj["class_ptr"])
    root = reader.u64(addr + props["RootComponent"][0])
    rprops = reader._class_props(reader._uobj(root)["class_ptr"])
    rel = struct.unpack("<ddd", reader.read(root + rprops["RelativeLocation"][0], 24))
    loc = struct.unpack("<ddd", reader.read(addr + props["train_location"][0], 24))
    speed = reader.f64(addr + props["Speed"][0])
    # ComponentToWorld candidate at 0x1e0 / translation 0x1f0? dump 0x1f0
    ctw = struct.unpack("<ddd", reader.read(root + 0x1F0, 24))
    return rel, loc, speed, ctw

print("=== t0 ===")
before = {}
for addr in targets:
    obj = reader._uobj(addr)
    before[obj["name"]] = root_loc(addr)
    print(obj["name"], before[obj["name"]])

time.sleep(2)
print("=== t1 ===")
for addr in targets:
    obj = reader._uobj(addr)
    now = root_loc(addr)
    prev = before[obj["name"]]
    print(obj["name"], now)
    print("  d_root", tuple(now[0][i] - prev[0][i] for i in range(3)))
    print("  d_train", tuple(now[1][i] - prev[1][i] for i in range(3)))
    print("  d_ctw", tuple(now[3][i] - prev[3][i] for i in range(3)))

# dump spline component transform bytes
pawn = reader._possessed_pawn()
tprops = reader._class_props(reader._uobj(pawn)["class_ptr"])
spline_actor = reader.u64(pawn + tprops["current_splineBP_actor_front"][0])
sprops = reader._class_props(reader._uobj(spline_actor)["class_ptr"])
spline = reader.u64(spline_actor + sprops["Spline"][0])
print("spline comp transform 0x1c0", reader.read(spline + 0x1C0, 0x70).hex())
print("spline actor root transform 0x1c0", reader.read(reader.u64(spline_actor + sprops["RootComponent"][0]) + 0x1C0, 0x70).hex())
reader.close()
