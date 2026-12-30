"""Náměstí Svobody in Brno, where some of the mushrooms from Hóstibař lead (ghost_brno_square.lua).

Everybody makes the square alone in their own game from these files, so the relay
knows nothing about it.
"""

from __future__ import annotations

import os
from functools import lru_cache
from pathlib import Path

from .extra import folder
from .graphics import weak
from .paths import for_game
from .sounds import recording

STATIC_DIR = Path(__file__).with_name("static")
# In a release the files are not among the others but in the further data, which the installation unpacks.
SQUARE_DIR = STATIC_DIR / "brno" if (STATIC_DIR / "brno").is_dir() else folder() or STATIC_DIR / "brno"
# The square stands far from the tracks in the world of the game, cm (brno_place.lua).
ORIGIN_CM, REACH_CM = (950000.0, -950000.0), 150000.0
SNORE = "a"  # which snoring of the guitarist is heard, "a" or "b"
SOUNDS = {"hours": "hodiny.ogg", "bells": "zvony.ogg", "fanfare": "fanfara.ogg", "show": "ohnostroj.ogg",
          "sketchA": "scenka-a.ogg", "sketchB": "scenka-b.ogg", "snore": f"chrapani-{SNORE}.ogg",
          "song": "lidovky.ogg"}  # the songs after the fireworks; without this file nobody sings, see brno_sing.lua
# On the loading screen on the way there; without it the one of the game is shown.
SCREEN = "zpatky-do-fachy.jpg"
# The postcard from Brno on the table of the main menu, see ghost_postcard.lua.
POSTCARD = {"picture": SQUARE_DIR / "pohlednice.jpg", "orm": SQUARE_DIR / "pohlednice_orm.png",
            "normal": STATIC_DIR / "spray" / "flat_normal.png"}
# What is heard over the whole square all the time, see brno_sounds.lua.
AROUND = {"city": "mesto.ogg"}
# The barrel organ and what its grinder says, see brno_organ.lua.
ORGAN = {"music": "flasinet.ogg", "stop": "flasinet-stop.ogg", "start": "flasinet-start.ogg",
         **{f"line{index}": f"flasinetar_{index}.wav" for index in (1, 2, 3)}}


def in_brno(x: float | None, y: float | None) -> bool:
    return x is not None and y is not None and (x - ORIGIN_CM[0]) ** 2 + (y - ORIGIN_CM[1]) ** 2 < REACH_CM ** 2


@lru_cache(maxsize=1)
def _files() -> dict[str, object]:
    sounds = {name: spec for name, file in SOUNDS.items() if (spec := recording(SQUARE_DIR / "sounds" / file))}
    lines = {file.stem: spec for file in sorted((SQUARE_DIR / "sounds").glob("*.wav")) if file.name not in ORGAN.values() and (spec := recording(file))}
    where = for_game(SQUARE_DIR) + "/"
    screen = {"screen": where + SCREEN} if (SQUARE_DIR / SCREEN).is_file() else {}
    return {"folder": where, **screen, "sounds": sounds, "lines": lines,
            "bell": recording(SQUARE_DIR / "sounds" / "rolnicka.ogg"),
            "organ": {name: spec for name, file in ORGAN.items() if (spec := recording(SQUARE_DIR / "sounds" / file))},
            "around": {name: spec for name, file in AROUND.items() if (spec := recording(SQUARE_DIR / "sounds" / file))}}


def postcard() -> dict[str, str] | None:
    """Where the game finds the pictures of the postcard, or None when one is missing."""
    # Not remembered: they may come while the SDK runs.
    if not all(path.is_file() for path in POSTCARD.values()):
        return None
    return {name: str(path.resolve()).replace("\\", "/") for name, path in POSTCARD.items()}


def square() -> dict[str, object] | None:
    """Where the game finds the square, or None when it is not installed.

    For trying it out: with BIS_BRNO=1 every mushroom eaten in Prague leads there.
    BIS_BRNO_LEHCE=1 or 0 says whether it is the light variant (brno_easy.lua); without it
    a weak graphics card or low graphics settings of the game decide.
    """
    if not (SQUARE_DIR / "dily.lua").is_file():
        return None
    light = {"1": {"easy": True}, "0": {"easy": False}}.get(os.environ.get("BIS_BRNO_LEHCE", ""), {})
    return {**_files(), "always": os.environ.get("BIS_BRNO") == "1", "weak": weak() is True, **light}
