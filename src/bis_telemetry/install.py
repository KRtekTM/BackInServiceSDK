from __future__ import annotations

import hashlib
import os
import re
import shutil
import subprocess
import tempfile
import urllib.request
import zipfile
from dataclasses import dataclass
from pathlib import Path

from . import GAME_STEAM_APP_ID
from .live import find_shipping_pid
from .paths import sdk_home

UE4SS_VERSION = "4.0.0"
UE4SS_ZIP_NAME = f"UE4SS_v{UE4SS_VERSION}.zip"
UE4SS_ZIP_URL = f"https://github.com/UE4SS-RE/RE-UE4SS/releases/download/v{UE4SS_VERSION}/{UE4SS_ZIP_NAME}"
UE4SS_ZIP_SHA256 = "251ad0d1381a241750e036f5918cbf2b5d7ec58ebc608cb2dd09d459d0c81e45"
GAME_FOLDER_NAME = "Back in Service"
SHIPPING_RELATIVE = Path("BackInService") / "Binaries" / "Win64" / "BackInService-Win64-Shipping.exe"
MARKER_NAME = ".bis-sdk-ue4ss"
TELEMETRY_MOD = "BisTelemetry"
GHOST_MOD = "BisGhost"
OUR_MODS = (TELEMETRY_MOD, GHOST_MOD)


@dataclass
class InstallStatus:
    game_found: bool
    game_root: str | None
    game_win64: str | None
    game_running: bool
    ue4ss_installed: bool
    telemetry_mod: bool
    ghost_mod: bool
    installed_by_sdk: bool
    telemetry_mod_outdated: bool | None = None
    ghost_mod_outdated: bool | None = None

    def summary(self) -> str:
        if not self.game_found:
            return "Hra se nenašla."
        parts = ["UE4SS je nainstalované" if self.ue4ss_installed else "UE4SS není nainstalované"]
        mods = []
        if self.telemetry_mod:
            mods.append("telemetrie")
        if self.ghost_mod:
            mods.append("multiplayer")
        if mods:
            parts.append("mody: " + " + ".join(mods))
        elif self.ue4ss_installed:
            parts.append("bez našich modů")
        outdated = []
        if self.telemetry_mod and self.telemetry_mod_outdated is True:
            outdated.append("telemetrie")
        if self.ghost_mod and self.ghost_mod_outdated is True:
            outdated.append("multiplayer")
        if outdated:
            parts.append("zastaralé skripty: " + " + ".join(outdated))
        if self.game_running:
            parts.append("hra běží")
        return ", ".join(parts) + "."


def cache_dir() -> Path:
    path = sdk_home() / "cache"
    path.mkdir(parents=True, exist_ok=True)
    return path


def cached_zip_path() -> Path:
    return cache_dir() / UE4SS_ZIP_NAME


def bundled_mods_dir() -> Path:
    override = os.environ.get("BIS_SDK_ROOT")
    roots: list[Path] = []
    if override:
        roots.append(Path(override))
    here = Path(__file__).resolve()
    roots.extend(here.parents)
    roots.append(Path.cwd())
    for root in roots:
        candidate = root / "ue4ss"
        if (candidate / TELEMETRY_MOD / "Scripts" / "main.lua").is_file():
            return candidate
    raise FileNotFoundError("Složka ue4ss s mody BisTelemetry a BisGhost se nenašla.")


def _steam_install_dirs() -> list[Path]:
    found: list[Path] = []
    try:
        import winreg
    except ImportError:
        return found
    keys = (
        (winreg.HKEY_CURRENT_USER, r"Software\Valve\Steam"),
        (winreg.HKEY_LOCAL_MACHINE, r"SOFTWARE\WOW6432Node\Valve\Steam"),
        (winreg.HKEY_LOCAL_MACHINE, r"SOFTWARE\Valve\Steam"),
    )
    for root, sub in keys:
        try:
            handle = winreg.OpenKey(root, sub)
        except OSError:
            continue
        for name in ("SteamPath", "InstallPath"):
            try:
                value, _typ = winreg.QueryValueEx(handle, name)
            except OSError:
                continue
            path = Path(str(value))
            if path not in found:
                found.append(path)
    return found


