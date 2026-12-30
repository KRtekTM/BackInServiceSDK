import os
from pathlib import Path

import pytest

from bis_telemetry import loadcheck
from bis_telemetry.install import InstallStatus
from bis_telemetry.live import process_info
from bis_telemetry.i18n import text
from bis_telemetry.loadcheck import check_loaded

STARTED = 1_800_000_000.0
STAMP = "[2026-12-27 00:27:29.2961694] "
HEAD = f"{STAMP}UE4SS - v4.0.0 - Git SHA #30afe5ff\n{STAMP}FArchiveState::ArIsError = 0x29\n"
TELEMETRY = f"{STAMP}Starting Lua mod 'BisTelemetry'\n{STAMP}[Lua] [BisTelemetry] streaming \\\\.\\pipe\\x"


class Game:
    def __init__(self, root: Path, monkeypatch) -> None:
        self.win64 = root / "Win64"
        (self.win64 / "ue4ss").mkdir(parents=True)
        self.exe = str(self.win64 / "BackInService-Win64-Shipping.exe")
        self.feed = root / "feed" / "mp_remote.json"
        monkeypatch.setenv("BIS_MP_REMOTE_FILE", str(self.feed))
        monkeypatch.setattr(loadcheck, "find_shipping_pid", lambda: 1)
        monkeypatch.setattr(loadcheck, "process_info", lambda _pid: (self.exe, STARTED))

    def log(self, text: str, written: float = STARTED + 5) -> None:
        path = self.win64 / "ue4ss" / "UE4SS.log"
        path.write_text(text, encoding="utf-8")
        os.utime(path, (written, written))

    def ghost(self, feed: object = None) -> str:
        # As in the real log: a Lua print has no line end.
        return (f"{STAMP}Starting Lua mod 'BisGhost'\n{STAMP}[Lua] [BisGhost] rendering multiplayer from "
                f"{str(feed or self.feed).replace(os.sep, '/')}{STAMP}Starting Lua mod 'Keybinds'\n")

    def check(self, after: float = 60, **changes):
        values = {
            "game_found": True, "game_root": str(self.win64), "game_win64": str(self.win64), "game_running": True,
            "ue4ss_installed": True, "telemetry_mod": True, "ghost_mod": True, "installed_by_sdk": True,
            "ghost_mod_outdated": False, "ue4ss_current": True, **changes,
        }
        return check_loaded(InstallStatus(**values), now=STARTED + after)


@pytest.fixture
def game(tmp_path, monkeypatch) -> Game:
    return Game(tmp_path, monkeypatch)


def test_both_mods_started(game) -> None:
    game.log(HEAD + TELEMETRY + game.ghost())
    assert game.check(after=3).loaded is True


def test_only_the_installed_mod_is_expected(game) -> None:
    game.log(HEAD + TELEMETRY)
    assert game.check(ghost_mod=False).loaded is True
    assert game.check().loaded is False


def test_nothing_is_claimed_too_early_or_without_a_game(game) -> None:
    assert game.check(after=10).loaded is None
    assert game.check(game_running=False).loaded is None
    assert game.check(ue4ss_installed=False).loaded is None
    assert game.check(telemetry_mod=False, ghost_mod=False).loaded is None


def test_ue4ss_that_did_not_start_leaves_the_log_of_the_last_game(game) -> None:
    game.log(HEAD + TELEMETRY + game.ghost(), written=STARTED - 3600)
    check = game.check()
    assert (check.loaded, check.headline) == (False, text("loadcheck.not_loaded"))
    assert "vůbec nespustilo" in check.reason
    assert "Přeinstalovat UE4SS" in game.check(ue4ss_current=False).reason


def test_missing_library_is_named_only_when_ue4ss_did_not_start(game) -> None:
    missing = {"missing_libraries": ("msvcp140_atomic_wait.dll",)}
    reason = game.check(**missing).reason
    assert "Stáhnout Visual C++" in reason and "msvcp140_atomic_wait.dll" in reason
    game.log(HEAD)
    assert "Visual C++" not in game.check(**missing).reason
    game.log(HEAD + TELEMETRY + game.ghost())
    assert game.check(**missing).loaded is True


def test_the_error_of_the_mod_is_shown(game) -> None:
    # Copied from a real log, with a call that does not exist in the game.
    error = (r"Error executing script: ...vice\Binaries\Win64\ue4ss\Mods\BisGhost\Scripts\main.lua:1: "
             "attempt to call a nil value (global 'LoopInGameThreadWithDelay')")
    game.log(f"{HEAD}{TELEMETRY}{STAMP}Starting Lua mod 'BisGhost'\n{STAMP}{error}\nstack traceback:\n\t...in main chunk\n"
             f"{STAMP}Failed to execute main script: x\n{STAMP}Starting Lua mod 'Keybinds'\n")
    reason = game.check(after=5, ue4ss_current=False).reason  # an error needs no waiting
    assert reason.endswith(error) and "Přeinstalovat UE4SS" in reason and "UE4SS 4.0.0" in reason
    assert "tlačítko Aktualizovat" in game.check(ghost_mod_outdated=True).reason


def test_ue4ss_that_gave_up_says_why(game) -> None:
    game.log(f"{HEAD}{STAMP}Fatal Error: PS scan timed out")
    assert "Fatal Error: PS scan timed out" in game.check().reason
    game.log(HEAD)
    assert "nespustilo mod BisTelemetry ani BisGhost" in game.check().reason


def test_game_from_another_folder(game, tmp_path) -> None:
    game.log(HEAD + TELEMETRY + game.ghost())
    game.exe = str(tmp_path / "other" / "BackInService-Win64-Shipping.exe")
    check = game.check(after=1)
    assert check.loaded is False and str(tmp_path / "other") in check.reason


def test_game_reading_another_feed(game, tmp_path) -> None:
    game.log(HEAD + TELEMETRY + game.ghost(tmp_path / "old" / "mp_remote.json"))
    check = game.check()
    assert (check.loaded, check.headline) == (False, text("loadcheck.not_reading"))
    assert "Steam" in check.reason
    assert "tlačítko Aktualizovat" in game.check(ghost_mod_outdated=True).reason


def test_letters_the_log_garbles_are_not_a_difference(game, tmp_path, monkeypatch) -> None:
    monkeypatch.setenv("BIS_MP_REMOTE_FILE", str(tmp_path / "Ondřej" / "mp_remote.json"))
    game.log(HEAD + TELEMETRY + game.ghost("C:/Ond?ej/mp_remote.json"))
    assert game.check().loaded is True


def test_process_info_of_this_process() -> None:
    import sys
    import time

    path, started = process_info(os.getpid())
    assert Path(path).name.lower().startswith("python") or path == sys.executable
    assert time.time() - 3600 < started <= time.time()
