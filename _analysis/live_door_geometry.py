"""Compare door leaf positions with defaults and scan FNamePool for version strings."""
from __future__ import annotations

import struct
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src"))

from bis_telemetry.live import LiveReader


def actors(reader: LiveReader, addr: int) -> list[int]:
    raw = reader.read(addr, 16)
    ptr, num, _maximum = struct.unpack("<Qii", raw)
    if not ptr or num <= 0 or num > 32:
        return []
    return [reader.u64(ptr + i * 8) for i in range(num)]


def vec(reader: LiveReader, addr: int):
    data = reader.read(addr, 24)
    if len(data) != 24:
        return None
    return struct.unpack("<ddd", data)


def component_loc(reader: LiveReader, comp: int):
    parsed = reader._uobj(comp) if comp else None
    if not parsed:
        return None
    props = reader._class_props(parsed["class_ptr"])
    if "RelativeLocation" not in props:
        return None
    return vec(reader, comp + props["RelativeLocation"][0])


def inspect_door(reader: LiveReader, actor: int) -> None:
    item = reader._uobj(actor) if actor else None
    if not item:
        print("  null")
        return
    props = reader._class_props(item["class_ptr"])
    print(" ", item["name"])
    for key in ("isOpen?", "Door Timeline", "DoorLeft", "DoorRight", "doorLeft_default_loc", "doorRight_default_loc"):
        if key not in props:
            print("   missing", key)
            continue
        off, size = props[key]
        if key == "isOpen?":
            print("   isOpen?", reader.u8(actor + off))
        elif "default" in key:
            print("  ", key, vec(reader, actor + off))
        elif key == "Door Timeline":
            print("   Door Timeline raw", reader.read(actor + off, min(size, 16)).hex(), "size", size)
        else:
            comp = reader.u64(actor + off)
            print("  ", key, hex(comp), "rel", component_loc(reader, comp))


def main() -> None:
    reader = LiveReader()
    snap = reader.snapshot()
    pawn = reader._possessed_pawn()
    parsed = reader._uobj(pawn)
    props = reader._class_props(parsed["class_ptr"])
    print("player", snap.train.name, "L", snap.train.left_door_open, "R", snap.train.right_door_open)
    print("LEFT cab doors")
    for actor in actors(reader, pawn + props["doors_leve"][0]):
        inspect_door(reader, actor)
    print("RIGHT cab doors")
    for actor in actors(reader, pawn + props["doors_prave"][0]):
        inspect_door(reader, actor)

    print("consist door flags")
    for vehicle in snap.consist:
        addr = None
        for train_addr in reader.train_actors:
            obj = reader._uobj(train_addr)
            if obj and obj["name"] == vehicle.name:
                addr = train_addr
                break
        if not addr:
            print(" missing", vehicle.name)
            continue
        vprops = reader._class_props(reader._uobj(addr)["class_ptr"])
        left = reader.u8(addr + vprops["IsLeftDoorOpen?"][0]) if "IsLeftDoorOpen?" in vprops else None
        right = reader.u8(addr + vprops["IsRightDoorOpen?"][0]) if "IsRightDoorOpen?" in vprops else None
        opened = reader.u8(addr + vprops["is Door Open?"][0]) if "is Door Open?" in vprops else None
        print(f" {vehicle.name} L={left} R={right} door_open={opened} has_leve={'doors_leve' in vprops}")
        if "doors_leve" in vprops:
            opens = []
            for actor in actors(reader, addr + vprops["doors_leve"][0]):
                item = reader._uobj(actor) if actor else None
                if not item:
                    continue
                dprops = reader._class_props(item["class_ptr"])
                opens.append(reader.u8(actor + dprops["isOpen?"][0]) if "isOpen?" in dprops else None)
            print("   left isOpen", opens)
        if "doors_prave" in vprops:
            opens = []
            for actor in actors(reader, addr + vprops["doors_prave"][0]):
                item = reader._uobj(actor) if actor else None
                if not item:
                    continue
                dprops = reader._class_props(item["class_ptr"])
                opens.append(reader.u8(actor + dprops["isOpen?"][0]) if "isOpen?" in dprops else None)
            print("   right isOpen", opens)

    print("version-like fnames")
    hits = []
    for name in reader.fnames.values():
        low = name.lower()
        if any(tok in low for tok in ("version", "0.", "ea ", "early")) and len(name) < 40:
            hits.append(name)
    for name in sorted(set(hits))[:80]:
        print(" ", name)
    reader.close()


if __name__ == "__main__":
    main()
