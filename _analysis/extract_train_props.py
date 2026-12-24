from pathlib import Path
import re

classes_dir = Path(r"H:\_projects\BackInServiceSDK\_analysis\classes")
out = Path(r"H:\_projects\BackInServiceSDK\_analysis\train_surface.txt")

interesting = re.compile(
    r"(speed|rychlost|kmh|velocity|brake|brzd|tah|door|dvere|dveře|station|stanice|"
    r"timetable|jizda|jízd|smer|směr|evc|vevc|wagon|vagon|consist|train|"
    r"throttle|controller|paka|camshaft|current|napeti|napětí|tlak|pressure|"
    r"signal|navest|návěst|limit|omezeni|omezení|delay|zpozden|zpožděn|"
    r"destination|cil|cíl|konecna|konečná|odjezd|prijezd|příjezd|"
    r"service|zpatecka|zpátečka|reverse|isBack|isReverse|distance|CalcDistance|"
    r"Thrust|SpeedWidget|timetable|hlasic|HLASIC|navest)",
    re.I,
)

lines_out = []
for path in sorted(classes_dir.glob("*.txt")):
    if path.name.startswith("_"):
        continue
    text = path.read_text(encoding="utf-8", errors="replace").splitlines()
    if not text:
        continue
    lines_out.append(f"===== {path.stem} =====")
    lines_out.append(text[0])
    funcs = []
    class_props = []
    in_class_props = False
    for ln in text[1:]:
        if ln.startswith("\tChild properties"):
            in_class_props = True
            continue
        if in_class_props:
            if ln.startswith("\t") and "Property" in ln and not ln.startswith("\t\t"):
                class_props.append(ln.strip())
            elif ln.startswith("//") or (ln.startswith("[") ):
                in_class_props = False
        m = re.search(r"Function ([^|]+)", ln)
        if m and ln.startswith("\t["):
            funcs.append(m.group(1).strip())
    lines_out.append("FUNCTIONS:")
    for f in funcs:
        if f.startswith("ExecuteUbergraph") or f.startswith("InpActEvt") or f.startswith("BndEvt"):
            continue
        mark = " *" if interesting.search(f) else ""
        lines_out.append(f"  {f}{mark}")
    lines_out.append("CLASS PROPERTIES:")
    for p in class_props:
        mark = " *" if interesting.search(p) else ""
        lines_out.append(f"  {p}{mark}")
    lines_out.append("")

out.write_text("\n".join(lines_out), encoding="utf-8")
print("wrote", out, "chars", out.stat().st_size)
