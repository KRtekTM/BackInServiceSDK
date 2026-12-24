import struct
import sys

sys.path.insert(0, r"H:\_projects\BackInServiceSDK\src")
from bis_telemetry.live import LiveReader

reader = LiveReader()
reader.snapshot()
pawn = reader._possessed_pawn()
parsed = reader._uobj(pawn)
tprops = reader._class_props(parsed["class_ptr"])
print("pawn", parsed["name"])
for name in ("New Rotation", "Move_Train_rotator", "edited_Train_rotator", "FrontWheelRotation"):
    if name in tprops:
        off, size = tprops[name]
        print(name, hex(off), size, struct.unpack("<ddd", reader.read(pawn + off, 24)) if size >= 24 else reader.read(pawn + off, size).hex())

root = reader.u64(pawn + tprops["RootComponent"][0])
rprops = reader._class_props(reader._uobj(root)["class_ptr"])
print("root rot", struct.unpack("<ddd", reader.read(root + rprops["RelativeRotation"][0], 24)))
print("root loc", struct.unpack("<ddd", reader.read(root + rprops["RelativeLocation"][0], 24)))
print("train_location", struct.unpack("<ddd", reader.read(pawn + tprops["train_location"][0], 24)))

# Actor ReplicatedMovement
if "ReplicatedMovement" in tprops:
    off, size = tprops["ReplicatedMovement"]
    print("ReplicatedMovement", hex(off), size, reader.read(pawn + off, min(size, 64)).hex())

reader.close()
