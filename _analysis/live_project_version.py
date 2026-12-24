"""Find GeneralProjectSettings.ProjectVersion in the live process."""
from __future__ import annotations

import struct
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src"))

from bis_telemetry.live import LiveReader, MEMORY_BASIC_INFORMATION, MEM_COMMIT, PAGE_GUARD
import ctypes


def fstring(reader: LiveReader, addr: int) -> str | None:
    raw = reader.read(addr, 16)
    if len(raw) != 16:
        return None
    ptr, num, _maximum = struct.unpack("<Qii", raw)
    if not ptr or num <= 1 or num > 128:
        return None
    data = reader.read(ptr, num * 2)
    try:
        return data.decode("utf-16le").rstrip("\x00")
    except UnicodeDecodeError:
        return None


def main() -> None:
    reader = LiveReader()
    reader.snapshot()
    class_index = reader.name_to_index.get("GeneralProjectSettings")
    print("class index", class_index)
    print("Default__GeneralProjectSettings", reader.name_to_index.get("Default__GeneralProjectSettings"))
    wanted_names = [
        name
        for name in ("GeneralProjectSettings", "Default__GeneralProjectSettings")
        if name in reader.name_to_index
    ]
    needles = {struct.pack("<I", reader.name_to_index[name]): name for name in wanted_names}
    found = []
    addr = 0
    chunk = 2 * 1024 * 1024
    k32 = reader.k32
    while addr < 0x00007FFFFFFFFFFF and len(found) < 8:
        info = MEMORY_BASIC_INFORMATION()
        if not k32.VirtualQueryEx(reader.handle, addr, ctypes.byref(info), ctypes.sizeof(info)):
            break
        writable = info.Protect & 0xCC
        if info.State == MEM_COMMIT and writable and not (info.Protect & PAGE_GUARD) and info.RegionSize:
            offset = 0
            while offset < info.RegionSize and len(found) < 8:
                size = min(chunk, info.RegionSize - offset)
                data = reader.read(info.BaseAddress + offset, size)
                if data:
                    for needle, name in needles.items():
                        start = 0
                        while len(found) < 8:
                            pos = data.find(needle, start)
                            if pos < 0:
                                break
                            abs_i = info.BaseAddress + offset + pos
                            if abs_i % 4 == 0 and pos >= 0x18:
                                obj = abs_i - 0x18
                                parsed = reader._uobj(obj)
                                if parsed and parsed.get("class_name") == "GeneralProjectSettings":
                                    found.append(parsed)
                            start = pos + 4
                offset += size
        nxt = info.BaseAddress + info.RegionSize
        if nxt <= addr:
            break
        addr = nxt
    print("found", [(item["name"], hex(item["addr"])) for item in found])
    for item in found:
        props = reader._class_props(item["class_ptr"])
        print(item["name"], "ProjectName", fstring(reader, item["addr"] + props["ProjectName"][0]) if "ProjectName" in props else None)
        print(item["name"], "ProjectVersion", fstring(reader, item["addr"] + props["ProjectVersion"][0]) if "ProjectVersion" in props else None)
        print(item["name"], "CompanyName", fstring(reader, item["addr"] + props["CompanyName"][0]) if "CompanyName" in props else None)
    reader.close()


if __name__ == "__main__":
    main()
