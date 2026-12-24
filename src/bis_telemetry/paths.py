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


def telemetry_file() -> Path:
    override = os.environ.get("BIS_TELEMETRY_FILE")
    if override:
        return Path(override)
    return sdk_home() / "telemetry.json"
