from __future__ import annotations

import hashlib
import http.client
import os
import re
import shutil
import ssl
import subprocess
import tempfile
import time
import urllib.error
import urllib.request
import zipfile
from collections.abc import Callable
from dataclasses import dataclass
from pathlib import Path

from . import GAME_STEAM_APP_ID
from .i18n import text as worded
from .live import find_shipping_pid, process_info
from .paths import sdk_home
from .updates import tls_context

UE4SS_VERSION = "4.0.0"
UE4SS_ZIP_NAME = f"UE4SS_v{UE4SS_VERSION}.zip"
UE4SS_ZIP_URL = f"https://github.com/UE4SS-RE/RE-UE4SS/releases/download/v{UE4SS_VERSION}/{UE4SS_ZIP_NAME}"
UE4SS_ZIP_SHA256 = "251ad0d1381a241750e036f5918cbf2b5d7ec58ebc608cb2dd09d459d0c81e45"
# The two libraries from that archive, by which another version is recognized.
UE4SS_DLL_SHA256 = "3843d81a8280096b0de3c750eebf15507e374c250dc551cbf07e7be7acc1e2ba"
PROXY_DLL_SHA256 = "21fafb3e49958e2b16721d57d5c1af3efcaaae6d91a430bb6124a67e80f5fb42"
# Libraries of Microsoft Visual C++ that this UE4SS.dll loads. The game itself
# does without the first two, so it runs even where UE4SS cannot.
UE4SS_LIBRARIES = (
    "msvcp140_atomic_wait.dll",
    "msvcp140_codecvt_ids.dll",
    "msvcp140.dll",
    "vcruntime140.dll",
    "vcruntime140_1.dll",
)
VC_REDIST_URL = "https://aka.ms/vc14/vc_redist.x64.exe"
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
    ue4ss_current: bool | None = None  # None when it is not installed
    ue4ss_version: str | None = None  # known only after UE4SS ran once
    missing_libraries: tuple[str, ...] = ()

    def summary(self) -> str:
        if not self.game_found:
            return worded("install.no_game")
        if not self.ue4ss_installed:
            parts = [worded("install.missing")]
        elif self.ue4ss_current is False:
            parts = [worded("install.other_known", version=self.ue4ss_version) if self.ue4ss_version else worded("install.other")]
        else:
            parts = [worded("install.present")]
        mods = []
        if self.telemetry_mod:
            mods.append(worded("launcher.part.telemetry"))
        if self.ghost_mod:
            mods.append(worded("launcher.part.multiplayer"))
        if mods:
            parts.append(worded("install.mods", parts=" + ".join(mods)))
        elif self.ue4ss_installed:
            parts.append(worded("install.no_mods"))
        outdated = []
        if self.telemetry_mod and self.telemetry_mod_outdated is True:
            outdated.append(worded("launcher.part.telemetry"))
        if self.ghost_mod and self.ghost_mod_outdated is True:
            outdated.append(worded("launcher.part.multiplayer"))
        if outdated:
            parts.append(worded("install.old", parts=" + ".join(outdated)))
        if self.game_running:
            parts.append(worded("install.runs"))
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
    raise FileNotFoundError(worded("install.no_source"))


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
    libraries = steam_libraries()
    # Steam keeps this file only in the library of the copy it runs. A folder
    # left behind in another library must not win over it.
    for library in libraries:
        manifest = library / "steamapps" / f"appmanifest_{GAME_STEAM_APP_ID}.acf"
        try:
            text = manifest.read_text(encoding="utf-8", errors="replace")
        except OSError:
            continue
        folder = re.search(r'"installdir"\s+"([^"]+)"', text)
        candidates.append(library / "steamapps" / "common" / (folder.group(1) if folder else GAME_FOLDER_NAME))
    for library in libraries:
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
    # Steam does not know the game, but it may be running.
    pid = find_shipping_pid()
    process = process_info(pid) if pid is not None else None
    if process is not None:
        root = Path(process[0]).parents[3] if len(Path(process[0]).parents) > 3 else None
        if root is not None and (root / SHIPPING_RELATIVE).is_file():
            return root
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


