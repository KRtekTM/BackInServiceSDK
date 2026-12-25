from bis_telemetry.mock import mock_snapshot
from bis_telemetry.model import TelemetrySnapshot


def test_roundtrip_from_mock() -> None:
    original = mock_snapshot(now=1_700_000_000.0)
    original.consist[0].map_lon = 14.515196
    original.consist[0].map_lat = 50.073245
    restored = TelemetrySnapshot.from_dict(original.to_dict())
    assert restored.schema == "bis.telemetry.v1"
    assert restored.source == "mock"
    assert restored.connected is True
    assert restored.train.speed == original.train.speed
    assert restored.train.wagon_count == 4
    assert restored.consist[0].train_type == "81-71"
    assert restored.consist[0].role == "cab"
    assert restored.consist[0].possessed is True
    assert restored.consist[0].map_lon == original.consist[0].map_lon
    assert restored.consist[0].map_lat == original.consist[0].map_lat
    assert restored.timetable.station_name == original.timetable.station_name
    assert restored.clock.metro_open is True
    assert restored.train.sequence_number == "42"
    assert restored.train.consist_id == "0000"
    assert restored.train.spline_name == "MOCK_SPLINE"
    assert restored.train.passengers == 12
    assert restored.train.position.x == 1000.0
    assert restored.train.map_lon == original.train.map_lon
    assert restored.train.map_lat == original.train.map_lat
    assert restored.player_name == "Mock"


def test_from_dict_coerces_strings() -> None:
    snapshot = TelemetrySnapshot.from_dict(
        {
            "schema": "bis.telemetry.v1",
            "source": "file",
            "timestamp_ms": "42",
            "connected": "true",
            "train": {"speed": "12.5", "door_open": "1", "wagon_count": "4"},
            "timetable": {"arrivals": {"A": 1}},
            "clock": {"metro_open": "false"},
        }
    )
    assert snapshot.timestamp_ms == 42
    assert snapshot.connected is True
    assert snapshot.train.speed == 12.5
    assert snapshot.train.door_open is True
    assert snapshot.train.wagon_count == 4
    assert snapshot.timetable.arrivals == {"A": "1"}
    assert snapshot.clock.metro_open is False
