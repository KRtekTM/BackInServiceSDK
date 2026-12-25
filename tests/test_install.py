import zipfile
from pathlib import Path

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