def steam_libraries() -> list[Path]:
    libraries: list[Path] = []
    for steam in _steam_install_dirs():
        libraries.append(steam)
        vdf = steam / "steamapps" / "libraryfolders.vdf"
        if not vdf.is_file():
            continue
        try:
            text = vdf.read_text(encoding="utf-8", errors="replace")
        except OSError:
            continue
        for match in re.finditer(r'"path"\s+"([^"]+)"', text):
            libraries.append(Path(match.group(1).replace("\\\\", "\\")))
    unique: list[Path] = []
    for item in libraries:
        resolved = item
        if resolved not in unique:
            unique.append(resolved)
    return unique


def find_game_root() -> Path | None:
    override = os.environ.get("BIS_GAME_DIR")
    candidates: list[Path] = []
    if override:
        candidates.append(Path(override))
    candidates.append(Path(r"F:\SteamLibrary\steamapps\common") / GAME_FOLDER_NAME)
    for library in steam_libraries():
        candidates.append(library / "steamapps" / "common" / GAME_FOLDER_NAME)
        candidates.append(library / "common" / GAME_FOLDER_NAME)
    seen: set[str] = set()
    for root in candidates:
        key = str(root).lower()
        if key in seen:
            continue
        seen.add(key)
        if (root / SHIPPING_RELATIVE).is_file():
            return root
        if (root / "BackInService-Win64-Shipping.exe").is_file():
            return root.parent.parent.parent
    return None


def game_win64_dir(game_root: Path | None = None) -> Path | None:
    root = game_root or find_game_root()
    if root is None:
        return None
    win64 = root / "BackInService" / "Binaries" / "Win64"
    if (win64 / "BackInService-Win64-Shipping.exe").is_file():
        return win64
    if (root / "BackInService-Win64-Shipping.exe").is_file():
        return root
    return None


def _ue4ss_dir(win64: Path) -> Path:
    nested = win64 / "ue4ss"
    if (nested / "UE4SS.dll").is_file() or nested.is_dir():
        return nested
    if (win64 / "UE4SS.dll").is_file():
        return win64
    return nested


def _mods_dir(win64: Path) -> Path:
    return _ue4ss_dir(win64) / "Mods"


def _lua_script_manifest(mod_root: Path) -> dict[str, str]:
    manifest: dict[str, str] = {}
    if not mod_root.is_dir():
        return manifest
    for path in mod_root.rglob("*"):
        if not path.is_file() or path.suffix.casefold() != ".lua":
            continue
        relative = path.relative_to(mod_root).as_posix().casefold()
        manifest[relative] = _sha256(path)
    return manifest


def _mod_scripts_outdated(installed_mod: Path | None, bundled_mod: Path | None) -> bool | None:
    if installed_mod is None or not (installed_mod / "Scripts" / "main.lua").is_file():
        return False
    if bundled_mod is None or not (bundled_mod / "Scripts" / "main.lua").is_file():
        return None
    try:
        return _lua_script_manifest(installed_mod) != _lua_script_manifest(bundled_mod)
    except OSError:
        return None


