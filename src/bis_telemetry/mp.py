from __future__ import annotations

import copy
import json
import math
import os
import re
import select
import socket
import threading
import time
import uuid
from collections import deque
from collections.abc import Collection
from pathlib import Path
from typing import Any, Callable

from . import MP_SCHEMA
from .mapdata import lonlat_to_world, world_on_game_track, world_to_lonlat
from .model import ConsistVehicle, TelemetrySnapshot, TrainTelemetry, Vec3, _as_float, _as_str, player_stats
from .crowd_room import CrowdView, Crowds, crowd as told_crowd
from .graffiti_room import GraffitiFiles, GraffitiWall, received as received_graffiti, unfinished
from .tv_room import TILES as TV_TILES, Televisions, game as tv_game
from .ipc import RemotePipeServer
from .fireworks import Launches, assets as firework_assets, is_recent
from .mushroom import RoomTime, Transformation, pictures as mushroom_pictures, voices
from .nickname import same_player_name
from .notices import DEFAULT_NOTICES, NOTICE_KINDS, NoticeBoard, NoticeLog, NoticeWatcher
from .radio import GRAFFITI, LIGHTS, REQUESTS, RadioDesk, RadioLog, RadioWatcher, ask_text, beep, handset_pictures, presets, station_of
from .paths import mp_player_id_file, mp_remote_file, sdk_home
from .roomclock import RoomClock
from .wire import WIRE_VERSION, StatePacker, expand_state, with_map_coordinates

PEER_STALE_S = 3.0
MAX_LINE_BYTES = 1_000_000
# The session samples the game at 50 Hz and sends the newest sample at 30 Hz.
# Receivers interpolate between timestamped samples, so the rate does not have
# to match the display refresh rate.
MP_STATE_INTERVAL_S = 0.02
MP_SEND_INTERVAL_S = 1 / 30
MP_KEYFRAME_INTERVAL_S = 2.0
MP_STATIONARY_HEARTBEAT_S = 0.25
MP_CLIENT_IO_POLL_S = 0.005
# The relay forwards everything that is new in one message per recipient.
MP_RELAY_FLUSH_S = 0.016
# How often a recipient gets a player, by distance. Ghosts are drawn up to
# 1.35 km away; farther players only move on the dashboard map.
MP_NEAR_CM, MP_VISIBLE_CM = 60_000.0, 200_000.0
MP_VISIBLE_INTERVAL_S = 0.095
MP_FAR_INTERVAL_S = 0.33
# The main menu runs a map of its own; it is never the world of the room.
MENU_WORLDS = {"StartMenu"}
MP_GHOST_INTERVAL_S = 1 / 60
MP_WORLD_INTERVAL_S = 0.15
PAINT_INTERVAL_S = 0.12
CROWD_INTERVAL_S = 0.2  # the game itself makes a new list twice a second
MAX_WORLD_OBJECTS = 4096
MAX_SIGNAL_ASPECT = 31
# How long the administrator's game may take to show a route of another player.
SIGNAL_REQUEST_S = 5.0
MAX_RELAY_OUTBOUND_BYTES = 4_000_000
DEMO_OFFSET_CM = 4500.0
DEMO_ECS_CLASS = "BP_Train_Master_TM_NewOVRDRW_V2_C"
DEMO_ECS_CAR_COUNT = 3
DEMO_ECS_CAR_SPACING_CM = 2050.0
BOGIE_SPACING_CM = 1320.0
BODY_ABOVE_TRACK_CM = 15.0


def now_ms() -> int:
    return int(time.time() * 1000)


def load_player_id(name: str | None = None) -> str:
    path = mp_player_id_file(name)
    try:
        existing = path.read_text(encoding="utf-8").strip()
        if existing:
            return existing
    except OSError:
        pass
    player_id = uuid.uuid4().hex
    try:
        sdk_home().mkdir(parents=True, exist_ok=True)
        path.write_text(player_id, encoding="utf-8")
    except OSError:
        pass
    return player_id


def vec_dict(value: Vec3 | None) -> dict[str, float | None]:
    point = value or Vec3()
    return {"x": point.x, "y": point.y, "z": point.z}


def consist_vehicle_state(item: ConsistVehicle) -> dict[str, Any]:
    world = item.world_position
    map_lon, map_lat = item.map_lon, item.map_lat
    world_ok = world.x is not None and world.y is not None and (abs(world.x) > 1000 or abs(world.y) > 1000)
    if (map_lon is None or map_lat is None) and world_ok:
        mapped = world_to_lonlat(world.x, world.y)
        if mapped:
            map_lon, map_lat = mapped
    return {
        "name": item.name,
        "class_name": item.class_name,
        "role": item.role,
        "train_type": item.train_type,
        "possessed": item.possessed,
        "left_door_open": item.left_door_open,
        "right_door_open": item.right_door_open,
        "open_doors": item.open_doors,
        "headlights_on": item.headlights_on,
        "headlight_state": item.headlight_state,
        "tail_lights_on": item.tail_lights_on,
        "saloon_light_on": item.saloon_light_on,
        "cab_light_on": item.cab_light_on,
        "vehicle_number": item.vehicle_number,
        "destination": item.destination,
        "route_code": item.route_code,
        "position": vec_dict(item.position),
        "world_position": vec_dict(world),
        "render_position": vec_dict(item.render_position),
        "render_rotation": vec_dict(item.render_rotation),
        "map_lon": map_lon,
        "map_lat": map_lat,
        "rotation": vec_dict(item.rotation),
    }


def player_avatar_state(item: Any) -> dict[str, Any]:
    position = vec_dict(getattr(item, "position", None))
    return {
        "name": getattr(item, "name", None),
        "class_name": getattr(item, "class_name", None),
        "mode": getattr(item, "mode", None),
        "is_in_train": getattr(item, "is_in_train", None),
        "is_sitting": getattr(item, "is_sitting", None),
        "is_crouching": getattr(item, "is_crouching", None),
        "position": position,
        "world_position": position,
        "rotation": vec_dict(getattr(item, "rotation", None)),
        "torch": getattr(item, "torch", None),
    }


def clock_time_seconds(value: Any) -> float | None:
    text = _as_str(value)
    if not text:
        return None
    parts = text.split(":")
    if len(parts) != 3:
        return None
    try:
        hours, minutes, seconds = (int(part) for part in parts)
    except ValueError:
        return None
    if not (0 <= hours <= 23 and 0 <= minutes <= 59 and 0 <= seconds <= 59):
        return None
    return float(hours * 3600 + minutes * 60 + seconds)


def world_state_payload(snapshot: TelemetrySnapshot, player_id: str, sequence: int, epoch: int) -> dict[str, Any] | None:
    game_time = clock_time_seconds(snapshot.clock.current_time)
    if snapshot.world_id in MENU_WORLDS or (game_time is None and not snapshot.world_id):
        return None
    return {
        "schema": MP_SCHEMA,
        "type": "world_state",
        "player_id": player_id,
        "epoch": epoch,
        "sequence": sequence,
        "timestamp_ms": snapshot.timestamp_ms or now_ms(),
        "game_time_sec": game_time,
        "metro_open": snapshot.clock.metro_open,
        "world_id": snapshot.world_id,
        "events": snapshot.events,
        "signals": snapshot.signals,
        "gates": snapshot.gates,
    }


def world_events(values: Any) -> list[str] | None:
    """The closed stations of a game; ``None`` when its SDK does not report them."""
    if not isinstance(values, list) or len(values) > 32:
        return None
    return sorted({value for value in values if isinstance(value, str) and re.fullmatch(r"[A-Za-z0-9_]{1,64}", value)})


def world_values(values: Any, value_type: type) -> dict[str, Any]:
    if not isinstance(values, dict) or len(values) > MAX_WORLD_OBJECTS:
        return {}
    return {key: value for key, value in values.items()
            if isinstance(key, str) and 0 < len(key) <= 100 and type(value) is value_type}


def signal_requests(values: Any) -> dict[str, int]:
    return {key: value for key, value in world_values(values, int).items() if 0 <= value <= MAX_SIGNAL_ASPECT}


def train_traffic(snapshot: TelemetrySnapshot, train: TrainTelemetry) -> dict[str, Any] | None:
    """What the signalling of the other games needs to know about this train.

    ``section`` is the number of the last signal the whole train has passed,
    ``head`` the next one when only its front has, ``busy`` the track layouts
    where the dispatcher of this game is just setting a route.
    """
    sections = world_values(snapshot.sections, int)
    section = next((sections[name] for name in (train.evc, train.consist_id) if name in sections), None)
    busy = [item for item in snapshot.routing[:16] if isinstance(item, str) and re.fullmatch(r"\w{1,8}", item)]
    return {"section": section, "head": snapshot.head, "busy": busy}


def extract_local_state(
    snapshot: TelemetrySnapshot,
    player_id: str,
    name: str,
) -> dict[str, Any]:
    # The telemetry view can show a nearby AI train to a player on foot. Only
    # an owned train should be cloned into other players' worlds.
    has_train = snapshot.multiplayer_train_owned is not False
    train = snapshot.train if has_train else TrainTelemetry()
    consist_id = train.consist_id or train.evc or train.name
    world = train.world_position
    world_ok = world.x is not None and world.y is not None and (abs(world.x) > 1000 or abs(world.y) > 1000)
    if not world_ok and train.map_lon is not None and train.map_lat is not None:
        mapped = lonlat_to_world(train.map_lon, train.map_lat)
        if mapped:
            world = Vec3(x=mapped[0], y=mapped[1], z=train.position.z)
            world_ok = True
    lon, lat = train.map_lon, train.map_lat
    if (lon is None or lat is None) and world_ok:
        mapped = world_to_lonlat(world.x, world.y)
        if mapped:
            lon, lat = mapped
    return {
        "schema": MP_SCHEMA,
        "type": "state",
        "player_id": player_id,
        "name": name,
        "timestamp_ms": snapshot.timestamp_ms or now_ms(),
        "avatar_timestamp_ms": snapshot.avatar_timestamp_ms or snapshot.timestamp_ms,
        "world_id": snapshot.world_id,
        "connected": snapshot.connected,
        "source": snapshot.source,
        "clock": snapshot.clock.current_time,
        # The main menu has not loaded the profile yet.
        "stats": {} if snapshot.world_id in MENU_WORLDS else player_stats(snapshot.player_stats),
        "player_avatar": {**player_avatar_state(snapshot.player_avatar), "ride": snapshot.ride, "spray": snapshot.spray,
                          "handset": snapshot.handset},
        "train": {
            "consist_id": consist_id,
            "name": train.name,
            "class_name": train.class_name,
            "evc": train.evc,
            "destination": train.destination,
            "route_code": train.route_code,
            "speed": train.speed,
            "speed_cm_s": train.speed_cm_s,
            "speed_limit": train.speed_limit,
            "door_open": train.door_open,
            "left_door_open": train.left_door_open,
            "right_door_open": train.right_door_open,
            "headlights_on": train.headlights_on,
            "headlight_state": train.headlight_state,
            "direction_smer1": train.direction_smer1,
            "station_id": train.station_id,
            "wagon_count": train.wagon_count,
            "spline_name": train.spline_name,
            "spline_length_front": train.spline_length_front,
            "wheel_distance_front": train.wheel_distance_front,
            "position": vec_dict(train.position),
            "world_position": vec_dict(world),
            "render_position": vec_dict(train.render_position),
            "render_rotation": vec_dict(train.render_rotation),
            "rotation": vec_dict(train.rotation),
            "map_lon": lon,
            "map_lat": lat,
            "crash": snapshot.crash,
            "traffic": train_traffic(snapshot, train) if snapshot.connected else None,
        },
        "consist": [consist_vehicle_state(item) for item in snapshot.consist] if has_train else [],
        "passengers": snapshot.passengers if has_train else None,
        "riders": snapshot.riders if has_train else None,
        "walkers": snapshot.walkers if has_train else None,
    }


# --- bis.mp.v2 wire split -------------------------------------------------
# Full ("static") state carries consist identity (names/classes/roles).
# Dynamic state carries only what moves, so relay traffic stays small even
# with many peers in the room. Receivers (relay + MpClient) keep the latest
# full state per peer and merge dynamics into it before exposing peers.

_TRAIN_STATIC_KEYS = ("consist_id", "name", "class_name", "evc", "destination", "route_code", "wagon_count", "crash", "traffic")
_TRAIN_DYNAMIC_KEYS = (
    "speed", "speed_cm_s", "speed_limit", "door_open", "left_door_open", "right_door_open",
    "headlights_on", "headlight_state", "direction_smer1", "station_id", "spline_name", "spline_length_front",
    "wheel_distance_front", "position", "world_position", "rotation", "render_position", "render_rotation", "map_lon", "map_lat",
)
_CAR_STATIC_KEYS = ("name", "class_name", "role", "train_type", "possessed", "destination", "route_code", "vehicle_number")
_CAR_DYNAMIC_KEYS = (
    "position", "world_position", "map_lon", "map_lat", "rotation", "render_position", "render_rotation",
    "left_door_open", "right_door_open", "headlights_on", "headlight_state", "tail_lights_on", "saloon_light_on",
    "cab_light_on", "open_doors",
)
_PLAYER_STATIC_KEYS = ("name", "class_name", "mode", "is_in_train", "is_sitting", "is_crouching", "mushroom", "fireworks")
_PLAYER_DYNAMIC_KEYS = ("position", "world_position", "rotation", "ride", "torch", "spray", "handset")


def _pick(source: Any, keys: tuple[str, ...]) -> dict[str, Any]:
    if not isinstance(source, dict):
        return {}
    return {key: source.get(key) for key in keys if key in source}


