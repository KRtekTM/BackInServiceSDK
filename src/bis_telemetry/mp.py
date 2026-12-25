from __future__ import annotations

import copy
import json
import math
import select
import socket
import threading
import time
import uuid
from pathlib import Path
from typing import Any, Callable

from . import MP_SCHEMA
from .mapdata import lonlat_to_world, world_on_game_track, world_to_lonlat
from .model import ConsistVehicle, TelemetrySnapshot, TrainTelemetry, Vec3, _as_float, _as_str
from .ipc import RemotePipeServer
from .paths import mp_player_id_file, mp_remote_file, sdk_home

PEER_STALE_S = 3.0
MAX_LINE_BYTES = 1_000_000
# 30 Hz dynamic updates while moving; stationary peers only need a heartbeat.
# Receivers interpolate/extrapolate between these samples, so the rate does
# not have to match the display refresh rate.
MP_STATE_INTERVAL_S = 0.033
MP_KEYFRAME_INTERVAL_S = 0.5
MP_STATIONARY_HEARTBEAT_S = 0.25
MP_CLIENT_IO_POLL_S = 0.01
MAX_RELAY_OUTBOUND_BYTES = 4_000_000
DEMO_OFFSET_CM = 4500.0
DEMO_ECS_CLASS = "BP_Train_Master_TM_NewOVRDRW_V2_C"
DEMO_ECS_CAR_COUNT = 3
DEMO_ECS_CAR_SPACING_CM = 1950.0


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
        "position": vec_dict(item.position),
        "world_position": vec_dict(world),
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
        "position": position,
        "world_position": position,
        "rotation": vec_dict(getattr(item, "rotation", None)),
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
    if game_time is None:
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
        # Read-only placeholders until native write APIs are runtime-verified.
        "signals": [],
        "gates": [],
    }


def extract_local_state(
    snapshot: TelemetrySnapshot,
    player_id: str,
    name: str,
) -> dict[str, Any]:
    train = snapshot.train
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
        "connected": snapshot.connected,
        "source": snapshot.source,
        "clock": snapshot.clock.current_time,
        "player_avatar": player_avatar_state(snapshot.player_avatar),
        "train": {
            "consist_id": consist_id,
            "name": train.name,
            "class_name": train.class_name,
            "evc": train.evc,
            "destination": train.destination,
            "speed": train.speed,
            "speed_cm_s": train.speed_cm_s,
            "speed_limit": train.speed_limit,
            "door_open": train.door_open,
            "left_door_open": train.left_door_open,
            "right_door_open": train.right_door_open,
            "headlights_on": train.headlights_on,
            "direction_smer1": train.direction_smer1,
            "station_id": train.station_id,
            "wagon_count": train.wagon_count,
            "spline_name": train.spline_name,
            "spline_length_front": train.spline_length_front,
            "wheel_distance_front": train.wheel_distance_front,
            "position": vec_dict(train.position),
            "world_position": vec_dict(world),
            "rotation": vec_dict(train.rotation),
            "map_lon": lon,
            "map_lat": lat,
        },
        "consist": [consist_vehicle_state(item) for item in snapshot.consist],
    }


# --- bis.mp.v2 wire split -------------------------------------------------
# Full ("static") state carries consist identity (names/classes/roles).
# Dynamic state carries only what moves, so relay traffic stays small even
# with many peers in the room. Receivers (relay + MpClient) keep the latest
# full state per peer and merge dynamics into it before exposing peers.

_TRAIN_STATIC_KEYS = ("consist_id", "name", "class_name", "evc", "destination", "wagon_count")
_TRAIN_DYNAMIC_KEYS = (
    "speed", "speed_cm_s", "speed_limit", "door_open", "left_door_open", "right_door_open",
    "headlights_on", "direction_smer1", "station_id", "spline_name", "spline_length_front",
    "wheel_distance_front", "position", "world_position", "rotation", "map_lon", "map_lat",
)
_CAR_STATIC_KEYS = ("name", "class_name", "role", "train_type", "possessed")
_CAR_DYNAMIC_KEYS = (
    "position", "world_position", "map_lon", "map_lat", "rotation",
    "left_door_open", "right_door_open",
)
_PLAYER_STATIC_KEYS = ("name", "class_name", "mode", "is_in_train", "is_sitting")
_PLAYER_DYNAMIC_KEYS = ("position", "world_position", "rotation")


