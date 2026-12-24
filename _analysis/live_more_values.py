import struct
import sys
import time

sys.path.insert(0, r"H:\_projects\BackInServiceSDK\src")
from bis_telemetry.live import LiveReader

reader = LiveReader()
reader.snapshot()
pawn = reader._possessed_pawn()
parsed = reader._uobj(pawn)
tprops = reader._class_props(parsed["class_ptr"])


def dump_named(addr, names):
    obj = reader._uobj(addr)
    if not obj:
        print("  invalid", hex(addr) if addr else 0)
        return None
    print(" ", obj["name"], obj["class_name"])
    props = reader._class_props(obj["class_ptr"])
    for name in names:
        if name not in props:
            continue
        off, size = props[name]
        raw = reader.read(addr + off, min(size, 24))
        extra = raw.hex()
        if size == 8:
            extra = f"d={struct.unpack('<d', raw)[0]} fname={reader._fname_value(addr+off)} ptr={hex(struct.unpack('<Q', raw)[0])}"
        elif size == 4:
            extra = f"i={struct.unpack('<i', raw)[0]} f={struct.unpack('<f', raw)[0]}"
        elif size == 1:
            extra = f"u8={raw[0]}"
        elif size >= 24:
            extra = str(struct.unpack("<ddd", raw[:24]))
        elif size == 16:
            extra = f"text={reader._ftext_value(addr+off)} hex={raw.hex()}"
        print(f"   {name} size={size} {extra}")
    return obj, props


print("=== extra possessed values ===")
for name in [
    "desired_speed",
    "Positive Speed",
    "pozitivni_speed",
    "speed_rpm",
    "Speed Fake",
    "Alpha_speed",
    "defaultSPEED_LIMIT",
    "AI Max Speed",
    "camshaft_target_step",
    "camshaft_nasobic_stupne",
    "Distance Detect Front",
    "Distance Detect Back",
    "XFarFront Distance",
    "XFarBack Distance",
    "headlight_state",
    "isHeadLight_ON?",
    "ARSneutral",
    "ARSfail",
    "ARSreset",
    "ARS_override_on",
    "Konecna?",
    "isWagon?",
    "Door Count",
    "Station Contact Count",
    "vagon_index",
    "current_time",
    "passengers",
    "Poradove_cislo",
    "ampermetry",
    "LCD_clock",
    "BP_LCDClock_edit",
    "timetable_cabin_widget",
    "Spline_front",
    "Spline_back",
    "current_splineBP_actor_back",
    "Wait Spline Name",
]:
    if name not in tprops:
        print(name, "MISSING")
        continue
    off, size = tprops[name]
    raw = reader.read(pawn + off, min(size, 24))
    extra = raw.hex()
    if size == 8:
        ptr = struct.unpack("<Q", raw)[0]
        extra = f"d={struct.unpack('<d', raw)[0]} fname={reader._fname_value(pawn+off)} ptr={hex(ptr)} obj={reader._uobj(ptr) if ptr > 0x10000 else None}"
    elif size == 4:
        extra = f"i={struct.unpack('<i', raw)[0]} f={struct.unpack('<f', raw)[0]}"
    elif size == 1:
        extra = f"u8={raw[0]}"
    elif size == 16:
        extra = f"text={reader._ftext_value(pawn+off)} fname={reader._fname_value(pawn+off)} hex={raw.hex()}"
    print(f"{name} size={size} {extra}")

print("=== Poradove_cislo object ===")
if "Poradove_cislo" in tprops:
    ptr = reader.u64(pawn + tprops["Poradove_cislo"][0])
    dump_named(ptr, ["Text", "TextRender", "RelativeLocation"])

print("=== LCD clock ===")
for key in ("LCD_clock", "BP_LCDClock_edit"):
    if key in tprops:
        ptr = reader.u64(pawn + tprops[key][0])
        print(key, hex(ptr) if ptr else 0)
        if ptr:
            dump_named(ptr, ["Current Time", "Time", "Text", "clock", "Clock"])

print("=== other cab location candidates ===")
other = None
for addr in reader.train_actors:
    obj = reader._uobj(addr)
    if obj and obj["name"] == "BP_Train_8171_C_2147476110":
        other = addr
        break
print("other", hex(other) if other else None)
if other:
    oprops = reader._class_props(reader._uobj(other)["class_ptr"])
    for name in (
        "train_location",
        "Move_Train_rotator",
        "edited_Train_rotator",
        "New Rotation",
        "CI_text_loc",
        "camera_last_location",
        "Front Whell Distance",
        "Back Whell Distance",
        "current_spline_length_front",
        "Speed",
        "isPossess?",
        "CabinON?",
        "vagon_index",
        "Loco",
    ):
        if name not in oprops:
            print(name, "MISSING")
            continue
        off, size = oprops[name]
        raw = reader.read(other + off, min(size, 24))
        extra = raw.hex()
        if size >= 24:
            extra = str(struct.unpack("<ddd", raw[:24]))
        elif size == 8:
            extra = f"d={struct.unpack('<d', raw)[0]} ptr={hex(struct.unpack('<Q', raw)[0])}"
        elif size == 4:
            extra = f"i={struct.unpack('<i', raw)[0]}"
        elif size == 1:
            extra = f"u8={raw[0]}"
        print(f" other {name} {extra}")
    if "RootComponent" in oprops:
        root = reader.u64(other + oprops["RootComponent"][0])
        rprops = reader._class_props(reader._uobj(root)["class_ptr"])
        print(" other root loc", struct.unpack("<ddd", reader.read(root + rprops["RelativeLocation"][0], 24)))
        if "ComponentToWorld" in rprops:
            print(" other ComponentToWorld", rprops["ComponentToWorld"], reader.read(root + rprops["ComponentToWorld"][0], 48).hex())
        if "RelativeRotation" in rprops:
            print(" other root rot", struct.unpack("<ddd", reader.read(root + rprops["RelativeRotation"][0], 24)))

print("=== possessed ComponentToWorld ===")
root = reader.u64(pawn + tprops["RootComponent"][0])
rprops = reader._class_props(reader._uobj(root)["class_ptr"])
print("root props loc/rot/ctw", rprops.get("RelativeLocation"), rprops.get("RelativeRotation"), rprops.get("ComponentToWorld"))
if "ComponentToWorld" in rprops:
    off, size = rprops["ComponentToWorld"]
    print("size", size, reader.read(root + off, min(size, 96)).hex())

print("=== spline actors ===")
for key in ("current_splineBP_actor_front", "current_splineBP_actor_back", "Spline_front", "Spline_back"):
    if key not in tprops:
        continue
    ptr = reader.u64(pawn + tprops[key][0])
    print(key, hex(ptr) if ptr else 0, reader._uobj(ptr) if ptr else None)

print("=== wait 2s other cab train_location ===")
if other:
    print("before", struct.unpack("<ddd", reader.read(other + oprops["train_location"][0], 24)))
    print("possessed before", struct.unpack("<ddd", reader.read(pawn + tprops["train_location"][0], 24)))
    time.sleep(2)
    print("after", struct.unpack("<ddd", reader.read(other + oprops["train_location"][0], 24)))
    print("possessed after", struct.unpack("<ddd", reader.read(pawn + tprops["train_location"][0], 24)))

print("=== scan extra classes ===")
for name in ("timetable_C", "Metromap_03_C", "Timetable_HUD_C", "HUDtrain_C", "mainHUD_C"):
    print(name, "fname", reader.name_to_index.get(name))

reader.close()
