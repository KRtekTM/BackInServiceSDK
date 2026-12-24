from pathlib import Path

classes_dir = Path(r"H:\_projects\BackInServiceSDK\_analysis\classes")
files = [
    "BP_Train_Master_TM_NewOVRDRW_V2.txt",
    "BP_Train_8172.txt",
    "BP_Train_8171_vagon.txt",
    "BP_navest_manager.txt",
    "BP_speed_changer.txt",
]

keep_types = (
    "DoubleProperty",
    "FloatProperty",
    "IntProperty",
    "BoolProperty",
    "NameProperty",
    "StrProperty",
    "ByteProperty",
    "EnumProperty",
    "TextProperty",
    "MapProperty",
    "ArrayProperty",
    "StructProperty",
)

skip_substrings = (
    "K2Node_",
    "CallFunc_",
    "Temp_",
    "UberGraph",
)

out_lines = []
for name in files:
    path = classes_dir / name
    text = path.read_text(encoding="utf-8", errors="replace").splitlines()
    # class instance properties start after the last '\tChild properties'
    last_child = None
    for i, line in enumerate(text):
        if line.strip() == "Child properties" and line.startswith("\t") and not line.startswith("\t\t"):
            last_child = i
    if last_child is None:
        out_lines.append(f"## {name}: no instance Child properties")
        continue
    props = []
    for line in text[last_child + 1 :]:
        s = line.strip()
        if not s or s.startswith("//"):
            continue
        if any(t in s for t in keep_types) and not any(x in s for x in skip_substrings):
            props.append(s)
    out_lines.append(f"## {name} ({len(props)} telemetry-like instance properties)")
    out_lines.extend(props)
    out_lines.append("")

out = classes_dir / "_telemetry_props.txt"
out.write_text("\n".join(out_lines), encoding="utf-8")
print(out)
print("\n".join(out_lines[:400]))
print("... total lines", len(out_lines))