def _pick(source: Any, keys: tuple[str, ...]) -> dict[str, Any]:
    if not isinstance(source, dict):
        return {}
    return {key: source.get(key) for key in keys if key in source}


def state_static_signature(state: dict[str, Any]) -> str:
    static = {
        "train": _pick(state.get("train"), _TRAIN_STATIC_KEYS),
        "consist": [_pick(car, _CAR_STATIC_KEYS) for car in (state.get("consist") or [])],
        "player_avatar": _pick(state.get("player_avatar"), _PLAYER_STATIC_KEYS),
    }
    return json.dumps(static, ensure_ascii=False, separators=(",", ":"), sort_keys=True)


def state_dynamic_signature(state: dict[str, Any]) -> str:
    dynamic = {
        "train": _pick(state.get("train"), _TRAIN_DYNAMIC_KEYS),
        "consist": [_pick(car, _CAR_DYNAMIC_KEYS) for car in (state.get("consist") or [])],
        "player_avatar": _pick(state.get("player_avatar"), _PLAYER_DYNAMIC_KEYS),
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
    if not is_dynamic_state(incoming):
        return copy.deepcopy(incoming)
    if not base or is_dynamic_state(base):
        return None
    merged = copy.deepcopy(base)
    merged_train = dict(merged.get("train") or {})
    merged_train.update(copy.deepcopy(incoming.get("train") or {}))
    merged["train"] = merged_train
    base_cars = merged.get("consist") or []
    incoming_cars = incoming.get("consist") or []
    if incoming_cars:
        cars: list[dict[str, Any]] = []
        for index, base_car in enumerate(base_cars):
            car = dict(base_car)
            if index < len(incoming_cars):
                car.update(copy.deepcopy(incoming_cars[index]))
            cars.append(car)
        # Dynamic state may list cars the base does not know yet.
        for index in range(len(base_cars), len(incoming_cars)):
            cars.append(copy.deepcopy(incoming_cars[index]))
        merged["consist"] = cars
    merged_player = dict(merged.get("player_avatar") or {})
    merged_player.update(copy.deepcopy(incoming.get("player_avatar") or {}))
    merged["player_avatar"] = merged_player
    for key, value in incoming.items():
        if key not in {"train", "consist", "player_avatar", "dynamic"}:
            merged[key] = copy.deepcopy(value)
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
    rotation = dict(train.get("rotation") or {})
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
                "rotation": rotation,
            }
        )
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
            "map_lon": train.get("map_lon"),
            "map_lat": train.get("map_lat"),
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
    target.parent.mkdir(parents=True, exist_ok=True)
    tmp = target.with_suffix(target.suffix + ".tmp")
    tmp.write_text(json.dumps(payload, ensure_ascii=False), encoding="utf-8")
    tmp.replace(target)
    return target


def encode_message(payload: dict[str, Any]) -> bytes:
    return (json.dumps(payload, ensure_ascii=False, separators=(",", ":")) + "\n").encode("utf-8")


def decode_message(line: bytes) -> dict[str, Any] | None:
    try:
        payload = json.loads(line.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError):
        return None
    return payload if isinstance(payload, dict) else None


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
            line = bytes(self._buf[:index])
            del self._buf[: index + 1]
            if not line.strip():
                continue
            payload = decode_message(line)
            if payload is not None:
                messages.append(payload)
        return messages


