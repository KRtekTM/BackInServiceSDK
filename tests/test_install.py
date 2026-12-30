import hashlib
import io
import zipfile
from pathlib import Path

import pytest

from bis_telemetry import install
from bis_telemetry.install import (
    inspect_install,
    install_ue4ss,
    uninstall_ue4ss,
    update_installed_mods,
)


def _write_fake_zip(path: Path) -> None:
    with zipfile.ZipFile(path, "w") as archive:
        archive.writestr("dwmapi.dll", b"proxy")
        archive.writestr("ue4ss/UE4SS.dll", b"ue4ss")
        archive.writestr("ue4ss/Mods/mods.txt", "Keybinds : 1\n")
        archive.writestr("ue4ss/UE4SS-settings.ini", "[General]\n")


def _write_fake_mods(root: Path) -> None:
    for name in ("BisTelemetry", "BisGhost"):
        script = root / name / "Scripts" / "main.lua"
        script.parent.mkdir(parents=True)
        script.write_text(f"-- {name}\n", encoding="utf-8")
        (root / name / "enabled.txt").write_text("1\n", encoding="utf-8")


def test_install_and_uninstall_fake_game(tmp_path: Path) -> None:
    win64 = tmp_path / "Win64"
    win64.mkdir()
    (win64 / "BackInService-Win64-Shipping.exe").write_bytes(b"exe")
    zip_path = tmp_path / "UE4SS.zip"
    mods = tmp_path / "mods"
    _write_fake_zip(zip_path)
    _write_fake_mods(mods)

    status = inspect_install(win64)
    assert status.game_found is True
    assert status.ue4ss_installed is False

    installed = install_ue4ss(
        telemetry=True,
        ghost=False,
        game_win64=win64,
        zip_path=zip_path,
        download=False,
        mods_dir=mods,
        require_closed=False,
    )
    assert installed.ue4ss_installed is True
    assert installed.telemetry_mod is True
    assert installed.ghost_mod is False
    assert installed.installed_by_sdk is True
    assert (win64 / "dwmapi.dll").is_file()
    mods_txt = (win64 / "ue4ss" / "Mods" / "mods.txt").read_text(encoding="utf-8")
    assert "BisTelemetry : 1" in mods_txt
    assert "BisGhost" not in mods_txt

    both = install_ue4ss(
        telemetry=True,
        ghost=True,
        game_win64=win64,
        zip_path=zip_path,
        download=False,
        mods_dir=mods,
        require_closed=False,
    )
    assert both.ghost_mod is True
    mods_txt = (win64 / "ue4ss" / "Mods" / "mods.txt").read_text(encoding="utf-8")
    assert "BisGhost : 1" in mods_txt

    removed = uninstall_ue4ss(game_win64=win64, require_closed=False)
    assert removed.ue4ss_installed is False
    assert removed.telemetry_mod is False
    assert removed.ghost_mod is False
    assert not (win64 / "dwmapi.dll").exists()
    assert not (win64 / "ue4ss").exists()
    assert (win64 / "BackInService-Win64-Shipping.exe").is_file()


def test_inspect_and_update_only_outdated_mod_scripts(tmp_path: Path, monkeypatch) -> None:
    win64 = tmp_path / "Win64"
    win64.mkdir()
    (win64 / "BackInService-Win64-Shipping.exe").write_bytes(b"exe")
    zip_path = tmp_path / "UE4SS.zip"
    mods = tmp_path / "mods"
    _write_fake_zip(zip_path)
    _write_fake_mods(mods)
    monkeypatch.setattr("bis_telemetry.install.find_shipping_pid", lambda: None)
    monkeypatch.setattr("bis_telemetry.install.bundled_mods_dir", lambda: mods)

    installed = install_ue4ss(
        telemetry=True,
        ghost=True,
        game_win64=win64,
        zip_path=zip_path,
        download=False,
        mods_dir=mods,
        require_closed=False,
    )
    assert installed.telemetry_mod_outdated is False
    assert installed.ghost_mod_outdated is False

    mods_txt = win64 / "ue4ss" / "Mods" / "mods.txt"
    mods_txt.write_text("Keybinds : 1\nBisTelemetry : 0\nBisGhost : 1\n", encoding="utf-8")
    installed_telemetry = win64 / "ue4ss" / "Mods" / "BisTelemetry" / "Scripts" / "main.lua"
    ghost_dir = win64 / "ue4ss" / "Mods" / "BisGhost"
    installed_ghost = ghost_dir / "Scripts" / "main.lua"
    installed_telemetry.write_text("-- old telemetry\n", encoding="utf-8")
    installed_ghost.write_text("-- old ghost\n", encoding="utf-8")
    (ghost_dir / "enabled.txt").write_text("0\n", encoding="utf-8")
    (ghost_dir / "local-settings.ini").write_text("keep=true\n", encoding="utf-8")
    obsolete_script = ghost_dir / "Scripts" / "obsolete.lua"
    obsolete_script.write_text("-- no longer shipped\n", encoding="utf-8")

    stale = inspect_install(win64)
    assert stale.telemetry_mod_outdated is True
    assert stale.ghost_mod_outdated is True
    assert "zastaralé skripty: telemetrie + multiplayer" in stale.summary()

    updated = update_installed_mods(
        telemetry=False,
        ghost=True,
        game_win64=win64,
        mods_dir=mods,
        require_closed=False,
    )
    assert installed_telemetry.read_text(encoding="utf-8") == "-- old telemetry\n"
    assert installed_ghost.read_text(encoding="utf-8") == "-- BisGhost\n"
    assert (ghost_dir / "enabled.txt").read_text(encoding="utf-8") == "0\n"
    assert (ghost_dir / "local-settings.ini").read_text(encoding="utf-8") == "keep=true\n"
    assert not obsolete_script.exists()
    assert updated.telemetry_mod_outdated is True
    assert updated.ghost_mod_outdated is False
    assert mods_txt.read_text(encoding="utf-8") == "Keybinds : 1\nBisTelemetry : 0\nBisGhost : 1\n"


