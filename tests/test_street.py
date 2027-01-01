import re
import struct

import pytest

from bis_telemetry import street

DIR = street.STREET_DIR


def looks() -> dict[str, str]:
    text = (DIR / "materialy.lua").read_text(encoding="utf-8")
    return {name: rest for name, rest in re.findall(r"(?m)^\s*(?:return \{)?\[?\"?(\w+)\"?\]?\s*=\s*(\{day.*)$", text)}


def test_what_the_game_is_told(monkeypatch) -> None:
    monkeypatch.setattr(street, "weak", lambda: True)
    monkeypatch.delenv("BIS_KAPROVA", raising=False)
    monkeypatch.delenv("BIS_KAPROVA_LEHCE", raising=False)
    found = street.street()
    assert found["door"] == street.DOOR and found["weak"] is True and "easy" not in found
    assert found["folder"].endswith("/kaprova/") and found["city"]["seconds"] > 10
    monkeypatch.setenv("BIS_KAPROVA_LEHCE", "0")
    assert street.street()["easy"] is False
    monkeypatch.setenv("BIS_KAPROVA", "0")
    assert street.street() is None


def test_without_files_there_is_no_street(monkeypatch, tmp_path) -> None:
    monkeypatch.delenv("BIS_KAPROVA", raising=False)
    monkeypatch.setattr(street, "STREET_DIR", tmp_path)
    assert street.street() is None


def test_every_look_and_picture_exists() -> None:
    known, used = looks(), set()
    for file in DIR.glob("k*.bin"):
        data, at = file.read_bytes(), 0
        while at < len(data):
            size = data[at]
            used.add(data[at + 1:at + 1 + size].decode())
            points, corners = struct.unpack_from("<II", data, at + 1 + size)
            assert 0 < points < 65536 and corners % 3 == 0
            at += 1 + size + 24 + points * 16 + corners * 2
        assert at == len(data), file.name
    assert used and used <= set(known), used - set(known)
    pictures = {path.name for path in (DIR / "pictures").iterdir()}
    for name, line in known.items():
        for day in re.findall(r"\{\"([^\"]*)\",\"([^\"]*)\",\"([^\"]*)\",\"(\w+)\"", line.replace(" ", "")):
            for picture in day[:{"pevny": 3, "sviti": 1}.get(day[3], 0)]:
                assert (picture if "." in picture else picture + ".png") in pictures, (name, picture)
    assert {path.name for path in (DIR / "pictures-lehce").iterdir()} <= pictures


@pytest.mark.parametrize("word", ["portals.org", "Portals"])
def test_no_name_of_somebody_else(word) -> None:
    assert not any(word in path.read_text(encoding="utf-8") for path in DIR.glob("*.lua"))
