"""Further data: pictures, sounds and shapes that are many and large.

A release holds them packed in one file. The installation unpacks them to a
folder named by a sum of their content, so the versions that have the same
data share them and what is there can be verified by the name alone. The
version itself knows only that name, from ``extra.json``.

In a working copy of the project the data lie among the other files and there
is no ``extra.json``.
"""

from __future__ import annotations

import hashlib
import json
import re
import shutil
import zipfile
from pathlib import Path

from . import place
from .i18n import text as worded

MANIFEST = "extra.json"
PACKED = "extra.pack"   # beside src in a release; no part of a stored version, which would hold it twice
_ID = re.compile(r"[0-9a-f]{32}")


def wanted(package: Path = Path(__file__).parent) -> str | None:
    """The name of the data a version needs."""
    try:
        name = json.loads((package / MANIFEST).read_text(encoding="utf-8"))["id"]
    except (OSError, ValueError, KeyError, TypeError):
        return None
    return name if isinstance(name, str) and _ID.fullmatch(name) else None


def _of(root: Path) -> str | None:
    return wanted(root / "src" / "bis_telemetry")


def _shelf() -> Path:
    return place.home() / "extra"


def folder() -> Path | None:
    """Where the data of this version are after the installation. They come there whole or not at all."""
    name = wanted()
    return _shelf() / name if name else None


def there(root: Path) -> bool:
    """Whether the version in ``root`` has all its data."""
    name = _of(root)
    return name is None or (_shelf() / name).is_dir()


def content_id(root: Path) -> str:
    total = hashlib.sha256()
    for name, file in sorted((file.relative_to(root).as_posix(), file) for file in root.rglob("*") if file.is_file()):
        total.update(f"{name}\0{hashlib.sha256(file.read_bytes()).hexdigest()}\n".encode())
    return total.hexdigest()[:32]


def pack(source: Path, release: Path) -> Path:
    """For publish-release.ps1: puts the data into the release and tells it their name."""
    target = release / PACKED
    with zipfile.ZipFile(target, "w", zipfile.ZIP_DEFLATED) as archive:
        for file in sorted(source.rglob("*")):
            if file.is_file():
                archive.write(file, file.relative_to(source).as_posix())
    (release / "src" / "bis_telemetry" / MANIFEST).write_text(json.dumps({"id": content_id(source)}), encoding="utf-8")
    return target


def bring(release: Path) -> None:
    """Unpacks the data of an unpacked release to their lasting place."""
    from .upgrade import unpack

    if there(release):
        return
    name = _of(release)
    target, content = _shelf() / name, _shelf() / f"{name}.new"
    try:
        shutil.rmtree(content, ignore_errors=True)
        content.mkdir(parents=True)
        unpack(release / PACKED, content)
        if content_id(content) != name:
            raise RuntimeError(worded("install.incomplete"))
        content.rename(target)
    except (FileNotFoundError, zipfile.BadZipFile) as error:
        raise RuntimeError(worded("install.incomplete")) from error
    finally:
        shutil.rmtree(content, ignore_errors=True)


def clean_up() -> None:
    """Keeps what the stored versions need."""
    needed = {wanted(), *(_of(version) for version in (place.home() / "versions").glob("*"))}
    for item in _shelf().glob("*") if _shelf().is_dir() else ():
        if item.name.partition(".")[0] in needed:
            continue
        if item.is_dir():
            shutil.rmtree(item, ignore_errors=True)
        else:
            item.unlink(missing_ok=True)