def state_static_signature(state: dict[str, Any]) -> str:
    static = {
        "connected": state.get("connected"),
        "train": _pick(state.get("train"), _TRAIN_STATIC_KEYS),
        "consist": [_pick(car, _CAR_STATIC_KEYS) for car in (state.get("consist") or [])],
        "player_avatar": _pick(state.get("player_avatar"), _PLAYER_STATIC_KEYS),
        "world_id": state.get("world_id"),
        "stats": state.get("stats"),
    }
    return json.dumps(static, ensure_ascii=False, separators=(",", ":"), sort_keys=True)


def state_dynamic_signature(state: dict[str, Any]) -> str:
    dynamic = {
        "train": _pick(state.get("train"), _TRAIN_DYNAMIC_KEYS),
        "consist": [_pick(car, _CAR_DYNAMIC_KEYS) for car in (state.get("consist") or [])],
        "player_avatar": _pick(state.get("player_avatar"), _PLAYER_DYNAMIC_KEYS),
        "passengers": state.get("passengers"),
        "riders": state.get("riders"),
        "walkers": state.get("walkers"),
    }
    return json.dumps(dynamic, ensure_ascii=False, separators=(",", ":"), sort_keys=True)


def is_dynamic_state(state: dict[str, Any]) -> bool:
    return bool(state.get("dynamic"))


def make_dynamic_state(state: dict[str, Any]) -> dict[str, Any]:
    """Strip a full state down to the fields that actually move."""
    extra = {k: v for k, v in state.items() if k not in {"train", "consist", "player_avatar"}}
    extra.pop("dynamic", None)
    return {
        **extra,
        "dynamic": True,
        "train": _pick(state.get("train"), _TRAIN_DYNAMIC_KEYS),
        "consist": [_pick(car, _CAR_DYNAMIC_KEYS) for car in (state.get("consist") or [])],
        "player_avatar": _pick(state.get("player_avatar"), _PLAYER_DYNAMIC_KEYS),
    }


def merge_peer_state(base: dict[str, Any] | None, incoming: dict[str, Any]) -> dict[str, Any] | None:
    """Merge one wire state into a full peer state.

    Full states replace the base; dynamic states update only moving fields.
    Returns ``None`` when a dynamic state arrives before any full state.
    """
    seq = incoming.get("seq")
    previous_seq = base.get("seq") if base else None
    if isinstance(seq, int) and isinstance(previous_seq, int) and seq <= previous_seq:
        return None
    if not is_dynamic_state(incoming):
        return dict(incoming)
    if not base or is_dynamic_state(base):
        return None
    # Received JSON trees are immutable after admission. Share untouched
    # dictionaries and replace only the fields that this sample updates.
    merged = {**base, **incoming}
    merged["train"] = {**(base.get("train") or {}), **(incoming.get("train") or {})}
    base_cars = base.get("consist") or []
    incoming_cars = incoming.get("consist") or []
    if incoming_cars:
        cars: list[dict[str, Any]] = []
        for index, base_car in enumerate(base_cars):
            cars.append({**base_car, **incoming_cars[index]} if index < len(incoming_cars) else base_car)
        # Dynamic state may list cars the base does not know yet.
        cars.extend(incoming_cars[len(base_cars):])
        merged["consist"] = cars
    else:
        merged["consist"] = base_cars
    merged["player_avatar"] = {**(base.get("player_avatar") or {}), **(incoming.get("player_avatar") or {})}
    merged.pop("dynamic", None)
    return merged


def demo_track_distance(train: dict[str, Any]) -> float | None:
    distance = _as_float(train.get("wheel_distance_front"))
    if distance is None:
        distance = _as_float(train.get("spline_length_front"))
    if distance is None:
        return None
    length = _as_float(train.get("spline_length_front"))
    ahead = distance + DEMO_OFFSET_CM
    if length is None or ahead <= max(0.0, length - 400.0):
        return ahead
    behind = distance - DEMO_OFFSET_CM
    if behind >= 0:
        return behind
    return distance


def _world_xyz(value: Any) -> tuple[float, float, float | None] | None:
    if isinstance(value, Vec3):
        if value.x is None or value.y is None:
            return None
        return (float(value.x), float(value.y), None if value.z is None else float(value.z))
    if isinstance(value, dict):
        x = _as_float(value.get("x"))
        y = _as_float(value.get("y"))
        if x is None or y is None:
            return None
        return (x, y, _as_float(value.get("z")))
    if isinstance(value, (tuple, list)) and len(value) >= 2:
        x = _as_float(value[0])
        y = _as_float(value[1])
        if x is None or y is None:
            return None
        z = _as_float(value[2]) if len(value) > 2 else None
        return (x, y, z)
    return None


def _track_world_xyz(
    track_world: Callable[[str | None, float | None], Any] | None,
    spline_name: str | None,
    distance: float | None,
) -> tuple[float, float, float | None] | None:
    if track_world is None or distance is None:
        return None
    try:
        point = _world_xyz(track_world(spline_name, distance))
    except Exception:
        return None
    if point is None or (abs(point[0]) <= 1000 and abs(point[1]) <= 1000):
        return None
    return point


def _car_pose_on_track(
    front: tuple[float, float, float | None], back: tuple[float, float, float | None]
) -> tuple[dict[str, float], dict[str, float]]:
    """Body centre and map-space rotation of a car standing on two track points."""
    front_z, back_z = front[2] or 0.0, back[2] or 0.0
    dx, dy, dz = front[0] - back[0], front[1] - back[1], front_z - back_z
    return (
        {"x": (front[0] + back[0]) / 2, "y": (front[1] + back[1]) / 2, "z": (front_z + back_z) / 2 + BODY_ABOVE_TRACK_CM},
        {"x": math.degrees(math.atan2(dz, math.hypot(dx, dy))), "y": math.degrees(math.atan2(dy, dx)), "z": 0.0},
    )


def demo_peer_state(
    local: dict[str, Any],
    now: float | None = None,
    track_world: Callable[[str | None, float | None], Any] | None = None,
) -> dict[str, Any]:
    stamp = time.time() if now is None else now
    train = dict(local.get("train") or {})
    local_world = dict(train.get("world_position") or {})
    distance = demo_track_distance(train)
    spline_name = _as_str(train.get("spline_name"))
    placed = _track_world_xyz(track_world, spline_name, distance)
    if placed is None:
        mapped = world_on_game_track(
            spline_name,
            _as_float(train.get("map_lon")),
            _as_float(train.get("map_lat")),
            DEMO_OFFSET_CM,
        )
        if mapped:
            placed = (mapped[0], mapped[1], _as_float(local_world.get("z")))
    if placed is not None:
        train["world_position"] = {"x": placed[0], "y": placed[1], "z": placed[2]}
        mapped_ll = world_to_lonlat(placed[0], placed[1])
        if mapped_ll:
            train["map_lon"], train["map_lat"] = mapped_ll
        if distance is not None:
            train["wheel_distance_front"] = distance
    else:
        train["world_position"] = {"x": None, "y": None, "z": None}
        train["map_lon"] = None
        train["map_lat"] = None
    train["consist_id"] = "DEMO"
    train["evc"] = "9999"
    train["name"] = "DEMO_ECS_CAB_FRONT"
    train["class_name"] = DEMO_ECS_CLASS
    train["wagon_count"] = DEMO_ECS_CAR_COUNT
    train["destination"] = train.get("destination") or "Depo"
    # "rotation" is the game's Move_Train_rotator, which is not a map heading.
    # The rendered body is; without a live game only the former exists.
    rendered = train.get("render_rotation") or {}
    rotation = dict(rendered if rendered.get("y") is not None else train.get("rotation") or {})
    yaw = _as_float(rotation.get("y")) or 0.0
    radians = yaw * 3.141592653589793 / 180.0
    spacing_direction = -1.0
    spline_length = _as_float(train.get("spline_length_front"))
    if distance is not None:
        last_offset = DEMO_ECS_CAR_SPACING_CM * (DEMO_ECS_CAR_COUNT - 1)
        if distance < last_offset:
            spacing_direction = 1.0
        if spline_length is not None and distance + last_offset > spline_length:
            spacing_direction = -1.0

    demo_consist: list[dict[str, Any]] = []
    for index in range(DEMO_ECS_CAR_COUNT):
        car_distance = None
        if distance is not None:
            car_distance = distance + spacing_direction * DEMO_ECS_CAR_SPACING_CM * index
        car_world = placed if index == 0 else _track_world_xyz(track_world, spline_name, car_distance)
        if car_world is None and placed is not None:
            offset = DEMO_ECS_CAR_SPACING_CM * index
            car_world = (
                placed[0] + spacing_direction * offset * math.cos(radians),
                placed[1] + spacing_direction * offset * math.sin(radians),
                placed[2],
            )
        car_map = world_to_lonlat(car_world[0], car_world[1]) if car_world is not None else None
        render_position = None if car_world is None else {"x": car_world[0], "y": car_world[1], "z": car_world[2]}
        render_rotation = dict(rotation)
        rear = None
        if car_distance is not None and car_world is not None:
            rear = _track_world_xyz(track_world, spline_name, car_distance + spacing_direction * BOGIE_SPACING_CM)
        if rear is not None and rear[:2] != car_world[:2]:
            render_position, render_rotation = _car_pose_on_track(car_world, rear)
        if index == DEMO_ECS_CAR_COUNT - 1:
            # The rear cab faces the other way.
            render_rotation = {
                "x": -(_as_float(render_rotation.get("x")) or 0.0),
                "y": ((_as_float(render_rotation.get("y")) or 0.0) + 360.0) % 360.0 - 180.0,
                "z": -(_as_float(render_rotation.get("z")) or 0.0),
            }
        demo_consist.append(
            {
                "name": f"DEMO_ECS_{index + 1}",
                "class_name": DEMO_ECS_CLASS,
                "role": "wagon" if 0 < index < DEMO_ECS_CAR_COUNT - 1 else "cab",
                "train_type": "Ečs",
                "possessed": index == 0,
                "position": {"x": None, "y": None, "z": None},
                "world_position": {
                    "x": None if car_world is None else car_world[0],
                    "y": None if car_world is None else car_world[1],
                    "z": None if car_world is None else car_world[2],
                },
                "map_lon": None if car_map is None else car_map[0],
                "map_lat": None if car_map is None else car_map[1],
                "rotation": render_rotation,
                "headlights_on": index == 0,
                "headlight_state": 1 if index == 0 else 0,
                "tail_lights_on": index == DEMO_ECS_CAR_COUNT - 1,
                "saloon_light_on": True,
                "cab_light_on": False,
                "vehicle_number": str(9001 + index),
                "destination": train["destination"],
                "route_code": train.get("route_code"),
                "render_position": render_position or {"x": None, "y": None, "z": None},
                "render_rotation": render_rotation,
            }
        )
    for key in ("rotation", "render_position", "render_rotation"):
        train[key] = demo_consist[0][key]
    return {
        "schema": MP_SCHEMA,
        "type": "state",
        "player_id": "demo-peer",
        "name": "Demo strojvedoucí",
        "timestamp_ms": int(stamp * 1000),
        "connected": True,
        "source": "demo",
        "clock": local.get("clock"),
        "train": train,
        "consist": demo_consist,
        "demo": True,
    }


def player_record(
    *,
    player_id: str,
    name: str | None = None,
    state: dict[str, Any] | None = None,
    self_player: bool = False,
    demo: bool = False,
    seen_ms: int | None = None,
    address: str | None = None,
) -> dict[str, Any]:
    payload = state or {}
    train = payload.get("train") or {}
    consist = payload.get("consist") or []
    map_lon, map_lat = train.get("map_lon"), train.get("map_lat")
    if map_lon is None:
        world = train.get("world_position") or {}
        map_lon, map_lat = world_to_lonlat(world.get("x"), world.get("y")) or (None, None)
    wagon_count = train.get("wagon_count")
    if wagon_count is None and consist:
        wagon_count = len(consist)
    return {
        "player_id": player_id,
        "name": name or _as_str(payload.get("name")) or player_id[:8],
        "self": self_player,
        "demo": demo or bool(payload.get("demo")),
        "has_state": bool(payload.get("type") == "state" or train.get("class_name") or train.get("evc") or train.get("name") or train.get("speed") is not None),
        "seen_ms": seen_ms or payload.get("received_ms") or payload.get("timestamp_ms"),
        "connected": payload.get("connected"),
        "clock": payload.get("clock"),
        "address": address,
        "stats": player_stats(payload.get("stats")),
        "consist_count": len(consist) if consist else wagon_count,
        "train": {
            "evc": train.get("evc"),
            "class_name": train.get("class_name"),
            "speed": train.get("speed"),
            "destination": train.get("destination"),
            "station_id": train.get("station_id"),
            "spline_name": train.get("spline_name"),
            "direction_smer1": train.get("direction_smer1"),
            "wagon_count": wagon_count,
            "consist_id": train.get("consist_id"),
            "map_lon": map_lon,
            "map_lat": map_lat,
            "world_position": train.get("world_position"),
            "rotation": train.get("rotation"),
        },
    }


def peer_as_train(peer: dict[str, Any]) -> TrainTelemetry:
    train = TrainTelemetry.from_dict(peer.get("train") or {})
    train.possessed = False
    if not train.name:
        train.name = _as_str(peer.get("name"))
    return train


def write_remote_file(payload: dict[str, Any], path: Path | None = None) -> Path:
    target = path or mp_remote_file()
    _replace_remote_file(encode_message(payload), target)
    return target


def _replace_remote_file(data: bytes, target: Path) -> None:
    target.parent.mkdir(parents=True, exist_ok=True)
    tmp = target.with_suffix(f"{target.suffix}.{os.getpid()}.tmp")
    tmp.write_bytes(data)
    tmp.replace(target)


