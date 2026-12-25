import json

from bis_telemetry.cli import main


def test_dump_mock(capsys) -> None:
    assert main(["--source", "mock", "dump"]) == 0
    payload = json.loads(capsys.readouterr().out)
    assert payload["source"] == "mock"
    assert payload["connected"] is True
    assert payload["player_name"] == "Mock"


def test_paths(capsys) -> None:
    assert main(["paths"]) == 0
    out = capsys.readouterr().out
    assert "telemetry pipe:" in out
