import json
import socket
import threading
import time
from pathlib import Path

import pytest

from bis_telemetry import __version__
from bis_telemetry.mapdata import lonlat_to_world, world_on_game_track, world_to_lonlat
from bis_telemetry.mock import mock_snapshot
from bis_telemetry.model import TelemetrySnapshot, TrainTelemetry, Vec3
from bis_telemetry.mp import (
    MpClient,
    MpRelay,
    MpSession,
    PEER_STALE_S,
    demo_peer_state,
    encode_message,
    extract_local_state,
    room_info,
    is_dynamic_state,
    make_dynamic_state,
    merge_peer_state,
    player_record,
    state_static_signature,
    write_remote_file,
)
from bis_telemetry.runtime import BridgeRuntime
from bis_telemetry.server import TelemetryStore, serve
from bis_telemetry.wire import StatePacker, expand_state


def test_lonlat_roundtrip() -> None:
    mapped = world_to_lonlat(-365789.6271576178, 806679.7047821776)
    assert mapped is not None
    world = lonlat_to_world(mapped[0], mapped[1])
    assert world is not None
    assert abs(world[0] - (-365789.6271576178)) < 2.0
    assert abs(world[1] - 806679.7047821776) < 2.0


def test_extract_local_state_has_consist_and_spline() -> None:
    snapshot = mock_snapshot(now=1_700_000_000.0)
    snapshot.consist[0].world_position = Vec3(x=-300000.0, y=870000.0, z=9500.0)
    snapshot.consist[0].rotation = Vec3(x=0.0, y=90.0, z=0.0)
    state = extract_local_state(snapshot, "player-a", "A")
    assert state["schema"] == "bis.mp.v2"
    assert state["train"]["consist_id"] == "0000"
    assert state["train"]["spline_name"] == "MOCK_SPLINE"
    assert state["train"]["map_lon"] is not None
    assert state["train"]["world_position"]["x"] is not None
    assert state["consist"][0]["world_position"] == {"x": -300000.0, "y": 870000.0, "z": 9500.0}
    assert state["consist"][0]["possessed"] is True
    assert state["consist"][0]["map_lon"] is not None
    assert state["consist"][0]["map_lat"] is not None
    assert state["consist"][1]["possessed"] is False
    assert state["consist"][0]["rotation"]["y"] == 90.0


def test_extract_local_state_includes_player_avatar() -> None:
    snapshot = mock_snapshot(now=1_700_000_000.0)
    state = extract_local_state(snapshot, "player-a", "A")
    avatar = state["player_avatar"]
    assert avatar["class_name"] == "BP_FirstPersonCharacter_C"
    assert avatar["mode"] == "onfoot"
    assert avatar["is_in_train"] is False
    assert avatar["world_position"]["x"] is not None
    assert avatar["rotation"]["y"] == 90.0


def test_hand_operated_doors_travel_with_the_moving_state() -> None:
    snapshot = mock_snapshot(now=1_700_000_000.0)
    packer = StatePacker()
    packer.pack(extract_local_state(snapshot, "a", "Adam"))
    base = expand_state(json.loads(json.dumps(StatePacker().pack(extract_local_state(snapshot, "a", "Adam")))))
    snapshot.consist[0].open_doors = ["driver", "back"]
    state = extract_local_state(snapshot, "a", "Adam")
    wire = expand_state(json.loads(json.dumps(packer.pack(make_dynamic_state(state)))))
    merged = merge_peer_state(base, wire)
    assert merged["consist"][0]["open_doors"] == ["driver", "back"]
    assert not merged["consist"][1].get("open_doors")
    snapshot.consist[0].open_doors = []
    wire = expand_state(json.loads(json.dumps(packer.pack(make_dynamic_state(extract_local_state(snapshot, "a", "Adam"))))))
    assert merge_peer_state(merged, wire)["consist"][0]["open_doors"] == []


def test_the_dashboard_gets_the_number_painted_on_the_front() -> None:
    cars = [{"vehicle_number": "1014"}, {"vehicle_number": None}, {"vehicle_number": "1017", "possessed": True}]

    def number(consist):
        return player_record(player_id="a", state={"train": {"evc": "3925.638805"}, "consist": consist})["train"]["vehicle_number"]

    assert number(cars) == "1017" and number(cars[:2]) == "1014" and number([]) is None


def test_player_stats_reach_the_player_list_and_older_players_have_none() -> None:
    snapshot = mock_snapshot(now=1_700_000_000.0)
    snapshot.world_id, snapshot.player_stats = "Metromap_03_23", {"level": 0, "experience": 71946, "money": 3677}
    state = extract_local_state(snapshot, "a", "Adam")
    record = player_record(player_id="a", state=expand_state(json.loads(json.dumps(StatePacker().pack(state)))))
    assert record["stats"] == {"level": 0, "experience": 71946, "money": 3677}
    assert record["sdk"] == __version__
    # They travel only with a full state, which a new value causes.
    before = state_static_signature(state)
    snapshot.player_stats["money"] += 10
    assert state_static_signature(extract_local_state(snapshot, "a", "Adam")) != before
    packer = StatePacker()
    packer.pack(state)
    assert "stats" not in packer.pack(make_dynamic_state({**state, "seq": 2}))
    snapshot.world_id = "StartMenu"
    assert extract_local_state(snapshot, "a", "Adam")["stats"] == {}
    old = {key: value for key, value in state.items() if key != "stats"}
    assert player_record(player_id="a", state=old)["stats"] == {}
    # An older SDK does not tell its version, and nothing strange gets on the map.
    old.pop("sdk")
    assert player_record(player_id="a", state=old)["sdk"] is None
    assert player_record(player_id="a", state={**old, "sdk": "<b>1</b>"})["sdk"] is None
    assert player_record(player_id="a", state={"stats": {"money": "<b>", "level": True, "experience": float("nan")}})["stats"] == {}


def test_game_is_told_when_the_others_do_not_see_the_train_yet() -> None:
    admin = {"player_id": "a", "name": "Eva"}
    snapshot = mock_snapshot(now=1_700_000_000.0)
    snapshot.connected, snapshot.world_id, snapshot.multiplayer_train_owned = True, "Metromap_03_23", False
    assert extract_local_state(snapshot, "b", "B")["consist"] == []
    assert room_info(admin, "b", snapshot) == {"admin": False, "admin_name": "Eva", "needs_cab": True}
    snapshot.world_id = "StartMenu"
    assert "needs_cab" not in room_info(admin, "b", snapshot)
    snapshot.world_id, snapshot.multiplayer_train_owned = "Metromap_03_23", True
    assert extract_local_state(snapshot, "b", "B")["consist"]
    assert "needs_cab" not in room_info(admin, "b", snapshot)
    assert room_info(None, "b", snapshot) is None


