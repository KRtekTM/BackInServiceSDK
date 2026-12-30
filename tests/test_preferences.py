import json

from bis_telemetry.preferences import (
    first_view,
    launcher_settings_path,
    load_launcher_settings,
    save_launcher_settings,
)


def test_launcher_settings_roundtrip_in_user_home(tmp_path, monkeypatch) -> None:
    user_home = tmp_path / "user-data"
    monkeypatch.setenv("BIS_TELEMETRY_HOME", str(user_home))
    settings = {
        "telemetry_enabled": True,
        "ghost_enabled": False,
        "demo_enabled": True,
        "source": "ue4ss",
        "player_name": "Ondra",
        "http_port": "27120",
        "relay_bind_host": "192.168.1.10",
        "relay_port": "27110",
        "client_host": "10.0.0.42",
        "client_port": "27200",
        "mp_connected": True,
    }

    saved_path = save_launcher_settings(settings)

    assert saved_path == user_home / "launcher-settings.json"
    assert saved_path.is_file()
    assert load_launcher_settings() == {
        key: value for key, value in settings.items() if key != "mp_connected"
    }
    document = json.loads(saved_path.read_text(encoding="utf-8"))
    assert document["version"] == 1
    assert "mp_connected" not in document["settings"]


def test_first_view_hides_nothing_that_somebody_uses(tmp_path, monkeypatch) -> None:
    monkeypatch.setenv("BIS_TELEMETRY_HOME", str(tmp_path))
    assert first_view({}) == "simple"
    untouched = {"client_host": "127.0.0.1", "ars_limits_enabled": True, "player_name": "Karel", "telemetry_enabled": False}
    assert first_view(untouched) == "simple"
    for changed in ({"client_host": "10.0.0.42"}, {"train_collisions_enabled": True}, {"room_name": "Naše"}, {"http_port": "27120"}):
        assert first_view({**untouched, **changed}) == "expert"
    (tmp_path / "mp_player_id_Karel.txt").write_text("x", encoding="utf-8")
    assert first_view(untouched) == "expert", "a client has already been connected"


def test_launcher_settings_ignore_corrupt_or_invalid_values(tmp_path, monkeypatch) -> None:
    monkeypatch.setenv("BIS_TELEMETRY_HOME", str(tmp_path))
    path = launcher_settings_path()
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("not-json", encoding="utf-8")
    assert load_launcher_settings() == {}

    path.write_text(
        json.dumps(
            {
                "version": 1,
                "settings": {
                    "client_host": 123,
                    "client_port": "27200",
                    "source": "unsupported",
                    "demo_enabled": "true",
                    "player_name": "Saved",
                },
            }
        ),
        encoding="utf-8",
    )
    assert load_launcher_settings() == {"client_port": "27200", "player_name": "Saved"}
