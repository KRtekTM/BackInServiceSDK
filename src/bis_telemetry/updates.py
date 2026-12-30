"""Is there a newer SDK than this one on GitHub."""

from __future__ import annotations

import http.client
import json
import re
import ssl
import sys
import urllib.request
from dataclasses import dataclass
from typing import Any

from . import __version__

WEBSITE_URL = "https://krtektm.github.io/BackInServiceSDK/"
LATEST_RELEASE_URL = "https://api.github.com/repos/KRtekTM/BackInServiceSDK/releases/latest"
PACKAGE_URL = "https://github.com/KRtekTM/BackInServiceSDK/releases/download/"
MAX_PACKAGE_BYTES = 1_000_000_000


@dataclass(frozen=True)
class Release:
    """A published version. Without a package that can be verified ``url`` is empty."""

    version: str
    url: str = ""
    sha256: str = ""
    size: int = 0


def parse_version(text: object) -> tuple[int, ...] | None:
    """Reads {game build}.{SDK version}, with or without the "v" of a release tag."""
    if not isinstance(text, str) or not re.fullmatch(r"v?[0-9]{1,10}(\.[0-9]{1,10}){3}", text):
        return None
    return tuple(int(part) for part in text.removeprefix("v").split("."))


def version_of(text: object) -> str | None:
    """The version another player sends, or nothing when it is not one."""
    return text.removeprefix("v") if parse_version(text) else None  # type: ignore[union-attr]


# What the launcher found out, for the corner of the game.
_news: dict[str, Any] = {}


def tell_game(*, version: str | None, scripts: str | None) -> None:
    """``version`` is a newer SDK, ``scripts`` "old" or "restart" when new ones wait for it."""
    global _news
    _news = {key: value for key, value in (("version", version), ("scripts", scripts)) if value}


def game_news() -> dict[str, Any]:
    return _news


# What the menu of the game shows about the SDK itself, see sdk_menu.py.
_menu: dict[str, Any] | None = None


def tell_menu(state: dict[str, Any] | None) -> None:
    global _menu
    _menu = state


def menu_state() -> dict[str, Any] | None:
    return _menu


def tls_context() -> ssl.SSLContext:
    """Full verification, but only against the trusted roots of Windows.

    The default context adds the intermediate certificates Windows has cached.
    An expired one there, such as the ISRG Root X2 from before September 2025,
    wins over the valid one sent by GitHub and the connection is refused.
    """
    if sys.platform != "win32":
        return ssl.create_default_context()
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    context.set_default_verify_paths()
    for certificate, encoding, trust in ssl.enum_certificates("ROOT"):
        if encoding == "x509_asn" and (trust is True or ssl.Purpose.SERVER_AUTH.oid in trust):
            try:
                context.load_verify_locations(cadata=certificate)
            except ssl.SSLError:  # one unreadable root must not spoil the others
                continue
    return context


def _package(release: dict[str, Any], version: str) -> Release:
    name = f"BackInServiceSDK-{version}.zip"
    for asset in release.get("assets") or []:
        if not isinstance(asset, dict) or asset.get("name") != name:
            continue
        url, digest, size = asset.get("browser_download_url"), asset.get("digest"), asset.get("size")
        if (isinstance(url, str) and url.startswith(PACKAGE_URL) and type(size) is int and 0 < size <= MAX_PACKAGE_BYTES
                and isinstance(digest, str) and re.fullmatch(r"sha256:[0-9a-f]{64}", digest)):
            return Release(version, url, digest.removeprefix("sha256:"), size)
    return Release(version)


def find_newer_release(current: str = __version__, *, timeout: float = 6.0) -> Release | None:
    """The latest release if it is newer; None also when GitHub gives no answer."""
    request = urllib.request.Request(
        LATEST_RELEASE_URL,
        headers={"User-Agent": "BackInServiceSDK", "Accept": "application/vnd.github+json"},
    )
    try:
        with urllib.request.urlopen(request, timeout=timeout, context=tls_context()) as response:
            release = json.load(response)
    except (OSError, ValueError, http.client.HTTPException):
        return None
    latest = parse_version(release.get("tag_name")) if isinstance(release, dict) else None
    installed = parse_version(current)
    if latest is None or installed is None or latest <= installed:
        return None
    return _package(release, ".".join(map(str, latest)))