def encode_message(payload: dict[str, Any]) -> bytes:
    return (json.dumps(payload, ensure_ascii=False, separators=(",", ":")) + "\n").encode("utf-8")


def decode_message(line: bytes) -> dict[str, Any] | None:
    try:
        payload = json.loads(line.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError):
        return None
    return payload if isinstance(payload, dict) else None


def mark_admin(payload: dict[str, Any]) -> dict[str, Any]:
    """Tells the dashboard which of the listed players runs the room."""
    admin_id = (payload.get("admin") or {}).get("player_id")
    payload["players"] = [{**player, "admin": bool(admin_id) and player.get("player_id") == admin_id}
                          for player in payload["players"]]
    return payload


def room_info(
    admin: dict[str, Any] | None, own_id: str | None = None, snapshot: TelemetrySnapshot | None = None
) -> dict[str, Any] | None:
    """What the game tells its player about the room. ``None`` outside a room.

    ``needs_cab`` says that the others do not see a train of this player yet:
    it becomes theirs, and is sent, when they first sit in its cab.
    """
    if not admin:
        return None
    info = {"admin": admin["player_id"] == own_id, "admin_name": admin.get("name")}
    if (snapshot is not None and snapshot.connected and snapshot.multiplayer_train_owned is False
            and snapshot.world_id and snapshot.world_id not in MENU_WORLDS):
        info["needs_cab"] = True
    return info


class GhostFeed:
    """Latest render snapshot. The default file never waits on a pipe writer in Unreal's tick."""

    def __init__(self, path: Path | None = None) -> None:
        self.path = path or mp_remote_file()
        pipe_name = os.getenv("BIS_MP_REMOTE_PIPE") if path is None else None
        self.pipe = RemotePipeServer(pipe_name) if pipe_name else None
        self._last_signature: tuple[Any, ...] | None = None
        self._next_heartbeat = 0.0
        self._peer_rows: dict[str, tuple[tuple[Any, ...], bytes]] = {}
        self._file: Any = None
        self._graffiti = GraffitiFiles(self.path.parent)

    def _write(self, body: bytes) -> None:
        """Overwrite the snapshot in place, through a file that stays open.

        Replacing the file 60 times a second made Windows (and antivirus) open
        a new file on the game's thread every frame, 3 ms on average and up to
        20 ms. The same frame number at both ends tells the reader that it did
        not catch a half-written snapshot.
        """
        frame = str(time.monotonic_ns()).encode("ascii")
        data = b'{"frame":' + frame + b"," + body[1:] + b'\n],"frame_end":' + frame + b"}\n"
        fresh = self._file is None
        if fresh:
            self.path.parent.mkdir(parents=True, exist_ok=True)
            if not self.path.exists():
                self.path.touch()
            if os.name == "nt":
                # "Temporary" keeps the contents in memory. Otherwise a flush to
                # the disk blocks the game's read for tens of milliseconds.
                import ctypes

                ctypes.windll.kernel32.SetFileAttributesW(str(self.path), 0x100)
            self._file = open(self.path, "r+b", buffering=0)
        try:
            size = 0 if fresh else os.fstat(self._file.fileno()).st_size
            self._file.seek(0)
            self._file.write(data.ljust(size))
            if fresh:
                self._file.truncate()
        except OSError:
            self._close()
            raise

    def _close(self) -> None:
        if self._file is not None:
            self._file.close()
            self._file = None

    @staticmethod
    def _row(peer: dict[str, Any]) -> bytes:
        """One peer as a line: named values, then everything that changes with movement as numbers.

        ``motion`` is seq, timestamp_ms, avatar_timestamp_ms, received_ms and
        then x, y, z, pitch, yaw, roll of the walking player and of every car;
        1e9 stands for unknown. The game parses it far faster than objects,
        and the named part rarely differs from the previous line.
        """

        def number(value: Any) -> str:
            known = isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value)
            return "1e9" if not known else str(value) if isinstance(value, int) else repr(round(value, 3))

        def pose(entity: Any) -> list[str]:
            position, rotation = (entity or {}).get("world_position") or {}, (entity or {}).get("rotation") or {}
            return [number(position.get(axis)) for axis in "xyz"] + [number(rotation.get(axis)) for axis in "xyz"]

        def named(entity: Any) -> dict[str, Any]:
            return {key: value for key, value in (entity or {}).items()
                    if key not in ("world_position", "rotation") and value is not None}

        measured = any((car.get("world_position") or {}).get("x") is not None for car in peer.get("consist") or [])
        numbers = [number(peer.get(key)) for key in ("seq", "timestamp_ms", "avatar_timestamp_ms", "received_ms")]
        numbers += pose(peer.get("player_avatar"))
        for car in peer.get("consist") or []:
            numbers += pose(car)
        head = {"player_id": peer.get("player_id"), "name": peer.get("name"), "world_id": peer.get("world_id"),
                # Only a consist without measured cars is placed by the train.
                "train": named(peer.get("train")) if measured else peer.get("train"),
                "consist": [named(car) for car in peer.get("consist") or []],
                "player_avatar": named({key: value for key, value in (peer.get("player_avatar") or {}).items() if key not in ("torch", "spray", "handset")})}
        if peer.get("paint"):
            head["paint"] = peer["paint"]
        if isinstance(peer.get("passengers"), dict):
            head["passengers"] = peer["passengers"]
        people = b""
        if isinstance(peer.get("crowd"), dict):
            head["crowd"] = {key: peer["crowd"][key] for key in ("station", "looks")}
            people = b',"people":[' + ",".join(map(str, peer["crowd"]["people"])).encode("ascii") + b"]"
        for key in ("riders", "walkers"):
            if isinstance(peer.get(key), list) and peer[key]:
                people += b',"%s":[' % key.encode("ascii") + ",".join(map(number, peer[key][:1000])).encode("ascii") + b"]"
        torch = (peer.get("player_avatar") or {}).get("torch")
        if isinstance(torch, dict):
            people += b',"torch":[' + ",".join(number(torch.get(key)) for key in ("light", "pitch", "yaw")).encode("ascii") + b"]"
        for key in ("spray", "handset"):
            held = (peer.get("player_avatar") or {}).get(key)
            if isinstance(held, list) and len(held) == 3:
                people += b',"%s":[' % key.encode("ascii") + ",".join(map(number, held)).encode("ascii") + b"]"
        return encode_message(head)[:-2] + people + b',"motion":[' + ",".join(numbers).encode("ascii") + b"]}"

    @staticmethod
    def _pose(entity: Any, keys: tuple[str, ...]) -> dict[str, Any]:
        result = _pick(entity, keys + ("world_position", "rotation"))
        if isinstance(entity, dict):
            position, rotation = entity.get("render_position"), entity.get("render_rotation")
            if isinstance(position, dict) and position.get("x") is not None and position.get("y") is not None:
                result["world_position"] = position
            if isinstance(rotation, dict) and rotation.get("y") is not None:
                result["rotation"] = rotation
        return result

    def start(self) -> None:
        if self.pipe:
            self.pipe.start()
        self.publish([])

    def foreign_session_active(self, modes: tuple[str, ...] = ("multiplayer",)) -> bool:
        """Whether another SDK process is feeding one of these modes into this file."""
        try:
            with open(self.path, "rb") as file:
                header = file.read(16384).split(b"\n", 1)[0]
            payload = json.loads(header.removesuffix(b',"peers":[').removesuffix(b',"world":') + b"}")
        except (OSError, ValueError):
            return False
        active = payload.get("modes") or {}
        return (payload.get("writer") != os.getpid() and any(active.get(mode) for mode in modes)
                and now_ms() - int(payload.get("generated_ms") or 0) < 2500)

    def stop(self) -> None:
        self._last_signature = None
        self.publish([])
        self._close()
        self._graffiti.stop()
        if self.pipe:
            self.pipe.stop()

    def publish(
        self,
        peers: list[dict[str, Any]],
        world: dict[str, Any] | None = None,
        authority: bool = False,
        modes: dict[str, bool] | None = None,
        config: dict[str, bool] | None = None,
        room: dict[str, Any] | None = None,
        own_id: str | None = None,
        notices: list[dict[str, Any]] | None = None,
        graffiti: list[dict[str, Any]] | None = None,
        own_name: str | None = None,
        clock_offset_ms: int = 0,
        tv: list[dict[str, Any]] | None = None,
        fireworks_start: int | None = None,
        station: dict[str, Any] | None = None,
    ) -> None:
        names = {str(peer.get("player_id")): str(peer.get("name") or "") for peer in peers}
        files = self._graffiti
        if graffiti is not None:
            files.update(graffiti, [name for name in (*names.values(), own_name) if name])
        paint = files.paint(own_name) if graffiti is not None else None
        peer_signatures = tuple((peer.get("player_id"), peer.get("seq"), peer.get("timestamp_ms"),
                                 peer.get("received_ms"), peer.get("connected"),
                                 files.paint(peer.get("name")), (peer.get("crowd") or {}).get("revision")) for peer in peers)
        mode_payload = {key: bool(value) for key, value in (modes or {}).items() if isinstance(value, bool)}
        config_payload = {key: bool(value) for key, value in (config or {}).items() if isinstance(value, bool)}
        signature = (
            peer_signatures,
            None if world is None else (world.get("epoch"), world.get("revision"), world.get("sequence")),
            authority,
            mode_payload,
            config_payload,
            room,
            [item["id"] for item in notices or []],
            None if graffiti is None else (files.revision, unfinished(graffiti)),
            paint,
            tv,
            station,
        )
        now = time.monotonic()
        if signature == self._last_signature and now < self._next_heartbeat:
            return
        # UI-only metadata and the local player's own state stay out of this stream.
        rows = {}
        render_peers = []
        for peer, peer_signature in zip(peers, peer_signatures):
            player_id = peer.get("player_id")
            if not isinstance(player_id, str) or peer.get("connected") is False:
                continue
            if not self.pipe and (cached := self._peer_rows.get(player_id)) and cached[0] == peer_signature:
                rows[player_id] = cached
                continue
            render_peer = _pick(peer, ("player_id", "name", "seq", "timestamp_ms", "avatar_timestamp_ms", "received_ms", "world_id", "passengers", "riders", "walkers", "crowd"))
            render_peer["train"] = self._pose(peer.get("train"), (
                "class_name", "consist_id", "wagon_count",
                "headlights_on", "headlight_state", "destination", "route_code", "left_door_open", "right_door_open",
                "crash", "traffic", "evc", "station_id", "speed_limit",
            ))
            render_peer["consist"] = [
                self._pose(car, ("class_name", "name", "role", "possessed",
                            "left_door_open", "right_door_open", "headlights_on", "headlight_state", "tail_lights_on",
                            "saloon_light_on", "cab_light_on", "open_doors", "destination", "route_code", "vehicle_number"))
                for car in (peer.get("consist") or [])[:16]
            ]
            render_peer["paint"] = files.paint(peer.get("name"))
            render_peer["player_avatar"] = _pick(peer.get("player_avatar"), ("mode", "is_sitting", "is_crouching", "is_in_train", "ride", "torch", "spray", "handset", "mushroom", "world_position", "rotation"))
            if self.pipe:
                render_peers.append(render_peer)
            else:
                rows[player_id] = (peer_signature, self._row(render_peer))
        self._peer_rows = rows
        payload = {
            "schema": MP_SCHEMA,
            "generated_ms": now_ms(),
            "writer": os.getpid(),
            "world_authority": authority,
            "modes": mode_payload,
            "config": config_payload,
            "room": room,
            "player_id": own_id,
            "notices": notices or [],
            "tv_tiles": TV_TILES,
        }
        if tv:
            payload["tv"] = tv
        if station:
            payload["crowd"] = station
        if graffiti is not None:
            can = files.can()
            payload.update(graffiti=files.revision, painting=unfinished(graffiti), spray_can=can, spray={**can, "paint": paint} if paint else None)
        if room is not None:
            payload["forager"] = {"clock_offset_ms": clock_offset_ms, **mushroom_pictures(), "voices": voices()}
            payload["fireworks"] = {"start": fireworks_start, **firework_assets()}
        try:
            if self.pipe:
                self.pipe.publish({**payload, "world": world, "peers": render_peers})
            else:
                # Still ordinary JSON. The world and every peer have a line
                # of their own, so Lua decodes only the lines that changed.
                header = (encode_message(payload)[:-2] + b',"world":\n'
                          + encode_message(world)[:-1] + b',"peers":[\n')
                data = header + b",\n".join(row for _, row in rows.values())
                self._write(data)
        except OSError:
            # The file can be briefly locked; retry on the next tick.
            return
        self._last_signature = signature
        self._next_heartbeat = now + 0.5