class MpRelay:
    def __init__(self, host: str, port: int) -> None:
        self.host = host
        self.port = port
        self._sock: socket.socket | None = None
        self._stop = threading.Event()
        self._thread: threading.Thread | None = None
        self._lock = threading.Lock()
        self._clients: dict[socket.socket, dict[str, Any]] = {}
        self._world: dict[str, Any] | None = None
        self._world_epoch = 0

    def start(self) -> None:
        sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        sock.bind((self.host, self.port))
        sock.listen(16)
        sock.settimeout(0.3)
        self._sock = sock
        self.port = sock.getsockname()[1]
        self._thread = threading.Thread(target=self._accept_loop, daemon=True)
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

    def _accept_loop(self) -> None:
        assert self._sock is not None
        while not self._stop.is_set():
            try:
                client, addr = self._sock.accept()
            except TimeoutError:
                self._drop_stale()
                continue
            except OSError:
                break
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
            threading.Thread(target=self._client_loop, args=(client,), daemon=True).start()

    def _client_loop(self, client: socket.socket) -> None:
        try:
            while not self._stop.is_set():
                with self._lock:
                    info = self._clients.get(client)
                    if info is None or info.get("closing"):
                        break
                    has_outbound = bool(info["outbound"])
                try:
                    readable, writable, _ = select.select(
                        [client], [client] if has_outbound else [], [], MP_CLIENT_IO_POLL_S
                    )
                except OSError:
                    if self._stop.is_set():
                        break
                    continue

                if client in readable:
                    try:
                        data = client.recv(65536)
                    except BlockingIOError:
                        data = None
                    except OSError:
                        break
                    if data == b"":
                        break
                    if data:
                        with self._lock:
                            info = self._clients.get(client)
                            messages = [] if info is None else info["buffer"].feed(data)
                        for message in messages:
                            self._handle(client, message)

                if client in writable and not self._flush_client(client):
                    break
        finally:
            self._drop_client(client)

    def _flush_client(self, client: socket.socket) -> bool:
        """Send queued relay data without blocking other clients on a slow peer."""
        with self._lock:
            info = self._clients.get(client)
            if info is None or info.get("closing"):
                return False
            outbound = info["outbound"]
            if not outbound:
                return True
            frame = outbound[0]
            data = frame["data"]
            offset = frame["offset"]
            try:
                sent = client.send(memoryview(data)[offset:])
            except BlockingIOError:
                return True
            except OSError:
                return False
            if sent <= 0:
                return False
            frame["offset"] += sent
            info["outbound_bytes"] -= sent
            if frame["offset"] >= len(data):
                outbound.pop(0)
            return True

    def _handle(self, client: socket.socket, message: dict[str, Any]) -> None:
        kind = message.get("type")
        with self._lock:
            info = self._clients.get(client)
            if info is None:
                return
            info["seen"] = time.time()
            if kind == "hello":
                player_id = _as_str(message.get("player_id")) or uuid.uuid4().hex
                info["player_id"] = player_id
                info["name"] = _as_str(message.get("name")) or player_id[:8]
                welcome = {
                    "schema": MP_SCHEMA,
                    "type": "welcome",
                    "player_id": player_id,
                    "peers": self._peer_states_locked(exclude=player_id),
                    "players": self._roster_locked(),
                    "world": self._world,
                    "selected_world_host_id": self._selected_world_host_locked(),
                    "world_epoch": self._world_epoch,
                }
                self._send_locked(client, welcome)
                self._broadcast_locked(
                    {"schema": MP_SCHEMA, "type": "join", "player_id": player_id, "name": info["name"]},
                    exclude=client,
                )
                self._broadcast_roster_locked()
                return
            if kind == "world_state":
                player_id = info.get("player_id") or _as_str(message.get("player_id"))
                if not player_id or player_id != self._selected_world_host_locked():
                    return
                epoch = message.get("epoch")
                if epoch is not None and int(epoch) != self._world_epoch:
                    return
                state = copy.deepcopy(message)
                state["schema"] = MP_SCHEMA
                state["type"] = "world_state"
                state["player_id"] = player_id
                state["selected_host_id"] = player_id
                self._world = state
                self._broadcast_locked(state, exclude=client)
                return
            if kind == "state":
                player_id = info.get("player_id") or _as_str(message.get("player_id"))
                if not player_id:
                    return
                info["player_id"] = player_id
                info["name"] = _as_str(message.get("name")) or info.get("name") or player_id[:8]
                state = dict(message)
                state["player_id"] = player_id
                state["name"] = info["name"]
                state["schema"] = MP_SCHEMA
                state["type"] = "state"
                merged = merge_peer_state(info.get("merged_state"), state)
                if merged is not None:
                    info["merged_state"] = merged
                    # Roster/dashboard/pipe consumers always see the merged
                    # full shape; only the wire broadcast stays dynamic.
                    info["state"] = merged
                elif is_dynamic_state(state):
                    return
                else:
                    info["state"] = state
                info["state_seen"] = time.monotonic()
                self._broadcast_locked(state, exclude=client)
                return
            if kind == "ping":
                self._send_locked(client, {"schema": MP_SCHEMA, "type": "pong", "timestamp_ms": now_ms()})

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

    def _selected_world_host_locked(self) -> str | None:
        for info in self._clients.values():
            if info.get("player_id"):
                return str(info["player_id"])
        return None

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
        # Encode once per broadcast: with N peers this avoids N JSON dumps of
        # the same state on every 33 ms update.
        data = encode_message(payload)
        for client in self._clients:
            if client is exclude:
                continue
            if not self._send_encoded_locked(client, payload, data):
                info = self._clients.get(client)
                if info is not None:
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
        if kind == "state" and player_id:
            for index in range(len(outbound) - 1, -1, -1):
                frame = outbound[index]
                if frame["type"] == "state" and frame["player_id"] == player_id and frame["offset"] == 0:
                    info["outbound_bytes"] -= len(frame["data"])
                    del outbound[index]

        if info["outbound_bytes"] + len(data) > MAX_RELAY_OUTBOUND_BYTES:
            return False
        outbound.append({"data": data, "offset": 0, "type": kind, "player_id": player_id})
        info["outbound_bytes"] += len(data)
        return True

    def _drop_client(self, client: socket.socket) -> None:
        with self._lock:
            info = self._clients.pop(client, None)
            player_id = None if info is None else info.get("player_id")
            if player_id:
                selected_host = self._selected_world_host_locked()
                if player_id == selected_host:
                    self._world_epoch += 1
                    self._world = None
                    self._broadcast_locked(
                        {
                            "schema": MP_SCHEMA,
                            "type": "world_host",
                            "selected_host_id": selected_host,
                            "world_epoch": self._world_epoch,
                            "world": None,
                        }
                    )
                self._broadcast_locked({"schema": MP_SCHEMA, "type": "leave", "player_id": player_id})
                self._broadcast_roster_locked()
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
        self._peer_bases: dict[str, dict[str, Any]] = {}
        self._players: dict[str, dict[str, Any]] = {}
        self._seq = 0
        self._last_static_sig: str | None = None
        self._last_dynamic_sig: str | None = None
        self._last_full_ms = 0.0
        self._last_queued_ms = 0.0
        self._world: dict[str, Any] | None = None
        self._world_selected_host_id: str | None = None
        self._world_epoch = 0
        self._world_seq = 0
        self._pending_world: dict[str, Any] | None = None
        self._last_world_sent: float | None = None
        self.connected = False
        self.last_error: str | None = None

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
            self._peer_bases = {
                key: value for key, value in self._peer_bases.items() if key in live
            }
            return dict(live)

    def players(self) -> list[dict[str, Any]]:
        with self._lock:
            return [dict(item) for item in self._players.values()]

    def world_state(self) -> dict[str, Any] | None:
        with self._lock:
            return copy.deepcopy(self._world) if self._world else None

    def is_world_authority(self) -> bool:
        with self._lock:
            return self._world_selected_host_id == self.player_id

    def world_epoch(self) -> int:
        with self._lock:
            return self._world_epoch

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
                and self._pending_state is None
                and now - self._last_queued_ms < MP_STATIONARY_HEARTBEAT_S * 1000.0
                and now - self._last_full_ms < MP_KEYFRAME_INTERVAL_S * 1000.0
            ):
                return
            if (
                static_sig != self._last_static_sig
                or now - self._last_full_ms >= MP_KEYFRAME_INTERVAL_S * 1000.0
                or self._last_queued_ms == 0.0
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
            state = self._pending_world
            self._pending_world = None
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
            if self._stop.is_set():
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
                    if self._pending_world is not None and (
                        self._last_world_sent is None or now - self._last_world_sent >= 1.0
                    ):
                        state = self._take_pending_world()
                        if state is not None:
                            tx_data = encode_message(state)
                            tx_kind = "world_state"
                            tx_offset = 0
                    elif last_state_sent is None or now - last_state_sent >= MP_STATE_INTERVAL_S:
                        state = self._take_pending_state()
                        if state is not None:
                            tx_data = encode_message(state)
                            tx_kind = "state"
                            tx_offset = 0
                    if tx_data is None and now - last_ping >= 1.0:
                        tx_data = encode_message({"schema": MP_SCHEMA, "type": "ping"})
                        tx_kind = "ping"
                        tx_offset = 0

                # If a state frame has not started yet, replace it with the
                # latest snapshot rather than queueing stale positions.
                if self.connected and tx_kind == "state" and tx_offset == 0:
                    newer_state = self._take_pending_state()
                    if newer_state is not None:
                        tx_data = encode_message(newer_state)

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
                        elif completed_kind == "world_state":
                            self._last_world_sent = time.monotonic()
                        elif completed_kind == "ping":
                            last_ping = time.monotonic()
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
                # Force a full keyframe after reconnect so receivers can
                # rebuild the consist shape for this peer.
                self._last_static_sig = None
                self._last_dynamic_sig = None
                self._last_full_ms = 0.0
                self._last_queued_ms = 0.0
            with self._lock:
                self._players.clear()
                self._peers.clear()
                self._peer_bases.clear()
                self._world = None
                self._world_selected_host_id = None
                self._world_epoch = 0

    def _handle(self, message: dict[str, Any]) -> None:
        kind = message.get("type")
        changed = False
        with self._lock:
            if kind == "welcome":
                # This connection is new (or re-established): the relay has
                # no base state for us yet, so force a full keyframe next.
                with self._state_lock:
                    self._last_static_sig = None
                    self._last_dynamic_sig = None
                    self._last_full_ms = 0.0
                    self._last_queued_ms = 0.0
                self._world_selected_host_id = _as_str(message.get("selected_world_host_id"))
                self._world_epoch = int(message.get("world_epoch") or 0)
                if message.get("world"):
                    self._world = dict(message["world"])
                for peer in message.get("peers") or []:
                    player_id = _as_str(peer.get("player_id"))
                    if player_id and player_id != self.player_id:
                        stored = dict(peer)
                        stored["received_ms"] = now_ms()
                        self._peers[player_id] = stored
                        if not is_dynamic_state(stored):
                            self._peer_bases[player_id] = stored
                        changed = True
                self._store_players_locked(message.get("players") or [])
            elif kind == "world_host":
                self._world_selected_host_id = _as_str(message.get("selected_host_id"))
                epoch = int(message.get("world_epoch") or 0)
                if epoch != self._world_epoch:
                    self._world = None
                    self._world_epoch = epoch
                changed = True
            elif kind == "world_state":
                self._world = dict(message)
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
                        state = {"name": current.get("name"), "train": current.get("train") or {}, "connected": current.get("connected"), "clock": current.get("clock")}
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
                    merged = merge_peer_state(self._peer_bases.get(player_id), message)
                    if merged is None:
                        # Dynamic update before any full state arrived; the
                        # next keyframe will establish the consist shape.
                        return
                    merged["received_ms"] = now_ms()
                    merged["seq"] = message.get("seq", merged.get("seq"))
                    self._peers[player_id] = merged
                    if not is_dynamic_state(message):
                        self._peer_bases[player_id] = merged
                    self._players[player_id] = player_record(
                        player_id=player_id,
                        name=_as_str(message.get("name")),
                        state=merged,
                        seen_ms=merged["received_ms"],
                        address=(self._players.get(player_id) or {}).get("address"),
                    )
                    changed = True
            elif kind == "leave":
                player_id = _as_str(message.get("player_id"))
                if player_id and player_id in self._peers:
                    self._peers.pop(player_id, None)
                    changed = True
                if player_id:
                    self._peer_bases.pop(player_id, None)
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
    ) -> None:
        self.reader = reader
        self.name = name
        self.player_id = load_player_id(name)
        self.demo = demo
        self.remote_path = remote_path
        self.track_world = track_world
        self.remote_pipe = None if remote_path is not None else RemotePipeServer()
        self._lock = threading.Lock()
        self._snapshot = reader()
        self._local = extract_local_state(self._snapshot, self.player_id, self.name)
        self._client: MpClient | None = None
        if relay_host and relay_port:
            self._client = MpClient(relay_host, relay_port, self.player_id, self.name)
        self._last_remote_sig: str | None = None
        self._local_world: dict[str, Any] | None = None
        self._last_world_publish_ms = 0.0
        self._stop = threading.Event()
        self._thread = threading.Thread(target=self._loop, daemon=True)

    def start(self) -> None:
        if self._client:
            self._client.start()
        if self.remote_pipe:
            self.remote_pipe.start()
        self._thread.start()

    def stop(self) -> None:
        self._stop.set()
        if self._client:
            self._client.stop()
        if self.remote_pipe:
            self.remote_pipe.stop()

    def latest(self) -> TelemetrySnapshot:
        with self._lock:
            return self._snapshot

    def mp_payload(self) -> dict[str, Any]:
        with self._lock:
            local = dict(self._local)
            snapshot = self._snapshot
        peers = [] if self._client is None else list(self._client.peers().values())
        if self.demo:
            peers.append(demo_peer_state(local, track_world=self.track_world))
        players = self._player_list(local, peers)
        world = self._local_world or (self._client.world_state() if self._client else None)
        payload = {
            "schema": MP_SCHEMA,
            "session_running": True,
            "connected": bool(self._client and self._client.connected) or self.demo,
            "relay_connected": bool(self._client and self._client.connected),
            "relay_host": None if self._client is None else self._client.host,
            "relay_port": None if self._client is None else self._client.port,
            "demo": self.demo,
            "player_id": self.player_id,
            "name": self.name,
            "self": local,
            "peers": peers,
            "players": players,
            "world": world,
            "world_authority": bool(self._client and self._client.is_world_authority()),
            "world_epoch": self._client.world_epoch() if self._client else 0,
            "notes": [],
        }
        if self._client and self._client.last_error and not self._client.connected:
            payload["notes"].append(f"Relay: {self._client.last_error}")
        if not snapshot.connected:
            payload["notes"].append("Místní telemetrie zatím není připojená.")
        return payload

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
            snapshot = self.reader()
            live_name = snapshot.player_name
            if live_name:
                self.name = live_name
                if self._client:
                    self._client.name = live_name
            local = extract_local_state(snapshot, self.player_id, self.name)
            with self._lock:
                self._snapshot = snapshot
                self._local = local
            if self._client:
                self._client.publish(local)
                now = time.monotonic() * 1000.0
                if self._client.is_world_authority() and now - self._last_world_publish_ms >= 1000.0:
                    world = world_state_payload(
                        snapshot,
                        self.player_id,
                        self._client._world_seq + 1,
                        self._client.world_epoch(),
                    )
                    if world is not None:
                        self._local_world = world
                        self._client.publish_world(world)
                        self._last_world_publish_ms = now
            try:
                payload = self.mp_payload()
                # Republishing the identical payload every loop only makes
                # the game-thread Lua re-read and re-parse unchanged JSON.
                remote_sig = json.dumps(
                    [
                        (peer.get("player_id"), peer.get("seq"), peer.get("timestamp_ms"))
                        for peer in (payload.get("peers") or [])
                    ],
                    separators=(",", ":"),
                ) + str(payload.get("connected")) + str(payload.get("demo"))
                if remote_sig != self._last_remote_sig:
                    self._last_remote_sig = remote_sig
                    if self.remote_pipe:
                        self.remote_pipe.publish(payload)
                    elif self.remote_path is not None:
                        write_remote_file(payload, self.remote_path)
            except OSError:
                pass
            self._stop.wait(MP_STATE_INTERVAL_S)
