from pathlib import Path

dump = Path(r"F:\SteamLibrary\steamapps\common\Back in Service\BackInService\Binaries\Win64\UUU_ObjectsDump.txt")
out_dir = Path(r"H:\_projects\BackInServiceSDK\_analysis\classes")
out_dir.mkdir(parents=True, exist_ok=True)

targets = [
    "BlueprintGeneratedClass BP_train_master_BASE.BP_train_master_BASE_C",
    "BlueprintGeneratedClass BP_Train_Master_TM_NewOVRDRW_V2.BP_Train_Master_TM_NewOVRDRW_V2_C",
    "BlueprintGeneratedClass BP_Train_8172.BP_Train_8171_C",
    "BlueprintGeneratedClass BP_Train_8171_vagon.BP_Train_8171_vagon_C",
    "BlueprintGeneratedClass trainOutsideCOMMInterface.trainOutsideCOMMInterface_C",
    "BlueprintGeneratedClass MetroFunkce.MetroFunkce_C",
    "BlueprintGeneratedClass MetroStatsSave.MetroStatsSave_C",
    "BlueprintGeneratedClass BP_HLASIC_MANAGER.BP_HLASIC_MANAGER_C",
    "BlueprintGeneratedClass BP_navest_manager.BP_navest_manager_C",
    "BlueprintGeneratedClass timetable.timetable_C",
    "UserDefinedStruct stanice.stanice",
    "WidgetBlueprintGeneratedClass WBP_Speed.WBP_Speed_C",
    "WidgetBlueprintGeneratedClass Timetable_HUD.Timetable_HUD_C",
    "WidgetBlueprintGeneratedClass WBP_camshaft.WBP_camshaft_C",
    "WidgetBlueprintGeneratedClass WBP_zastaveni.WBP_zastaveni_C",
    "WidgetBlueprintGeneratedClass timetable_icon.timetable_icon_C",
    "BlueprintGeneratedClass BP_Train_Detect2.BP_Train_Detect2_C",
    "BlueprintGeneratedClass BP_speed_changer.BP_speed_changer_C",
    "BlueprintGeneratedClass BP_PRAGOTRON_Clock_edit1.BP_PRAGOTRON_Clock_edit1_C",
]

blocks = {}
current = None
with dump.open("r", encoding="utf-8", errors="replace") as f:
    for line in f:
        s = line.rstrip("\n")
        is_obj = s.startswith("[") and len(s) > 8 and s[1:9].isdigit()
        if is_obj:
            current = None
            for t in targets:
                if t in s:
                    current = t
                    blocks[current] = [s]
                    break
            continue
        if current is not None:
            blocks[current].append(s)

summary_lines = []
for name in targets:
    lines = blocks.get(name)
    if not lines:
        print("MISSING", name)
        continue
    safe = name.split(".")[0].split()[-1]
    path = out_dir / f"{safe}.txt"
    path.write_text("\n".join(lines), encoding="utf-8")
    props = [ln.strip() for ln in lines if "Property" in ln and "K2Node_" not in ln and "CallFunc_" not in ln]
    funcs = [ln.strip() for ln in lines if " Function " in ln or ln.strip().startswith("Function ")]
    print(f"{safe}: {len(lines)} lines, {len(props)} props, {len(funcs)} funcs")
    summary_lines.append(f"## {name}")
    summary_lines.append(lines[0])
    summary_lines.extend(props)
    summary_lines.append("")

(out_dir / "_summary.txt").write_text("\n".join(summary_lines), encoding="utf-8")
print("wrote", out_dir)
