import io
import json
import ssl
import urllib.error

import pytest

from bis_telemetry import __version__
from bis_telemetry.updates import LATEST_RELEASE_URL, Release, find_newer_release, parse_version, tls_context


def _answer(monkeypatch, body: bytes) -> list:
    requests = []

    def urlopen(request, timeout, context):
        assert context.verify_mode == ssl.CERT_REQUIRED and context.check_hostname
        requests.append((request.full_url, timeout))
        return io.BytesIO(body)

    monkeypatch.setattr("urllib.request.urlopen", urlopen)
    return requests


def test_cached_intermediate_certificates_are_not_trusted(monkeypatch) -> None:
    stores = []
    monkeypatch.setattr("bis_telemetry.updates.sys.platform", "win32")
    monkeypatch.setattr(ssl, "enum_certificates", lambda store: stores.append(store) or [], raising=False)
    tls_context()
    assert stores == ["ROOT"]


def test_own_version_and_release_tag_are_readable() -> None:
    assert parse_version(__version__) == parse_version(f"v{__version__}") is not None
    for wrong in (None, 5, "", "latest", "0.2.56", "v25714832.0.2", "v25714832.0.2.56-beta"):
        assert parse_version(wrong) is None


@pytest.mark.parametrize(
    ("tag", "newer"),
    [
        ("v25714832.0.2.62", "25714832.0.2.62"),
        ("v25714832.0.2.100", "25714832.0.2.100"),
        ("v25714832.0.3.0", "25714832.0.3.0"),
        ("v25800000.0.2.56", "25800000.0.2.56"),
        ("v25714832.0.2.56", None),
        ("v25714832.0.2.9", None),
        ("something", None),
        (None, None),
    ],
)
def test_only_a_higher_version_is_newer(monkeypatch, tag, newer) -> None:
    requests = _answer(monkeypatch, json.dumps({"tag_name": tag}).encode())
    assert find_newer_release("25714832.0.2.56", timeout=3) == (newer and Release(newer))
    assert requests == [(LATEST_RELEASE_URL, 3)]


@pytest.mark.parametrize("body", [b"", b"<html>login</html>", b"\xff\xfe\x00", b"[]", b"null", b"{}"])
def test_strange_answers_are_ignored(monkeypatch, body) -> None:
    _answer(monkeypatch, body)
    assert find_newer_release() is None


@pytest.mark.parametrize(
    "error",
    [
        urllib.error.URLError("offline"),
        TimeoutError("slow"),
        urllib.error.HTTPError(LATEST_RELEASE_URL, 403, "rate limit", {}, None),
    ],
)
def test_no_answer_is_not_an_error(monkeypatch, error) -> None:
    def urlopen(*_args, **_kwargs):
        raise error

    monkeypatch.setattr("urllib.request.urlopen", urlopen)
    assert find_newer_release() is None


def test_a_package_is_offered_only_when_it_can_be_verified(monkeypatch) -> None:
    good = {"name": "BackInServiceSDK-25714832.0.3.0.zip", "size": 9, "digest": "sha256:" + "a" * 64,
            "browser_download_url": "https://github.com/KRtekTM/BackInServiceSDK/releases/download/v25714832.0.3.0/x.zip"}
    for change, found in (({}, True), ({"digest": None}, False), ({"digest": "md5:1"}, False), ({"size": 10**12}, False),
                          ({"browser_download_url": "https://example.com/x.zip"}, False), ({"name": "source.zip"}, False)):
        _answer(monkeypatch, json.dumps({"tag_name": "v25714832.0.3.0", "assets": [good | change]}).encode())
        release = find_newer_release("25714832.0.2.56")
        assert release.version == "25714832.0.3.0" and bool(release.url) is found, change
