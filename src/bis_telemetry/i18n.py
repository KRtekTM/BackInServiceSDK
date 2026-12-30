"""The texts for the player in the languages of the game.

``locales/<language>.json`` holds every text under its key. Czech is the source,
the others are translations. A text missing in the language of the player is
shown in English, and then in Czech. ``{name}`` is a value; a text that depends
on a number has its forms by the rules of the language and the number is ``{count}``.

The game cannot read these files: ``_analysis/build_lua_texts.py`` writes the
texts it needs into tables next to its scripts.
"""

from __future__ import annotations

import json
import os
import re
import threading
import time
from functools import lru_cache
from pathlib import Path
from typing import Any

LANGUAGES = ("cs", "en", "de", "ru", "uk")
SOURCE, SPARE = "cs", "en"
LOCALES_DIR = Path(__file__).with_name("locales")
PLACE = re.compile(r"\{([a-z_]+)\}")
CHECK_S = 2.0
# What Windows calls the languages of the game; a Slovak reads Czech.
_WINDOWS = {0x05: "cs", 0x1B: "cs", 0x07: "de", 0x19: "ru", 0x22: "uk"}

_lock = threading.Lock()
_heard: str | None = None
_saved: tuple[float, str | None] = (float("-inf"), None)


@lru_cache(maxsize=None)
def texts(language: str) -> dict[str, Any]:
    return json.loads((LOCALES_DIR / f"{language}.json").read_text(encoding="utf-8"))


def known(value: object) -> str | None:
    """The language of the game in a code like ``de`` or ``de-DE``."""
    code = re.split(r"[-_]", value.strip().lower(), maxsplit=1)[0] if isinstance(value, str) else ""
    return code if code in LANGUAGES else None


def saved_language(folder: Path | None = None) -> str | None:
    """What the player has chosen in the menu of the game, read without the game."""
    if folder is None:
        local = os.environ.get("LOCALAPPDATA")
        folder = (Path(local) if local else Path.home() / "AppData" / "Local") / "BackInService" / "Saved" / "Config"
    try:
        chosen = json.loads((folder / "MenuSystemConfig.json").read_text(encoding="utf-8-sig"))
        if isinstance(chosen, dict) and (language := known(chosen.get("GameLanguage"))):
            return language
    except (OSError, ValueError):
        pass
    try:
        settings = (folder / "Windows" / "GameUserSettings.ini").read_text(encoding="utf-8-sig", errors="replace")
    except OSError:
        return None
    found = re.search(r"^\s*Culture\s*=\s*(\S+)", settings, re.MULTILINE)
    return known(found[1]) if found else None


def hear(value: object) -> None:
    """The running game tells its language; it is newer than its saved settings."""
    global _heard
    if language := known(value):
        _heard = language


def game_language() -> str | None:
    """The language of the game, ``None`` when nothing tells it."""
    global _saved
    if chosen := known(os.environ.get("BIS_LANGUAGE")):
        return chosen
    if _heard:
        return _heard
    with _lock:
        now = time.monotonic()
        if now - _saved[0] >= CHECK_S:
            _saved = (now, saved_language())
        return _saved[1]


@lru_cache(maxsize=1)
def _windows_language() -> str:
    try:
        import ctypes

        return _WINDOWS.get(ctypes.windll.kernel32.GetUserDefaultUILanguage() & 0x3FF, SPARE)
    except (AttributeError, OSError):
        return SPARE


def language() -> str:
    """What to speak to the player."""
    return game_language() or _windows_language()


def plural(language: str, number: int | float) -> str:
    """The form of a word after this number, by the rules of Unicode CLDR."""
    if isinstance(number, float) and not number.is_integer():
        return "many" if language == "cs" else "other"
    count = abs(int(number))
    if language in ("ru", "uk"):
        if count % 10 == 1 and count % 100 != 11:
            return "one"
        return "few" if count % 10 in (2, 3, 4) and count % 100 not in (12, 13, 14) else "many"
    if count == 1:
        return "one"
    return "few" if language == "cs" and 2 <= count <= 4 else "other"


def _shown(value: object, language: str) -> str:
    if isinstance(value, float):
        value = f"{value:g}"
        return value if language == "en" else value.replace(".", ",")
    if isinstance(value, (list, tuple)):
        names = [str(item) for item in value]
        return names[0] if len(names) == 1 else ", ".join(names[:-1]) + find("list.and", language)[0] + names[-1]
    return str(value)


def find(key: str, language: str) -> tuple[Any, str]:
    """The text and the language it was found in."""
    for tried in (language, SPARE, SOURCE):
        if tried in LANGUAGES and key in texts(tried):
            return texts(tried)[key], tried
    raise KeyError(key)


def text(key: str, lang: str | None = None, **values: object) -> str:
    """The text for the player. Values are put in once: braces inside them stay as they are."""
    wording, spoken = find(key, lang or language())
    if isinstance(wording, dict):
        wording = wording.get(plural(spoken, values["count"])) or wording["other"]
    return PLACE.sub(lambda place: _shown(values[place[1]], spoken) if place[1] in values else place[0], wording)


def places(key: str) -> frozenset[str]:
    """The names of the values the text needs."""
    wording = texts(SOURCE)[key]
    return frozenset(PLACE.findall(" ".join(wording.values()) if isinstance(wording, dict) else wording))


def page(prefix: str = "") -> dict[str, Any]:
    """All texts with the prefix for a web page, already with the spare ones."""
    chosen = language()
    return {"language": chosen, "texts": {key: find(key, chosen)[0] for key in texts(SOURCE) if key.startswith(prefix)}}