class StatusFeed:
    """Tells the in-game overlay what runs when there is no local multiplayer session.

    With a relay it also passes on the players connected to it, so the hosting
    player sees them. It never replaces a fresh multiplayer feed written by
    another SDK process on this computer. With nothing running it only says
    that the launcher is open, and then any other feed goes first.
    """

    def __init__(self, telemetry: Callable[[], bool], relay: Callable[[], MpRelay | None], path: Path | None = None) -> None:
        self._telemetry = telemetry
        self._relay = relay
        self._feed = GhostFeed(path)
        self._stop = threading.Event()
        self._thread = threading.Thread(target=self._loop, daemon=True)

    def start(self) -> None:
        if self._feed.pipe:
            self._feed.pipe.start()
        self._thread.start()

    def stop(self) -> None:
        self._stop.set()
        self._thread.join()
        if self._feed.pipe or not self._feed.foreign_session_active():
            self._feed.stop()

    def _loop(self) -> None:
        next_check, foreign = 0.0, False
        while not self._stop.is_set():
            relay, telemetry = self._relay(), self._telemetry()
            now = time.monotonic()
            if now >= next_check:
                next_check = now + 0.25
                foreign = self._feed.pipe is None and self._feed.foreign_session_active(
                    ("multiplayer",) if telemetry or relay is not None else ("multiplayer", "telemetry")
                )
            if foreign:
                pass
            elif relay is not None:
                self._feed.publish(
                    relay.peer_states(),
                    relay.world_state(),
                    modes={"telemetry": telemetry, "multiplayer": True},
                    config=relay.config(),
                    room=room_info(relay.admin()),
                    notices=relay.notices(),
                    graffiti=relay.graffiti(),
                    tv=relay.tv(),
                )
            else:
                self._feed.publish([], modes={"telemetry": telemetry, "multiplayer": False, "launcher": True})
            self._stop.wait(MP_GHOST_INTERVAL_S if relay is not None and not foreign else 0.25)


class LineBuffer:
    def __init__(self) -> None:
        self._buf = bytearray()

    def feed(self, data: bytes) -> list[dict[str, Any]]:
        self._buf.extend(data)
        messages: list[dict[str, Any]] = []
        while True:
            index = self._buf.find(b"\n")
            if index < 0:
                if len(self._buf) > MAX_LINE_BYTES:
                    self._buf.clear()
                break
            line = bytes(self._buf[:index]) if index <= MAX_LINE_BYTES else b""
            del self._buf[: index + 1]
            if not line.strip():
                continue
            payload = decode_message(line)
            if payload is not None:
                messages.append(payload)
        return messages