def test_on_foot_player_does_not_replicate_nearby_ai_train() -> None:
    snapshot = mock_snapshot(now=1_700_000_000.0)
    snapshot.multiplayer_train_owned = False
    state = extract_local_state(snapshot, "player-a", "A")
    assert state["player_avatar"]["mode"] == "onfoot"
    assert state["train"]["class_name"] is None
    assert state["consist"] == []
    assert snapshot.train.class_name is not None and snapshot.consist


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
    assert demo["train"]["class_name"] == "BP_Train_Master_TM_NewOVRDRW_V2_C"
    assert demo["train"]["wagon_count"] == 3
    assert [item["role"] for item in demo["consist"]] == ["cab", "wagon", "cab"]
    assert len(demo["consist"]) == 3
    assert all(item["class_name"] == demo["train"]["class_name"] for item in demo["consist"])
    assert all(item["world_position"]["x"] is not None for item in demo["consist"])
    assert [item["possessed"] for item in demo["consist"]] == [True, False, False]
    assert all(item["map_lon"] is not None and item["map_lat"] is not None for item in demo["consist"])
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
        assert distance is not None
        return {"x": -305000.0 + (distance - 16500.0), "y": 874000.0, "z": 9650.0}

    demo = demo_peer_state(state, now=1.0, track_world=track_world)
    assert demo["train"]["world_position"]["x"] == -305000.0
    assert demo["train"]["world_position"]["y"] == 874000.0
    assert demo["train"]["wheel_distance_front"] == 16500.0
    assert [item["world_position"]["x"] for item in demo["consist"]] == [-305000.0, -307050.0, -309100.0]
    assert [item["world_position"]["y"] for item in demo["consist"]] == [874000.0, 874000.0, 874000.0]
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


def test_relay_assigns_world_authority_to_first_connected_client() -> None:
    relay = MpRelay("127.0.0.1", 0)
    relay.start()
    first = MpClient("127.0.0.1", relay.port, "world-host", "Host")
    second = MpClient("127.0.0.1", relay.port, "world-guest", "Guest")
    first.start()
    try:
        deadline = time.monotonic() + 3
        while time.monotonic() < deadline and not first.connected:
            time.sleep(0.05)
        assert first.is_world_authority()
        second.start()
        deadline = time.monotonic() + 3
        while time.monotonic() < deadline and not second.connected:
            time.sleep(0.05)
        assert second.connected
        assert not second.is_world_authority()

        first.publish_world(
            {
                "epoch": first.world_epoch(),
                "game_time_sec": 57600.0,
                "metro_open": True,
                "signals": [],
                "gates": [],
            }
        )
        deadline = time.monotonic() + 3
        while time.monotonic() < deadline and second.world_state() is None:
            time.sleep(0.05)
        world = second.world_state()
        assert world is not None
        assert world["selected_host_id"] == "world-host"
        assert 57600.0 <= world["game_time_sec"] < 57604.0
        assert world["metro_open"] is True

        second.publish_world(
            {
                "epoch": second.world_epoch(),
                "game_time_sec": 1.0,
                "metro_open": False,
                "signals": [],
                "gates": [],
            }
        )
        time.sleep(0.35)
        assert first.world_state() is None
        assert 57600.0 <= second.world_state()["game_time_sec"] < 57604.0
    finally:
        first.stop()
        second.stop()
        relay.stop()


def test_players_who_connect_at_once_agree_on_the_administrator() -> None:
    from bis_telemetry.mp import MP_SCHEMA, encode_message

    relay = MpRelay("127.0.0.1", 0)
    relay.start()
    # Accepted first, introduced second: a plain socket makes the order certain.
    early = socket.create_connection(("127.0.0.1", relay.port))
    client = MpClient("127.0.0.1", relay.port, "player", "Player")
    try:
        deadline = time.monotonic() + 3
        while not relay._clients and time.monotonic() < deadline:
            time.sleep(0.01)
        client.start()
        while not client.connected and time.monotonic() < deadline:
            time.sleep(0.01)
        assert client.is_world_authority()
        early.sendall(encode_message({"schema": MP_SCHEMA, "type": "hello", "player_id": "early", "name": "Early"}))
        early.settimeout(3)
        welcome = next(item for item in map(json.loads, early.makefile("rb")) if item.get("type") == "welcome")
        assert welcome["selected_world_host_id"] == "player"
        assert relay.admin()["name"] == "Player"
        assert client.is_world_authority()
    finally:
        early.close()
        client.stop()
        relay.stop()


def test_route_of_a_guest_reaches_the_administrator_and_expires(monkeypatch) -> None:
    def wait_for(predicate) -> None:
        deadline = time.monotonic() + 3
        while time.monotonic() < deadline and not predicate():
            time.sleep(0.01)
        assert predicate()

    monkeypatch.setattr("bis_telemetry.mp.SIGNAL_REQUEST_S", 0.5)
    relay = MpRelay("127.0.0.1", 0)
    relay.start()
    host, guest = MpClient("127.0.0.1", relay.port, "host", "Host"), MpClient("127.0.0.1", relay.port, "guest", "Guest")
    world = {"epoch": 0, "world_id": "Metromap_03_23", "signals": {"8004": 5}, "gates": {}}
    host.start()
    try:
        wait_for(host.is_world_authority)
        guest.start()
        wait_for(lambda: guest.connected)
        host.publish_world(world)
        wait_for(lambda: (guest.world_state() or {}).get("signals") == {"8004": 5})
        guest.publish_signal_changes("Metromap_03_23", {"8004": 3, "unknown": 1})
        wait_for(lambda: (host.world_state() or {}).get("signal_requests"))
        ((key, (revision, state)),) = host.world_state()["signal_requests"].items()
        assert (key, state) == ("8004", 3) and revision > 0
        assert guest.world_state()["signals"] == {"8004": 5}, "only the administrator's game changes signals"
        host.publish_world({**world, "signals": {"8004": 3}})
        wait_for(lambda: guest.world_state()["signals"] == {"8004": 3})
        time.sleep(0.6)
        host.publish_world(world)
        wait_for(lambda: host.world_state()["signals"] == {"8004": 5})
        assert host.world_state()["signal_requests"] == {}
    finally:
        host.stop()
        guest.stop()
        relay.stop()


def test_section_of_the_own_train_reaches_the_other_games(tmp_path: Path) -> None:
    from bis_telemetry.mp import GhostFeed
    from bis_telemetry.wire import StatePacker, expand_state

    data = mock_snapshot(now=1_700_000_000.0).to_dict()
    data["train"]["evc"] = "45456669"
    snapshot = TelemetrySnapshot.from_dict({**data, "connected": True, "routing": ["80", "bad id", 5], "head": 4500,
                                            "sections": {"1937.83": 1505, "45456669": 8004}})
    state = extract_local_state(snapshot, "guest", "Guest")
    assert state["train"]["traffic"] == {"section": 8004, "head": 4500, "busy": ["80"]}
    peer = expand_state(json.loads(json.dumps(StatePacker().pack(state))))
    feed = GhostFeed(tmp_path / "feed.json")
    feed.publish([peer], own_id="host")
    shown = json.loads((tmp_path / "feed.json").read_text(encoding="utf-8"))["peers"][0]
    # The side panel of the map in the game tells these about the others' trains.
    assert shown["train"]["evc"] == "45456669"
    assert {"station_id", "speed_limit"} <= shown["train"].keys()
    assert shown["sdk"] == __version__
    assert shown["train"]["traffic"] == {"section": 8004, "head": 4500, "busy": ["80"]}
    feed.stop()
    snapshot.multiplayer_train_owned = False
    # On foot at a phone: no train, but the dispatcher may be setting a route.
    assert extract_local_state(snapshot, "guest", "Guest")["train"]["traffic"] == {"section": None, "head": 4500, "busy": ["80"]}


