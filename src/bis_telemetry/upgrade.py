"""Brings a newer SDK and starts to use it.

The download goes on while the player plays. The exchange waits until the game
is closed, because the game has its scripts loaded and reads some of them later.
The old SDK looks after the exchange: it starts the new one and when that does
not report itself, it puts everything back.
"""

from __future__ import annotations

import hashlib
import http.client
import os
import shutil
import subprocess
import time
import urllib.request
import zipfile
from collections.abc import Callable
from pathlib import Path, PurePosixPath
from typing import Any

from . import __version__, place
from .install import game_win64_dir, match_mod_scripts
from .updates import Release, parse_version, tls_context

START_S = 60.0
MAX_UNPACKED_BYTES = 3_000_000_000
AFTER_UPDATE = "--after-update"


class UpgradeError(RuntimeError):
    """``code`` says to the menu of the game what went wrong."""

    def __init__(self, code: str, detail: str = "") -> None:
        super().__init__(detail or code)
        self.code = code


def _download(release: Release, target: Path, progress: Callable[[int], None]) -> None:
    request = urllib.request.Request(release.url, headers={"User-Agent": "BackInServiceSDK"})
    digest, done = hashlib.sha256(), 0
    try:
        with urllib.request.urlopen(request, timeout=30, context=tls_context()) as response, target.open("wb") as file:
            while chunk := response.read(256 * 1024):
                done += len(chunk)
                if done > release.size:
                    raise UpgradeError("damaged")
                digest.update(chunk)
                file.write(chunk)
                progress(done * 100 // release.size)
    except http.client.HTTPException as error:
        raise UpgradeError("download", str(error)) from error
    except OSError as error:
        raise UpgradeError("disk" if _disk_is_full(error) else "download", str(error)) from error
    if done != release.size or digest.hexdigest() != release.sha256:
        raise UpgradeError("damaged")


def _disk_is_full(error: OSError) -> bool:
    return error.errno == 28 or getattr(error, "winerror", None) in (39, 112)


def unpack(package: Path, target: Path) -> None:
    with zipfile.ZipFile(package) as archive:
        items = archive.infolist()
        if sum(item.file_size for item in items) > MAX_UNPACKED_BYTES:
            raise UpgradeError("damaged")
        for item in items:
            # PowerShell once wrote backslashes into archives.
            path = PurePosixPath(item.filename.replace("\\", "/"))
            if path.is_absolute() or ".." in path.parts or ":" in item.filename:
                raise UpgradeError("damaged")
        archive.extractall(target)


def _says_version(root: Path, version: str) -> bool:
    """The package must hold what its name says, else it would be offered again and again."""
    text = (root / "src" / "bis_telemetry" / "__init__.py").read_text(encoding="utf-8")
    build, _, sdk = version.partition(".")
    return f'"{sdk}"' in text and build in text


def fetch(release: Release, progress: Callable[[int], None] = lambda _percent: None) -> None:
    """Downloads, verifies and stores a release next to the used one."""
    if not release.url:
        raise UpgradeError("no_package")
    work = place.home() / "download"
    shutil.rmtree(work, ignore_errors=True)
    try:
        work.mkdir(parents=True)
        package = work / "package.zip"
        _download(release, package, progress)
        root = work / "content"
        unpack(package, root)
        if not place.complete(root) or not _says_version(root, release.version):
            raise UpgradeError("damaged")
        python = place.store(root, release.version)
        current = place.read_current()
        place.write_current(current | {"ready": {"version": release.version, "python": python}, "failed": None})
    except UpgradeError:
        raise
    except OSError as error:
        raise UpgradeError("disk" if _disk_is_full(error) else "write", str(error)) from error
    except (RuntimeError, ValueError, zipfile.BadZipFile) as error:
        raise UpgradeError("damaged", str(error)) from error
    finally:
        shutil.rmtree(work, ignore_errors=True)


def ready_version() -> str | None:
    """A stored newer version that waits until the game is closed."""
    ready = place.read_current().get("ready")
    version = ready.get("version") if isinstance(ready, dict) else None
    if (parse_version(version) is None or parse_version(version) <= parse_version(__version__)
            or not place.whole(version) or place.python_of(ready) is None):
        return None
    return version


def failed_version() -> str | None:
    failed = place.read_current().get("failed")
    return failed if parse_version(failed) else None


def _started_file() -> Path:
    return place.home() / "started.txt"


def report_started() -> None:
    """The new SDK works; the old one waits for this."""
    if place.is_home():
        _started_file().write_text(f"{__version__} {os.getpid()}", encoding="ascii")


def _wait_for(process: Any, version: str, patience: float) -> bool:
    deadline = time.monotonic() + patience
    while time.monotonic() < deadline:
        try:
            if _started_file().read_text(encoding="ascii").split()[:1] == [version]:
                return True
        except OSError:
            pass
        if process.poll() is not None:
            return False
        time.sleep(0.2)
    return False


def switch(arguments: list[str], *, patience: float = START_S) -> None:
    """Starts the stored version instead of this one. The caller ends when this returns.

    Raises ``UpgradeError`` when the new one does not work; then everything is
    as it was before.
    """
    version = ready_version()
    if version is None:
        raise UpgradeError("damaged")
    before = place.read_current()
    ready, win64, process = before["ready"], game_win64_dir(), None
    try:
        _started_file().unlink(missing_ok=True)
        if win64 is not None:
            match_mod_scripts(place.version_dir(version) / "ue4ss", win64)
        place.use(version, ready["python"], __version__)
        process = subprocess.Popen(place.start_command(ready, *arguments, AFTER_UPDATE), cwd=place.home(), close_fds=True)
        if not _wait_for(process, version, patience):
            raise UpgradeError("start")
    except Exception as error:  # noqa: BLE001
        _go_back(before, version, process, win64)
        raise error if isinstance(error, UpgradeError) else UpgradeError("write", str(error)) from error


def _go_back(before: dict[str, Any], version: str, process: Any, win64: Path | None) -> None:
    if process is not None and process.poll() is None:
        process.kill()
        process.wait(10)
    problems = []
    for step in (
        lambda: place.use(__version__, before["python"], before.get("previous")),
        lambda: place.write_current(before | {"ready": None, "failed": version}),
        lambda: win64 is not None and match_mod_scripts(place.own_root() / "ue4ss", win64),
    ):
        try:
            step()
        except OSError as error:
            problems.append(str(error))
    if problems:
        raise UpgradeError("back", "; ".join(problems))