@pytest.fixture
def no_game(monkeypatch, tmp_path):
    """Hides the real game and Steam of this computer."""
    monkeypatch.delenv("BIS_GAME_DIR", raising=False)
    monkeypatch.setattr(install, "find_shipping_pid", lambda: None)
    monkeypatch.setattr(install, "steam_libraries", lambda: [tmp_path / "one", tmp_path / "two"])
    return tmp_path


def _write_game(root: Path) -> Path:
    exe = root / install.SHIPPING_RELATIVE
    exe.parent.mkdir(parents=True)
    exe.write_bytes(b"exe")
    return root


def test_the_copy_run_by_steam_wins_over_a_leftover(no_game) -> None:
    assert install.find_game_root() is None
    leftover = _write_game(no_game / "one" / "steamapps" / "common" / "Back in Service")
    assert install.find_game_root() == leftover
    real = _write_game(no_game / "two" / "steamapps" / "common" / "Back in Service")
    (no_game / "two" / "steamapps" / "appmanifest_3331320.acf").write_text(
        '"AppState"\n{\n\t"installdir"\t\t"Back in Service"\n}\n', encoding="utf-8"
    )
    assert install.find_game_root() == real


def test_running_game_is_found_without_steam(no_game, monkeypatch) -> None:
    root = _write_game(no_game / "elsewhere")
    monkeypatch.setattr(install, "find_shipping_pid", lambda: 1)
    monkeypatch.setattr(install, "process_info", lambda _pid: (str(root / install.SHIPPING_RELATIVE), 0.0))
    assert install.find_game_root() == root


def _old_mods(root: Path) -> None:
    for name, dll in (("LuaMod", False), ("DllMod", True), ("OffMod", False), ("BisGhost", False)):
        script = root / name / "Scripts" / "main.lua"
        script.parent.mkdir(parents=True)
        script.write_text(f"-- old {name}\n", encoding="utf-8")
        if dll:
            (root / name / "dlls").mkdir()
            (root / name / "dlls" / "main.dll").write_bytes(b"dll")
    (root / "mods.txt").write_text("LuaMod : 1\nDllMod : 1\nOffMod : 0\nBisGhost : 1\n", encoding="utf-8")


@pytest.mark.parametrize("nested", [True, False])
def test_reinstall_replaces_another_ue4ss_and_keeps_it_aside(tmp_path: Path, monkeypatch, nested) -> None:
    win64, zip_path, mods = tmp_path / "Win64", tmp_path / "UE4SS.zip", tmp_path / "mods"
    old = win64 / "ue4ss" if nested else win64
    old.mkdir(parents=True)
    (win64 / "BackInService-Win64-Shipping.exe").write_bytes(b"exe")
    (win64 / "dwmapi.dll").write_bytes(b"old proxy")
    (win64 / "xinput1_3.dll").write_bytes(b"some other tool")
    (old / "UE4SS.dll").write_bytes(b"old")
    (old / "UE4SS.log").write_text("[2026-01-01 00:00:00.1] UE4SS - v3.0.1 Beta - Git SHA #x\n", encoding="utf-8")
    _old_mods(old / "Mods")
    _write_fake_zip(zip_path)
    _write_fake_mods(mods)
    monkeypatch.setattr(install, "UE4SS_DLL_SHA256", hashlib.sha256(b"ue4ss").hexdigest())
    monkeypatch.setattr(install, "PROXY_DLL_SHA256", hashlib.sha256(b"proxy").hexdigest())
    before = inspect_install(win64)
    assert before.ue4ss_installed and before.ue4ss_current is False and before.ue4ss_version == "3.0.1"
    assert "jiné verzi (3.0.1)" in before.summary()

    options = dict(game_win64=win64, zip_path=zip_path, download=False, mods_dir=mods, require_closed=False)
    assert install_ue4ss(**options).ue4ss_current is False  # never without being asked
    after = install_ue4ss(**options, replace_ue4ss=True)
    assert after.ue4ss_current is True and after.telemetry_mod and after.ghost_mod
    new_mods = win64 / "ue4ss" / "Mods"
    assert (new_mods / "LuaMod" / "Scripts" / "main.lua").is_file()
    assert (new_mods / "OffMod").is_dir() and not (new_mods / "DllMod").exists()
    assert (new_mods / "BisGhost" / "Scripts" / "main.lua").read_text(encoding="utf-8") == "-- BisGhost\n"
    listed = (new_mods / "mods.txt").read_text(encoding="utf-8")
    assert "LuaMod : 1" in listed and "OffMod" not in listed and "DllMod" not in listed
    (backup,) = win64.glob("ue4ss-puvodni-*")
    kept = backup / "ue4ss" if nested else backup
    assert (kept / "UE4SS.dll").read_bytes() == b"old" and (kept / "Mods" / "DllMod").is_dir()
    assert (backup / "dwmapi.dll").read_bytes() == b"old proxy"
    assert (win64 / "xinput1_3.dll").is_file()
    if not nested:
        assert not (win64 / "UE4SS.dll").exists() and not (win64 / "Mods").exists()


