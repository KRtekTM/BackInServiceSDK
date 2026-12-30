"""Turns src/bis_telemetry/locales into tables for the scripts in the game.

    python _analysis/build_lua_texts.py

Writes ue4ss/BisGhost/Scripts/ghost_text_<language>.lua. Run it after every
change of the locales; a test compares both.
"""
from __future__ import annotations

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "src"))

from bis_telemetry.i18n import LANGUAGES, texts  # noqa: E402

TARGET = ROOT / "ue4ss" / "BisGhost" / "Scripts"
# The other texts are worded by Python, the game only shows them.
PREFIXES = ("game.", "brno.")


def quoted(value: str) -> str:
    return '"' + value.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n") + '"'


def table(language: str) -> str:
    rows = ["-- Written by _analysis/build_lua_texts.py from src/bis_telemetry/locales, do not edit.", "return {"]
    for key, value in texts(language).items():
        if not key.startswith(PREFIXES):
            continue
        if isinstance(value, dict):
            value = "{" + ", ".join(f"{form} = {quoted(wording)}" for form, wording in value.items()) + "}"
        else:
            value = quoted(value)
        rows.append(f'    ["{key}"] = {value},')
    return "\n".join([*rows, "}", ""])


def files() -> dict[Path, str]:
    return {TARGET / f"ghost_text_{language}.lua": table(language) for language in LANGUAGES}


if __name__ == "__main__":
    for path, content in files().items():
        path.write_text(content, encoding="utf-8", newline="\n")
        print(path.name)