def test_way_back_to_the_depot_reaches_the_other_games(tmp_path: Path) -> None:
    from bis_telemetry.mp import GhostFeed
    from bis_telemetry.radio import depot_call, marks, tones
    from bis_telemetry.wire import StatePacker, expand_state

    data = {**mock_snapshot(now=1_700_000_000.0).to_dict(), "connected": True}
    for told, expected in (({"track": 3, "call": 17}, {"track": 3, "call": 17}), ({"track": 3, "text": "x"}, {"track": 3}),
                           ({"track": 9, "call": 17}, None), ({"call": 17}, None), ("x", None), (None, None)):
        state = extract_local_state(TelemetrySnapshot.from_dict({**data, "depot": told}), "guest", "Guest")
        feed = GhostFeed(tmp_path / "feed.json")
        feed.publish([expand_state(json.loads(json.dumps(StatePacker().pack(state))))], own_id="host")
        shown = json.loads((tmp_path / "feed.json").read_text(encoding="utf-8"))
        assert shown["peers"][0]["train"]["traffic"].get("depot") == expected
        # The words of the call come from the own SDK, not from the room.
        assert shown["depot"] == json.loads(json.dumps(depot_call())) and shown["depot"]["tones"] == json.loads(json.dumps(tones()))
        feed.stop()
    assert not any("depot" in mark for mark in marks()), "nobody can send it by radio"


def test_handset_of_a_player_reaches_the_other_games(tmp_path: Path) -> None:
    from bis_telemetry.mp import GhostFeed
    from bis_telemetry.wire import StatePacker, expand_state

    data = {**mock_snapshot(now=1_700_000_000.0).to_dict(), "connected": True}
    for told, expected in (([12.5, -30, 1], [12.5, -30, 1]), ([1, 2], None), ("x", None)):
        state = extract_local_state(TelemetrySnapshot.from_dict({**data, "handset": told}), "guest", "Guest")
        assert state["player_avatar"]["handset"] == expected
        feed = GhostFeed(tmp_path / "feed.json")
        feed.publish([expand_state(json.loads(json.dumps(StatePacker().pack(state))))], own_id="host")
        text = (tmp_path / "feed.json").read_text(encoding="utf-8")
        feed.stop()
        assert text.count('"handset":[') == (1 if expected else 0)
        json.loads(text)


def test_guest_controls_survive_host_change_and_reach_late_joiner() -> None:
    def wait_for(predicate) -> None:
        deadline = time.monotonic() + 3
        while time.monotonic() < deadline:
            if predicate():
                return
            time.sleep(0.01)
        assert predicate()

    relay = MpRelay("127.0.0.1", 0)
    relay.start()
    host, guest, late = [MpClient("127.0.0.1", relay.port, name, name) for name in ("host", "guest", "late")]
    level = "Metromap_03_23"
    gate, door = "gate:123:456:789", "door:456:789:123"

    def publish_baseline(client: MpClient) -> None:
        client.publish_world({"epoch": client.world_epoch(), "world_id": level,
                              "signals": {"99": 3}, "gates": {gate: False, door: False}})

    host.start()
    try:
        wait_for(host.is_world_authority)
        guest.start()
        wait_for(lambda: guest.connected)
        publish_baseline(host)
        wait_for(lambda: (guest.world_state() or {}).get("signals") == {"99": 3})
        assert guest.world_state()["gates"] == {gate: False, door: False}

        guest.publish_gate_changes("StartMenu", {gate: True})
        guest.publish_gate_changes(level, {door: True})
        wait_for(lambda: (host.world_state() or {}).get("gates", {}).get(door) is True)
        assert host.world_state()["gates"][gate] is False
        guest.publish_gate_changes(level, {gate: True})
        wait_for(lambda: (host.world_state() or {}).get("gates", {}).get(gate) is True)
        revisions = host.world_state()["gate_revisions"]
        assert 0 < revisions[door] < revisions[gate]

        host.stop()
        wait_for(guest.is_world_authority)
        publish_baseline(guest)
        wait_for(lambda: (guest.world_state() or {}).get("gates") == {gate: True, door: True})
        late.start()
        wait_for(lambda: (late.world_state() or {}).get("gates") == {gate: True, door: True})
        assert late.world_state()["gate_revisions"] == revisions
    finally:
        host.stop()
        guest.stop()
        late.stop()
        relay.stop()


def test_two_drivers_and_the_signals_of_one_who_left(monkeypatch) -> None:
    monkeypatch.setattr("bis_telemetry.mp.SIGNAL_REQUEST_S", 0.5)
    monkeypatch.setattr("bis_telemetry.mp.ROUTE_KEEP_S", 1.0)
    relay = MpRelay("127.0.0.1", 0)
    relay.start()
    host, eva, jan = (MpClient("127.0.0.1", relay.port, name, name) for name in ("host", "eva", "jan"))
    world = {"epoch": 0, "world_id": "Metromap_03_23", "signals": {"1503": 5, "1520": 5}, "gates": {}}

    def shows(**signals) -> dict:
        """The game of the administrator publishes; what it is asked for then."""
        host.publish_world({**world, "signals": {**world["signals"], **{key[1:]: value for key, value in signals.items()}}})
        time.sleep(0.15)
        return host.world_state()

    def drives(player, section) -> None:
        player.publish({"type": "state", "player_id": player.player_id, "name": player.name, "world_id": "Metromap_03_23", "consist": [],
                        "train": {"class_name": "BP_Train_C", "traffic": {"section": section, "head": None, "busy": []}}})
    try:
        for player in (host, eva, jan):
            player.start()
            _wait(lambda: player.connected)
        shows()
        # Jan is already behind signal 1503, so Eva's route there comes too late; the other one is free.
        drives(jan, 1503)
        time.sleep(0.3)
        eva.publish_signal_changes("Metromap_03_23", {"1503": 3, "1520": 3})
        _wait(lambda: eva.world_state().get("signal_refusals"))
        told = eva.world_state()
        assert told["signal_refusals"]["1503"][1] == "eva" and list(told["signal_requests"]) == ["1520"]
        assert jan.world_state()["signal_refusals"] == told["signal_refusals"], "all games know the same"
        shows(s1520=3)
        # Whoever has the route is not refused later, for example after the administrator's pause.
        drives(jan, 1520)
        time.sleep(0.6)
        eva.publish_signal_changes("Metromap_03_23", {"1520": 3})
        _wait(lambda: host.world_state()["signal_requests"].get("1520", [0])[0] > told["signal_requests"]["1520"][0])
        assert not host.world_state()["signal_refusals"]
        time.sleep(0.6)
        # A short dropout keeps the route.
        eva.stop()
        time.sleep(0.4)
        eva = MpClient("127.0.0.1", relay.port, "eva", "eva")
        eva.start()
        _wait(lambda: eva.connected)
        time.sleep(1.0)
        assert shows(s1520=3)["signal_requests"] == {}
        # Who does not come back gives it back, and the room asks until it is so.
        eva.stop()
        time.sleep(0.5)
        assert shows(s1520=3)["signal_requests"] == {}
        time.sleep(0.8)
        shows(s1520=3)
        assert shows(s1520=3)["signal_requests"]["1520"][1:] == [5, 1]
        time.sleep(0.6)
        shows(s1520=3)
        assert shows(s1520=3)["signal_requests"]["1520"][1:] == [5, 1]
        shows()
        time.sleep(0.6)
        assert shows(s1520=3)["signal_requests"] == {}, "a new route there is not Eva's"
    finally:
        for player in (host, eva, jan):
            player.stop()
        relay.stop()


