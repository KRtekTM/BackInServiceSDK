"""Live probe of door flags, door actors, and game version strings."""
from __future__ import annotations

import struct
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src"))

from bis_telemetry.live import LiveReader, find_shipping_pid


DOOR_PROPS = [
    "isDoor?",
    "is Door Open?",
    "IsLeftDoorOpen?",
    "IsRightDoorOpen?",
    "left_door_ready",
    "right_door_ready",
    "NAI_door_open_requested",
    "doors_leve",
    "doors_prave",
    "Door Count",
]


def fstring(reader: LiveReader, addr: int) -> str | None:
    raw = reader.read(addr, 16)
    if len(raw) != 16:
        return None
    ptr, num, _maximum = struct.unpack("<Qii", raw)
    if not ptr or num <= 0 or num > 256:
        return None
    data = reader.read(ptr, num * 2)
    try:
        return data.decode("utf-16le").rstrip("\x00")
    except UnicodeDecodeError:
        return None


def fname(reader: LiveReader, addr: int) -> str | None:
    data = reader.read(addr, 8)
    if len(data) != 8:
        return None
    index, number = struct.unpack("<II", data)
    name = reader.fnames.get(index)
    if not name or name == "None":
        return None
    return f"{name}_{number - 1}" if number else name


def dump_bool_field(reader: LiveReader, class_ptr: int, wanted: str) -> None:
    current = class_ptr
    seen: set[int] = set()
    while current and current not in seen:
        seen.add(current)
        blob = reader.read(current, 0x58)
        if len(blob) < 0x58:
            return
        super_cls = struct.unpack_from("<Q", blob, 0x40)[0]
        field = struct.unpack_from("<Q", blob, 0x50)[0]
        seen_fields: set[int] = set()
        while field and field not in seen_fields:
            seen_fields.add(field)
            field_blob = reader.read(field, 0x80)
            if len(field_blob) < 0x48:
                break
            name = reader.fnames.get(struct.unpack_from("<I", field_blob, 0x20)[0])
            if name == wanted:
                print(f"  FField {wanted} @ {field:#x}")
                print("   ", field_blob.hex())
                print(
                    "    offset",
                    struct.unpack_from("<i", field_blob, 0x44)[0],
                    "size",
                    struct.unpack_from("<i", field_blob, 0x34)[0],
                )
                return
            field = struct.unpack_from("<Q", field_blob, 0x18)[0]
        current = super_cls if super_cls > 0x10000 else 0


def read_actor_array(reader: LiveReader, addr: int) -> list[int]:
    raw = reader.read(addr, 16)
    if len(raw) != 16:
        return []
    ptr, num, _maximum = struct.unpack("<Qii", raw)
    if not ptr or num <= 0 or num > 32:
        return []
    return [reader.u64(ptr + i * 8) for i in range(num)]


def door_open_on_actor(reader: LiveReader, actor: int) -> dict:
    parsed = reader._uobj(actor) if actor else None
    if not parsed:
        return {"addr": actor, "ok": False}
    props = reader._class_props(parsed["class_ptr"])
    info = {
        "name": parsed["name"],
        "class": parsed["class_name"],
        "props": sorted(k for k in props if "oor" in k or "pen" in k or "leve" in k.lower() or "prav" in k.lower()),
    }
    if "Door Is Open" in props:
        info["Door Is Open"] = reader.u8(actor + props["Door Is Open"][0])
        info["Door Is Open offset"] = hex(props["Door Is Open"][0])
    if "Inverse Door" in props:
        info["Inverse Door"] = reader.u8(actor + props["Inverse Door"][0])
    child = None
    for key in ("ChildActor", "ChildActorTemplate"):
        if key in props:
            child = reader.u64(actor + props[key][0])
            break
    # ChildActorComponent lives on the train; door arrays likely store actors.
    return info


def scan_named(reader: LiveReader, class_name: str, limit: int = 8) -> list[int]:
    index = reader.name_to_index.get(class_name)
    if index is None:
        print("FName missing:", class_name)
        return []
    found = reader._scan_instances({index: class_name}, limit_s=20.0)
    return (found.get(class_name) or [])[:limit]


def main() -> None:
    print("pid", find_shipping_pid())
    reader = LiveReader()
    snap = reader.snapshot()
    print("connected", snap.connected, "pawn", snap.train.name, snap.train.class_name)
    print(
        "telemetry doors",
        snap.train.door_open,
        snap.train.left_door_open,
        snap.train.right_door_open,
    )
    pawn = reader._possessed_pawn()
    parsed = reader._uobj(pawn)
    if not parsed:
        print("no pawn")
        return
    props = reader._class_props(parsed["class_ptr"])
    print("class", parsed["class_name"], "propcount", len(props))
    nearby = reader.read(pawn + 0xC90, 0x130)
    print("bytes around doors", nearby.hex())
    for name in DOOR_PROPS:
        if name not in props:
            print(name, "MISSING")
            continue
        off, size = props[name]
        raw = reader.read(pawn + off, max(size, 1))
        print(f"{name} off={off:#x} size={size} raw={raw.hex()}")
        dump_bool_field(reader, parsed["class_ptr"], name)
    for side, key in (("left", "doors_leve"), ("right", "doors_prave")):
        if key not in props:
            continue
        actors = read_actor_array(reader, pawn + props[key][0])
        print(side, "door actors", len(actors))
        for actor in actors:
            print(" ", door_open_on_actor(reader, actor))
            # If this is a component, follow ChildActor
            item = reader._uobj(actor)
            if item:
                cprops = reader._class_props(item["class_ptr"])
                if "ChildActor" in cprops:
                    child = reader.u64(actor + cprops["ChildActor"][0])
                    print("   child", door_open_on_actor(reader, child))

    print("--- version scan ---")
    for class_name in ("GeneralProjectSettings", "PDA_MenuSystemConfig_C"):
        addrs = scan_named(reader, class_name, limit=4)
        print(class_name, [hex(a) for a in addrs])
        for addr in addrs:
            obj = reader._uobj(addr)
            if not obj:
                continue
            cprops = reader._class_props(obj["class_ptr"])
            print(" ", obj["name"], "keys", [k for k in cprops if "ersion" in k or "Title" in k or "Project" in k])
            if "ProjectVersion" in cprops:
                print("  ProjectVersion", fstring(reader, addr + cprops["ProjectVersion"][0]))
            if "ProjectName" in cprops:
                print("  ProjectName", fstring(reader, addr + cprops["ProjectName"][0]))
            if "DisplayedGameVersion" in cprops:
                print("  DisplayedGameVersion", fname(reader, addr + cprops["DisplayedGameVersion"][0]))
            if "DisplayedGameTitle" in cprops:
                print("  DisplayedGameTitle", fname(reader, addr + cprops["DisplayedGameTitle"][0]))
    reader.close()


if __name__ == "__main__":
    main()
