import json
import time
from pathlib import Path

from bis_telemetry.sources import FileSource, MockSource


def test_mock_source_connected() -> None:
    snapshot = MockSource().read()
    assert snapshot.connected is True
    assert snapshot.source == "mock"
    assert snapshot.train.speed is not None


def test_file_source_missing(tmp_path: Path) -> None:
    snapshot = FileSource(tmp_path / "missing.json").read()
    assert snapshot.connected is False
    assert snapshot.notes


def test_file_source_reads_json(tmp_path: Path) -> None:
    path = tmp_path / "telemetry.json"
    path.write_text(
        json.dumps(
            {
                "schema": "bis.telemetry.v1",
                "source": "ue4ss",
                "timestamp_ms": int(time.time() * 1000),
                "connected": True,
                "train": {"speed": 41.0, "station_id": "A"},
            }
        ),
        encoding="utf-8",
    )
    snapshot = FileSource(path).read()
    assert snapshot.connected is True
    assert snapshot.train.speed == 41.0
    assert snapshot.train.station_id == "A"


def test_file_source_marks_stale(tmp_path: Path) -> None:
    path = tmp_path / "telemetry.json"
    path.write_text(
        json.dumps(
            {
                "schema": "bis.telemetry.v1",
                "source": "ue4ss",
                "timestamp_ms": 1,
                "connected": True,
                "train": {"speed": 10},
            }
        ),
        encoding="utf-8",
    )
    snapshot = FileSource(path, stale_after_s=0.1).read()
    assert snapshot.connected is False
    assert any("stale" in note for note in snapshot.notes)