def ue4ss_log_path(win64: Path) -> Path:
    return _ue4ss_dir(win64) / "UE4SS.log"


def _logged_ue4ss_version(win64: Path) -> str | None:
    try:
        with ue4ss_log_path(win64).open("rb") as handle:
            head = handle.read(4096).decode("utf-8", errors="replace")
    except OSError:
        return None
    match = re.search(r"UE4SS - v(\d[\w.\-]*)", head)
    return match.group(1) if match else None


_known_hashes: dict[tuple[str, int, int], str] = {}


def _cached_sha256(path: Path) -> str | None:
    """The launcher asks every second and UE4SS.dll has 20 MB."""
    try:
        info = path.stat()
        key = (str(path), info.st_size, info.st_mtime_ns)
        if key not in _known_hashes:
            _known_hashes[key] = _sha256(path)
        return _known_hashes[key]
    except OSError:
        return None


def _ue4ss_is_current(win64: Path) -> bool | None:
    dll = _cached_sha256(_ue4ss_dir(win64) / "UE4SS.dll")
    proxy_path = win64 / "dwmapi.dll"
    proxy = _cached_sha256(proxy_path)
    if dll is None or (proxy is None and proxy_path.exists()):
        return None  # unreadable right now
    return dll == UE4SS_DLL_SHA256 and proxy == PROXY_DLL_SHA256


def missing_libraries(win64: Path) -> tuple[str, ...]:
    """Looks where Windows does for the game: its folder, the system and PATH."""
    windows = Path(os.environ.get("SystemRoot", r"C:\Windows"))
    # A 32-bit Python is shown the 32-bit libraries under the name System32.
    system = windows / "Sysnative"
    if not system.is_dir():
        system = windows / "System32"
    if not system.is_dir():
        return ()  # cannot tell
    folders = [win64, system, *(Path(item) for item in os.environ.get("PATH", "").split(os.pathsep) if item)]
    return tuple(name for name in UE4SS_LIBRARIES if not any(os.path.isfile(folder / name) for folder in folders))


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
    ue4ss_current = _ue4ss_is_current(win64) if win64 and ue4ss_installed else None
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
        ue4ss_current=ue4ss_current,
        missing_libraries=missing_libraries(win64) if win64 else (),
        ue4ss_version=_logged_ue4ss_version(win64) if win64 and ue4ss_installed else None,
    )


def _require_game_closed() -> None:
    if find_shipping_pid() is not None:
        raise RuntimeError(worded("install.close_game"))


def _sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def ensure_ue4ss_zip(zip_path: Path | None = None, download: bool = True, tell: Callable[[str], object] = lambda _step: None) -> Path:
    target = zip_path or cached_zip_path()
    if target.is_file():
        if zip_path is not None or _sha256(target) == UE4SS_ZIP_SHA256:
            return target
        target.unlink()
    if not download:
        raise FileNotFoundError(worded("install.no_archive", path=target))
    tell("download")
    target.parent.mkdir(parents=True, exist_ok=True)
    tmp = target.with_suffix(".zip.part")
    request = urllib.request.Request(UE4SS_ZIP_URL, headers={"User-Agent": "BackInServiceSDK"})
    try:
        with urllib.request.urlopen(request, timeout=60, context=tls_context()) as response, tmp.open("wb") as handle:
            shutil.copyfileobj(response, handle)
    except (urllib.error.URLError, http.client.HTTPException, ssl.SSLError, ConnectionError, TimeoutError) as exc:
        tmp.unlink(missing_ok=True)
        raise RuntimeError(worded("install.no_download")) from exc
    digest = _sha256(tmp)
    if digest != UE4SS_ZIP_SHA256:
        tmp.unlink(missing_ok=True)
        raise RuntimeError(worded("install.wrong_sum"))
    tmp.replace(target)
    return target


