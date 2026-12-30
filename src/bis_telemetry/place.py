"""Where the SDK lives on the computer of a player.

The release is unpacked anywhere and brings its own Python. The installation
copies both to a lasting folder, so the game can start the SDK by itself and an
update can come from the menu of the game:

    versions/<SDK version>/   what a release contains, except for Python
    python/<Python version>/  shared by the versions, so the firewall knows it
    extra/<sum>/              pictures and sounds from the release, see extra.py
    current.json              which of them is used and which one was before
    BackInServiceSDK.exe      starts Python with start.pyw
    start.pyw                 starts the one that is used

A version is never changed once it is there. An update puts a new one next to
it, and a failed update goes back by naming the old one again.
"""

from __future__ import annotations

import filecmp
import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path
from typing import Any

from . import __version__
from .i18n import LANGUAGES, language, text as worded
from .paths import feed_dir, sdk_home
from .updates import parse_version

RUNTIME = "runtime"                # Python in a release
RUNTIME_VERSION = "version.txt"    # written by publish-release.ps1
CONTENT = ("src", "data", "misc", "ue4ss")
STARTER = "BackInServiceSDK.exe"   # signed, starts Python; see src/starter
OPTIONAL = (STARTER, "README.md")
NEEDED = (
    STARTER,
    "src/start.pyw",
    "src/bis_telemetry/__init__.py",
    "src/bis_telemetry/launcher.py",
    "src/bis_telemetry/locales/cs.json",
    "ue4ss/BisTelemetry/Scripts/main.lua",
    "ue4ss/BisGhost/Scripts/main.lua",
)
BACKGROUND = "--background"
_IGNORED = shutil.ignore_patterns("__pycache__")
_STORE = "PythonSoftwareFoundation.Python.*"


def home() -> Path:
    override = os.environ.get("BIS_SDK_HOME")
    if override:
        return Path(override)
    local = os.environ.get("LOCALAPPDATA")
    return (Path(local) if local else Path.home() / "AppData" / "Local") / "Programs" / "BackInServiceSDK"


def own_root() -> Path:
    """The folder with ``src`` this process runs from."""
    return Path(__file__).resolve().parents[2]


def version_dir(version: str) -> Path:
    if parse_version(version) is None:
        raise ValueError(worded("install.no_version", version=version))
    return home() / "versions" / version.removeprefix("v")


def read_current() -> dict[str, Any]:
    try:
        current = json.loads((home() / "current.json").read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}
    return current if isinstance(current, dict) else {}


def write_current(current: dict[str, Any]) -> None:
    _write(home() / "current.json", json.dumps(current))


def _write(path: Path, text: str, encoding: str = "utf-8") -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    part = path.with_name(path.name + ".part")
    part.write_text(text, encoding=encoding)
    part.replace(path)


def complete(root: Path) -> bool:
    return all((root / name).is_file() for name in NEEDED)


def whole(version: str) -> bool:
    """Whether a stored version has everything, also its further data."""
    from . import extra

    root = version_dir(version)
    return complete(root) and extra.there(root)


def installed_version() -> str | None:
    """The version that is used, if everything it needs is there."""
    current = read_current()
    version = current.get("version")
    if parse_version(version) is None or not whole(version) or python_of(current) is None:
        return None
    return version


def python_of(current: dict[str, Any]) -> Path | None:
    name = current.get("python")
    if not isinstance(name, str) or not re.fullmatch(r"[0-9A-Za-z.\-]{1,40}", name) or not name.strip("."):
        return None
    program = home() / "python" / name / "pythonw.exe"
    return program if program.is_file() else None


def is_home() -> bool:
    """Whether this process runs from the lasting folder, so it can be updated."""
    try:
        return own_root().is_relative_to((home() / "versions").resolve())
    except OSError:
        return False


def is_release() -> bool:
    """Whether this is an unpacked release with its Python, not a working copy of the project."""
    root = own_root()
    return not is_home() and (root / RUNTIME / "pythonw.exe").is_file() and complete(root)


def runtime_name(root: Path) -> str:
    name = (root / RUNTIME / RUNTIME_VERSION).read_text(encoding="ascii").strip()
    if not re.fullmatch(r"[0-9A-Za-z.\-]{1,40}", name) or not name.strip("."):
        raise RuntimeError(worded("install.no_python_version"))
    return name