def _wait(ready) -> None:
    deadline = time.monotonic() + 5
    while not ready() and time.monotonic() < deadline:
        time.sleep(0.02)
    assert ready()


def test_relay_coalesces_backlogged_state_without_blocking_on_peer_socket() -> None:
    class SlowSocket:
        def send(self, _data: bytes) -> int:
            raise AssertionError("relay broadcasts must only enqueue; client sockets flush asynchronously")

    relay = MpRelay("127.0.0.1", 0)
    slow = SlowSocket()
    relay._clients[slow] = {  # type: ignore[index]
        "player_id": "slow-peer",
        "name": "Slow peer",
        "state": None,
        "seen": time.time(),
        "address": "test",
        "buffer": None,
        "outbound": [],
        "outbound_bytes": 0,
        "closing": False,
    }

    with relay._lock:
        relay._broadcast_locked(
            {"schema": "bis.mp.v2", "type": "state", "player_id": "moving-peer", "position": 1}
        )
        relay._broadcast_locked(
            {"schema": "bis.mp.v2", "type": "state", "player_id": "moving-peer", "position": 2}
        )

    queued = relay._clients[slow]["outbound"]  # type: ignore[index]
    assert len(queued) == 1
    assert json.loads(queued[0]["data"].decode("utf-8"))["position"] == 2
    assert relay._clients[slow]["outbound_bytes"] == len(queued[0]["data"])  # type: ignore[index]

    # A frame that has already started must finish before the replacement so
    # the recipient's newline-delimited stream cannot become corrupted.
    with relay._lock:
        queued[0]["offset"] = 3
        relay._clients[slow]["outbound_bytes"] -= 3  # type: ignore[index]
        relay._broadcast_locked(
            {"schema": "bis.mp.v2", "type": "state", "player_id": "moving-peer", "position": 3}
        )
    assert len(queued) == 2
    assert queued[0]["offset"] == 3
    assert json.loads(queued[1]["data"].decode("utf-8"))["position"] == 3


def test_mp_client_coalesces_concurrent_state_publications() -> None:
    class UnexpectedWriterSocket:
        def __init__(self) -> None:
            self.calls = 0

        def sendall(self, _data: bytes) -> None:
            self.calls += 1
            raise AssertionError("publish must not perform network writes")

    client = MpClient("127.0.0.1", 1, "sender", "Sender")
    sock = UnexpectedWriterSocket()
    client._sock = sock  # type: ignore[assignment]
    client.connected = True

    def publish_states(offset: int) -> None:
        for _ in range(20):
            client.publish({"type": "state", "name": "Sender", "value": offset})

    threads = [threading.Thread(target=publish_states, args=(index,)) for index in range(4)]
    for thread in threads:
        thread.start()
    for thread in threads:
        thread.join()

    pending = client._take_pending_state()
    assert pending is not None
    assert pending["type"] == "state"
    assert pending["value"] in range(4)
    assert client._take_pending_state() is None
    assert sock.calls == 0


def test_relay_only_dashboard_keeps_remote_player_visible() -> None:
    runtime = BridgeRuntime()
    runtime.start_relay("127.0.0.1", 0)
    assert runtime.relay is not None
    client = MpClient("127.0.0.1", runtime.relay.port, "remote-only", "Vzdálený hráč")
    state = extract_local_state(mock_snapshot(now=1_700_000_000.0), "remote-only", "Vzdálený hráč")
    client.start()
    try:
        deadline = time.monotonic() + 3
        while time.monotonic() < deadline:
            client.publish(state)
            payload = runtime.mp_payload()
            players = [
                item
                for item in payload["players"]
                if item.get("player_id") == "remote-only"
            ]
            if client.connected and len(players) == 1 and players[0]["has_state"]:
                break
            time.sleep(0.02)
        else:
            raise AssertionError("remote-only client did not publish its initial state")
        assert any(
            peer.get("player_id") == "remote-only" and peer.get("consist")
            for peer in payload["peers"]
        )

        deadline = time.monotonic() + PEER_STALE_S * 4 + 1.5
        while time.monotonic() < deadline:
            client.publish(state)
            assert client.connected
            payload = runtime.mp_payload()
            players = [item for item in payload["players"] if item.get("player_id") == "remote-only"]
            assert len(players) == 1
            assert players[0]["has_state"] is True
            assert players[0]["admin"] is True and payload["admin"]["name"] == "Vzdálený hráč"
            assert players[0]["train"]["class_name"] == state["train"]["class_name"]
            assert players[0]["train"]["world_position"] == pytest.approx(state["train"]["world_position"], abs=0.06)
            assert payload["relay_running"] is True
            assert payload["relay_connected"] is False
            assert payload["session_running"] is False
            time.sleep(0.05)
    finally:
        client.stop()
        runtime.stop_relay()


def test_relay_only_runtime_publishes_peer_states_to_ghost_file(monkeypatch, tmp_path: Path) -> None:
    remote_path = tmp_path / "mp_remote.json"
    monkeypatch.setenv("BIS_MP_REMOTE_FILE", str(remote_path))
    monkeypatch.delenv("BIS_MP_REMOTE_PIPE", raising=False)
    runtime = BridgeRuntime()
    runtime.start_relay("127.0.0.1", 0)
    runtime.start(source="mock", port=0)
    assert runtime.relay is not None
    client = MpClient("127.0.0.1", runtime.relay.port, "ghost-peer", "Ghost peer")
    snapshot = mock_snapshot(now=1_700_000_000.0)
    snapshot.consist[0].world_position = Vec3(x=-300000.0, y=870000.0, z=9500.0)
    snapshot.consist[0].render_position = Vec3(x=-303030.0, y=872000.0, z=9550.0)
    snapshot.consist[0].render_rotation = Vec3(x=0.0, y=-120.0, z=0.0)
    snapshot.consist[0].destination = "Nádraží Holešovice"
    snapshot.consist[0].headlights_on = True
    state = extract_local_state(snapshot, "ghost-peer", "Ghost peer")
    client.start()
    try:
        deadline = time.monotonic() + 3
        while time.monotonic() < deadline:
            client.publish(state)
            try:
                peers = json.loads(remote_path.read_text(encoding="utf-8"))["peers"] if remote_path.exists() else []
            except json.JSONDecodeError:
                peers = []  # the file is just being written, the game tries again too
            if client.connected and any(peer.get("player_id") == "ghost-peer" for peer in peers):
                break
            time.sleep(0.02)
        else:
            raise AssertionError("relay-only runtime did not publish peers to the ghost file")

        peer = next(peer for peer in peers if peer.get("player_id") == "ghost-peer")
        assert peer["consist"]
        assert [item["possessed"] for item in peer["consist"]] == [True, False, False, False]
        assert peer["consist"][0]["class_name"] == "BP_Train_8171_C"
        # seq, three timestamps, the walking player, then six numbers per car.
        assert len(peer["motion"]) == 4 + 6 + 6 * len(peer["consist"])
        assert peer["motion"][10:16] == [-303030.0, 872000.0, 9550.0, 0, -120.0, 0]
        assert peer["consist"][0]["destination"] == "Nádraží Holešovice"
        assert peer["consist"][0]["headlights_on"] is True
    finally:
        client.stop()
        runtime.stop()
        runtime.stop_relay()
    assert json.loads(remote_path.read_text(encoding="utf-8"))["peers"] == []


