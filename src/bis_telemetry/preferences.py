from __future__ import annotations

import json
import os
import tempfile
from collections.abc import Mapping
from pathlib import Path

from .notices import NOTICE_KINDS
from .paths import sdk_home

LAUNCHER_SETTINGS_VERSION = 1
LAUNCHER_STRING_SETTINGS = (
    "source",
    "player_name",
    "http_port",
    "relay_bind_host",
    "relay_port",
    "client_host",
    "client_port",
)
LAUNCHER_BOOLEAN_SETTINGS = (
    *(f"notice_{kind}_enabled" for kind in NOTICE_KINDS),
    "telemetry_enabled",
    "ghost_enabled",
    "demo_enabled",
    "disable_ai_trains_enabled",
    "train_collisions_enabled",
    "tunnel_lights_enabled",
    "ars_limits_enabled",
    "radio_chat_enabled",
    "shared_passengers_enabled",
    "radio_actions_enabled",
    "buy_equipment_enabled",
)
LAUNCHER_SOURCES = frozenset({"auto", "live", "ue4ss", "mock"})


def launcher_settings_path() -> Path:
    """Keep preferences in the per-user SDK home, outside replaceable releases."""
    return sdk_home() / "launcher-settings.json"


def load_launcher_settings() -> dict[str, str | bool]:
    path = launcher_settings_path()
    try:
        document = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, UnicodeError, json.JSONDecodeError):
        return {}
    if not isinstance(document, dict) or document.get("version") != LAUNCHER_SETTINGS_VERSION:
        return {}
    settings = document.get("settings")
    if not isinstance(settings, dict):
        return {}

    result: dict[str, str | bool] = {}
    for key in LAUNCHER_STRING_SETTINGS:
        value = settings.get(key)
        if isinstance(value, str) and (key != "source" or value in LAUNCHER_SOURCES):
            result[key] = value
    for key in LAUNCHER_BOOLEAN_SETTINGS:
        value = settings.get(key)
        if type(value) is bool:
            result[key] = value
    return result


def save_launcher_settings(settings: Mapping[str, object]) -> Path:
    normalized: dict[str, str | bool] = {}
    for key in LAUNCHER_STRING_SETTINGS:
        value = settings.get(key)
        if isinstance(value, str) and (key != "source" or value in LAUNCHER_SOURCES):
            normalized[key] = value
    for key in LAUNCHER_BOOLEAN_SETTINGS:
        value = settings.get(key)
        if type(value) is bool:
            normalized[key] = value

    path = launcher_settings_path()
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary_path: Path | None = None
    try:
        descriptor, temporary_name = tempfile.mkstemp(
            prefix=".launcher-settings-",
            suffix=".tmp",
            dir=path.parent,
        )
        temporary_path = Path(temporary_name)
        with os.fdopen(descriptor, "w", encoding="utf-8", newline="\n") as handle:
            json.dump(
                {"version": LAUNCHER_SETTINGS_VERSION, "settings": normalized},
                handle,
                ensure_ascii=False,
                indent=2,
            )
            handle.write("\n")
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(temporary_path, path)
        return path
    except BaseException:
        if temporary_path is not None:
            try:
                temporary_path.unlink(missing_ok=True)
            except OSError:
                pass
        raise
