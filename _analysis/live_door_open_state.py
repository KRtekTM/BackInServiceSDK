"""Read isOpen? on the possessed train's left and right door actors."""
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


def main() -> None:
    reader = LiveReader()
    snap = reader.snapshot()
    pawn = reader._possessed_pawn()
    parsed = reader._uobj(pawn)
    props = reader._class_props(parsed["class_ptr"])
    print("train", snap.train.name, "left", snap.train.left_door_open, "right", snap.train.right_door_open, "door_open", snap.train.door_open)
    for side, key in (("left", "doors_leve"), ("right", "doors_prave")):
        print("==", side)
        for actor in actors(reader, pawn + props[key][0]):
            item = reader._uobj(actor) if actor else None
            if not item:
                print("  null", hex(actor) if actor else 0)
                continue
            dprops = reader._class_props(item["class_ptr"])
            raw = reader.u8(actor + dprops["isOpen?"][0]) if "isOpen?" in dprops else None
            print(f"  {item['name']} class={item['class_name']} isOpen?={raw} off={dprops.get('isOpen?')}")
    # also dump consist door flags on wagons if present
    print("consist:")
    for vehicle in snap.consist:
        print(" ", vehicle.class_name, vehicle.name)
    reader.close()


if __name__ == "__main__":
    main()
