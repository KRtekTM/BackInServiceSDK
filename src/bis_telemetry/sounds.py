"""Sounds the game plays from the files of the SDK (ghost_recording.lua)."""

from __future__ import annotations

import struct
import wave
from functools import lru_cache
from pathlib import Path


def _ogg_seconds(data: bytes) -> float:
    """The header of Vorbis says the sample rate, the last page of the file the number of samples."""
    rate = struct.unpack_from("<I", data, data.index(b"\x01vorbis") + 12)[0]
    return struct.unpack_from("<q", data, data.rindex(b"OggS") + 6)[0] / rate


@lru_cache(maxsize=None)
def recording(file: Path) -> dict[str, object] | None:
    """Where the sound is and how long it takes, by which the game knows it. None for a broken file."""
    try:
        if file.suffix == ".ogg":
            seconds = _ogg_seconds(file.read_bytes())
        else:
            with wave.open(str(file), "rb") as sound:
                seconds = sound.getnframes() / sound.getframerate()
    except (OSError, EOFError, ValueError, struct.error, wave.Error, ZeroDivisionError):
        return None
    return {"file": str(file.resolve()).replace("\\", "/"), "seconds": round(seconds, 4)}
