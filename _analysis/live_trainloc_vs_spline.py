import math
import struct
import sys

sys.path.insert(0, r"H:\_projects\BackInServiceSDK\src")
from bis_telemetry.live import LiveReader

reader = LiveReader()
snap = reader.snapshot()

def spline_points(actor_name):
    for addr in reader.train_actors:
        pass
    # find spline actor by scanning cached? use train current spline pointer
    return None

# map spline name to actor via trains
samples = []
for addr in reader.train_actors:
    obj = reader._uobj(addr)
    if not obj or obj["class_name"] not in {"BP_Train_8171_C", "BP_Train_Master_TM_NewOVRDRW_V2_C"}:
        continue
    props = reader._class_props(obj["class_ptr"])
    loc = struct.unpack("<ddd", reader.read(addr + props["train_location"][0], 24))
    spline_actor = reader.u64(addr + props["current_splineBP_actor_front"][0]) if "current_splineBP_actor_front" in props else 0
    sobj = reader._uobj(spline_actor) if spline_actor else None
    samples.append((obj["name"], loc, sobj, addr, props, spline_actor))

seen = set()
for name, loc, sobj, addr, props, spline_actor in samples:
    if not sobj or sobj["name"] in seen:
        continue
    seen.add(sobj["name"])
    sprops = reader._class_props(sobj["class_ptr"])
    spline = reader.u64(spline_actor + sprops["Spline"][0])
    spprops = reader._class_props(reader._uobj(spline)["class_ptr"])
    root = reader.u64(spline_actor + sprops["RootComponent"][0])
    rprops = reader._class_props(reader._uobj(root)["class_ptr"])
    root_loc = struct.unpack("<ddd", reader.read(root + rprops["RelativeLocation"][0], 24))
    yaw = struct.unpack("<ddd", reader.read(root + rprops["RelativeRotation"][0], 24))[1] if "RelativeRotation" in rprops else None
    off, size = spprops["SplineCurves"]
    curves = reader.read(spline + off, size)
    ptr, num, _ = struct.unpack_from("<Qii", curves, 0)
    pts = []
    if ptr and 0 < num < 400:
        for i in range(num):
            chunk = reader.read(ptr + i * 88, 88)
            if len(chunk) < 32:
                break
            pts.append(struct.unpack_from("<ddd", chunk, 8))
    print("===", sobj["name"], "root", tuple(round(v, 1) for v in root_loc), "yaw", yaw, "pts", len(pts))
    if pts:
        print("  first", tuple(round(v, 1) for v in pts[0]), "last", tuple(round(v, 1) for v in pts[-1]))
    # trains on this spline
    for tname, tloc, tsobj, *_ in samples:
        if tsobj and tsobj["name"] == sobj["name"]:
            nearest = None
            if pts:
                nearest = min(pts, key=lambda p: (p[0] - tloc[0]) ** 2 + (p[1] - tloc[1]) ** 2)
                dist = math.hypot(nearest[0] - tloc[0], nearest[1] - tloc[1])
            else:
                dist = None
            print("  train", tname, "train_location", tuple(round(v, 1) for v in tloc), "nearest_local", None if nearest is None else tuple(round(v, 1) for v in nearest), "dist", None if dist is None else round(dist, 1))
    if len(seen) >= 8:
        break

reader.close()