def _bring(source: Path, target: Path, names: tuple[str, ...] | None = None) -> None:
    """Copies a folder so that the target either is whole or is not there.

    Only the content of the files, as any installer does: a file from the unpacked ZIP
    is marked as downloaded, and with the mark Windows would ask at every start of the game.
    """
    part = target.with_name(target.name + ".part")
    shutil.rmtree(part, ignore_errors=True)
    try:
        if names is None:
            shutil.copytree(source, part, ignore=_IGNORED, copy_function=shutil.copyfile)
        else:
            part.mkdir(parents=True)
            for name in names:
                item = source / name
                if item.is_dir():
                    shutil.copytree(item, part / name, ignore=_IGNORED, copy_function=shutil.copyfile)
                elif item.is_file():
                    shutil.copyfile(item, part / name)
        old = target.with_name(f"{target.name}.old.part")
        shutil.rmtree(old, ignore_errors=True)
        if target.exists():
            target.rename(old)  # at once, or not at all when a program uses it
        try:
            part.rename(target)
        except OSError:
            if old.exists():
                old.rename(target)
            raise
        shutil.rmtree(old, ignore_errors=True)
    except BaseException:
        shutil.rmtree(part, ignore_errors=True)
        raise


def _files(root: Path) -> dict[str, Path]:
    items = [item for name in CONTENT + OPTIONAL for item in ((root / name).rglob("*") if (root / name).is_dir() else (root / name,))]
    return {item.relative_to(root).as_posix(): item for item in items if item.is_file() and "__pycache__" not in item.parts}


def same(one: Path, other: Path) -> bool:
    """Whether two folders hold the very same SDK; the number of the version alone does not say it."""
    ours, theirs = _files(one), _files(other)
    return ours.keys() == theirs.keys() and all(filecmp.cmp(file, theirs[name], shallow=False) for name, file in ours.items())


def store(root: Path, version: str) -> str:
    """Puts an unpacked release among the versions. Returns the name of its Python."""
    from . import extra

    if not complete(root):
        raise RuntimeError(worded("install.incomplete"))
    extra.bring(root)
    python = runtime_name(root)
    runtime = home() / "python" / python
    if not (runtime / "pythonw.exe").is_file():
        _bring(root / RUNTIME, runtime)
    target = version_dir(version)
    if not complete(target) or not same(root, target):
        _bring(root, target, CONTENT + OPTIONAL)
    return python


def use(version: str, python: str, previous: str | None = None) -> None:
    """From now on this version is started."""
    write_current({"version": version, "python": python, "previous": previous})
    for source in (version_dir(version) / "src" / "start.pyw", version_dir(version) / STARTER):
        part = home() / f"{source.name}.part"
        shutil.copyfile(source, part)
        part.replace(home() / source.name)


def install_self() -> None:
    """Copies the running release to the lasting folder and lets the game start it."""
    before = installed_version()
    python = store(own_root(), __version__)
    use(__version__, python, before if before != __version__ else None)
    register()


def start_file() -> Path:
    """Where the BisGhost mod looks for what to start, see ghost_start.lua."""
    return feed_dir() / "start.txt"


# What the shortcut was called up to 0.3.188.
FORMER_NAMES = (
    "Back in Service neoficiální komunitní SDK", "Back in Service unofficial community SDK",
    "Back in Service – inoffizielles Community-SDK", "Back in Service – неофициальный SDK сообщества",
    "Back in Service – неофіційний SDK спільноти",
)


def menu_shortcut(spoken: str | None = None) -> Path | None:
    roaming = os.environ.get("APPDATA")
    if not roaming or os.environ.get("BIS_SDK_HOME"):
        return None
    name = worded("dashboard.title", spoken or language()).replace(": ", " – ")  # no colon in the name of a file
    return Path(roaming) / "Microsoft" / "Windows" / "Start Menu" / "Programs" / f"{name}.lnk"


def _former_shortcuts() -> list[Path]:
    shown = menu_shortcut()
    return [] if shown is None else [shown.with_name(f"{name}.lnk") for name in FORMER_NAMES]


def rename_shortcut() -> None:
    """An update does not make the shortcuts again, so the one with a former name gets the new one."""
    for path in _former_shortcuts():
        if path.is_file():
            path.replace(menu_shortcut())


