"""Hóstibař, the mushroom picker around the Hostivař depot, and players turned into a mushroom.

Hóstibař is not a player: every game draws him by itself from the time of the
room (ghost_forager.lua), so the relay knows nothing about him.
"""

from __future__ import annotations

import re
import wave
from functools import lru_cache
from pathlib import Path

PICTURES_DIR = Path(__file__).with_name("static") / "mushroom"
PICTURES = ("mushroom", "mushroom_normal", "mushroom_orm", "basket", "basket_normal", "basket_orm")
VOICES_DIR = Path(__file__).with_name("static") / "voice"
# An answer that took longer says little about the clock of the relay.
MAX_TRIP_MS = 1500
SAMPLES = 8


@lru_cache(maxsize=1)
def pictures() -> dict[str, str]:
    """Where the game finds the pictures of its models."""
    return {name: str((PICTURES_DIR / f"{name}.png").resolve()).replace("\\", "/") for name in PICTURES}


@lru_cache(maxsize=1)
def voices() -> dict[str, dict[str, object]]:
    """The recorded lines of ghost_forager_talk.lua, such as offer1. The game knows a sound by its length."""
    found: dict[str, dict[str, object]] = {}
    for file in sorted(VOICES_DIR.glob("*.wav")):
        if not re.fullmatch(r"(offer|eaten|refused)[1-9]", file.stem):
            continue
        try:
            with wave.open(str(file), "rb") as sound:
                seconds = sound.getnframes() / sound.getframerate()
        except (OSError, EOFError, wave.Error, ZeroDivisionError):
            continue
        found[file.stem] = {"file": str(file.resolve()).replace("\\", "/"), "seconds": round(seconds, 4)}
    return found


class RoomTime:
    """How far the clock of the relay is ahead of this computer, in milliseconds."""

    def __init__(self) -> None:
        self._asked: float | None = None
        self._samples: list[tuple[float, float]] = []

    def asked(self, now: float) -> None:
        self._asked = now

    def answered(self, relay_ms: object, now: float) -> None:
        """``now`` is the wall clock here when the relay's answer came."""
        asked, self._asked = self._asked, None
        if asked is None or type(relay_ms) is not int or not 0 <= now - asked <= MAX_TRIP_MS:
            return
        self._samples = [*self._samples[1 - SAMPLES:], (now - asked, relay_ms - (asked + now) / 2)]

    @property
    def offset_ms(self) -> int:
        # The quickest answer is the most exact one.
        return round(min(self._samples)[1]) if self._samples else 0


class Transformation:
    """Whether the player of this session has become a mushroom.

    The game reports the meal by a number of its own. One from before this
    session is over: joining again is what turns the player back. A new session
    hears from the game only after a while, so the first word of it decides.
    """

    def __init__(self) -> None:
        self._heard = False
        self._old: int | None = None
        self.active = False

    def update(self, meal: int | None, heard: bool = True) -> bool:
        """``heard`` says whether the game has told anything about its world yet."""
        if heard and not self._heard:
            self._heard, self._old = True, meal
        self.active = self._heard and meal is not None and meal != self._old
        return self.active