def _copy_mod(mods_root: Path, name: str, source_root: Path) -> None:
    source = source_root / name
    if not (source / "Scripts" / "main.lua").is_file():
        raise FileNotFoundError(worded("install.no_mod", name=name))
    destination = mods_root / name
    if destination.exists():
        shutil.rmtree(destination)
    shutil.copytree(source, destination)


def _copy_mod_scripts(mods_root: Path, name: str, source_root: Path) -> None:
    source = source_root / name
    if not (source / "Scripts" / "main.lua").is_file():
        raise FileNotFoundError(worded("install.no_mod", name=name))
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
            if (extract_root / "UE4SS.dll").is_file():
                nested = extract_root
                dll = extract_root / "dwmapi.dll"
            else:
                raise RuntimeError(worded("install.wrong_layout"))
        destination = win64 / "ue4ss"
        backup, moved = _set_aside(win64)
        try:
            shutil.copytree(nested, destination)
            shutil.copy2(dll, win64 / "dwmapi.dll")
            (destination / MARKER_NAME).write_text(UE4SS_VERSION + "\n", encoding="utf-8")
            _carry_over_mods(backup, destination / "Mods")
        except BaseException:
            shutil.rmtree(destination, ignore_errors=True)
            (win64 / "dwmapi.dll").unlink(missing_ok=True)
            _put_back(moved)
            raise


def _is_ue4ss_proxy(path: Path) -> bool:
    try:
        data = path.read_bytes()
    except OSError:
        return False
    return b"UE4SS" in data or "UE4SS".encode("utf-16le") in data


def _set_aside(win64: Path) -> tuple[Path, list[tuple[Path, Path]]]:
    """Move an existing UE4SS to a folder of its own, with the player's other mods in it."""
    base = f"ue4ss-puvodni-{time.strftime('%Y%m%d-%H%M%S')}"
    backup, number = win64 / base, 2
    while backup.exists():
        backup, number = win64 / f"{base}-{number}", number + 1
    names = ["ue4ss", "dwmapi.dll"]
    if (win64 / "UE4SS.dll").is_file():  # versions before 4 lie right next to the game
        names += ["UE4SS.dll", "UE4SS-settings.ini", "UE4SS.log", "Mods", MARKER_NAME]
        if _is_ue4ss_proxy(win64 / "xinput1_3.dll"):
            names.append("xinput1_3.dll")
    moved: list[tuple[Path, Path]] = []
    try:
        for name in names:
            source = win64 / name
            if source.is_dir() and not any(source.iterdir()):
                source.rmdir()
            elif source.exists():
                backup.mkdir(exist_ok=True)
                source.rename(backup / name)
                moved.append((source, backup / name))
    except BaseException:
        _put_back(moved)
        raise
    return backup, moved


def _put_back(moved: list[tuple[Path, Path]]) -> None:
    for original, kept in reversed(moved):
        kept.rename(original)
    if moved:
        try:
            moved[0][1].parent.rmdir()
        except OSError:
            pass


def _carry_over_mods(backup: Path, mods_root: Path) -> None:
    """Give the new UE4SS the player's other Lua mods.

    Mods with a DLL are built for one version of UE4SS and could crash the game
    in another, so they stay only in the backup.
    """
    old_root = next((path for path in (backup / "ue4ss" / "Mods", backup / "Mods") if path.is_dir()), None)
    if old_root is None:
        return
    carried = set()
    for source in old_root.iterdir():
        target = mods_root / source.name
        if not (source / "Scripts" / "main.lua").is_file() or source.name in OUR_MODS or target.exists():
            continue
        if any(path.suffix.casefold() == ".dll" for path in source.rglob("*")):
            continue
        shutil.copytree(source, target)
        carried.add(source.name)
    old_list = old_root / "mods.txt"
    if not old_list.is_file():
        return
    for line in old_list.read_text(encoding="utf-8", errors="replace").splitlines():
        match = re.match(r"^\s*([^;:]+?)\s*:\s*1\b", line)
        if match and match.group(1) in carried:
            _set_mod_enabled(mods_root / "mods.txt", match.group(1), True)


