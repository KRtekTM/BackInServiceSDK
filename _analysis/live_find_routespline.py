import sys
sys.path.insert(0, r"H:\_projects\BackInServiceSDK\src")
from bis_telemetry.live import LiveReader

reader = LiveReader()
snap = reader.snapshot()
print("classes with RouteSpline or koleje:")
for name in sorted(reader.name_to_index):
    low = name.lower()
    if "routespline" in low or name in {"koleje1_C", "koleje_C", "Spline"}:
        print(name, reader.name_to_index[name])

for train in snap.trains:
    if train.spline_name and "RouteSpline" in train.spline_name:
        print("train", train.name, train.spline_name, train.spline_class)

# resolve one RouteSpline actor via train pointer
for addr in reader.train_actors:
    parsed = reader._uobj(addr)
    if not parsed:
        continue
    props = reader._class_props(parsed["class_ptr"])
    if "current_splineBP_actor_front" not in props:
        continue
    spline_actor = reader.u64(addr + props["current_splineBP_actor_front"][0])
    sobj = reader._uobj(spline_actor) if spline_actor else None
    if sobj and "RouteSpline" in (sobj["name"] or ""):
        print("actor", sobj)
        sprops = reader._class_props(sobj["class_ptr"])
        print(" has Spline", "Spline" in sprops, "Root", "RootComponent" in sprops)
        break
reader.close()
