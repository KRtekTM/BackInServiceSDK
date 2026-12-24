import struct
import sys

sys.path.insert(0, r"H:\_projects\BackInServiceSDK\src")
from bis_telemetry.live import LiveReader

reader = LiveReader()
snap = reader.snapshot()
pawn = reader._possessed_pawn()
tprops = reader._class_props(reader._uobj(pawn)["class_ptr"])
root = reader.u64(pawn + tprops["RootComponent"][0])
print("pawn root", hex(root))
print("train_location", snap.train.position)
print("wheel", snap.train.wheel_distance_front, "spline", snap.train.spline_name)

blob = reader.read(root, 0x280)
print("root size read", len(blob))
# search for RelativeLocation doubles
target = struct.pack("<ddd", -304791.4182674393, 874290.4795325323, 9690.529332711092)
# use actual current root loc
rprops = reader._class_props(reader._uobj(root)["class_ptr"])
loc = struct.unpack("<ddd", reader.read(root + rprops["RelativeLocation"][0], 24))
print("rel", loc)
packed = struct.pack("<ddd", *loc)
idx = blob.find(packed)
print("rel loc found at", hex(idx) if idx >= 0 else None)

# print candidate vec3s in root
print("=== candidate vec3 in root ===")
for off in range(0, len(blob) - 24, 8):
    x, y, z = struct.unpack_from("<ddd", blob, off)
    if all(abs(v) < 2_000_000 for v in (x, y, z)) and (abs(x) > 1000 or abs(y) > 1000):
        print(hex(off), x, y, z)

spline_actor = reader.u64(pawn + tprops["current_splineBP_actor_front"][0])
sprops = reader._class_props(reader._uobj(spline_actor)["class_ptr"])
sroot = reader.u64(spline_actor + sprops["RootComponent"][0])
srprops = reader._class_props(reader._uobj(sroot)["class_ptr"])
print("spline actor root", struct.unpack("<ddd", reader.read(sroot + srprops["RelativeLocation"][0], 24)))
sblob = reader.read(sroot, 0x280)
print("=== candidate vec3 in spline root ===")
for off in range(0, len(sblob) - 24, 8):
    x, y, z = struct.unpack_from("<ddd", sblob, off)
    if all(abs(v) < 2_000_000 for v in (x, y, z)) and (abs(x) > 1000 or abs(y) > 1000):
        print(hex(off), x, y, z)

spline = reader.u64(spline_actor + sprops["Spline"][0])
spprops = reader._class_props(reader._uobj(spline)["class_ptr"])
off, size = spprops["SplineCurves"]
curves = reader.read(spline + off, size)
ptr, num, maximum = struct.unpack_from("<Qii", curves, 0)
print("spline points", num, "comp RelativeLocation", struct.unpack("<ddd", reader.read(spline + spprops["RelativeLocation"][0], 24)) if "RelativeLocation" in spprops else None)
print("=== spline points stride 88 ===")
for i in range(num):
    chunk = reader.read(ptr + i * 88, 88)
    inval = struct.unpack_from("<f", chunk, 0)[0]
    x, y, z = struct.unpack_from("<ddd", chunk, 8)
    print(i, "in", inval, "xyz", x, y, z)

# spline component candidate world
cblob = reader.read(spline, 0x280)
print("=== candidate vec3 in spline component ===")
for off in range(0, len(cblob) - 24, 8):
    x, y, z = struct.unpack_from("<ddd", cblob, off)
    if all(abs(v) < 2_000_000 for v in (x, y, z)) and (abs(x) > 1000 or abs(y) > 1000):
        print(hex(off), x, y, z)

reader.close()
