"""Inspect an Ečs consist and version-related live names."""
from __future__ import annotations

import re
import struct
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src"))

from bis_telemetry.live import LiveReader


VERSIONISH = re.compile(r"v?\d+\.\d+(\.\d+){0,3}", re.I)


def actors(reader: LiveReader, addr: int) -> list[int]:
    raw = reader.read(addr, 16)
    if len(raw) != 16:
        return []
    ptr, num, _maximum = struct.unpack("<Qii", raw)
    if not ptr or num <= 0 or num > 16:
        return []
    return [reader.u64(ptr + i * 8) for i in range(num)]


def main() -> None:
    reader = LiveReader()
    snap = reader.snapshot()
    print("versionish:")
    for name in sorted({n for n in reader.fnames.values() if VERSIONISH.fullmatch(n)}):
        print(" ", name)
    ecs = [t for t in snap.trains if t.class_name == "BP_Train_Master_TM_NewOVRDRW_V2_C"]
    print("ecs cabs", len(ecs))
    if not ecs:
        reader.close()
        return
    target = ecs[0]
    addr = next(a for a in reader.train_actors if (reader._uobj(a) or {}).get("name") == target.name)
    parsed = reader._uobj(addr)
    props = reader._class_props(parsed["class_ptr"])
    print("target", target.name, "wagon_count", target.wagon_count, "L", target.left_door_open, "R", target.right_door_open, "door", target.door_open)
    key = "Vagons" if "Vagons" in props else "parent_Vagons" if "parent_Vagons" in props else None
    print("consist key", key)
    if key:
        for item_addr in actors(reader, addr + props[key][0]):
            item = reader._uobj(item_addr) if item_addr else None
            print(" ", None if not item else (item["class_name"], item["name"]))
    reader.close()


if __name__ == "__main__":
    main()