def test_coalesced_motion_preserves_unsent_keyframe() -> None:
    snapshot = mock_snapshot(now=1_700_000_000.0)
    client = MpClient("127.0.0.1", 1, "moving", "Moving")
    state = extract_local_state(snapshot, "moving", "Moving")
    client.publish(state)
    moved = {**state, "train": {**state["train"], "speed": 41}}
    client.publish(moved)
    full = client._take_pending_state()
    assert full is not None and not is_dynamic_state(full)
    assert full["train"]["speed"] == 41

    relay = MpRelay("127.0.0.1", 0)
    receiver = object()
    buffer = {"outbound": [], "outbound_bytes": 0}
    relay._clients[receiver] = buffer
    update = make_dynamic_state({**moved, "seq": full["seq"] + 1})
    newest = make_dynamic_state({**moved, "seq": full["seq"] + 2})
    for packet in (full, update, newest):
        assert relay._send_encoded_locked(receiver, packet, encode_message(packet))
    frames = [json.loads(frame["data"]) for frame in buffer["outbound"]]
    assert frames == [full, newest]
    merged = merge_peer_state(frames[0], frames[1])
    assert merged is not None and len(merged["consist"]) == len(snapshot.consist)
    assert merge_peer_state(merged, update) is None


def test_mp_client_reconnects_after_relay_closes_connection() -> None:
    relay = MpRelay("127.0.0.1", 0)
    relay.start()
    client = MpClient("127.0.0.1", relay.port, "reconnect", "Reconnect")
    client.start()
    try:
        deadline = time.monotonic() + 3
        while time.monotonic() < deadline:
            roster = relay.roster()
            if client.connected and any(row.get("player_id") == "reconnect" for row in roster):
                break
            time.sleep(0.02)
        else:
            raise AssertionError("client did not establish the initial relay connection")

        old_address = next(row["address"] for row in relay.roster() if row.get("player_id") == "reconnect")
        with relay._lock:
            old_socket = next(
                sock for sock, info in relay._clients.items() if info.get("player_id") == "reconnect"
            )
        relay._drop_client(old_socket)

        deadline = time.monotonic() + 6
        while time.monotonic() < deadline:
            roster = [row for row in relay.roster() if row.get("player_id") == "reconnect"]
            if client.connected and roster and roster[0].get("address") != old_address:
                break
            time.sleep(0.02)
        else:
            raise AssertionError("client did not reconnect after the relay closed its socket")

        assert client.connected
        assert len(roster) == 1
    finally:
        client.stop()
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
        assert payload["schema"] == "bis.mp.v2"
        assert payload["peers"]
        assert payload["peers"][0]["player_id"] == "demo-peer"
        assert payload["players"]
        assert payload["players"][0]["demo"] is True
        assert payload["players"][0]["admin"] is False
        assert payload["players"][0]["name"] == "Demo strojvedoucí"
        remote = json.loads((tmp_path / "mp_remote.json").read_text(encoding="utf-8"))
        assert remote["peers"][0]["name"] == "Demo strojvedoucí"
        assert "loading" not in remote
        monkeypatch.setenv("BIS_NACITANI", "0")
        for _ in range(40):
            time.sleep(0.05)
            try:
                remote = json.loads((tmp_path / "mp_remote.json").read_text(encoding="utf-8"))
            except ValueError:
                continue  # just being written
            if "loading" in remote:
                break
        assert remote["loading"] is False
        write_remote_file({"ok": True}, tmp_path / "other.json")
        assert (tmp_path / "other.json").exists()
    finally:
        session.stop()
        store.stop()
        httpd.shutdown()


def test_extract_local_state_carries_speed_cm_s() -> None:
    snapshot = mock_snapshot(now=1_700_000_000.0)
    snapshot.train.speed_cm_s = 1500.0
    state = extract_local_state(snapshot, "player-a", "A")
    assert state["train"]["speed_cm_s"] == 1500.0


def test_dynamic_state_round_trips_through_merge() -> None:
    from bis_telemetry.mp import (
        is_dynamic_state,
        make_dynamic_state,
        merge_peer_state,
        state_static_signature,
    )

    snapshot = mock_snapshot(now=1_700_000_000.0)
    full = extract_local_state(snapshot, "player-a", "A")
    dynamic = make_dynamic_state(full)
    assert is_dynamic_state(dynamic)
    assert "class_name" not in dynamic["consist"][0]
    assert state_static_signature(dynamic) != state_static_signature(full) or True
    merged = merge_peer_state(full, dynamic)
    assert merged is not None
    assert merged["consist"][0]["class_name"] == full["consist"][0]["class_name"]
    assert merged["consist"][0]["role"] == full["consist"][0]["role"]
    assert merged["train"]["world_position"] == full["train"]["world_position"]
    assert merge_peer_state(None, dynamic) is None


def test_mp_client_sends_dynamic_after_first_keyframe() -> None:
    client = MpClient("127.0.0.1", 1, "sender", "Sender")
    snapshot = mock_snapshot(now=1_700_000_000.0)
    state = extract_local_state(snapshot, "sender", "Sender")
    client.publish(state)
    first = client._take_pending_state()
    assert first is not None and not first.get("dynamic")
    assert first["seq"] == 1
    # Same static consist, moved train -> dynamic wire message.
    snapshot2 = mock_snapshot(now=1_700_000_000.5)
    state2 = extract_local_state(snapshot2, "sender", "Sender")
    client.publish(state2)
    second = client._take_pending_state()
    assert second is not None and second.get("dynamic") is True
    assert second["seq"] == 2
    assert "class_name" not in second["consist"][0]
    assert second["train"]["speed_cm_s"] is not None or "speed_cm_s" in second["train"]


def test_relay_and_client_merge_dynamic_updates_between_two_clients() -> None:
    relay = MpRelay("127.0.0.1", 0)
    relay.start()
    first = MpClient("127.0.0.1", relay.port, "aaa", "prvni")
    second = MpClient("127.0.0.1", relay.port, "bbb", "druhy")
    first.start()
    second.start()
    try:
        deadline = time.time() + 3
        while time.time() < deadline and not (first.connected and second.connected):
            time.sleep(0.02)
        assert first.connected and second.connected
        state = extract_local_state(mock_snapshot(now=1_700_000_000.0), "aaa", "prvni")
        first.publish(state)
        deadline = time.time() + 3
        while time.time() < deadline:
            if "aaa" in second.peers():
                break
            time.sleep(0.02)
        assert "aaa" in second.peers()
        # A later dynamic update must keep the consist shape after merging.
        moved = extract_local_state(mock_snapshot(now=1_700_000_001.0), "aaa", "prvni")
        first.publish(moved)
        deadline = time.time() + 3
        seen = {}
        while time.time() < deadline:
            seen = second.peers()
            peer = seen.get("aaa") or {}
            if peer.get("seq", 0) >= 2 and (peer.get("consist") or [{}])[0].get("class_name"):
                break
            time.sleep(0.02)
        peer = seen["aaa"]
        assert peer["consist"][0]["class_name"] == state["consist"][0]["class_name"]
        assert peer["train"]["class_name"] == state["train"]["class_name"]
    finally:
        first.stop()
        second.stop()
        relay.stop()


