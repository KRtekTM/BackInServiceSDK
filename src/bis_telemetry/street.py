"""Kaprova street above the metro station Staroměstská (ghost_street.lua).

Everybody makes the street alone in their own game from these files, so the relay
knows nothing about it.
"""

from __future__ import annotations

import os
from functools import lru_cache

from .brno import SQUARE_DIR, STATIC_DIR
from .graphics import weak
from .paths import for_game
from .sounds import recording

# Inside the folder of the square, so in a release it is in the further data too (extra.py).
# For trying it out over a release they may lie in static/kaprova.
STREET_DIR = STATIC_DIR / "kaprova" if (STATIC_DIR / "kaprova").is_dir() else SQUARE_DIR / "kaprova"
# On the floor of the hall above the escalators, facing back to them; cm in the world of the game (measured
# 30. 12. 2026). The street is made when somebody comes near, and here he is put if something goes wrong with it.
DOOR = {"x": -51791.0, "y": 47573.0, "z": 3622.0, "yaw": 115.0}
CITY = "ulice.ogg"


@lru_cache(maxsize=1)
def _files() -> dict[str, object]:
    city = recording(STREET_DIR / "sounds" / CITY)
    return {"folder": for_game(STREET_DIR) + "/", **({"city": city} if city else {})}


def street() -> dict[str, object] | None:
    """What the game has to know about the street, or None when nobody can get there.

    For trying it out: BIS_KAPROVA=0 leaves the station as it is in the game.

    BIS_KAPROVA_LEHCE=1 or 0 says whether it is the light variant; without it a weak graphics
    card or low graphics settings of the game decide, as in Brno.
    """
    if os.environ.get("BIS_KAPROVA") == "0" or not (STREET_DIR / "dily.lua").is_file():
        return None
    light = {"1": {"easy": True}, "0": {"easy": False}}.get(os.environ.get("BIS_KAPROVA_LEHCE", ""), {})
    return {**_files(), "door": DOOR, "weak": weak() is True, **light}
