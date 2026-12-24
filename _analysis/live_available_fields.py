import json
import sys

sys.path.insert(0, r"H:\_projects\BackInServiceSDK\src")

from bis_telemetry.live import LiveReader, TRAIN_CLASSES

reader = LiveReader()
snap = reader.snapshot()
print("connected", snap.connected, "class", snap.train.class_name)
if not reader.player_controller:
    raise SystemExit("no player controller")
pc = reader._uobj(reader.player_controller)
props = reader._class_props(pc["class_ptr"])
pawn = 0
for key in ("AcknowledgedPawn", "Pawn"):
    if key in props:
        pawn = reader.u64(reader.player_controller + props[key][0])
        if pawn:
            break
parsed = reader._uobj(pawn)
print("pawn", parsed)
tprops = reader._class_props(parsed["class_ptr"])
print("train_prop_count", len(tprops))

interesting = []
for name, (off, size) in sorted(tprops.items(), key=lambda kv: kv[1][0]):
    low = name.lower()
    if any(
        k in low
        for k in (
            "loc",
            "pos",
            "spline",
            "dist",
            "map",
            "stanic",
            "station",
            "yaw",
            "rot",
            "speed",
            "door",
            "brake",
            "time",
            "jizd",
            "route",
            "kolej",
            "track",
            "km",
            "progress",
            "heading",
        )
    ):
        interesting.append((name, off, size))

print("=== interesting train props ===")
for name, off, size in interesting:
    print(f"{name} off=0x{off:x} size={size}")

print("=== actor/scene props ===")
for key in ("RootComponent", "RelativeLocation", "RelativeRotation", "ComponentToWorld"):
    print(key, tprops.get(key))

root = None
if "RootComponent" in tprops:
    root = reader.u64(pawn + tprops["RootComponent"][0])
    print("root", hex(root) if root else None, reader._uobj(root) if root else None)
    if root:
        robj = reader._uobj(root)
        rprops = reader._class_props(robj["class_ptr"])
        for key in ("RelativeLocation", "RelativeRotation", "ComponentVelocity"):
            print(" root", key, rprops.get(key))
            if key in rprops:
                off, size = rprops[key]
                raw = reader.read(root + off, min(size, 24))
                print("  bytes", raw.hex())
                if size >= 24:
                    import struct
                    print("  xyz", struct.unpack("<ddd", raw[:24]))

print("=== all train property names ===")
for name in sorted(tprops):
    print(name)

reader.close()
