"""Is there a newer SDK than this one on GitHub."""

from __future__ import annotations

import http.client
import json
import re
import ssl
import sys
import urllib.request

from . import __version__

WEBSITE_URL = "https://krtektm.github.io/BackInServiceSDK/"
LATEST_RELEASE_URL = "https://api.github.com/repos/KRtekTM/BackInServiceSDK/releases/latest"


def parse_version(text: object) -> tuple[int, ...] | None:
    """Reads {game build}.{SDK version}, with or without the "v" of a release tag."""
    if not isinstance(text, str) or not re.fullmatch(r"v?[0-9]{1,10}(\.[0-9]{1,10}){3}", text):
        return None
    return tuple(int(part) for part in text.removeprefix("v").split("."))


def _tls_context() -> ssl.SSLContext:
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


def find_newer_version(current: str = __version__, *, timeout: float = 6.0) -> str | None:
    """The version of the latest release if it is newer; None also when GitHub gives no answer."""
    request = urllib.request.Request(
        LATEST_RELEASE_URL,
        headers={"User-Agent": "BackInServiceSDK", "Accept": "application/vnd.github+json"},
    )
    try:
        with urllib.request.urlopen(request, timeout=timeout, context=_tls_context()) as response:
            release = json.load(response)
    except (OSError, ValueError, http.client.HTTPException):
        return None
    latest = parse_version(release.get("tag_name")) if isinstance(release, dict) else None
    installed = parse_version(current)
    if latest is None or installed is None or latest <= installed:
        return None
    return ".".join(map(str, latest))