class MpRelay:
    def config(self) -> dict[str, bool]:
        return {
            "disable_ai_trains": self.disable_ai_trains,
            "train_collisions": self.train_collisions,
            "tunnel_lights": self.tunnel_lights,
            "ars_limits": self.ars_limits,
            "radio_chat": self.radio_chat,
            # With AI trains every game has its own trains, which take its own people.
            "shared_passengers": self.shared_passengers and self.disable_ai_trains,
            "radio_actions": self.radio_actions,
            "buy_equipment": self.buy_equipment,
        }

    @staticmethod
    def normalized_config(value: object) -> dict[str, bool]:
        data = value if isinstance(value, dict) else {}
        return {
            "disable_ai_trains": bool(data.get("disable_ai_trains")),
            "train_collisions": bool(data.get("train_collisions")),
            "tunnel_lights": bool(data.get("tunnel_lights")),
            # A relay of an older SDK does not know it and has the limits on.
            "ars_limits": bool(data.get("ars_limits", True)),
            # Nor would it pass the messages on.
            "radio_chat": bool(data.get("radio_chat")),
            "shared_passengers": bool(data.get("shared_passengers")),
            # The room of an older relay has neither: everybody has the equipment.
            "radio_actions": bool(data.get("radio_actions")),
            "buy_equipment": bool(data.get("buy_equipment")),
        }

    def __init__(
        self,
        host: str,
        port: int,
        *,
        disable_ai_trains: bool = False,
        train_collisions: bool = False,
        tunnel_lights: bool = False,
        ars_limits: bool = True,
        radio_chat: bool = True,
        shared_passengers: bool = True,
        radio_actions: bool = True,
        buy_equipment: bool = True,
        notices: Collection[str] = DEFAULT_NOTICES,
    ) -> None:
        self.host = host
        self.port = port
        self.disable_ai_trains = bool(disable_ai_trains)
        self.train_collisions = bool(train_collisions)
        self.tunnel_lights = bool(tunnel_lights)
        self.ars_limits = bool(ars_limits)
        self.radio_chat = bool(radio_chat)
        self.shared_passengers = bool(shared_passengers)
        self.radio_actions = bool(radio_actions)
        self.buy_equipment = bool(buy_equipment)
        self._crowds = Crowds()
        self._radio = RadioDesk()
        self._asked: tuple[int, int] | None = None
        self._board = NoticeBoard(notices)
        self._notices = NoticeLog()
        self._sock: socket.socket | None = None
        self._stop = threading.Event()
        self._thread: threading.Thread | None = None
        self._lock = threading.Lock()
        self._clients: dict[socket.socket, dict[str, Any]] = {}
        self._world: dict[str, Any] | None = None
        self._clock = RoomClock()
        self._world_epoch = 0
        self._world_revision = 0
        self._room_world_id: str | None = None
        self._room_gates: dict[str, bool] = {}
        self._gate_revisions: dict[str, int] = {}
        self._signal_revisions: dict[str, int] = {}
        # Routes set by the dispatchers of other games: signal -> revision, aspect, time.
        self._signal_requests: dict[str, tuple[int, int, float]] = {}
        self._joined = 0
        self._gate_sent_revisions: dict[str, int] = {}
        self._world_full_revision = 0
        self._world_frames: dict[int, bytes] = {}
        self._state_no = 0
        self._wall = GraffitiWall()
        self._tv = Televisions()

    def set_notices(self, kinds: Collection[str]) -> None:
        """What the room is told about; it can change while the room is open."""
        with self._lock:
            self._board.enabled = frozenset(kinds) & set(NOTICE_KINDS)

    def set_tunnel_lights(self, enabled: bool) -> None:
        """Lights the tunnels of every player; it can change while the room is open."""
        self._set_option("tunnel_lights", enabled)
        with self._lock:
            self._radio.fulfilled(LIGHTS)

    def set_ars_limits(self, enabled: bool) -> None:
        """Whether the ARS holds the drivers to the speed limit; it can change while the room is open."""
        self._set_option("ars_limits", enabled)

    def set_radio_chat(self, enabled: bool) -> None:
        """Whether the drivers can write to the room by radio; it can change while the room is open."""
        self._set_option("radio_chat", enabled)

    def set_radio_actions(self, enabled: bool) -> None:
        """Whether the dispatcher does what is asked for by radio, and a hand-held one fires the fireworks; it can change while the room is open."""
        self._set_option("radio_actions", enabled)

    def set_buy_equipment(self, enabled: bool) -> None:
        """Whether players have to buy the marker, the can and the radio; it can change while the room is open."""
        self._set_option("buy_equipment", enabled)

    def _dispatch_locked(self, now: float) -> None:
        """The dispatcher answers the players and does for the whole room what they asked for."""
        admin = self._admin_locked()
        ask = self._radio.ask(now) if admin else None
        # Whoever joins again or becomes the administrator is asked once more.
        asked = (ask["id"], admin["joined"]) if ask else None
        if asked != self._asked:
            self._asked = asked
            self._broadcast_locked({"schema": MP_SCHEMA, "type": "radio_ask", "ask": ask,
                                    "admin_id": admin["player_id"] if admin else None})
        answers, done = self._radio.due(now)
        for answer in answers:
            self._broadcast_locked({"schema": MP_SCHEMA, "type": "radio", **answer})
        for order, name in done:
            if order == GRAFFITI:
                self._wash_locked()
                self._announce_locked(self._board.washed(name))
            else:
                self._radio.fulfilled(LIGHTS)
                self._change_option_locked(LIGHTS, order == "lights_on", self._board.lights_switched(name, order == "lights_on"))

    def set_shared_passengers(self, enabled: bool) -> None:
        """Whether all players in a station see the same people; it can change while the room is open."""
        if self.disable_ai_trains:
            self._set_option("shared_passengers", enabled)
        if not enabled:
            with self._lock:
                self._crowds.clear()

    def radio_requests(self) -> dict[str, str]:
        """What the players ask the administrator of the relay for, and who."""
        with self._lock:
            return self._radio.requests(time.monotonic())

    def _set_option(self, name: str, enabled: bool) -> None:
        with self._lock:
            self._change_option_locked(name, bool(enabled), self._board.option_changed(name, bool(enabled)))

    def _change_option_locked(self, name: str, enabled: bool, notice: dict[str, Any] | None) -> None:
        if getattr(self, name) != enabled:
            setattr(self, name, enabled)
            self._broadcast_locked({"schema": MP_SCHEMA, "type": "config", "server_config": self.config()})
            self._announce_locked(notice)

    def graffiti(self) -> list[dict[str, Any]]:
        with self._lock:
            return self._wall.pieces

    def wash_graffiti(self) -> int:
        """Removes every painting from the games of all players."""
        with self._lock:
            return self._wash_locked()

    def _wash_locked(self) -> int:
        count = self._wall.wash()
        self._radio.fulfilled(GRAFFITI)
        self._broadcast_locked({"schema": MP_SCHEMA, "type": "graffiti", "clear": True})
        return count

    def tv(self) -> list[dict[str, Any]]:
        """The games on the televisions, for the game of the hosting player."""
        with self._lock:
            return self._tv.feed(time.monotonic())

    def _handle_tv_locked(self, client: socket.socket, info: dict[str, Any], message: dict[str, Any]) -> None:
        world_id, now = _as_str(message.get("world_id")), time.monotonic()
        if not info.get("player_id") or not world_id or world_id in MENU_WORLDS:
            return
        value = message.get("game")
        counts = self._tv.play(info["player_id"], world_id, value, now, self._connected_locked)
        told = {"schema": MP_SCHEMA, "type": "tv", "tv": self._tv.state(value.get("set") if isinstance(value, dict) else None, now)}
        if counts:
            self._broadcast_locked(told)
        elif told["tv"]:
            # Somebody else was faster: their game returns to this player's screen.
            self._send_locked(client, told)

    def _tell_station_locked(self, player_ids: Collection[str]) -> None:
        """Who makes the people in the station, and all the people there."""
        for client, info in self._clients.items():
            if info.get("player_id") in player_ids:
                self._send_locked(client, {"schema": MP_SCHEMA, "type": "crowd", **self._crowds.state(info["player_id"])})

    def _handle_crowd_locked(self, info: dict[str, Any], message: dict[str, Any]) -> None:
        player_id, world_id = info.get("player_id"), _as_str(message.get("world_id"))
        told = told_crowd(message.get("crowd"), message.get("people"))
        if not player_id or told is None or not self.config()["shared_passengers"]:
            return
        if not world_id or world_id in MENU_WORLDS:
            told = {"station": "", "looks": [], "people": []}
        came, left = self._crowds.update(player_id, world_id or "", told)
        self._tell_station_locked(left)
        if came:
            self._tell_station_locked({player_id})
        others = self._crowds.others(player_id)
        news = {"schema": MP_SCHEMA, "type": "crowd", "player_id": player_id, "crowd": told}
        for client, other in self._clients.items():
            if other.get("player_id") in others:
                self._send_locked(client, news)

    def _handle_graffiti_locked(self, info: dict[str, Any], message: dict[str, Any]) -> None:
        world_id, piece = _as_str(message.get("world_id")), message.get("piece")
        if not info.get("player_id") or not world_id or world_id in MENU_WORLDS or not isinstance(piece, dict):
            return
        # A copy of a train holds paint only where it is solid.
        if "car" in piece and (not self.train_collisions or not self._connected_locked(str(piece.get("with")))):
            return
        grown = self._wall.grow(info["player_id"], piece)
        if grown:
            self._broadcast_locked({"schema": MP_SCHEMA, "type": "graffiti", "parts": {str(grown["id"]): grown["part"]}})
            return
        added = self._wall.add(info["player_id"], info["name"], world_id, piece, time.monotonic())
        if added:
            self._broadcast_locked({"schema": MP_SCHEMA, "type": "graffiti", "add": [added[0]], "drop": added[1]})

    def notices(self) -> list[dict[str, Any]]:
        with self._lock:
            return self._notices.latest(time.monotonic())

    def _announce_locked(self, notice: dict[str, Any] | None, exclude: socket.socket | None = None) -> None:
        if notice:
            self._notices.add(notice, time.monotonic(), now_ms())
            self._broadcast_locked({"schema": MP_SCHEMA, "type": "notice", **notice}, exclude=exclude)

    def _connected_locked(self, player_id: str, exclude: socket.socket | None = None) -> bool:
        return any(info.get("player_id") == player_id for client, info in self._clients.items() if client is not exclude)

    def start(self) -> None:
        sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        sock.bind((self.host, self.port))
        sock.listen(64)
        sock.setblocking(False)
        self._sock = sock
        self.port = sock.getsockname()[1]
        self._thread = threading.Thread(target=self._io_loop, daemon=True)
        self._thread.start()

    def stop(self) -> None:
        self._stop.set()
        sock = self._sock
        if sock is not None:
            try:
                sock.close()
            except OSError:
                pass
        with self._lock:
            clients = list(self._clients)
            self._clients.clear()
        for client in clients:
            try:
                client.close()
            except OSError:
                pass

    def _accept(self) -> None:
        assert self._sock is not None
        try:
            client, addr = self._sock.accept()
        except OSError:
            return
        client.setblocking(False)
        # Small newline-delimited JSON frames must not wait for Nagle.
        client.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        with self._lock:
            self._clients[client] = {
                "player_id": None,
                "name": None,
                "state": None,
                "seen": time.time(),
                "address": f"{addr[0]}:{addr[1]}",
                "buffer": LineBuffer(),
                "outbound": [],
                "outbound_bytes": 0,
                "closing": False,
            }

    def _io_loop(self) -> None:
        """One thread serves every client, so players do not compete for the interpreter."""
        next_flush = next_stale = 0.0
        while not self._stop.is_set():
            now = time.monotonic()
            if now >= next_flush:
                next_flush = now + MP_RELAY_FLUSH_S
                with self._lock:
                    self._queue_updates_locked(now)
                    self._dispatch_locked(now)
                    for notice in self._board.due(now, {str(info["player_id"]): info["name"]
                                                        for info in self._clients.values() if info.get("player_id")}):
                        self._announce_locked(notice)
            if now >= next_stale:
                next_stale = now + 0.3
                self._drop_stale()
            with self._lock:
                clients = list(self._clients)
                waiting = [client for client, info in self._clients.items() if info["outbound"]]
                closing = [client for client, info in self._clients.items() if info["closing"]]
            for client in closing:
                self._drop_client(client)
            try:
                readable, writable, _ = select.select(
                    [self._sock, *clients], waiting, [], max(0.0, next_flush - time.monotonic())
                )
            except (OSError, ValueError):
                if self._stop.is_set() or self._sock is None or self._sock.fileno() < 0:
                    break
                for client in clients:
                    if client.fileno() < 0:
                        self._drop_client(client)
                continue
            for client in writable:
                if not self._flush_client(client):
                    self._drop_client(client)
            for client in readable:
                if client is self._sock:
                    self._accept()
                else:
                    self._receive(client)

    def _receive(self, client: socket.socket) -> None:
        try:
            data = client.recv(65536)
        except BlockingIOError:
            return
        except OSError:
            data = b""
        with self._lock:
            info = self._clients.get(client)
        if info is None:
            return
        if not data:
            self._drop_client(client)
            return
        for message in info["buffer"].feed(data):
            try:
                self._handle(client, message)
            except (AttributeError, TypeError, ValueError, KeyError):
                # One malformed message must not stop the room.
                continue

    def _queue_updates_locked(self, now: float) -> None:
        """Queue everything a recipient does not have yet as one message."""
        sources = [(client, info) for client, info in self._clients.items() if info.get("row_no")]
        for client, info in self._clients.items():
            if not info.get("wire") or info["closing"] or info["outbound_bytes"] > 0:
                continue  # a slow recipient skips samples instead of queueing them
            revision = info.get("world_revision", 0)
            if self._world and revision != self._world_revision and (
                    self._world.get("world_id") or info.get("player_id") != self._world.get("selected_host_id")):
                self._queue_locked(info, self._world_frame_locked(revision), "world_state")
                info["world_revision"] = self._world_revision
            sent = info["sent"]
            rows = []
            for source, other in sources:
                if source is client:
                    continue
                last, due = sent.get(source, (0, 0.0))
                if other["row_no"] == last or now < due:
                    continue
                if other["full_no"] > last:
                    rows.append(other["full_row"])
                if other["row_no"] > other["full_no"]:
                    rows.append(other["row"])
                sent[source] = (other["row_no"], now + self._update_interval(info, other))
            if rows:
                self._queue_locked(info, b'{"type":"states","states":[' + b",".join(rows) + b"]}\n", "states")

    @staticmethod
    def _update_interval(recipient: dict[str, Any], source: dict[str, Any]) -> float:
        here, there = recipient.get("at"), source.get("at")
        if there is None:
            return MP_FAR_INTERVAL_S
        if here is None:
            return MP_VISIBLE_INTERVAL_S
        if here[2] and there[2] and here[2] != there[2]:
            return MP_FAR_INTERVAL_S
        distance = math.hypot(here[0] - there[0], here[1] - there[1])
        return 0.0 if distance < MP_NEAR_CM else MP_VISIBLE_INTERVAL_S if distance < MP_VISIBLE_CM else MP_FAR_INTERVAL_S

    def _world_now_locked(self) -> dict[str, Any] | None:
        """The room as it is now: its clock runs between the reports, too."""
        if self._world is None:
            return None
        now = time.monotonic()
        self._signal_requests = {key: item for key, item in self._signal_requests.items() if now - item[2] < SIGNAL_REQUEST_S}
        return {**self._world, "game_time_sec": self._clock.time(now), "clock_behind": self._clock.behind,
                "signal_requests": {key: [revision, state] for key, (revision, state, _) in self._signal_requests.items()}}

    def _world_frame_locked(self, revision: int) -> bytes:
        """The world for a recipient that has ``revision``: only what changed since."""
        known = revision if revision >= self._world_full_revision else 0
        frame = self._world_frames.get(known)
        if frame is None:
            world = self._world_now_locked() or {}
            if known:
                world["base_revision"] = known
                for key, revisions in (("signals", self._signal_revisions), ("gates", self._gate_sent_revisions),
                                       ("gate_revisions", self._gate_revisions)):
                    world[key] = {name: value for name, value in world[key].items() if revisions.get(name, 0) > known}
            frame = self._world_frames[known] = encode_message(world)
        return frame

    @staticmethod
    def _queue_locked(info: dict[str, Any], data: bytes, kind: str) -> None:
        info["outbound"].append({"data": data, "offset": 0, "type": kind, "player_id": None, "dynamic": False})
        info["outbound_bytes"] += len(data)

    def _flush_client(self, client: socket.socket) -> bool:
        """Send queued relay data without blocking other clients on a slow peer."""
        with self._lock:
            info = self._clients.get(client)
            if info is None or info.get("closing"):
                return False
            outbound = info["outbound"]
            while outbound or info.get("refused"):
                if not outbound:
                    return False  # the reason is sent, now close
                frame = outbound[0]
                data = frame["data"]
                try:
                    sent = client.send(memoryview(data)[frame["offset"]:])
                except BlockingIOError:
                    return True
                except OSError:
                    return False
                if sent <= 0:
                    return False
                frame["offset"] += sent
                info["outbound_bytes"] -= sent
                if frame["offset"] < len(data):
                    return True
                outbound.pop(0)
            return True

    def _handle(self, client: socket.socket, message: dict[str, Any]) -> None:
        kind = message.get("type")
        with self._lock:
            info = self._clients.get(client)
            if info is None or info.get("refused"):
                return
            info["seen"] = time.time()
            if kind == "hello":
                player_id = _as_str(message.get("player_id")) or uuid.uuid4().hex
                name = _as_str(message.get("name")) or player_id[:8]
                if self._name_taken_locked(name, player_id):
                    self._send_locked(client, {"schema": MP_SCHEMA, "type": "refused", "reason": "name_taken", "name": name})
                    info["refused"] = True
                    return
                # The old connection of a returning player may still be open.
                known = info.get("player_id") == player_id or self._connected_locked(player_id, exclude=client)
                info["player_id"] = player_id
                self._joined_locked(info)
                info["name"] = name
                info["wire"] = message.get("wire") == WIRE_VERSION
                # The welcome carries everything known so far.
                info["sent"] = {source: (other["row_no"], 0.0) for source, other in self._clients.items()
                                if other.get("row_no") and other.get("player_id") != player_id}
                info["world_revision"] = self._world_revision if self._world else 0
                welcome = {
                    "schema": MP_SCHEMA,
                    "type": "welcome",
                    "player_id": player_id,
                    "peers": self._peer_states_locked(exclude=player_id),
                    "players": self._roster_locked(),
                    "world": self._world_now_locked(),
                    "selected_world_host_id": self._selected_world_host_locked(),
                    "world_epoch": self._world_epoch,
                    "server_config": self.config(),
                    "graffiti": self._wall.pieces,
                    "tvs": self._tv.states(time.monotonic()),
                    "wire": WIRE_VERSION,
                }
                self._send_locked(client, welcome)
                self._broadcast_locked(
                    {"schema": MP_SCHEMA, "type": "join", "player_id": player_id, "name": info["name"]},
                    exclude=client,
                )
                self._broadcast_roster_locked()
                if self._crowds.host(player_id):
                    # Back before the old connection was closed.
                    self._tell_station_locked({player_id})
                if not known:
                    self._announce_locked(self._board.joined(info["name"]), exclude=client)
                return
            if kind == "notice":
                if info.get("player_id"):
                    # The sender has read it on the screen already.
                    self._announce_locked(self._board.reported(
                        info["player_id"], info["name"], message, time.monotonic()), exclude=client)
                return
            if kind == "radio":
                if info.get("player_id"):
                    said = self._radio.say(info["player_id"], info["name"], message, time.monotonic(), self.radio_chat,
                                           self.radio_actions or self.radio_chat and info is self._admin_locked())
                    if said:
                        # To the sender too: that is how the driver knows it went out.
                        self._broadcast_locked({"schema": MP_SCHEMA, "type": "radio", **said})
                return
            if kind == "radio_answer":
                if info.get("player_id") and info is self._admin_locked():
                    self._radio.decide(message.get("ask"), message.get("yes"), time.monotonic())
                return
            if kind == "graffiti":
                self._handle_graffiti_locked(info, message)
                return
            if kind == "tv":
                self._handle_tv_locked(client, info, message)
                return
            if kind == "crowd":
                self._handle_crowd_locked(info, message)
                return
            if kind == "world_state":
                self._handle_world_locked(client, info, message)
                return
            if kind == "gate_changes":
                self._handle_gate_changes_locked(info, message)
                return
            if kind == "signal_changes":
                self._handle_signal_changes_locked(info, message)
                return
            if kind == "state":
                player_id = info.get("player_id") or _as_str(message.get("player_id"))
                if not player_id:
                    return
                info["player_id"] = player_id
                self._joined_locked(info)
                name = _as_str(message.get("name"))
                if name and name != info.get("name") and self._name_taken_locked(name, player_id):
                    name = None  # renamed in the game to a name of somebody else
                info["name"] = name or info.get("name") or player_id[:8]
                state = dict(message)
                state["player_id"] = player_id
                state["name"] = info["name"]
                state["schema"] = MP_SCHEMA
                state["type"] = "state"
                named = expand_state(state)
                merged = merge_peer_state(info.get("state"), named)
                if merged is None:
                    return
                info["state"] = {**merged, "received_ms": now_ms()}
                info["state_seen"] = time.monotonic()
                info["at"] = self._location(merged)
                self._state_no += 1
                info["row_no"] = self._state_no
                info["row"] = encode_message(state)[:-1]
                if not is_dynamic_state(state):
                    info["full_no"], info["full_row"] = self._state_no, info["row"]
                self._broadcast_locked(named, exclude=client)
                return
            if kind == "ping":
                self._send_locked(client, {"schema": MP_SCHEMA, "type": "pong", "timestamp_ms": now_ms()})

    def _name_taken_locked(self, name: str, player_id: str) -> bool:
        """Whether another player has the name; a returning player keeps their own."""
        return any(
            info.get("player_id") not in (None, player_id) and same_player_name(info.get("name"), name)
            for info in self._clients.values()
        )

    @staticmethod
    def _location(state: dict[str, Any]) -> tuple[float, float, Any] | None:
        for entity in (state.get("train"), state.get("player_avatar")):
            point = (entity or {}).get("world_position") or {}
            x, y = _as_float(point.get("x")), _as_float(point.get("y"))
            if x is not None and y is not None:
                return x, y, state.get("world_id")
        return None

    def _broadcast_world_locked(self, state: dict[str, Any], exclude: socket.socket | None = None) -> None:
        self._world_revision += 1
        previous = self._world or {}
        signals, old_signals = state["signals"], previous.get("signals") or {}
        if (previous.get("world_id") != state.get("world_id") or previous.get("epoch") != state.get("epoch")
                or old_signals.keys() - signals.keys()):
            # Something disappeared: a list of changes cannot express that.
            self._world_full_revision = self._world_revision
            self._signal_revisions = dict.fromkeys(signals, self._world_revision)
        else:
            for key, value in signals.items():
                if old_signals.get(key) != value:
                    self._signal_revisions[key] = self._world_revision
        self._world_frames.clear()
        self._world = {
            **state, "gates": dict(self._room_gates), "gate_revisions": dict(self._gate_revisions),
            "revision": self._world_revision,
        }
        self._broadcast_locked(self._world, exclude=exclude)

    def _handle_world_locked(self, client: socket.socket, info: dict[str, Any], message: dict[str, Any]) -> None:
        host_id = info.get("player_id")
        if not host_id or host_id != self._selected_world_host_locked():
            return
        if message.get("epoch", self._world_epoch) != self._world_epoch:
            return
        sequence = message.get("sequence", 0)
        if type(sequence) is not int or sequence <= info.get("world_sequence", -1):
            return
        world_id = _as_str(message.get("world_id"))
        if world_id in MENU_WORLDS:
            return
        info["world_sequence"] = sequence
        if world_id != self._room_world_id:
            self._clock.reset()
            self._room_gates.clear()
            self._gate_revisions.clear()
            self._gate_sent_revisions.clear()
            self._signal_requests.clear()
            self._room_world_id = world_id
        for key, open_state in world_values(message.get("gates"), bool).items():
            if key not in self._room_gates and len(self._room_gates) < MAX_WORLD_OBJECTS:
                self._room_gates[key] = open_state
                self._gate_sent_revisions[key] = self._world_revision + 1
        game_time = _as_float(message.get("game_time_sec"))
        if game_time is not None and 0 <= game_time < 86400:
            alone = len({other["player_id"] for other in self._clients.values() if other.get("player_id")}) == 1
            self._clock.report(game_time, time.monotonic(), alone)
        state = {
            "schema": MP_SCHEMA, "type": "world_state", "world_id": world_id,
            "player_id": host_id, "selected_host_id": host_id, "epoch": self._world_epoch,
            "sequence": sequence, "received_ms": now_ms(),
            "metro_open": message.get("metro_open") if type(message.get("metro_open")) is bool else None,
            "events": world_events(message.get("events")),
            "signals": world_values(message.get("signals"), int),
        }
        # New clients with a world identifier need the accepted gate state even
        # as clock authority. Older clients don't publish interactive changes.
        self._broadcast_world_locked(state, exclude=None if world_id else client)

    def _handle_signal_changes_locked(self, info: dict[str, Any], message: dict[str, Any]) -> None:
        """A dispatcher set a route in the game of a player: the administrator's game shows it."""
        if (not info.get("player_id") or info["player_id"] == self._selected_world_host_locked() or not self._world
                or message.get("world_id") != self._room_world_id or message.get("epoch") != self._world_epoch):
            return
        known = self._world.get("signals") or {}
        changes = {key: state for key, state in signal_requests(message.get("changes")).items() if key in known}
        if changes:
            self._world_revision += 1
            for key, state in changes.items():
                self._signal_requests[key] = (self._world_revision, state, time.monotonic())
            self._world_frames.clear()
            self._world = {**self._world, "revision": self._world_revision}
            self._broadcast_locked(self._world_now_locked() or {})

    def _handle_gate_changes_locked(self, info: dict[str, Any], message: dict[str, Any]) -> None:
        if (not info.get("player_id") or not self._world or not self._room_world_id
                or message.get("world_id") != self._room_world_id or message.get("epoch") != self._world_epoch):
            return
        changes = world_values(message.get("changes"), bool)
        changed = False
        for key, open_state in changes.items():
            if key not in self._room_gates and len(self._room_gates) >= MAX_WORLD_OBJECTS:
                continue
            if self._room_gates.get(key) != open_state:
                self._room_gates[key] = open_state
                self._gate_revisions[key] = self._gate_sent_revisions[key] = self._world_revision + 1
                changed = True
        if changed:
            self._broadcast_world_locked(self._world)

    def world_state(self) -> dict[str, Any] | None:
        with self._lock:
            return self._world_now_locked()

    def roster(self) -> list[dict[str, Any]]:
        with self._lock:
            return self._roster_locked()

    def peer_states(self, exclude: str | None = None) -> list[dict[str, Any]]:
        cutoff = time.monotonic() - PEER_STALE_S
        with self._lock:
            return [
                dict(state)
                for info in self._clients.values()
                if (state := info.get("state"))
                and info.get("player_id")
                and info.get("player_id") != exclude
                and float(info.get("state_seen") or 0) >= cutoff
            ]

    def _roster_locked(self) -> list[dict[str, Any]]:
        players = []
        for info in self._clients.values():
            player_id = info.get("player_id")
            if not player_id:
                continue
            players.append(
                player_record(
                    player_id=str(player_id),
                    name=info.get("name"),
                    state=info.get("state"),
                    seen_ms=int(float(info.get("seen") or 0) * 1000),
                    address=info.get("address"),
                )
            )
        players.sort(key=lambda item: (str(item.get("name") or ""), str(item.get("player_id") or "")))
        return players

    def _joined_locked(self, info: dict[str, Any]) -> None:
        if "joined" not in info:
            self._joined += 1
            info["joined"] = self._joined

    def _admin_locked(self) -> dict[str, Any] | None:
        # By the order of joining, not of the connections: a player whose
        # connection was accepted sooner may introduce themselves later, and
        # two players would then both take themselves for the administrator.
        return min((info for info in self._clients.values() if info.get("player_id")),
                   key=lambda info: info.get("joined", 0), default=None)

    def _selected_world_host_locked(self) -> str | None:
        info = self._admin_locked()
        return None if info is None else str(info["player_id"])

    def admin(self) -> dict[str, Any] | None:
        """The room administrator: the player who has been connected the longest."""
        with self._lock:
            info = self._admin_locked()
            return None if info is None else {"player_id": str(info["player_id"]), "name": info.get("name")}

    def _broadcast_roster_locked(self) -> None:
        self._broadcast_locked({"schema": MP_SCHEMA, "type": "roster", "players": self._roster_locked()})

    def _peer_states_locked(self, exclude: str | None = None) -> list[dict[str, Any]]:
        peers = []
        for info in self._clients.values():
            state = info.get("state")
            player_id = info.get("player_id")
            if not state or not player_id or player_id == exclude:
                continue
            peers.append(state)
        return peers

    def _broadcast_locked(self, payload: dict[str, Any], exclude: socket.socket | None = None) -> None:
        # Encode once per broadcast. States and the world reach current clients
        # in batches instead, see _queue_updates_locked.
        data = encode_message(payload)
        batched = payload.get("type") in {"state", "world_state"}
        for client, info in self._clients.items():
            if client is exclude or (batched and info.get("wire")):
                continue
            if not self._send_encoded_locked(client, payload, data):
                info["closing"] = True

    def _send_locked(self, client: socket.socket, payload: dict[str, Any]) -> bool:
        return self._send_encoded_locked(client, payload, encode_message(payload))

    def _send_encoded_locked(
        self, client: socket.socket, payload: dict[str, Any], data: bytes
    ) -> bool:
        info = self._clients.get(client)
        if info is None or info.get("closing"):
            return False
        outbound = info["outbound"]
        kind = payload.get("type")
        player_id = _as_str(payload.get("player_id"))

        # Position updates are snapshots, not events. If this recipient is
        # behind, replace its unsent snapshot from that player rather than
        # making it replay a queue of stale positions after it becomes writable.
        dynamic = is_dynamic_state(payload)
        if (kind in ("state", "crowd") and player_id) or kind == "world_state":
            for index in range(len(outbound) - 1, -1, -1):
                frame = outbound[index]
                if (frame["type"] == kind and frame["player_id"] == player_id and frame["offset"] == 0
                        and (not dynamic or frame["dynamic"])):
                    info["outbound_bytes"] -= len(frame["data"])
                    del outbound[index]

        if info["outbound_bytes"] + len(data) > MAX_RELAY_OUTBOUND_BYTES:
            return False
        outbound.append({"data": data, "offset": 0, "type": kind, "player_id": player_id, "dynamic": dynamic})
        info["outbound_bytes"] += len(data)
        return True

    def _drop_client(self, client: socket.socket) -> None:
        with self._lock:
            previous_host = self._selected_world_host_locked()
            info = self._clients.pop(client, None)
            player_id = None if info is None else info.get("player_id")
            for other in self._clients.values():
                other.get("sent", {}).pop(client, None)
            if player_id:
                selected_host = self._selected_world_host_locked()
                if player_id == previous_host and player_id != selected_host:
                    self._world_epoch += 1
                    self._clock.new_admin(time.monotonic())
                    if self._world and selected_host:
                        # The room goes on: clocks keep running in every game
                        # and signals and gates stay until the new
                        # administrator publishes.
                        self._world_revision += 1
                        self._world_full_revision = self._world_revision
                        self._world_frames.clear()
                        self._world = {**self._world, "player_id": selected_host, "selected_host_id": selected_host,
                                       "epoch": self._world_epoch, "sequence": -1,
                                       "revision": self._world_revision}
                    else:
                        self._world = None
                    self._broadcast_locked(
                        {
                            "schema": MP_SCHEMA,
                            "type": "world_host",
                            "selected_host_id": selected_host,
                            "world_epoch": self._world_epoch,
                            "world": self._world_now_locked(),
                        }
                    )
                    if selected_host is None:
                        self._clock.reset()
                        self._room_world_id = None
                        self._room_gates.clear()
                        self._gate_revisions.clear()
                        self._gate_sent_revisions.clear()
                self._broadcast_locked({"schema": MP_SCHEMA, "type": "leave", "player_id": player_id})
                self._broadcast_roster_locked()
                if not self._connected_locked(player_id):
                    self._announce_locked(self._board.left(player_id, info["name"]))
                    self._radio.left(player_id)
                    self._tell_station_locked(self._crowds.leave(player_id))
                    if player_id == previous_host and selected_host:
                        self._announce_locked(self._board.new_admin(next(
                            other["name"] for other in self._clients.values() if other.get("player_id") == selected_host)))
        try:
            client.close()
        except OSError:
            pass

    def _drop_stale(self) -> None:
        cutoff = time.time() - PEER_STALE_S * 4
        stale: list[socket.socket] = []
        with self._lock:
            for client, info in self._clients.items():
                if info.get("seen", 0) < cutoff:
                    stale.append(client)
        for client in stale:
            self._drop_client(client)


