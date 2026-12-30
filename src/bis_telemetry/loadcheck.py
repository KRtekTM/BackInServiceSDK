"""Did the SDK really start inside the running game?

UE4SS writes UE4SS.log anew at every start of the game and each of our mods
prints one line there as its last step, so the log says how far it got.
"""

from __future__ import annotations

import os
import re
import time
from dataclasses import dataclass
from pathlib import Path

from .i18n import text as worded
from .install import GHOST_MOD, TELEMETRY_MOD, UE4SS_VERSION, InstallStatus, ue4ss_log_path
from .live import find_shipping_pid, process_info
from .paths import mp_remote_file

# The mods start about two seconds after the game here; a slow disk needs more.
GRACE_S = 45.0
MAX_LOG_BYTES = 8_000_000
STARTED_LINES = {
    TELEMETRY_MOD: "[BisTelemetry] streaming ",
    GHOST_MOD: "[BisGhost] rendering multiplayer from ",
}
# A Lua print has no line end, so the next entry follows on the same line.
_ENTRY = re.compile(r"\[\d{4}-\d\d-\d\d \d\d:\d\d:\d\d[^\]]*\] ?")
_ERROR = re.compile(r"\b(fatal|error|failed|attempt to)\b", re.IGNORECASE)


@dataclass(frozen=True)
class LoadCheck:
    """``loaded`` is None while there is nothing to say yet."""

    loaded: bool | None = None
    headline: str = ""
    reason: str = ""


UNKNOWN = LoadCheck()


def _entries(log: Path) -> list[str]:
    try:
        with log.open("rb") as handle:
            text = handle.read(MAX_LOG_BYTES).decode("utf-8", errors="replace")
    except OSError:
        return []
    return [entry.strip() for entry in _ENTRY.split(text) if entry.strip()]


def _same_path(left: str, right: str) -> bool:
    return os.path.normcase(os.path.normpath(left)) == os.path.normcase(os.path.normpath(right))


def _error_of(entries: list[str], mod: str, *, only_started: bool = False) -> str | None:
    """What UE4SS wrote about the mod, or else why UE4SS itself gave up."""
    start = next((i for i, entry in enumerate(entries) if entry.startswith(f"Starting Lua mod '{mod}'")), None)
    if start is None:
        if only_started:
            return None
        # Offsets such as "ArIsError = 0x29" are not errors.
        found = [entry for entry in entries if _ERROR.search(entry) and "= 0x" not in entry]
        text = found[-1] if found else None
    else:
        text = None
        for entry in entries[start + 1 :]:
            if entry.startswith("Starting Lua mod"):
                break
            if _ERROR.search(entry):
                text = entry
                break
    return None if text is None else text.splitlines()[0].strip()[:160]  # without the stack traceback


def check_loaded(status: InstallStatus, *, now: float | None = None) -> LoadCheck:
    if not status.game_running or not status.ue4ss_installed or not status.game_win64:
        return UNKNOWN
    mods = [name for name, installed in ((TELEMETRY_MOD, status.telemetry_mod), (GHOST_MOD, status.ghost_mod))
            if installed]
    if not mods:
        return UNKNOWN
    pid = find_shipping_pid()
    process = process_info(pid) if pid is not None else None
    if process is None:
        return UNKNOWN
    exe, started = process
    win64 = Path(status.game_win64)
    try:
        same_copy = os.path.samefile(Path(exe).parent, win64)
    except OSError:
        same_copy = _same_path(str(Path(exe).parent), str(win64))
    if not same_copy:
        return LoadCheck(
            False,
            worded("loadcheck.not_loaded"),
            worded("loadcheck.other_copy", folder=Path(exe).parent, button=worded("launcher.launch")),
        )

    log = ue4ss_log_path(win64)
    try:
        written = log.stat().st_mtime >= started - 2.0
    except OSError:
        written = False
    entries = _entries(log) if written else []
    printed = {
        name: next((entry.split(line, 1)[1].strip() for entry in entries if line in entry), None)
        for name, line in STARTED_LINES.items()
    }
    missing = [name for name in mods if printed[name] is None]
    if not missing:
        return _check_feed(status, printed.get(GHOST_MOD) if GHOST_MOD in mods else None)
    started_error = _error_of(entries, missing[0], only_started=True)
    if started_error is None and (time.time() if now is None else now) - started < GRACE_S:
        return UNKNOWN

    # What to do comes first, the details are for whoever helps the player.
    other_version = status.ue4ss_current is False
    if status.missing_libraries and not written:
        advice = worded("loadcheck.get_vc", button=worded("launcher.install.vc"))
    elif other_version:
        advice = worded("loadcheck.reinstall", button=worded("launcher.install.reinstall"), needed=UE4SS_VERSION)
    elif status.telemetry_mod_outdated or status.ghost_mod_outdated:
        advice = worded("loadcheck.update")
    else:
        advice = worded("loadcheck.install_again", button=worded("launcher.install.uninstall"))
    error = started_error or _error_of(entries, missing[0])
    if status.missing_libraries and not written:
        why = worded("loadcheck.no_library", library=status.missing_libraries[0])
    elif not written:
        why = worded("loadcheck.not_started")
    elif error:
        why = worded("loadcheck.said", error=error)
    elif len(missing) > 1:
        why = worded("loadcheck.mods_not_started", first=missing[0], second=missing[1])
    else:
        why = worded("loadcheck.mod_not_started", name=missing[0])
    return LoadCheck(False, worded("loadcheck.not_loaded"), f"{advice} {why}")


def _check_feed(status: InstallStatus, read_from: str | None) -> LoadCheck:
    loaded = LoadCheck(True)
    if read_from is None or os.environ.get("BIS_MP_REMOTE_PIPE"):
        return loaded
    written_to = str(mp_remote_file())
    # The log does not keep letters such as "ř" in the user's name reliably.
    if not written_to.isascii() or not read_from.isascii() or _same_path(read_from, written_to):
        return loaded
    if status.ghost_mod_outdated:
        reason = worded("loadcheck.other_scripts")
    else:
        reason = worded("loadcheck.other_folder", reads=Path(read_from).parent, writes=Path(written_to).parent)
    return LoadCheck(False, worded("loadcheck.not_reading"), reason)
