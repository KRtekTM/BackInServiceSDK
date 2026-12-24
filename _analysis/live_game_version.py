"""Find the displayed Back in Service version from live names and objects."""
from __future__ import annotations

import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src"))

from bis_telemetry.live import LiveReader


VERSIONISH = re.compile(r"^(v?\d+\.\d+(\.\d+){0,3}|EA.*|Early Access.*)$", re.I)


def main() -> None:
    reader = LiveReader()
    reader.snapshot()
    print("DisplayedGameVersion index", reader.name_to_index.get("DisplayedGameVersion"))
    print("UDS_VersionInfo_C index", reader.name_to_index.get("UDS_VersionInfo_C"))
    print("0.1.1.0.0 index", reader.name_to_index.get("0.1.1.0.0"))
    hits = sorted({name for name in reader.fnames.values() if VERSIONISH.match(name)})
    print("versionish names:")
    for name in hits:
        print(" ", name)
    extras = sorted(
        {
            name
            for name in reader.fnames.values()
            if "verzi" in name.lower() or name.lower().startswith("verze") or "game version" in name.lower()
        }
    )
    print("other:")
    for name in extras:
        print(" ", name)
    reader.close()


if __name__ == "__main__":
    main()
