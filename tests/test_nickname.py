from pathlib import Path

from bis_telemetry.nickname import (
    attach_player_name,
    default_player_name,
    parse_save_nickname,
    read_save_nickname,
)
from bis_telemetry.model import TelemetrySnapshot


def _gvas_name_property(prop: str, value: str) -> bytes:
    def fstring(text: str) -> bytes:
        raw = text.encode("utf-8") + b"\x00"
        return len(raw).to_bytes(4, "little") + raw

    return b"GVAS" + fstring(prop) + fstring("NameProperty") + b"\x00\x00\x00\x00\x00" + (10).to_bytes(4, "little") + b"\x00" + fstring(value)


def test_parse_save_nickname_from_gvas_bytes() -> None:
    data = _gvas_name_property("playerNameS", "Ondra")
    assert parse_save_nickname(data) == "Ondra"


def test_read_save_nickname_prefers_first_sav(tmp_path: Path) -> None:
    (tmp_path / "other.sav").write_bytes(_gvas_name_property("playerNameS", "Jiny"))
    (tmp_path / "first.sav").write_bytes(_gvas_name_property("playerNameS", "Ondra"))
    assert read_save_nickname(tmp_path) == "Ondra"


def test_attach_player_name_uses_save(tmp_path: Path, monkeypatch) -> None:
    (tmp_path / "first.sav").write_bytes(_gvas_name_property("playerNameS", "Ondra"))
    monkeypatch.setenv("BIS_SAVE_DIR", str(tmp_path))
    snapshot = TelemetrySnapshot(schema="bis.telemetry.v1", source="file", timestamp_ms=1, connected=False)
    attach_player_name(snapshot)
    assert snapshot.player_name == "Ondra"
    snapshot.player_name = "LiveNick"
    attach_player_name(snapshot)
    assert snapshot.player_name == "LiveNick"


def test_default_player_name_uses_save(tmp_path: Path, monkeypatch) -> None:
    (tmp_path / "first.sav").write_bytes(_gvas_name_property("playerNameS", "Ondra"))
    monkeypatch.setenv("BIS_SAVE_DIR", str(tmp_path))
    assert default_player_name("") == "Ondra"
    assert default_player_name("strojvedouci") == "Ondra"
    assert default_player_name("vlastni") == "vlastni"


def test_real_save_nickname_if_present() -> None:
    save = Path.home() / "AppData" / "Local" / "BackInService" / "Saved" / "SaveGames" / "first.sav"
    if not save.is_file():
        return
    nickname = parse_save_nickname(save.read_bytes())
    assert nickname