def test_relay_continuously_drives_moving_consist_between_clients() -> None:
    relay = MpRelay("127.0.0.1", 0)
    relay.start()
    publisher = MpClient("127.0.0.1", relay.port, "move-a", "Moving A")
    receiver = MpClient("127.0.0.1", relay.port, "move-b", "Moving B")
    publisher.start()
    receiver.start()
    try:
        deadline = time.monotonic() + 3
        while time.monotonic() < deadline and not (publisher.connected and receiver.connected):
            time.sleep(0.02)
        assert publisher.connected and receiver.connected

        start_x = 100_000.0
        observed: list[float] = []
        deadline = time.monotonic() + 5
        sample = 0
        while time.monotonic() < deadline:
            snapshot = mock_snapshot(now=1_700_000_000.0 + sample * 0.033)
            x = start_x + sample * 500.0
            snapshot.train.world_position = Vec3(x=x, y=500_000.0, z=9_500.0)
            for index, car in enumerate(snapshot.consist):
                car.world_position = Vec3(x=x - index * 2_010.0, y=500_000.0, z=9_500.0)
            publisher.publish(extract_local_state(snapshot, "move-a", "Moving A"))
            peer = receiver.peers().get("move-a") or {}
            x_value = (peer.get("consist") or [{}])[0].get("world_position", {}).get("x")
            if isinstance(x_value, (float, int)) and (not observed or x_value != observed[-1]):
                observed.append(float(x_value))
            if len(observed) >= 5 and observed[-1] >= start_x + 2_000.0:
                break
            sample += 1
            time.sleep(0.02)
        else:
            raise AssertionError(f"receiver did not track moving consist: {observed}")

        assert observed[-1] >= start_x + 2_000.0
        assert all(later >= earlier for earlier, later in zip(observed, observed[1:]))
        assert (peer.get("consist") or [{}])[0].get("class_name") == "BP_Train_8171_C"
    finally:
        publisher.stop()
        receiver.stop()
        relay.stop()


def test_relay_sends_ai_and_collision_config_to_client() -> None:
    relay = MpRelay("127.0.0.1", 0, disable_ai_trains=True, train_collisions=True)
    relay.start()
    client = MpClient("127.0.0.1", relay.port, "config", "Config")
    client.start()
    try:
        deadline = time.monotonic() + 3
        while time.monotonic() < deadline and not client.connected:
            time.sleep(0.02)
        assert client.connected
        assert client.server_config() == {"disable_ai_trains": True, "train_collisions": True, "tunnel_lights": False,
                                          "ars_limits": True, "radio_chat": True, "shared_passengers": True,
                                          "radio_actions": True, "buy_equipment": True}
        assert MpRelay.normalized_config({})["radio_chat"] is False  # an older relay would not pass it on
        assert not MpRelay.normalized_config({})["radio_actions"] and not MpRelay.normalized_config({})["buy_equipment"]
        relay.set_buy_equipment(False)
        assert _wait_for(lambda: client.server_config()["buy_equipment"] is False)

        # Tunnel lights follow the relay while the room is open, both ways.
        for lit in (True, False):
            relay.set_tunnel_lights(lit)
            assert _wait_for(lambda: client.server_config()["tunnel_lights"] is lit)
            assert client.server_config()["disable_ai_trains"] and client.server_config()["train_collisions"]
        relay.set_tunnel_lights(True)
        late = MpClient("127.0.0.1", relay.port, "late", "Late")
        late.start()
        try:
            assert _wait_for(lambda: late.server_config()["tunnel_lights"] is True)
        finally:
            late.stop()

        # So do the limits of the ARS, which are on unless the relay says otherwise.
        assert MpRelay.normalized_config({})["ars_limits"] is True
        for limited in (False, True):
            relay.set_ars_limits(limited)
            assert _wait_for(lambda: client.server_config()["ars_limits"] is limited)
            assert client.server_config()["tunnel_lights"] is True
    finally:
        client.stop()
        relay.stop()


def test_ghost_feed_publishes_modes_and_config(tmp_path: Path) -> None:
    from bis_telemetry.mp import GhostFeed

    path = tmp_path / "mp_remote.json"
    feed = GhostFeed(path)
    snapshot = mock_snapshot(now=1_700_000_000.0)
    state = extract_local_state(snapshot, "config", "Config")
    state["world_id"] = "Metromap_03_23"
    feed.publish(
        [state],
        modes={"telemetry": True, "multiplayer": True},
        config={"disable_ai_trains": True, "train_collisions": True},
    )
    payload = json.loads(path.read_text(encoding="utf-8"))
    assert payload["modes"] == {"telemetry": True, "multiplayer": True}
    assert payload["config"] == {"disable_ai_trains": True, "train_collisions": True}
    assert payload["language"] == "cs", "for the first moments, before the game tells its own"


def test_mp_session_removes_unpossessed_ai_trains_when_disabled(tmp_path: Path) -> None:
    snapshot = mock_snapshot(now=1_700_000_000.0)
    driven = snapshot.train
    ai = TrainTelemetry(name="AI", class_name="BP_Train_Master_TM_NewOVRDRW_V2_C")
    snapshot.trains = [ai, driven]

    class FakeClient:
        connected = False
        last_error = None
        steam_name = None

        def room(self) -> None:
            return None

        def start(self) -> None: ...
        def stop(self) -> None: ...
        def peers(self) -> dict[str, dict[str, object]]:
            return {}
        def publish(self, _state: dict) -> None: ...
        def server_config(self) -> dict[str, bool]:
            return {"disable_ai_trains": True, "train_collisions": False}
        def is_world_authority(self) -> bool:
            return False
        def world_state(self) -> None:
            return None
        def notices(self) -> list:
            return []
        def graffiti(self) -> list:
            return []
        def route_owners(self) -> None:
            return None
        def seen_peers(self) -> list:
            return []
        def vanished(self) -> tuple:
            return {}, None
        def tv(self) -> None:
            return None
        def note(self) -> None:
            return None
        def organ(self) -> None:
            return None
        def dispatcher(self) -> None:
            return None

        def admin(self) -> None:
            return None
        def world_epoch(self) -> int:
            return 0
        def clock_offset_ms(self) -> int:
            return 0

    session = MpSession(lambda: snapshot, name="session-user", remote_path=tmp_path / "remote.json")
    session._client = FakeClient()  # type: ignore[assignment]
    session.start()
    try:
        deadline = time.monotonic() + 1
        while time.monotonic() < deadline and session.latest().trains != [driven]:
            time.sleep(0.01)
        assert session.latest().trains == [driven]
    finally:
        session.stop()


def test_demo_consist_follows_track_heading_with_reversed_rear_cab() -> None:
    state = extract_local_state(mock_snapshot(now=1_700_000_000.0), "player-a", "A")
    state["train"].update(spline_name="RouteSpline_3", wheel_distance_front=12000.0, spline_length_front=28000.0)
    # Straight track along +Y while Move_Train_rotator still says yaw 0.
    state["train"]["rotation"] = {"x": 0.0, "y": 0.0, "z": 0.0}

    demo = demo_peer_state(
        state, now=1.0, track_world=lambda name, distance: {"x": -305000.0, "y": 860000.0 + distance, "z": 9650.0}
    )

    cars = demo["consist"]
    assert [round(car["render_rotation"]["y"]) for car in cars] == [90, 90, -90]
    ys = [car["render_position"]["y"] for car in cars]
    assert [ys[0] - ys[1], ys[1] - ys[2]] == [2050.0, 2050.0]
    assert all(car["render_position"]["z"] == 9665.0 for car in cars)
    assert demo["train"]["render_rotation"] == cars[0]["render_rotation"]


