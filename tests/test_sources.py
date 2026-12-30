import json
import time
from pathlib import Path

from bis_telemetry.model import ConsistVehicle, TelemetrySnapshot, TrainTelemetry, Vec3
from bis_telemetry.sources import (
    FileSource,
    MockSource,
    fallback_consist,
    merge_live_snapshot,
    sanitize_ue4ss_snapshot,
)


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
    assert any("zastaralý" in note for note in snapshot.notes)


def test_sanitize_ue4ss_drops_userdata_and_origin_map() -> None:
    snapshot = TelemetrySnapshot(
        schema="bis.telemetry.v1",
        source="ue4ss",
        timestamp_ms=1,
        connected=True,
        train=TrainTelemetry(
            class_name="BP_Train_Master_TM_NewOVRDRW_V2_C",
            station_id="FNameUserdata: 00000126237C2028",
            route_code="FString: 00000126237C0328",
            world_position=Vec3(x=0.00066, y=7.61, z=-22.0),
        ),
    )
    cleaned = sanitize_ue4ss_snapshot(snapshot)
    assert cleaned.train.station_id is None
    assert cleaned.train.route_code is None
    assert cleaned.train.map_lon is None
    assert cleaned.train.map_lat is None


def test_merge_live_fills_consist_and_map() -> None:
    ue4ss = TelemetrySnapshot(
        schema="bis.telemetry.v1",
        source="ue4ss",
        timestamp_ms=1,
        connected=True,
        train=TrainTelemetry(
            class_name="BP_Train_Master_TM_NewOVRDRW_V2_C",
            possessed=True,
            wagon_count=4,
            world_position=Vec3(x=0.0, y=7.6, z=-22.0),
        ),
    )
    live = TelemetrySnapshot(
        schema="bis.telemetry.v1",
        source="live",
        timestamp_ms=2,
        connected=True,
        train=TrainTelemetry(
            class_name="BP_Train_Master_TM_NewOVRDRW_V2_C",
            possessed=True,
            wagon_count=4,
            world_position=Vec3(x=-305423.79, y=874101.37, z=9653.53),
            map_lon=14.515196,
            map_lat=50.073245,
        ),
        consist=[
            ConsistVehicle(
                name="cab-1",
                role="cab",
                train_type="Ečs",
                possessed=True,
                world_position=Vec3(x=-305423.79, y=874101.37, z=9653.53),
            ),
            ConsistVehicle(name="wagon-2", role="wagon", train_type="Ečs"),
            ConsistVehicle(name="wagon-3", role="wagon", train_type="Ečs"),
            ConsistVehicle(name="cab-4", role="cab", train_type="Ečs"),
        ],
        trains=[TrainTelemetry(name="cab-1", possessed=True, map_lon=14.515196, map_lat=50.073245)],
    )
    merged = merge_live_snapshot(ue4ss, live)
    assert len(merged.consist) == 4
    assert merged.consist[0].train_type == "Ečs"
    assert merged.train.map_lon == 14.515196
    assert merged.train.map_lat == 50.073245
    assert merged.trains[0].possessed is True
    assert merged.consist[0].map_lon is not None
    assert merged.consist[0].map_lat is not None


def test_fallback_consist_from_wagon_count() -> None:
    snapshot = TelemetrySnapshot(
        schema="bis.telemetry.v1",
        source="ue4ss",
        timestamp_ms=1,
        connected=True,
        train=TrainTelemetry(
            class_name="BP_Train_Master_TM_NewOVRDRW_V2_C",
            name="TM",
            wagon_count=4,
            possessed=True,
        ),
    )
    fallback_consist(snapshot)
    assert [car.role for car in snapshot.consist] == ["cab", "wagon", "wagon", "cab"]
    assert snapshot.consist[0].train_type == "Ečs"


def test_the_horn_gets_from_the_memory_to_the_other_players() -> None:
    """With the mod running, the driver's data come from the mod and from the memory at once."""
    from bis_telemetry.mp import StatePacker, expand_state, extract_local_state

    mod = TelemetrySnapshot("bis.telemetry.v1", "test", 1, True, train=TrainTelemetry(class_name="BP_Train_8171_C", speed_cm_s=900.0))
    live = TelemetrySnapshot("bis.telemetry.v1", "test", 1, True, train=TrainTelemetry(class_name="BP_Train_8171_C", speed_cm_s=1000.0,
                                                                  sound=[0.5, -12.5, 0.0, 1, 2.0]))
    merged = merge_live_snapshot(mod, live)
    assert merged.train.sound == [0.5, -12.5, 0.0, 1, 2.0] and merged.train.speed_cm_s == 1000.0
    sent = expand_state(json.loads(json.dumps(StatePacker().pack(extract_local_state(merged, "p", "P")))))
    assert sent["train"]["sound"][3:] == [1, 2.0]