class MpClient:
    def __init__(
        self,
        host: str,
        port: int,
        player_id: str,
        name: str,
        on_peers: Callable[[dict[str, dict[str, Any]]], None] | None = None,
    ) -> None:
        self.host = host
        self.port = port
        self.player_id = player_id
        self.name = name
        self.on_peers = on_peers
        self._stop = threading.Event()
        self._thread: threading.Thread | None = None
        self._lock = threading.Lock()
        self._send_lock = threading.Lock()
        self._state_lock = threading.Lock()
        self._sock: socket.socket | None = None
        self._pending_state: dict[str, Any] | None = None
        self._peers: dict[str, dict[str, Any]] = {}
        self._players: dict[str, dict[str, Any]] = {}
        self._seq = 0
        self._last_static_sig: str | None = None
        self._last_dynamic_sig: str | None = None
        self._last_full_ms = 0.0
        self._last_queued_ms = 0.0
        self._world: dict[str, Any] | None = None
        self._packer: StatePacker | None = None
        self._server_config = MpRelay.normalized_config(None)
        self._world_selected_host_id: str | None = None
        self._world_epoch = 0
        self._world_seq = 0
        self._pending_world: dict[str, Any] | None = None
        self._pending_gates: dict[str, Any] | None = None
        self._pending_signals: dict[str, Any] | None = None
        self._pending_notices: deque[dict[str, Any]] = deque(maxlen=16)
        self._notices = NoticeLog()
        self._radio = RadioLog()
        self._radio_ask: dict[str, Any] | None = None
        self._graffiti: list[dict[str, Any]] = []
        self._room_time = RoomTime()
        self._tv = Televisions()
        self._crowds = CrowdView()
        self._pending_crowd: dict[str, Any] | None = None
        self.connected = False
        self.last_error: str | None = None
        # Why the relay does not want this client; it does not try again then.
        self.refused: str | None = None

    def start(self) -> None:
        self._thread = threading.Thread(target=self._loop, daemon=True)
        self._thread.start()

    def stop(self) -> None:
        self._stop.set()
        with self._send_lock:
            sock = self._sock
            self._sock = None
            self.connected = False
            if sock is not None:
                try:
                    sock.shutdown(socket.SHUT_RDWR)
                except OSError:
                    pass
                try:
                    sock.close()
                except OSError:
                    pass
        with self._state_lock:
            self._pending_state = None

    def peers(self) -> dict[str, dict[str, Any]]:
        cutoff = now_ms() - int(PEER_STALE_S * 1000)
        with self._lock:
            live = {
                key: value
                for key, value in self._peers.items()
                if int(value.get("received_ms") or 0) >= cutoff or value.get("demo")
            }
            self._peers = live
            return dict(live)

    def players(self) -> list[dict[str, Any]]:
        with self._lock:
            return [dict(item) for item in self._players.values()]

    def world_state(self) -> dict[str, Any] | None:
        with self._lock:
            return self._world

    def is_world_authority(self) -> bool:
        with self._lock:
            return self._world_selected_host_id == self.player_id

    def admin(self) -> dict[str, Any] | None:
        with self._lock:
            admin_id = self._world_selected_host_id if self.connected else None
            if not admin_id:
                return None
            if admin_id == self.player_id:
                return {"player_id": admin_id, "name": self.name}
            known = self._peers.get(admin_id) or self._players.get(admin_id) or {}
            return {"player_id": admin_id, "name": _as_str(known.get("name")) or admin_id[:8]}

    def world_epoch(self) -> int:
        with self._lock:
            return self._world_epoch

    def server_config(self) -> dict[str, bool]:
        with self._lock:
            return dict(self._server_config)

    def publish_world(self, state: dict[str, Any]) -> None:
        with self._state_lock:
            self._world_seq += 1
            wire = dict(state)
            wire["schema"] = MP_SCHEMA
            wire["type"] = "world_state"
            wire["player_id"] = self.player_id
            wire["sequence"] = self._world_seq
            wire["timestamp_ms"] = wire.get("timestamp_ms") or now_ms()
            self._pending_world = wire

    def publish_gate_changes(self, world_id: str, changes: dict[str, bool]) -> None:
        epoch = self.world_epoch()
        with self._state_lock:
            pending = self._pending_gates or {}
            queued = pending.get("changes", {}) if pending.get("world_id") == world_id and pending.get("epoch") == epoch else {}
            self._pending_gates = {"schema": MP_SCHEMA, "type": "gate_changes", "world_id": world_id,
                                   "epoch": epoch, "changes": {**queued, **changes}}

    def publish_signal_changes(self, world_id: str, changes: dict[str, int]) -> None:
        epoch = self.world_epoch()
        with self._state_lock:
            pending = self._pending_signals or {}
            queued = pending.get("changes", {}) if pending.get("world_id") == world_id and pending.get("epoch") == epoch else {}
            self._pending_signals = {"schema": MP_SCHEMA, "type": "signal_changes", "world_id": world_id,
                                     "epoch": epoch, "changes": {**queued, **changes}}

    def clock_offset_ms(self) -> int:
        """How far the clock of the relay is ahead of this one."""
        return self._room_time.offset_ms

    def publish_notice(self, notice: dict[str, Any]) -> None:
        """Tell the room what happened to this player."""
        if self.connected:
            with self._state_lock:
                self._pending_notices.append({"schema": MP_SCHEMA, "type": "notice", **notice})

    def publish_radio(self, message: dict[str, Any]) -> None:
        """Say something to the room by radio, or answer what somebody asks for."""
        if self.connected:
            kind = "radio_answer" if "ask" in message else "radio"
            with self._state_lock:
                self._pending_notices.append({"schema": MP_SCHEMA, "type": kind, **message})

    def radio_ask(self) -> dict[str, Any] | None:
        """What this player is asked as the administrator of the room."""
        with self._lock:
            return self._radio_ask if self.connected else None

    def radio(self) -> list[dict[str, Any]]:
        with self._lock:
            return self._radio.latest()

    def publish_graffiti(self, world_id: str, piece: dict[str, Any]) -> None:
        if self.connected:
            with self._state_lock:
                self._pending_notices.append({"schema": MP_SCHEMA, "type": "graffiti", "world_id": world_id, "piece": piece})

    def publish_tv(self, world_id: str, game: dict[str, Any]) -> None:
        if self.connected:
            with self._state_lock:
                self._pending_notices.append({"schema": MP_SCHEMA, "type": "tv", "world_id": world_id, "game": game})

    def tv(self) -> list[dict[str, Any]]:
        with self._lock:
            return self._tv.feed(time.monotonic())

    def publish_crowd(self, world_id: str | None, told: dict[str, Any], people: list[Any]) -> None:
        """The people of this game in the station of its player; only the newest list matters."""
        if self.connected:
            with self._state_lock:
                self._pending_crowd = {"schema": MP_SCHEMA, "type": "crowd", "world_id": world_id, "crowd": told, "people": people}

    def station(self) -> dict[str, Any] | None:
        """The station of the player and who makes the people there."""
        with self._lock:
            return self._crowds.place()

    def with_people(self, peers: list[dict[str, Any]]) -> list[dict[str, Any]]:
        with self._lock:
            return self._crowds.with_people(peers)

    def graffiti(self) -> list[dict[str, Any]]:
        """Paintings of the room, the last known ones while it reconnects."""
        with self._lock:
            return self._graffiti

    def notices(self) -> list[dict[str, Any]]:
        with self._lock:
            return self._notices.latest(time.monotonic())

    def publish(self, state: dict[str, Any]) -> None:
        # Never let slow network writes block the telemetry reader. Keep only
        # the newest state; the socket-owning thread sends it when writable.
        with self._state_lock:
            self._seq += 1
            wire = dict(state)
            wire["seq"] = self._seq
            if not wire.get("timestamp_ms"):
                wire["timestamp_ms"] = now_ms()
            static_sig = state_static_signature(wire)
            dynamic_sig = state_dynamic_signature(wire)
            now = time.monotonic() * 1000.0
            moved = dynamic_sig != self._last_dynamic_sig
            # Stationary trains only heartbeat; moving trains send dynamic
            # updates every MP_STATE_INTERVAL_S from the socket thread.
            if (
                not moved
                and static_sig == self._last_static_sig
                and self._pending_state is None
                and now - self._last_queued_ms < MP_STATIONARY_HEARTBEAT_S * 1000.0
                and now - self._last_full_ms < MP_KEYFRAME_INTERVAL_S * 1000.0
            ):
                return
            if (
                static_sig != self._last_static_sig
                or now - self._last_full_ms >= MP_KEYFRAME_INTERVAL_S * 1000.0
                or self._last_queued_ms == 0.0
                or (self._pending_state is not None and not is_dynamic_state(self._pending_state))
            ):
                self._last_static_sig = static_sig
                self._last_full_ms = now
            else:
                wire = make_dynamic_state(wire)
            self._last_dynamic_sig = dynamic_sig
            self._last_queued_ms = now
            self._pending_state = wire

    def _take_pending_state(self) -> dict[str, Any] | None:
        with self._state_lock:
            state = self._pending_state
            self._pending_state = None
            return state

    def _take_pending_world(self) -> dict[str, Any] | None:
        with self._state_lock:
            if self._pending_world is not None:
                state, self._pending_world = self._pending_world, None
            elif self._pending_gates is not None:
                state, self._pending_gates = self._pending_gates, None
            elif self._pending_signals is not None:
                state, self._pending_signals = self._pending_signals, None
            elif self._pending_crowd is not None:
                state, self._pending_crowd = self._pending_crowd, None
            else:
                state = self._pending_notices.popleft() if self._pending_notices else None
            return state

    def _loop(self) -> None:
        delay = 0.4
        while not self._stop.is_set():
            attempt_started = time.monotonic()
            try:
                self._connect_once()
            except OSError as exc:
                if not self._stop.is_set() and self.last_error is None:
                    self.last_error = f"Relay connection error: {exc}"
            except Exception as exc:  # noqa: BLE001
                if not self._stop.is_set():
                    self.last_error = f"Relay client error: {type(exc).__name__}: {exc}"
            if self._stop.is_set() or self.refused:
                break
            if time.monotonic() - attempt_started >= 5.0:
                delay = 0.4
            self._stop.wait(delay)
            delay = min(delay * 1.6, 4.0)

    def _connect_once(self) -> None:
        sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        phase = "connect"
        tx_data: bytes | None = None
        tx_offset = 0
        tx_kind: str | None = None
        try:
            sock.settimeout(2.0)
            sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
            sock.connect((self.host, self.port))
            sock.setblocking(False)
            with self._send_lock:
                self._sock = sock
                self.connected = False
            tx_data = encode_message(
                {
                    "schema": MP_SCHEMA,
                    "type": "hello",
                    "player_id": self.player_id,
                    "name": self.name,
                    "wire": WIRE_VERSION,
                }
            )
            tx_kind = "hello"
            buffer = LineBuffer()
            last_ping = time.monotonic()
            last_state_sent: float | None = None
            handshake_deadline = time.monotonic() + 5.0
            while not self._stop.is_set():
                now = time.monotonic()
                if not self.connected and now >= handshake_deadline:
                    phase = "handshake"
                    raise TimeoutError("relay did not send a welcome message")

                if self.connected and tx_data is None:
                    world_message = self._take_pending_world()
                    if world_message is not None:
                        tx_data = encode_message(world_message)
                        tx_kind = world_message["type"]
                        tx_offset = 0
                    elif last_state_sent is None or now - last_state_sent >= MP_SEND_INTERVAL_S - 0.002:
                        state = self._take_pending_state()
                        if state is not None:
                            tx_data = encode_message(self._packer.pack(state) if self._packer else state)
                            tx_kind = "state"
                            tx_offset = 0
                    if tx_data is None and now - last_ping >= 1.0:
                        tx_data = encode_message({"schema": MP_SCHEMA, "type": "ping"})
                        tx_kind = "ping"
                        tx_offset = 0

                phase = "wait for relay"
                try:
                    readable, writable, _ = select.select(
                        [sock], [sock] if tx_data is not None else [], [], MP_CLIENT_IO_POLL_S
                    )
                except (OSError, ValueError) as exc:
                    if self._stop.is_set():
                        break
                    phase = "socket poll"
                    raise OSError(f"socket poll failed: {exc}") from exc

                if sock in readable:
                    phase = "receive"
                    try:
                        data = sock.recv(65536)
                    except BlockingIOError:
                        data = None
                    if data == b"":
                        if not self._stop.is_set():
                            self.last_error = "Relay closed the connection."
                        break
                    if data:
                        for message in buffer.feed(data):
                            if message.get("type") == "refused":
                                name = _as_str(message.get("name")) or self.name
                                self.refused = self.last_error = (
                                    f"Přezdívku {name} už používá jiný hráč v místnosti. Zvol si jinou."
                                    if message.get("reason") == "name_taken"
                                    else "Relay připojení odmítlo."
                                )
                                return
                            self._handle(message)
                            if message.get("type") == "welcome":
                                with self._send_lock:
                                    if self._sock is sock:
                                        self.connected = True
                                        self.last_error = None
                                last_ping = time.monotonic()

                if sock in writable and tx_data is not None:
                    phase = f"send {tx_kind or 'message'}"
                    try:
                        sent = sock.send(memoryview(tx_data)[tx_offset:])
                    except BlockingIOError:
                        continue
                    if sent <= 0:
                        raise OSError("socket closed while sending")
                    tx_offset += sent
                    if tx_offset >= len(tx_data):
                        completed_kind = tx_kind
                        tx_data = None
                        tx_offset = 0
                        tx_kind = None
                        if completed_kind == "state":
                            last_state_sent = time.monotonic()
                        elif completed_kind == "ping":
                            last_ping = time.monotonic()
                            self._room_time.asked(time.time() * 1000)
        except OSError as exc:
            if not self._stop.is_set():
                self.last_error = f"{phase}: {exc}"
            raise
        finally:
            with self._send_lock:
                if self._sock is sock:
                    self._sock = None
                    self.connected = False
                try:
                    sock.shutdown(socket.SHUT_RDWR)
                except OSError:
                    pass
                try:
                    sock.close()
                except OSError:
                    pass
            with self._state_lock:
                self._pending_state = None
                self._pending_world = None
                self._pending_gates = None
                self._pending_signals = None
                self._pending_crowd = None
                self._pending_notices.clear()
                # Force a full keyframe after reconnect so receivers can
                # rebuild the consist shape for this peer.
                self._last_static_sig = None
                self._last_dynamic_sig = None
                self._last_full_ms = 0.0
                self._last_queued_ms = 0.0
            with self._lock:
                self._crowds.clear()
                self._players.clear()
                self._peers.clear()
                self._world = None
                self._world_selected_host_id = None
                self._world_epoch = 0

    def _handle(self, message: dict[str, Any]) -> None:
        kind = message.get("type")
        if kind == "pong":
            self._room_time.answered(message.get("timestamp_ms"), time.time() * 1000)
            return
        if kind == "states":
            for state in message.get("states") or []:
                self._handle(state)
            return
        if kind == "state":
            message = expand_state(message)
        changed = False
        with self._lock:
            if kind == "welcome":
                if isinstance(message.get("server_config"), dict):
                    self._server_config = MpRelay.normalized_config(message["server_config"])
                # This connection is new (or re-established): the relay has
                # no base state for us yet, so force a full keyframe next.
                with self._state_lock:
                    self._pending_state = None
                    self._last_static_sig = None
                    self._last_dynamic_sig = None
                    self._last_full_ms = 0.0
                    self._last_queued_ms = 0.0
                self._graffiti = received_graffiti(message.get("graffiti"))
                self._tv.show_all(message.get("tvs"), time.monotonic())
                self._packer = StatePacker() if message.get("wire") == WIRE_VERSION else None
                self._world_selected_host_id = _as_str(message.get("selected_world_host_id"))
                self._world_epoch = int(message.get("world_epoch") or 0)
                if message.get("world"):
                    self._world = {**message["world"], "received_ms": now_ms(), "clock_received_ms": now_ms()}
                for peer in message.get("peers") or []:
                    player_id = _as_str(peer.get("player_id"))
                    if player_id and player_id != self.player_id:
                        stored = dict(peer)
                        stored["received_ms"] = now_ms()
                        self._peers[player_id] = stored
                        changed = True
                self._store_players_locked(message.get("players") or [])
            elif kind == "graffiti":
                dropped = message.get("drop") or []
                kept = [] if message.get("clear") else [item for item in self._graffiti if item["id"] not in dropped]
                parts = message.get("parts") or {}
                kept = [{**item, "part": parts[str(item["id"])]} if str(item["id"]) in parts else item for item in kept]
                self._graffiti = kept + received_graffiti(message.get("add"))
            elif kind == "tv":
                self._tv.show(message.get("tv"), time.monotonic())
            elif kind == "crowd":
                self._crowds.show(message)
            elif kind == "notice":
                self._notices.add(message, time.monotonic(), now_ms())
            elif kind == "radio":
                self._radio.add(message, self.player_id, now_ms())
            elif kind == "radio_ask":
                self._radio_ask = ask_text(message.get("ask")) if message.get("admin_id") == self.player_id else None
            elif kind == "config":
                if isinstance(message.get("server_config"), dict):
                    self._server_config = MpRelay.normalized_config(message["server_config"])
                    if not self._server_config["shared_passengers"]:
                        self._crowds.clear()
            elif kind == "world_host":
                self._world_selected_host_id = _as_str(message.get("selected_host_id"))
                epoch = int(message.get("world_epoch") or 0)
                if epoch != self._world_epoch:
                    world = message.get("world")
                    self._world = ({**world, "received_ms": now_ms(), "clock_received_ms": now_ms()}
                                   if isinstance(world, dict) else None)
                    self._world_epoch = epoch
                changed = True
            elif kind == "world_state":
                if message.get("epoch", self._world_epoch) == self._world_epoch and message.get("selected_host_id"):
                    # The relay decides who the administrator is. An older one
                    # may have chosen another player without telling.
                    self._world_selected_host_id = _as_str(message["selected_host_id"])
                    same_clock = self._world and self._world.get("sequence") == message.get("sequence")
                    if "base_revision" in message:
                        # Only the changes since the revision this client has.
                        if not self._world or self._world.get("revision") != message["base_revision"]:
                            return
                        message = {**message, **{key: {**(self._world.get(key) or {}), **(message.get(key) or {})}
                                                 for key in ("signals", "gates", "gate_revisions")}}
                        del message["base_revision"]
                    # Gates of others come while the administrator is silent, too.
                    # An older relay then repeats the time it was told last.
                    old_time = same_clock and self._world.get("game_time_sec") == message.get("game_time_sec")
                    self._world = {**message, "received_ms": self._world["received_ms"] if same_clock else now_ms(),
                                   "clock_received_ms": self._world["clock_received_ms"] if old_time else now_ms()}
                    changed = True
            elif kind == "roster":
                self._store_players_locked(message.get("players") or [])
                changed = True
            elif kind == "join":
                player_id = _as_str(message.get("player_id"))
                if player_id:
                    current = dict(self._players.get(player_id) or {})
                    state = None
                    if current.get("has_state"):
                        state = {"name": current.get("name"), "train": current.get("train") or {}, "connected": current.get("connected"), "clock": current.get("clock"), "stats": current.get("stats")}
                    self._players[player_id] = player_record(
                        player_id=player_id,
                        name=_as_str(message.get("name")) or current.get("name"),
                        state=state,
                        seen_ms=now_ms(),
                        address=current.get("address"),
                    )
                    changed = True
            elif kind == "state":
                player_id = _as_str(message.get("player_id"))
                if player_id and player_id != self.player_id:
                    merged = merge_peer_state(self._peers.get(player_id), message)
                    if merged is None:
                        # Dynamic update before any full state arrived; the
                        # next keyframe will establish the consist shape.
                        return
                    merged["received_ms"] = now_ms()
                    merged["seq"] = message.get("seq", merged.get("seq"))
                    self._peers[player_id] = merged
                    changed = True
            elif kind == "leave":
                player_id = _as_str(message.get("player_id"))
                if player_id and player_id in self._peers:
                    self._peers.pop(player_id, None)
                    changed = True
                if player_id and player_id in self._players:
                    self._players.pop(player_id, None)
                    changed = True
        if changed and self.on_peers:
            self.on_peers(self.peers())

    def _store_players_locked(self, players: list[Any]) -> None:
        stored: dict[str, dict[str, Any]] = {}
        for item in players:
            if not isinstance(item, dict):
                continue
            player_id = _as_str(item.get("player_id"))
            if not player_id:
                continue
            record = dict(item)
            record["player_id"] = player_id
            stored[player_id] = record
        self._players = stored