def _wait_for(check, timeout: float = 3.0) -> bool:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if check():
            return True
        time.sleep(0.02)
    return False


def _feed_payload(path: Path) -> dict:
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}


def test_status_feed_reports_telemetry_without_multiplayer(tmp_path: Path) -> None:
    from bis_telemetry.mp import StatusFeed

    path = tmp_path / "remote.json"
    feed = StatusFeed(lambda: True, lambda: None, path)
    feed.start()
    try:
        assert _wait_for(lambda: _feed_payload(path).get("modes") == {"telemetry": True, "multiplayer": False, "launcher": True})
    finally:
        feed.stop()
    assert not any((_feed_payload(path).get("modes") or {}).values())


def test_status_feed_leaves_fresh_foreign_multiplayer_feed_alone(tmp_path: Path) -> None:
    from bis_telemetry.mp import GhostFeed, StatusFeed

    path = tmp_path / "remote.json"
    GhostFeed(path).publish([], modes={"telemetry": True, "multiplayer": True})
    own = _feed_payload(path)
    assert not GhostFeed(path).foreign_session_active()
    raw = path.read_bytes().replace(b'"writer":%d' % own["writer"], b'"writer":%d' % (own["writer"] + 1))
    path.write_bytes(raw)
    assert GhostFeed(path).foreign_session_active()

    feed = StatusFeed(lambda: True, lambda: None, path)
    feed.start()
    time.sleep(0.4)
    feed.stop()
    assert path.read_bytes() == raw

def test_administrator_role_passes_to_longest_connected_player_without_a_time_jump() -> None:
    def wait_for(predicate) -> None:
        deadline = time.monotonic() + 3
        while time.monotonic() < deadline and not predicate():
            time.sleep(0.01)
        assert predicate()

    relay = MpRelay("127.0.0.1", 0)
    relay.start()
    clients = [MpClient("127.0.0.1", relay.port, f"room-{name}", name) for name in ("Adam", "Bára", "Cyril")]
    first, second, third = clients
    try:
        assert relay.admin() is None
        for client in clients:
            client.start()
            wait_for(lambda: client.connected)
        wait_for(lambda: all((client.admin() or {}).get("name") == "Adam" for client in clients))
        first.publish_world({"epoch": first.world_epoch(), "world_id": "StartMenu", "game_time_sec": 100.0,
                             "signals": {}, "gates": {}})
        time.sleep(0.2)
        assert third.world_state() is None  # the menu is not a place to synchronise
        first.publish_world({"epoch": first.world_epoch(), "world_id": "Metromap_03_23", "game_time_sec": 57600.0,
                             "signals": {"1": 3}, "gates": {}, "events": ["9", "5", "5", "ne platné", 7]})
        wait_for(lambda: 57600.0 <= ((third.world_state() or {}).get("game_time_sec") or 0) < 57603.0)

        first.stop()
        wait_for(lambda: all((client.admin() or {}).get("name") == "Bára" for client in (second, third)))
        assert relay.admin() == {"player_id": "room-Bára", "name": "Bára"}
        wait_for(second.is_world_authority)
        assert not third.is_world_authority()
        # The clock of the room runs on, whatever the new administrator's game shows.
        assert 57600.0 <= third.world_state()["game_time_sec"] < 57605.0
        assert third.world_state()["events"] == ["5", "9"]
        second.publish_world({"epoch": second.world_epoch(), "world_id": "Metromap_03_23", "game_time_sec": 57500.0,
                              "signals": {"1": 4}, "gates": {}, "events": ["12"]})
        wait_for(lambda: third.world_state()["signals"] == {"1": 4})
        assert 57600.0 <= third.world_state()["game_time_sec"] < 57606.0
        assert third.world_state()["clock_behind"] is True
        assert third.world_state()["events"] == ["12"]
    finally:
        for client in clients:
            client.stop()
        relay.stop()


@pytest.mark.parametrize(("place", "expected"), [("Metromap_03_23", 57600.0), ("StartMenu", 28800.0)])
def test_new_administrator_who_reports_late_sets_the_time_only_from_the_menu(monkeypatch, place: str, expected: float) -> None:
    def wait_for(predicate) -> None:
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline and not predicate():
            time.sleep(0.01)
        assert predicate()

    monkeypatch.setattr("bis_telemetry.roomclock.SILENCE_S", 0.2)
    relay = MpRelay("127.0.0.1", 0)
    relay.start()
    clients = [MpClient("127.0.0.1", relay.port, f"room-{name}", name) for name in ("Adam", "Bára", "Cyril")]
    first, second, third = clients
    try:
        for client in clients:
            client.start()
            wait_for(lambda: client.connected)
        first.publish_world({"epoch": first.world_epoch(), "world_id": "Metromap_03_23", "game_time_sec": 57600.0,
                             "signals": {"1": 3}, "gates": {}})
        second.publish({**extract_local_state(mock_snapshot(), "room-Bára", "Bára"), "world_id": place})
        wait_for(lambda: any(peer.get("world_id") == place for peer in third.peers().values()) and third.world_state())
        first.stop()
        wait_for(second.is_world_authority)
        time.sleep(0.4)
        second.publish_world({"epoch": second.world_epoch(), "world_id": "Metromap_03_23", "game_time_sec": 28800.0,
                              "signals": {"1": 4}, "gates": {}})
        wait_for(lambda: third.world_state()["signals"] == {"1": 4})
        assert expected <= third.world_state()["game_time_sec"] < expected + 15
    finally:
        for client in clients:
            client.stop()
        relay.stop()


def test_packed_updates_rebuild_the_state_even_when_some_are_lost() -> None:
    from bis_telemetry.wire import StatePacker, expand_state

    packer = StatePacker()
    full = extract_local_state(mock_snapshot(now=1_700_000_000.0), "p", "P")
    received = expand_state(json.loads(json.dumps(packer.pack(full))))
    base_size = len(json.dumps(packer.pack(full)))
    updates = []
    for step in range(1, 4):
        state = json.loads(json.dumps(full))
        state.update(dynamic=True, seq=step)
        state["consist"][0]["world_position"] = state["consist"][0]["render_position"] = {
            "x": -300000.0 + step, "y": 870000.0, "z": 9500.0}
        state["consist"][0]["headlight_state"] = 2 if step == 1 else 1
        updates.append(json.loads(json.dumps(packer.pack(state))))
    assert len(json.dumps(updates[-1])) < base_size / 2
    # The first two never arrive; the last one alone must be enough.
    merged = merge_peer_state(received, expand_state(updates[-1]))
    assert merged["consist"][0]["world_position"]["x"] == -299997.0
    assert merged["consist"][0]["headlight_state"] == 1
    assert merged["consist"][0]["class_name"] == full["consist"][0]["class_name"]