def inspect_install(game_win64: Path | None = None) -> InstallStatus:
    win64 = game_win64 or game_win64_dir()
    root = None
    if win64 is not None:
        root = win64.parents[2] if win64.name.lower() == "win64" else win64
    ue4ss = _ue4ss_dir(win64) if win64 else None
    mods = _mods_dir(win64) if win64 else None
    proxy = bool(win64 and ((win64 / "dwmapi.dll").is_file() or (win64 / "UE4SS.dll").is_file()))
    ue4ss_installed = bool(ue4ss and (ue4ss / "UE4SS.dll").is_file() and proxy)
    telemetry_mod = bool(mods and (mods / TELEMETRY_MOD / "Scripts" / "main.lua").is_file())
    ghost_mod = bool(mods and (mods / GHOST_MOD / "Scripts" / "main.lua").is_file())
    try:
        source_mods = bundled_mods_dir() if win64 else None
    except (FileNotFoundError, OSError):
        source_mods = None
    return InstallStatus(
        game_found=win64 is not None,
        game_root=None if root is None else str(root),
        game_win64=None if win64 is None else str(win64),
        game_running=find_shipping_pid() is not None,
        ue4ss_installed=ue4ss_installed,
        telemetry_mod=telemetry_mod,
        ghost_mod=ghost_mod,
        telemetry_mod_outdated=_mod_scripts_outdated(
            mods / TELEMETRY_MOD if telemetry_mod and mods else None,
            source_mods / TELEMETRY_MOD if source_mods else None,
        ),
        ghost_mod_outdated=_mod_scripts_outdated(
            mods / GHOST_MOD if ghost_mod and mods else None,
            source_mods / GHOST_MOD if source_mods else None,
        ),
        installed_by_sdk=bool(ue4ss and (ue4ss / MARKER_NAME).is_file()),
    )


def _require_game_closed() -> None:
    if find_shipping_pid() is not None:
        raise RuntimeError("Nejdřív ukončete hru. Instalace i odinstalace potřebují zavřenou hru.")


def _sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def ensure_ue4ss_zip(zip_path: Path | None = None, download: bool = True) -> Path:
    target = zip_path or cached_zip_path()
    if target.is_file():
        if zip_path is not None or _sha256(target) == UE4SS_ZIP_SHA256:
            return target
        target.unlink()
    if not download:
        raise FileNotFoundError(f"Chybí archiv UE4SS: {target}")
    target.parent.mkdir(parents=True, exist_ok=True)
    tmp = target.with_suffix(".zip.part")
    request = urllib.request.Request(UE4SS_ZIP_URL, headers={"User-Agent": "BackInServiceSDK"})
    with urllib.request.urlopen(request, timeout=60) as response, tmp.open("wb") as handle:
        shutil.copyfileobj(response, handle)
    digest = _sha256(tmp)
    if digest != UE4SS_ZIP_SHA256:
        tmp.unlink(missing_ok=True)
        raise RuntimeError("Stažený archiv UE4SS nemá očekávaný kontrolní součet.")
    tmp.replace(target)
    return target


def _copy_mod(mods_root: Path, name: str, source_root: Path) -> None:
    source = source_root / name
    if not (source / "Scripts" / "main.lua").is_file():
        raise FileNotFoundError(f"Mod {name} v SDK chybí.")
    destination = mods_root / name
    if destination.exists():
        shutil.rmtree(destination)
    shutil.copytree(source, destination)


def _copy_mod_scripts(mods_root: Path, name: str, source_root: Path) -> None:
    source = source_root / name
    if not (source / "Scripts" / "main.lua").is_file():
        raise FileNotFoundError(f"Mod {name} v SDK chybí.")
    destination = mods_root / name
    destination.mkdir(parents=True, exist_ok=True)
    source_scripts = [
        path for path in source.rglob("*")
        if path.is_file() and path.suffix.casefold() == ".lua"
    ]
    source_paths = {
        path.relative_to(source).as_posix().casefold()
        for path in source_scripts
    }
    for path in source_scripts:
        target = destination / path.relative_to(source)
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(path, target)
    for path in destination.rglob("*"):
        if path.is_file() and path.suffix.casefold() == ".lua":
            relative = path.relative_to(destination).as_posix().casefold()
            if relative not in source_paths:
                path.unlink()