class MpSession:
    def __init__(
        self,
        reader: Callable[[], TelemetrySnapshot],
        name: str,
        relay_host: str | None = None,
        relay_port: int | None = None,
        demo: bool = False,
        remote_path: Path | None = None,
        track_world: Callable[[str | None, float | None], Any] | None = None,
        keep_name: bool = False,
    ) -> None:
        self.reader = reader
        self.name = name
        # A name chosen by the player is not replaced by the one in the game.
        self.keep_name = keep_name
        self.player_id = load_player_id(name)
        self.demo = demo
        self.track_world = track_world
        self._ghost_feed = GhostFeed(remote_path)
        self._lock = threading.Lock()
        self._snapshot = reader()
        self._local = extract_local_state(self._snapshot, self.player_id, self.name)
        self._demo_peer = demo_peer_state(self._local, track_world=self.track_world) if demo else None
        self._client: MpClient | None = None
        if relay_host and relay_port:
            self._client = MpClient(relay_host, relay_port, self.player_id, self.name)
        self._local_world: dict[str, Any] | None = None
        self._last_world_publish = 0.0
        self._sent_gate_versions: dict[str, int] = {}
        self._sent_signal_versions: dict[str, int] = {}
        self._sent_paint: tuple[Any, Any] = (None, None)
        self._paint_sent_at = 0.0
        self._sent_tv: dict[str, Any] | None = None
        self._sent_crowd: Any = None
        self._crowd_sent_at = 0.0
        self._gate_map: str | None = None
        self._watcher = NoticeWatcher()
        self._radio_watcher = RadioWatcher()
        self._transformation = Transformation()
        self._launches = Launches()
        self._stop = threading.Event()
        self._thread = threading.Thread(target=self._loop, daemon=True)
        self._ghost_thread = threading.Thread(target=self._publish_ghosts, daemon=True)

    def start(self) -> None:
        if self._client:
            self._client.start()
        self._ghost_feed.start()
        self._thread.start()
        self._ghost_thread.start()

    def stop(self) -> None:
        self._stop.set()
        if self._client:
            self._client.stop()
        if self._ghost_thread.is_alive():
            self._ghost_thread.join()
        self._ghost_feed.stop()

    def latest(self) -> TelemetrySnapshot:
        with self._lock:
            return self._snapshot

    @property
    def refused(self) -> str | None:
        return self._client.refused if self._client else None

    def _remote_peers(self) -> list[dict[str, Any]]:
        peers = [] if self._client is None else list(self._client.peers().values())
        with self._lock:
            if self._demo_peer is not None:
                peers.append(self._demo_peer)
        return peers

    def _room_ms(self) -> float:
        return time.time() * 1000 + (self._client.clock_offset_ms() if self._client else 0)

    def _publish_ghosts(self) -> None:
        while not self._stop.is_set():
            started = time.monotonic()
            authority = bool(self._client and self._client.is_world_authority())
            world = self._client.world_state() if self._client else None
            config = self._client.server_config() if self._client else {}
            with self._lock:
                snapshot = self._snapshot
            room = room_info(self._client.admin() if self._client else None, self.player_id, snapshot)
            if room is not None and self._transformation.active:
                room["mushroom"] = True
            chat, actions = config.get("radio_chat"), config.get("radio_actions")
            if room is not None and (chat or actions):
                offered = presets(config.get("tunnel_lights") is True, station_of(snapshot))
                # Without the chat only what the dispatcher does is left.
                room["radio"] = {"presets": offered if chat else offered[:len(REQUESTS)], "chat": bool(chat), "actions": bool(actions),
                                 "messages": self._client.radio(), "handset": handset_pictures()}
                if actions and (sound := beep()):
                    room["radio"]["beep"] = sound
                if ask := self._client.radio_ask():
                    room["radio"]["ask"] = ask
            peers = self._remote_peers()
            shared = self._client is not None and config.get("shared_passengers") is True
            if shared:
                peers = self._client.with_people(peers)
            launches = [snapshot.fireworks, *((peer.get("player_avatar") or {}).get("fireworks") for peer in peers)]
            self._ghost_feed.publish(
                peers,
                world,
                authority,
                modes={"telemetry": True, "multiplayer": self._client is not None or self.demo},
                config=config,
                room=room,
                own_id=self.player_id,
                notices=self._client.notices() if self._client else None,
                graffiti=self._client.graffiti() if self._client else None,
                tv=self._client.tv() if self._client else None,
                own_name=self.name,
                clock_offset_ms=self._client.clock_offset_ms() if self._client else 0,
                fireworks_start=self._launches.update(launches, self._room_ms()),
                station=self._client.station() if shared else None,
            )
            self._stop.wait(max(0, MP_GHOST_INTERVAL_S - (time.monotonic() - started)))

    def mp_payload(self) -> dict[str, Any]:
        with self._lock:
            local = dict(self._local)
            snapshot = self._snapshot
        peers = [with_map_coordinates(peer) for peer in self._remote_peers()]
        players = self._player_list(local, peers)
        authority = bool(self._client and self._client.is_world_authority())
        world = self._client.world_state() if self._client else None
        if authority and world is None:
            world = self._local_world
        payload = {
            "schema": MP_SCHEMA,
            "session_running": True,
            "connected": bool(self._client and self._client.connected) or self.demo,
            "relay_connected": bool(self._client and self._client.connected),
            "server_config": self._client.server_config() if self._client else {},
            "relay_host": None if self._client is None else self._client.host,
            "relay_port": None if self._client is None else self._client.port,
            "demo": self.demo,
            "player_id": self.player_id,
            "name": self.name,
            "refused": self.refused,
            "self": local,
            "peers": peers,
            "players": players,
            "world": world,
            "world_authority": authority,
            "admin": self._client.admin() if self._client else None,
            "world_epoch": self._client.world_epoch() if self._client else 0,
            "notes": [],
        }
        if self._client and self._client.last_error and not self._client.connected:
            payload["notes"].append(f"Relay: {self._client.last_error}")
        if not snapshot.connected:
            payload["notes"].append("Místní telemetrie zatím není připojená.")
        return mark_admin(payload)

    def _player_list(self, local: dict[str, Any], peers: list[dict[str, Any]]) -> list[dict[str, Any]]:
        players: list[dict[str, Any]] = []
        seen: set[str] = set()
        if self._client and self._client.connected:
            players.append(
                player_record(
                    player_id=self.player_id,
                    name=self.name,
                    state=local,
                    self_player=True,
                    seen_ms=now_ms(),
                )
            )
            seen.add(self.player_id)
            roster = {item.get("player_id"): item for item in self._client.players() if item.get("player_id")}
            for peer in peers:
                player_id = _as_str(peer.get("player_id"))
                if not player_id or player_id in seen or peer.get("demo"):
                    continue
                roster_item = roster.get(player_id) or {}
                players.append(
                    player_record(
                        player_id=player_id,
                        name=_as_str(peer.get("name")) or roster_item.get("name"),
                        state=peer,
                        seen_ms=peer.get("received_ms") or roster_item.get("seen_ms"),
                        address=roster_item.get("address"),
                    )
                )
                seen.add(player_id)
            for player_id, item in roster.items():
                if player_id in seen or player_id == self.player_id:
                    continue
                record = dict(item)
                record["self"] = False
                players.append(record)
                seen.add(player_id)
        if self.demo:
            demo = next((peer for peer in peers if peer.get("demo")), None)
            if demo:
                players.append(
                    player_record(
                        player_id=_as_str(demo.get("player_id")) or "demo-peer",
                        name=_as_str(demo.get("name")),
                        state=demo,
                        demo=True,
                        seen_ms=demo.get("timestamp_ms"),
                    )
                )
        return players

    def _loop(self) -> None:
        while not self._stop.is_set():
            started = time.monotonic()
            snapshot = self.reader()
            config = self._client.server_config() if self._client else {}
            if config.get("disable_ai_trains"):
                # Keep the multiplayer world exclusive to driven player trains.
                # Nearby unpossessed AI trains would otherwise be mirrored into
                # the MP dashboard/player records by the local telemetry source.
                snapshot.trains = [snapshot.train] if snapshot.train.class_name is not None else []
            live_name = snapshot.player_name
            if live_name and not self.keep_name:
                self.name = live_name
                if self._client:
                    self._client.name = live_name
            local = extract_local_state(snapshot, self.player_id, self.name)
            if self._transformation.update(snapshot.mushroom, snapshot.world_id is not None):
                local["player_avatar"]["mushroom"] = True
            if is_recent(snapshot.fireworks, self._room_ms()):
                local["player_avatar"]["fireworks"] = snapshot.fireworks
            demo_peer = demo_peer_state(local, track_world=self.track_world) if self.demo else None
            with self._lock:
                self._snapshot = snapshot
                self._local = local
                self._demo_peer = demo_peer
            if self._client:
                self._client.publish(local)
                self._publish_world(snapshot, started)
                self._publish_crowd(snapshot, started)
                for notice in self._watcher.update(snapshot, started):
                    self._client.publish_notice(notice)
                for said in self._radio_watcher.update(snapshot):
                    self._client.publish_radio(said)
            self._stop.wait(max(0, MP_STATE_INTERVAL_S - (time.monotonic() - started)))

    def _publish_crowd(self, snapshot: TelemetrySnapshot, now: float) -> None:
        client = self._client
        if (client is None or not client.connected or not snapshot.connected or snapshot.crowd is None
                or not client.server_config().get("shared_passengers")):
            self._sent_crowd = None  # a new connection hears everything again
            return
        told = (snapshot.world_id, snapshot.crowd, snapshot.people or [])
        if told != self._sent_crowd and now - self._crowd_sent_at >= CROWD_INTERVAL_S:
            self._sent_crowd, self._crowd_sent_at = told, now
            client.publish_crowd(*told)

    def _publish_world(self, snapshot: TelemetrySnapshot, now: float) -> None:
        client = self._client
        if client is None or not client.connected or not snapshot.connected:
            return
        if snapshot.paint and snapshot.world_id:
            # The game repeats a painting for a while, so that none is missed.
            paint = (snapshot.paint.get("id"), snapshot.paint.get("part"))
            if paint != self._sent_paint and (paint[0] != self._sent_paint[0] or now - self._paint_sent_at >= PAINT_INTERVAL_S):
                self._sent_paint, self._paint_sent_at = paint, now
                client.publish_graffiti(snapshot.world_id, snapshot.paint)
        played = tv_game(snapshot.tv)
        if played and snapshot.world_id and played != self._sent_tv:
            self._sent_tv = played
            client.publish_tv(snapshot.world_id, played)
        observed = client.world_state()
        if client.is_world_authority() and now - self._last_world_publish >= MP_WORLD_INTERVAL_S:
            epoch = client.world_epoch()
            previous = self._local_world or {}
            controls_changed = (snapshot.signals != previous.get("signals") or snapshot.gates != previous.get("gates")
                                or snapshot.events != previous.get("events")
                                or snapshot.world_id != previous.get("world_id") or epoch != previous.get("epoch")
                                or snapshot.clock.metro_open != previous.get("metro_open"))
            if controls_changed or now - self._last_world_publish >= 0.5 or observed is None:
                world = world_state_payload(snapshot, self.player_id, 0, epoch)
                if world is not None:
                    self._local_world = world
                    client.publish_world(world)
                    self._last_world_publish = now
        if not snapshot.world_id or not observed or observed.get("world_id") != snapshot.world_id:
            return
        if snapshot.world_id != self._gate_map:
            self._gate_map = snapshot.world_id
            self._sent_gate_versions.clear()
            self._sent_signal_versions.clear()
        changes = {}
        for key, update in snapshot.gate_changes.items():
            if not isinstance(update, list) or len(update) != 2:
                continue
            version, open_state = update
            if type(version) is int and type(open_state) is bool and version != self._sent_gate_versions.get(key):
                changes[key] = open_state
                self._sent_gate_versions[key] = version
        routes = {}
        for key, update in snapshot.signal_changes.items():
            if isinstance(update, list) and len(update) == 2 and update[0] != self._sent_signal_versions.get(key):
                routes[key] = update[1]
                self._sent_signal_versions[key] = update[0]
        if routes and not client.is_world_authority():
            client.publish_signal_changes(snapshot.world_id, routes)
        if changes:
            client.publish_gate_changes(snapshot.world_id, changes)