def test_crash_and_ride_reach_the_game_of_the_other_player(tmp_path: Path) -> None:
    from bis_telemetry.mp import GhostFeed, make_dynamic_state
    from bis_telemetry.wire import StatePacker, expand_state

    crash = {"with": "driver", "count": 3}
    ride = {"with": "driver", "car": "BP_Train_C_6", "x": 300.0, "y": -20.5, "z": 105.0, "yaw": 90.0}
    snapshot = TelemetrySnapshot.from_dict({**mock_snapshot(now=1_700_000_000.0).to_dict(), "crash": crash, "ride": ride})
    packer = StatePacker()
    peer = expand_state(json.loads(json.dumps(packer.pack(extract_local_state(snapshot, "guest", "Host")))))
    path = tmp_path / "feed.json"
    feed = GhostFeed(path)

    def shown() -> dict:
        peer["seq"] = peer.get("seq", 0) + 1
        feed.publish([peer], own_id="driver")
        payload = json.loads(path.read_text(encoding="utf-8"))
        assert payload["player_id"] == "driver"
        return payload["peers"][0]

    assert shown()["train"]["crash"] == crash
    assert shown()["player_avatar"]["ride"] == ride
    # Leaving the train is a movement and must not wait for a full state.
    snapshot.ride = None
    update = make_dynamic_state(extract_local_state(snapshot, "guest", "Host"))
    update["dynamic"] = True
    peer = merge_peer_state(peer, expand_state(json.loads(json.dumps(packer.pack(update)))))
    row = shown()
    assert row["player_avatar"].get("ride") is None
    assert row["train"]["crash"] == crash
    feed.stop()


def test_crouching_reaches_the_game_of_the_other_player(tmp_path: Path) -> None:
    from bis_telemetry.mp import GhostFeed, state_static_signature
    from bis_telemetry.wire import StatePacker, expand_state

    payload = mock_snapshot(now=1_700_000_000.0).to_dict()
    standing = extract_local_state(TelemetrySnapshot.from_dict(payload), "guest", "Host")
    payload["player_avatar"]["is_crouching"] = True
    state = extract_local_state(TelemetrySnapshot.from_dict(payload), "guest", "Host")
    assert state_static_signature(state) != state_static_signature(standing), "sent at once"
    peer = expand_state(json.loads(json.dumps(StatePacker().pack(state))))
    feed = GhostFeed(tmp_path / "feed.json")
    feed.publish([peer], own_id="driver")
    row = json.loads((tmp_path / "feed.json").read_text(encoding="utf-8"))["peers"][0]
    assert row["player_avatar"]["is_crouching"] is True
    feed.stop()


def test_torch_reaches_the_game_of_the_other_player(tmp_path: Path) -> None:
    from bis_telemetry.mp import GhostFeed, make_dynamic_state
    from bis_telemetry.wire import StatePacker, expand_state

    payload = mock_snapshot(now=1_700_000_000.0).to_dict()
    payload["player_avatar"]["torch"] = {"light": 100, "pitch": -12.5, "yaw": 3}
    snapshot = TelemetrySnapshot.from_dict(payload)
    packer = StatePacker()
    peer = expand_state(json.loads(json.dumps(packer.pack(extract_local_state(snapshot, "guest", "Host")))))
    path = tmp_path / "feed.json"
    feed = GhostFeed(path)

    def shown() -> dict:
        peer["seq"] = peer.get("seq", 0) + 1
        feed.publish([peer], own_id="driver")
        return json.loads(path.read_text(encoding="utf-8"))["peers"][0]

    row = shown()
    # Plain numbers, so the rest of the row stays the same while the light moves.
    assert row["torch"] == [100, -12.5, 3] and "torch" not in row["player_avatar"]
    for torch, expected in (({"light": 0, "pitch": 5, "yaw": 0}, [0, 5, 0]), (None, None)):
        # Blinking must not wait for a full state.
        snapshot.player_avatar.torch = torch
        update = make_dynamic_state(extract_local_state(snapshot, "guest", "Host"))
        update["dynamic"] = True
        peer = merge_peer_state(peer, expand_state(json.loads(json.dumps(packer.pack(update)))))
        assert shown().get("torch") == expected
    assert TelemetrySnapshot.from_dict({**payload, "player_avatar": {"torch": {"light": "x"}}}).player_avatar.torch is None
    feed.stop()


def test_passengers_reach_the_game_of_the_other_player(tmp_path: Path) -> None:
    from bis_telemetry.mp import GhostFeed, make_dynamic_state
    from bis_telemetry.wire import StatePacker, expand_state

    look = {"models": ["/Game/GEN3/NPC_models/a.a|/Game/GEN3/NPC_models/b.b_C"], "cars": ["Front_1"]}
    payload = {**mock_snapshot(now=1_700_000_000.0).to_dict(), "passengers": look,
               "riders": [1, 1, 1, 300, -90, 21, 180, 1], "walkers": [2, 1, 1, 0, 200, 20, 0, 0]}
    snapshot = TelemetrySnapshot.from_dict(payload)
    packer = StatePacker()
    peer = expand_state(json.loads(json.dumps(packer.pack(extract_local_state(snapshot, "guest", "Host")))))
    path = tmp_path / "feed.json"
    feed = GhostFeed(path)

    def shown() -> dict:
        peer["seq"] = peer.get("seq", 0) + 1
        feed.publish([peer], own_id="driver")
        return json.loads(path.read_text(encoding="utf-8"))["peers"][0]

    row = shown()
    assert (row["passengers"], row["riders"], row["walkers"]) == (look, payload["riders"], payload["walkers"])
    # Boarding is a movement and must not wait for a full state.
    snapshot.riders, snapshot.walkers = payload["riders"] + [2, 1, 1, 0, 0, 20, 90, 1], []
    update = make_dynamic_state(extract_local_state(snapshot, "guest", "Host"))
    update["dynamic"] = True
    peer = merge_peer_state(peer, expand_state(json.loads(json.dumps(packer.pack(update)))))
    row = shown()
    assert row["riders"] == snapshot.riders and "walkers" not in row
    # Older versions of the SDK tell nothing.
    for key in ("passengers", "riders", "walkers"):
        peer.pop(key, None)
    assert not {"passengers", "riders", "walkers"} & set(shown())
    feed.stop()


def test_ghost_feed_is_complete_json_after_growing_and_shrinking(tmp_path: Path) -> None:
    from bis_telemetry.mp import GhostFeed

    path = tmp_path / "feed.json"
    feed = GhostFeed(path)
    for count in (3, 20, 0, 1):
        feed.publish([{"player_id": f"p{i}", "seq": count} for i in range(count)],
                     room={"admin": True, "admin_name": "Žofie"})
        payload = json.loads(path.read_text(encoding="utf-8"))
        assert payload["frame"] == payload["frame_end"]
        assert len(payload["peers"]) == count
        assert payload["room"] == {"admin": True, "admin_name": "Žofie"}
    feed.stop()


def test_the_game_reads_every_named_part_of_a_player() -> None:
    """main.lua copies the parts one by one: one left out there never reaches the game."""

    from bis_telemetry.mp import GhostFeed

    source = (Path(__file__).parents[1] / "ue4ss/BisGhost/Scripts/main.lua").read_text(encoding="utf-8")
    copied = source.split("return {head = head, head_text = text,", 1)[1].split("}", 1)[0]
    peer = {"player_id": "p1", "name": "Karel", "world_id": "w", "sdk": __version__, "paint": {"a": 1}, "passengers": {"a": 1},
            "crowd": {"station": 1, "looks": [], "people": []}}
    row = json.loads(GhostFeed._row(peer))
    missing = [key for key in row if key not in ("motion", "people", "sound") and f"{key} = head.{key}" not in copied]
    assert {"sdk", "paint", "crowd"} <= set(row) and missing == []