def test_failed_reinstall_puts_the_old_ue4ss_back(tmp_path: Path, monkeypatch) -> None:
    win64, zip_path = tmp_path / "Win64", tmp_path / "UE4SS.zip"
    (win64 / "ue4ss").mkdir(parents=True)
    (win64 / "ue4ss" / "UE4SS.dll").write_bytes(b"old")
    (win64 / "dwmapi.dll").write_bytes(b"old proxy")
    _write_fake_zip(zip_path)

    def fail(*_args) -> None:
        raise OSError("disk full")

    monkeypatch.setattr(install, "_carry_over_mods", fail)
    with pytest.raises(OSError, match="disk full"):
        install._extract_ue4ss(zip_path, win64)
    assert (win64 / "ue4ss" / "UE4SS.dll").read_bytes() == b"old"
    assert (win64 / "dwmapi.dll").read_bytes() == b"old proxy"
    assert sorted(path.name for path in win64.iterdir()) == ["dwmapi.dll", "ue4ss"]


def test_missing_libraries_are_looked_for_like_windows_does(tmp_path: Path, monkeypatch) -> None:
    system, game, other = tmp_path / "Windows" / "System32", tmp_path / "game", tmp_path / "other"
    for folder in (system, game, other):
        folder.mkdir(parents=True)
    monkeypatch.setenv("SystemRoot", str(tmp_path / "Windows"))
    monkeypatch.setenv("PATH", str(other))
    first, second, *rest = install.UE4SS_LIBRARIES
    for name in rest:
        (system / name).write_bytes(b"dll")
    assert install.missing_libraries(game) == (first, second)
    (game / first).write_bytes(b"dll")
    (other / second).write_bytes(b"dll")
    assert install.missing_libraries(game) == ()


@pytest.mark.parametrize("counted", [False, True])
def test_game_starts_also_while_steam_counts_it_as_running(tmp_path, monkeypatch, counted) -> None:
    from bis_telemetry import install

    (tmp_path / "BackInService.exe").write_bytes(b"")
    started = []
    monkeypatch.setattr(install, "find_shipping_pid", lambda: None)
    monkeypatch.setattr(install, "find_game_root", lambda: tmp_path)
    monkeypatch.setattr(install, "steam_counts_game_as_running", lambda: counted)
    monkeypatch.setattr(install.os, "startfile", started.append, raising=False)
    monkeypatch.setattr(install.subprocess, "Popen", lambda command, **options: started.append((command, options["env"]["SteamAppId"])))
    install.launch_game()
    assert started == ([([str(tmp_path / "BackInService.exe"), "-DX11"], "3331320")] if counted else ["steam://rungameid/3331320"])


def test_ue4ss_is_downloaded_with_the_certificates_that_work(monkeypatch, tmp_path) -> None:
    """An expired certificate kept by Windows must not stop a clean installation."""
    body, trusted, used = b"archive", object(), []

    def urlopen(request, timeout, context=None):
        used.append((request.full_url, context))
        return io.BytesIO(body)

    monkeypatch.setattr("urllib.request.urlopen", urlopen)
    monkeypatch.setattr(install, "tls_context", lambda: trusted, raising=False)
    monkeypatch.setattr(install, "UE4SS_ZIP_SHA256", hashlib.sha256(body).hexdigest())
    monkeypatch.setattr(install, "cached_zip_path", lambda: tmp_path / "cache" / "ue4ss.zip")
    told = []
    target = install.ensure_ue4ss_zip(tell=told.append)
    assert target.read_bytes() == body and used == [(install.UE4SS_ZIP_URL, trusted)] and told == ["download"]
