from __future__ import annotations

import os
from pathlib import Path


def sdk_home() -> Path:
    override = os.environ.get("BIS_TELEMETRY_HOME")
    if override:
        return Path(override)
    local = os.environ.get("LOCALAPPDATA")
    if local:
        return Path(local) / "BackInServiceSDK"
    return Path.home() / ".backinservice-sdk"


def feed_dir() -> Path:
    """Where the running game reads from. The BisGhost mod builds the same path.

    Not in AppData: Python from the Microsoft Store gets its new files there
    moved to a private folder, which the game does not see.
    """
    override = os.environ.get("BIS_TELEMETRY_HOME")
    if override:
        return Path(override)
    profile = os.environ.get("USERPROFILE")
    return (Path(profile) if profile else Path.home()) / ".backinservice-sdk"


def telemetry_file() -> Path:
    override = os.environ.get("BIS_TELEMETRY_FILE")
    if override:
        return Path(override)
    return sdk_home() / "telemetry.json"


def mp_remote_file() -> Path:
    override = os.environ.get("BIS_MP_REMOTE_FILE")
    if override:
        return Path(override)
    return feed_dir() / "mp_remote.json"


def mp_player_id_file(name: str | None = None) -> Path:
    if not name:
        return sdk_home() / "mp_player_id.txt"
    safe = "".join(ch if ch.isalnum() or ch in {"-", "_"} else "_" for ch in name).strip("_")
    return sdk_home() / f"mp_player_id_{safe or 'player'}.txt"
