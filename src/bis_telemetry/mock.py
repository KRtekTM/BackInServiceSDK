from __future__ import annotations

import math
import time

from .mapdata import load_map, lonlat_to_world
from .model import (
    ClockTelemetry,
    ConsistVehicle,
    HudTelemetry,
    PlayerAvatarTelemetry,
    TelemetrySnapshot,
    TimetableTelemetry,
    TrainTelemetry,
    Vec3,
)


def mock_snapshot(now: float | None = None, shift: float = 0.0) -> TelemetrySnapshot:
    t = time.time() if now is None else now
    phase = (t + shift) % 120.0
    speed = max(0.0, 72.0 * math.sin(phase / 120.0 * math.pi))
    doors_open = 8.0 <= (phase % 40.0) <= 16.0 and speed < 1.0
    hours = int((t // 3600) % 24)
    minutes = int((t // 60) % 60)
    seconds = int(t % 60)
    clock = f"{hours:02d}:{minutes:02d}:{seconds:02d}"
    stations = [item for item in (load_map().get("game_stations") or []) if item.get("id") in {str(n) for n in range(2, 14)}]
    stations.sort(key=lambda item: int(item["id"]), reverse=True)
    map_lon = map_lat = None
    station_id = "MOCK_STATION"
    station_text = "MOCK_STATION"
    if stations:
        travel = (phase / 120.0) * (len(stations) - 1)
        index = min(int(travel), len(stations) - 2)
        frac = travel - index
        start, end = stations[index], stations[index + 1]
        map_lon = start["lon"] + (end["lon"] - start["lon"]) * frac
        map_lat = start["lat"] + (end["lat"] - start["lat"]) * frac
        nearest = start if frac < 0.5 else end
        station_id = str(nearest["id"])
        station_text = str(nearest["name"])
    world = lonlat_to_world(map_lon, map_lat) if map_lon is not None and map_lat is not None else None
    train = TrainTelemetry(
        name="MOCK_CAB_FRONT",
        consist_id="0000",
        evc="0000",
        destination="Skalka",
        speed=round(speed, 2),
        speedometer=round(speed, 2),
        current_speed=round(speed, 2),
        speed_limit=80.0,
        next_speed_limit=40.0 if phase > 90.0 else None,
        max_speed=80.0,
        reverse=False,
        braking=speed < 8.0 and not doors_open,
        parking_brake=doors_open,
        door_open=doors_open,
        left_door_open=doors_open,
        right_door_open=False,
        class_name="BP_Train_8171_C",
        station_id=station_id,
        last_station="MOCK_PREV",
        terminal_1="13",
        terminal_2="2",
        direction_smer1=True,
        wagon_count=4,
        service_ride=False,
        traction_voltage=750.0 if speed > 0 else 0.0,
        main_pipe=5.0,
        brake_pressure=0.4 if speed < 8.0 else 0.0,
        pneumatic_brake=0.2 if speed < 8.0 else 0.0,
        camshaft_step=3 if speed > 20 else 0,
        thrust_state=2 if speed > 5 else 0,
        ars_speed_ok=speed <= 80.0,
        ars_warning=speed > 75.0,
        possessed=True,
        cabin_on=True,
        sequence_number="42",
        passengers=12,
        headlights_on=True,
        cabin_clock=clock,
        position=Vec3(x=1000.0, y=2000.0, z=10.0),
        rotation=Vec3(x=0.0, y=90.0, z=0.0),
        world_position=Vec3(
            x=None if world is None else world[0],
            y=None if world is None else world[1],
            z=10.0,
        ),
        map_lon=map_lon,
        map_lat=map_lat,
        spline_name="MOCK_SPLINE",
        spline_length_front=phase * 10.0,
    )
    return TelemetrySnapshot(
        schema="bis.telemetry.v1",
        source="mock",
        timestamp_ms=int(t * 1000),
        connected=True,
        player_name="Mock",
        train=train,
        trains=[train],
        consist=[
            ConsistVehicle(
                name="MOCK_CAB_FRONT",
                class_name="BP_Train_8171_C",
                role="cab",
                train_type="81-71",
                possessed=True,
                left_door_open=doors_open,
                right_door_open=False,
                position=Vec3(x=0.0, y=0.0, z=0.0),
            ),
            ConsistVehicle(
                name="MOCK_WAGON_1",
                class_name="BP_Train_8171_vagon_C",
                role="wagon",
                train_type="81-71",
                possessed=False,
                left_door_open=doors_open,
                right_door_open=False,
                position=Vec3(x=20.0, y=0.0, z=0.0),
            ),
            ConsistVehicle(
                name="MOCK_WAGON_2",
                class_name="BP_Train_8171_vagon_C",
                role="wagon",
                train_type="81-71",
                possessed=False,
                left_door_open=doors_open,
                right_door_open=False,
                position=Vec3(x=40.0, y=0.0, z=0.0),
            ),
            ConsistVehicle(
                name="MOCK_CAB_REAR",
                class_name="BP_Train_8171_C",
                role="cab",
                train_type="81-71",
                possessed=False,
                left_door_open=doors_open,
                right_door_open=False,
                position=Vec3(x=60.0, y=0.0, z=0.0),
            ),
        ],
        hud=HudTelemetry(speed_text=str(int(speed)), limit_text="(80)", station_text=station_text),
        timetable=TimetableTelemetry(
            station_name=station_text,
            starting_station="Dejvická",
            terminal_current="Skalka",
            direction_smer1=True,
            arrival_time=clock,
            departure_time=clock,
            delay_score=0.0,
            arrivals={"MOCK_STATION": clock},
            departures={"MOCK_STATION": clock},
            delays={"MOCK_STATION": "0"},
        ),
        clock=ClockTelemetry(current_time=clock, metro_open=True),
        player_avatar=PlayerAvatarTelemetry(
            name="BP_FirstPersonCharacter_C_1",
            class_name="BP_FirstPersonCharacter_C",
            mode="onfoot",
            is_in_train=False,
            is_sitting=False,
            position=Vec3(
                x=None if world is None else world[0] + 500.0,
                y=None if world is None else world[1] - 400.0,
                z=10.0,
            ),
            rotation=Vec3(x=0.0, y=90.0, z=0.0),
        ),
        notes=["Mock values for hardware development. Units are not game-verified."],
    )
