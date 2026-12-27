"""Sounds the game plays from the files of the SDK (ghost_recording.lua)."""

from __future__ import annotations

import wave
from functools import lru_cache
from pathlib import Path


@lru_cache(maxsize=None)
def recording(file: Path) -> dict[str, object] | None:
    """Where the sound is and how long it takes, by which the game knows it. None for a broken file."""
    try:
        with wave.open(str(file), "rb") as sound:
            seconds = sound.getnframes() / sound.getframerate()
    except (OSError, EOFError, wave.Error, ZeroDivisionError):
        return None
    return {"file": str(file.resolve()).replace("\\", "/"), "seconds": round(seconds, 4)}
