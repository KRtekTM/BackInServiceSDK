import json
import time
from pathlib import Path

from bis_telemetry.mapdata import lonlat_to_world, world_on_game_track, world_to_lonlat
from bis_telemetry.mock import mock_snapshot
from bis_telemetry.model import TelemetrySnapshot, TrainTelemetry, Vec3
from bis_telemetry.mp import (
    MpClient,
    MpRelay,
    MpSession,
    demo_peer_state,
    extract_local_state,
    write_remote_file,
)
from bis_telemetry.server import TelemetryStore, serve


def test_lonlat_roundtrip() -> None:
    mapped = world_to_lonlat(-365789.6271576178, 806679.7047821776)
    assert mapped is not None
    world = lonlat_to_world(mapped[0], mapped[1])
    assert world is not None
    assert abs(world[0] - (-365789.6271576178)) < 2.0
    assert abs(world[1] - 806679.7047821776) < 2.0


def test_extract_local_state_has_consist_and_spline() -> None:
    snapshot = mock_snapshot(now=1_700_000_000.0)
    state = extract_local_state(snapshot, "player-a", "A")
    assert state["schema"] == "bis.mp.v1"
    assert state["train"]["consist_id"] == "0000"
    assert state["train"]["spline_name"] == "MOCK_SPLINE"
    assert state["train"]["map_lon"] is not None
    assert state["train"]["world_position"]["x"] is not None


def test_extract_local_state_ignores_origin_world_position() -> None:
    snapshot = TelemetrySnapshot(
        schema="bis.telemetry.v1",
        source="ue4ss",
        timestamp_ms=1,
        connected=True,
        train=TrainTelemetry(
            name="cab",
            world_position=Vec3(x=0.00066, y=7.61, z=-22.0),
        ),
    )
    state = extract_local_state(snapshot, "player-a", "A")
    assert state["train"]["map_lon"] is None
    assert state["train"]["map_lat"] is None
    demo = demo_peer_state(state, now=1.0)
    assert demo["train"]["map_lon"] is None
    assert demo["train"]["map_lat"] is None


def test_demo_peer_stays_on_track() -> None:
    snapshot = mock_snapshot(now=1_700_000_000.0)
    state = extract_local_state(snapshot, "player-a", "A")
    demo = demo_peer_state(state, now=1.0)
    local_lon = state["train"]["map_lon"]
    local_lat = state["train"]["map_lat"]
    demo_lon = demo["train"]["map_lon"]
    demo_lat = demo["train"]["map_lat"]
    assert demo_lon is not None and demo_lat is not None
    assert abs(demo_lon - local_lon) < 0.0025
    assert abs(demo_lat - local_lat) < 0.0025
    placed = world_on_game_track("RouteSpline_7", local_lon, local_lat, 4500.0)
    assert placed is not None
    assert demo["train"]["world_position"]["x"] is not None
    local_world = lonlat_to_world(local_lon, local_lat)
    demo_world = lonlat_to_world(demo_lon, demo_lat)
    assert local_world is not None and demo_world is not None
    shift = ((demo_world[0] - local_world[0]) ** 2 + (demo_world[1] - local_world[1]) ** 2) ** 0.5
    assert 1000.0 < shift < 20000.0


def test_demo_peer_uses_live_spline_sampler() -> None:
    snapshot = mock_snapshot(now=1_700_000_000.0)
    state = extract_local_state(snapshot, "player-a", "A")
    state["train"]["spline_name"] = "RouteSpline_3"
    state["train"]["wheel_distance_front"] = 12000.0
    state["train"]["spline_length_front"] = 28000.0

    def track_world(name: str | None, distance: float | None):
        assert name == "RouteSpline_3"
        assert distance == 16500.0
        return {"x": -305000.0, "y": 874000.0, "z": 9650.0}

    demo = demo_peer_state(state, now=1.0, track_world=track_world)
    assert demo["train"]["world_position"]["x"] == -305000.0
    assert demo["train"]["world_position"]["y"] == 874000.0
    assert demo["train"]["wheel_distance_front"] == 16500.0
    mapped = world_to_lonlat(-305000.0, 874000.0)
    assert mapped is not None
    assert abs(demo["train"]["map_lon"] - mapped[0]) < 1e-9
    assert abs(demo["train"]["map_lat"] - mapped[1]) < 1e-9


def test_relay_broadcasts_between_two_clients() -> None:
    relay = MpRelay("127.0.0.1", 0)
    relay.start()
    first = MpClient("127.0.0.1", relay.port, "aaa", "prvni")
    second = MpClient("127.0.0.1", relay.port, "bbb", "druhy")
    first.start()
    second.start()
    try:
        deadline = time.time() + 3
        while time.time() < deadline and not (first.connected and second.connected):
            time.sleep(0.05)
        assert first.connected and second.connected
        state = extract_local_state(mock_snapshot(now=1_700_000_000.0), "aaa", "prvni")
        first.publish(state)
        deadline = time.time() + 3
        peers = {}
        while time.time() < deadline:
            peers = second.peers()
            if "aaa" in peers:
                break
            time.sleep(0.05)
        assert "aaa" in peers
        assert peers["aaa"]["train"]["evc"] == "0000"
        assert "bbb" not in first.peers()
        roster = relay.roster()
        names = {item["name"] for item in roster}
        assert names == {"prvni", "druhy"}
        assert all(item["player_id"] for item in roster)
        assert any(item["has_state"] and item["name"] == "prvni" for item in roster)
    finally:
        first.stop()
        second.stop()
        relay.stop()


def test_mp_http_and_remote_file(tmp_path: Path, monkeypatch) -> None:
    monkeypatch.setenv("BIS_TELEMETRY_HOME", str(tmp_path))
    session = MpSession(lambda: mock_snapshot(now=1_700_000_000.0), name="solo", demo=True, remote_path=tmp_path / "mp_remote.json")
    session.start()
    store = TelemetryStore(session.latest)
    store.start()
    httpd = serve(store, "127.0.0.1", 0, mp_reader=session.mp_payload)
    host, port = httpd.server_address[:2]
    try:
        time.sleep(0.15)
        import urllib.request

        with urllib.request.urlopen(f"http://{host}:{port}/mp", timeout=2) as response:
            payload = json.loads(response.read().decode("utf-8"))
        assert payload["schema"] == "bis.mp.v1"
        assert payload["peers"]
        assert payload["peers"][0]["player_id"] == "demo-peer"
        assert payload["players"]
        assert payload["players"][0]["demo"] is True
        assert payload["players"][0]["name"] == "Demo strojvedoucí"
        remote = json.loads((tmp_path / "mp_remote.json").read_text(encoding="utf-8"))
        assert remote["peers"][0]["name"] == "Demo strojvedoucí"
        write_remote_file({"ok": True}, tmp_path / "other.json")
        assert (tmp_path / "other.json").exists()
    finally:
        session.stop()
        store.stop()
        httpd.shutdown()