def install_ue4ss(
    *,
    telemetry: bool = True,
    ghost: bool = True,
    game_win64: Path | None = None,
    zip_path: Path | None = None,
    download: bool = True,
    mods_dir: Path | None = None,
    require_closed: bool = True,
    replace_ue4ss: bool = False,
    tell: Callable[[str], object] = lambda _step: None,
) -> InstallStatus:
    """``tell`` hears what is just being done: "download" or "game"."""
    if not telemetry and not ghost:
        raise RuntimeError(worded("install.nothing_chosen"))
    if require_closed:
        _require_game_closed()
    win64 = game_win64 or game_win64_dir()
    if win64 is None:
        raise RuntimeError(worded("install.no_folder"))
    source_mods = mods_dir or bundled_mods_dir()
    status = inspect_install(win64)
    if not status.ue4ss_installed or replace_ue4ss:
        archive = ensure_ue4ss_zip(zip_path=zip_path, download=download, tell=tell)
        tell("game")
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
        raise RuntimeError(worded("install.nothing_old"))
    if require_closed:
        _require_game_closed()
    win64 = game_win64 or game_win64_dir()
    if win64 is None:
        raise RuntimeError(worded("install.no_folder"))
    status = inspect_install(win64)
    if not status.ue4ss_installed:
        raise RuntimeError(worded("install.use_install"))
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
            raise RuntimeError(worded("install.mod_not_installed", name=name))
        outdated = _mod_scripts_outdated(mods_root / name, source_mods / name)
        if outdated is None:
            raise RuntimeError(worded("install.mod_unknown", name=name))
        if not outdated:
            raise RuntimeError(worded("install.mod_current", name=name))
        selected.append(name)
    for name in selected:
        _copy_mod_scripts(mods_root, name, source_mods)
    # Deliberately leave Mods/mods.txt untouched: updating script bytes must not
    # silently enable or disable a mod the player had configured.
    return inspect_install(win64)


def match_mod_scripts(source_mods: Path, win64: Path) -> None:
    """Gives the installed mods the scripts of another SDK version. The game must be closed."""
    _require_game_closed()
    mods_root = _mods_dir(win64)
    for name in OUR_MODS:
        if (mods_root / name / "Scripts" / "main.lua").is_file() and _mod_scripts_outdated(mods_root / name, source_mods / name) is not False:
            _copy_mod_scripts(mods_root, name, source_mods)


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
        raise RuntimeError(worded("install.no_folder"))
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


def steam_counts_game_as_running() -> bool:
    """True also for a moment after the rooms over Steam have closed. Steam then refuses to start the game."""
    import winreg

    try:
        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, r"Software\Valve\Steam") as key:
            return winreg.QueryValueEx(key, "RunningAppID")[0] == GAME_STEAM_APP_ID
    except OSError:
        return False


def launch_game() -> str:
    if find_shipping_pid() is not None:
        raise RuntimeError(worded("install.game_runs"))
    around_steam = steam_counts_game_as_running()
    if not around_steam:
        steam_url = f"steam://rungameid/{GAME_STEAM_APP_ID}"
        try:
            os.startfile(steam_url)
            return steam_url
        except OSError:
            pass
    root = find_game_root()
    if root is None:
        raise RuntimeError(worded("install.no_folder"))
    wrapper = root / "BackInService.exe"
    win64 = game_win64_dir(root)
    shipping = None if win64 is None else win64 / "BackInService-Win64-Shipping.exe"
    exe = wrapper if wrapper.is_file() else shipping
    if exe is None or not exe.is_file():
        raise RuntimeError(worded("install.no_program"))
    # With the number the game does not ask Steam to start it once more.
    environment = os.environ | {"SteamAppId": str(GAME_STEAM_APP_ID), "SteamGameId": str(GAME_STEAM_APP_ID)}
    subprocess.Popen([str(exe), "-DX11"], cwd=str(exe.parent), env=environment if around_steam else None)
    return str(exe)
