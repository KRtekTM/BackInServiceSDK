import math
import struct
import sys

sys.path.insert(0, r"H:\_projects\BackInServiceSDK\src")
from bis_telemetry.live import LiveReader

reader = LiveReader()
snap = reader.snapshot()
print("player aligned", snap.train.position, "spline", snap.train.spline_name)
print("route spline fnames:")
for name in sorted(reader.name_to_index):
    if "RouteSpline" in name or name.startswith("koleje"):
        if name.endswith("_C") or name.startswith("RouteSpline"):
            print(" ", name, reader.name_to_index[name])

pawn = reader._possessed_pawn()
props = reader._class_props(reader._uobj(pawn)["class_ptr"])
for key in sorted(props):
    if "spline" in key.lower() or "route" in key.lower() or "Spline" in key:
        off, size = props[key]
        extra = ""
        if size == 8:
            ptr = reader.u64(pawn + off)
            extra = f" ptr={hex(ptr)} obj={reader._uobj(ptr) if ptr else None}"
        print(key, hex(off), size, extra)

reader.close()