def _set_mod_enabled(mods_txt: Path, name: str, enabled: bool) -> None:
    lines: list[str] = []
    if mods_txt.is_file():
        lines = mods_txt.read_text(encoding="utf-8", errors="replace").splitlines()
    pattern = re.compile(rf"^\s*{re.escape(name)}\s*:")
    kept = [line for line in lines if not pattern.match(line)]
    insert_at = 0
    for index, line in enumerate(kept):
        if line.strip().startswith("; Built-in keybinds"):
            insert_at = index
            break
    else:
        insert_at = len(kept)
    if enabled:
        kept.insert(insert_at, f"{name} : 1")
    text = "\n".join(kept).rstrip() + "\n"
    mods_txt.parent.mkdir(parents=True, exist_ok=True)
    mods_txt.write_text(text, encoding="utf-8")


def _extract_ue4ss(zip_path: Path, win64: Path) -> None:
    with tempfile.TemporaryDirectory(prefix="bis-ue4ss-") as tmp:
        extract_root = Path(tmp)
        with zipfile.ZipFile(zip_path) as archive:
            archive.extractall(extract_root)
        dll = extract_root / "dwmapi.dll"
        nested = extract_root / "ue4ss"
        if not dll.is_file() or not (nested / "UE4SS.dll").is_file():
            nested_alt = extract_root
            if (extract_root / "UE4SS.dll").is_file():
                nested = extract_root
                dll = extract_root / "dwmapi.dll"
            else:
                raise RuntimeError("Archiv UE4SS nemá očekávané rozložení dwmapi.dll + ue4ss/.")
        destination = win64 / "ue4ss"
        if destination.exists():
            shutil.rmtree(destination)
        shutil.copytree(nested, destination)
        shutil.copy2(dll, win64 / "dwmapi.dll")
        (destination / MARKER_NAME).write_text(UE4SS_VERSION + "\n", encoding="utf-8")


def install_ue4ss(
    *,
    telemetry: bool = True,
    ghost: bool = True,
    game_win64: Path | None = None,
    zip_path: Path | None = None,
    download: bool = True,
    mods_dir: Path | None = None,
    require_closed: bool = True,
) -> InstallStatus:
    if not telemetry and not ghost:
        raise RuntimeError("Vyberte telemetrii, multiplayer, nebo obojí.")
    if require_closed:
        _require_game_closed()
    win64 = game_win64 or game_win64_dir()
    if win64 is None:
        raise RuntimeError("Složka hry Back in Service se nenašla.")
    source_mods = mods_dir or bundled_mods_dir()
    status = inspect_install(win64)
    if not status.ue4ss_installed:
        archive = ensure_ue4ss_zip(zip_path=zip_path, download=download)
        _extract_ue4ss(archive, win64)
    mods_root = _mods_dir(win64)
    mods_root.mkdir(parents=True, exist_ok=True)
    mods_txt = mods_root / "mods.txt"
    if telemetry:
        _copy_mod(mods_root, TELEMETRY_MOD, source_mods)
        _set_mod_enabled(mods_txt, TELEMETRY_MOD, True)
    else:
        target = mods_root / TELEMETRY_MOD
        if target.exists():
            shutil.rmtree(target)
        _set_mod_enabled(mods_txt, TELEMETRY_MOD, False)
    if ghost:
        _copy_mod(mods_root, GHOST_MOD, source_mods)
        _set_mod_enabled(mods_txt, GHOST_MOD, True)
    else:
        target = mods_root / GHOST_MOD
        if target.exists():
            shutil.rmtree(target)
        _set_mod_enabled(mods_txt, GHOST_MOD, False)
    marker = _ue4ss_dir(win64) / MARKER_NAME
    if not marker.exists() and status.installed_by_sdk:
        marker.write_text(UE4SS_VERSION + "\n", encoding="utf-8")
    if not status.ue4ss_installed:
        (_ue4ss_dir(win64) / MARKER_NAME).write_text(UE4SS_VERSION + "\n", encoding="utf-8")
    return inspect_install(win64)


