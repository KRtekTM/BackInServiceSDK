from __future__ import annotations

import os
import struct
import unicodedata
from pathlib import Path

from .model import TelemetrySnapshot, _as_str

SAVE_PROPERTY = "playerNameS"
LIVE_PROPERTY = "player_name"
DEFAULT_PLAYER_NAME = "strojvedouci"
_BLOCKED_NAMES = {
    "none",
    "nameproperty",
    "strproperty",
    "playerNameS".lower(),
    "playernames",
    "player_name",
    "playersettingsbools",
}


def usable_nickname(value: object) -> str | None:
    text = _as_str(value)
    if not text:
        return None
    if text.lower() in _BLOCKED_NAMES:
        return None
    if len(text) > 48:
        return None
    if not any(ch.isalnum() for ch in text):
        return None
    if not all(ch.isprintable() for ch in text):
        return None
    return text


def save_games_dir() -> Path:
    override = os.environ.get("BIS_SAVE_DIR")
    if override:
        return Path(override)
    local = os.environ.get("LOCALAPPDATA")
    if local:
        return Path(local) / "BackInService" / "Saved" / "SaveGames"
    return Path.home() / "AppData" / "Local" / "BackInService" / "Saved" / "SaveGames"


def _read_fstring(data: bytes, offset: int) -> tuple[str | None, int]:
    if offset < 0 or offset + 4 > len(data):
        return None, offset
    length = struct.unpack_from("<i", data, offset)[0]
    offset += 4
    if length == 0:
        return "", offset
    if length > 0:
        end = offset + length
        if end > len(data):
            return None, offset - 4
        raw = data[offset:end]
        text = raw.split(b"\x00", 1)[0].decode("utf-8", errors="replace")
        return text, end
    chars = -length
    nbytes = chars * 2
    end = offset + nbytes
    if end > len(data):
        return None, offset - 4
    raw = data[offset:end]
    text = raw.decode("utf-16le", errors="replace").split("\x00", 1)[0]
    return text, end


def parse_save_nickname(data: bytes, prop: str = SAVE_PROPERTY) -> str | None:
    needle = prop.encode("ascii") + b"\x00"
    start = 0
    while True:
        index = data.find(needle, start)
        if index < 4:
            return None
        length = struct.unpack_from("<i", data, index - 4)[0]
        if length == len(prop) + 1:
            offset = index + length
            type_name, offset = _read_fstring(data, offset)
            if type_name == "NameProperty":
                for skip in range(0, 32):
                    value, _end = _read_fstring(data, offset + skip)
                    nickname = usable_nickname(value)
                    if nickname:
                        return nickname
        start = index + 1


def iter_save_files(directory: Path | None = None) -> list[Path]:
    root = directory or save_games_dir()
    if not root.is_dir():
        return []
    files = [path for path in root.glob("*.sav") if path.is_file()]
    files.sort(key=lambda path: (path.name.lower() != "first.sav", -path.stat().st_mtime))
    return files


def read_save_nickname(directory: Path | None = None) -> str | None:
    for path in iter_save_files(directory):
        try:
            nickname = parse_save_nickname(path.read_bytes())
        except OSError:
            continue
        if nickname:
            return nickname
    return None


def same_player_name(first: str | None, second: str | None) -> bool:
    """Names that look alike to people: letter case and spacing do not count."""

    def key(name: str | None) -> str:
        return " ".join(unicodedata.normalize("NFKC", name or "").casefold().split())

    return key(first) == key(second)


def custom_player_name(explicit: str | None) -> str | None:
    """The name chosen by the player, None when it is left to the game."""
    chosen = usable_nickname(explicit)
    return None if chosen == DEFAULT_PLAYER_NAME else chosen


def default_player_name(explicit: str | None = None) -> str:
    return custom_player_name(explicit) or read_save_nickname() or DEFAULT_PLAYER_NAME


def attach_player_name(snapshot: TelemetrySnapshot) -> TelemetrySnapshot:
    live = usable_nickname(snapshot.player_name)
    snapshot.player_name = live or read_save_nickname()
    return snapshot