def _drop_menu_shortcuts(kept: Path | None = None) -> None:
    """The name is in the language of the player, which may have been another one before."""
    for path in (*map(menu_shortcut, LANGUAGES), *_former_shortcuts()):
        if path is not None and path != kept:
            path.unlink(missing_ok=True)


def _shortcut(path: Path, program: Path, arguments: str, icon: Path) -> None:
    # Windows saves a shortcut only under a name from the code page of the computer.
    plain = home() / "new.lnk"
    values = {"BIS_LNK": plain, "BIS_EXE": program, "BIS_ARGS": arguments, "BIS_DIR": home(), "BIS_ICON": icon}
    script = (
        "$ErrorActionPreference='Stop';$s=(New-Object -ComObject WScript.Shell).CreateShortcut($env:BIS_LNK);"
        "$s.TargetPath=$env:BIS_EXE;$s.Arguments=$env:BIS_ARGS;$s.WorkingDirectory=$env:BIS_DIR;"
        "$s.IconLocation=$env:BIS_ICON;$s.Save()"
    )
    subprocess.run(
        ["powershell.exe", "-NoProfile", "-NonInteractive", "-Command", script], check=True, timeout=60, capture_output=True,
        env=os.environ | {key: str(value) for key, value in values.items()}, creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
    )
    shutil.copyfile(plain, path)
    plain.unlink()


def register() -> None:
    """The shortcuts: one for the game, which starts the SDK quietly, one in the Start menu."""
    current = read_current()
    if python_of(current) is None:
        raise RuntimeError(worded("install.no_python"))
    icon = home() / "bis-sdk.ico"
    shutil.copyfile(version_dir(current["version"]) / "misc" / "bis-sdk.ico", icon)
    quiet, program = home() / "start.lnk", home() / STARTER
    _shortcut(quiet, program, BACKGROUND, icon)
    if (shown := menu_shortcut()) is not None:
        _shortcut(shown, program, "", icon)
        _drop_menu_shortcuts(shown)
    # The address for the engine, and the path for Lua, which knows only the old code pages.
    _write(start_file(), f"{quiet.resolve().as_uri()}\n{quiet}\n", "mbcs" if sys.platform == "win32" else "utf-8")


def unregister() -> None:
    """The game does not start the SDK any more."""
    start_file().unlink(missing_ok=True)
    _drop_menu_shortcuts()


def start_command(current: dict[str, Any], *arguments: str) -> list[str]:
    program = python_of(current)
    if program is None:
        raise RuntimeError(worded("install.no_python"))
    return [str(program), str(home() / "start.pyw"), *arguments]


def hand_over(arguments: list[str]) -> bool:
    """An unpacked release opens the installed SDK when that one is newer or the very same."""
    installed = installed_version()
    if not is_release() or installed is None or parse_version(installed) < parse_version(__version__):
        return False
    if parse_version(installed) == parse_version(__version__) and not same(own_root(), version_dir(installed)):
        return False
    subprocess.Popen(start_command(read_current(), *arguments), cwd=home(), close_fds=True)
    return True


def clean_up() -> None:
    """Keeps the used version and the one before it."""
    current = read_current()
    kept = {current.get("version"), current.get("previous"), __version__}
    versions = home() / "versions"
    for folder in versions.iterdir() if versions.is_dir() else ():
        old = parse_version(folder.name) and parse_version(folder.name) < parse_version(__version__)
        if folder.name not in kept and (old or folder.name.endswith(".part")):
            shutil.rmtree(folder, ignore_errors=True)


def adopt_store_settings() -> bool:
    """Takes over what Python from the Microsoft Store has written.

    Windows gave it a private folder instead of AppData. Nothing that is
    already in the right place is replaced.
    """
    local, target = os.environ.get("LOCALAPPDATA"), sdk_home()
    if not local or os.environ.get("BIS_TELEMETRY_HOME") or (target / "launcher-settings.json").exists():
        return False
    found = [path for path in Path(local, "Packages").glob(f"{_STORE}/LocalCache/Local/BackInServiceSDK/launcher-settings.json")]
    if not found:
        return False
    newest = max(found, key=lambda path: path.stat().st_mtime).parent
    target.mkdir(parents=True, exist_ok=True)
    # The settings last: with them there, this is not tried again.
    for path in sorted(newest.iterdir(), key=lambda path: path.name == "launcher-settings.json"):
        if path.is_file() and not (target / path.name).exists():
            shutil.copy2(path, target / path.name)
    return True