def update_installed_mods(
    *,
    telemetry: bool = False,
    ghost: bool = False,
    game_win64: Path | None = None,
    mods_dir: Path | None = None,
    require_closed: bool = True,
) -> InstallStatus:
    if not telemetry and not ghost:
        raise RuntimeError("Není vybraný žádný zastaralý skript k aktualizaci.")
    if require_closed:
        _require_game_closed()
    win64 = game_win64 or game_win64_dir()
    if win64 is None:
        raise RuntimeError("Složka hry Back in Service se nenašla.")
    status = inspect_install(win64)
    if not status.ue4ss_installed:
        raise RuntimeError("UE4SS není nainstalované; použijte běžnou instalaci.")
    source_mods = mods_dir or bundled_mods_dir()
    mods_root = _mods_dir(win64)
    requested = (
        (telemetry, TELEMETRY_MOD, status.telemetry_mod),
        (ghost, GHOST_MOD, status.ghost_mod),
    )
    selected: list[str] = []
    for enabled, name, installed in requested:
        if not enabled:
            continue
        if not installed:
            raise RuntimeError(f"Mod {name} není nainstalovaný; použijte běžnou instalaci.")
        outdated = _mod_scripts_outdated(mods_root / name, source_mods / name)
        if outdated is None:
            raise RuntimeError(f"Aktuálnost skriptů {name} nelze ověřit; aktualizace byla zrušena.")
        if not outdated:
            raise RuntimeError(f"Skripty {name} už odpovídají verzi tohoto SDK.")
        selected.append(name)
    for name in selected:
        _copy_mod_scripts(mods_root, name, source_mods)
    # Deliberately leave Mods/mods.txt untouched: updating script bytes must not
    # silently enable or disable a mod the player had configured.
    return inspect_install(win64)


def uninstall_ue4ss(
    *,
    game_win64: Path | None = None,
    remove_ue4ss: bool | None = None,
    require_closed: bool = True,
) -> InstallStatus:
    if require_closed:
        _require_game_closed()
    win64 = game_win64 or game_win64_dir()
    if win64 is None:
        raise RuntimeError("Složka hry Back in Service se nenašla.")
    status = inspect_install(win64)
    mods_root = _mods_dir(win64)
    mods_txt = mods_root / "mods.txt"
    for name in OUR_MODS:
        target = mods_root / name
        if target.exists():
            shutil.rmtree(target)
        if mods_txt.is_file():
            _set_mod_enabled(mods_txt, name, False)
    should_remove = status.installed_by_sdk if remove_ue4ss is None else remove_ue4ss
    if should_remove:
        ue4ss = _ue4ss_dir(win64)
        if ue4ss.exists() and ue4ss != win64:
            shutil.rmtree(ue4ss)
        elif ue4ss == win64:
            for leftover in ("UE4SS.dll", "UE4SS-settings.ini", "Mods"):
                path = win64 / leftover
                if path.is_dir():
                    shutil.rmtree(path)
                elif path.is_file():
                    path.unlink()
        proxy = win64 / "dwmapi.dll"
        if proxy.is_file():
            proxy.unlink()
        marker = win64 / MARKER_NAME
        if marker.is_file():
            marker.unlink()
    return inspect_install(win64)


def launch_game() -> str:
    if find_shipping_pid() is not None:
        raise RuntimeError("Hra už běží.")
    steam_url = f"steam://rungameid/{GAME_STEAM_APP_ID}"
    try:
        os.startfile(steam_url)
        return steam_url
    except OSError:
        pass
    root = find_game_root()
    if root is None:
        raise RuntimeError("Složka hry Back in Service se nenašla.")
    wrapper = root / "BackInService.exe"
    win64 = game_win64_dir(root)
    shipping = None if win64 is None else win64 / "BackInService-Win64-Shipping.exe"
    exe = wrapper if wrapper.is_file() else shipping
    if exe is None or not exe.is_file():
        raise RuntimeError("Spouštěcí soubor hry se nenašel.")
    subprocess.Popen([str(exe)], cwd=str(exe.parent))
    return str(exe)
