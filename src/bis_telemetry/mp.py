from __future__ import annotations

import json
import socket
import threading
import time
import uuid
from pathlib import Path
from typing import Any, Callable

from . import MP_SCHEMA
from .mapdata import lonlat_to_world, world_on_game_track, world_to_lonlat
from .model import TelemetrySnapshot, TrainTelemetry, Vec3, _as_float, _as_str
from .ipc import RemotePipeServer
from .paths import mp_player_id_file, mp_remote_file, sdk_home

PEER_STALE_S = 3.0
MAX_LINE_BYTES = 1_000_000
DEMO_OFFSET_CM = 4500.0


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
        "train": {
            "consist_id": consist_id,
            "name": train.name,
            "class_name": train.class_name,
            "evc": train.evc,
            "destination": train.destination,
            "speed": train.speed,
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
        "consist": [
            {
                "name": item.name,
                "class_name": item.class_name,
                "role": item.role,
                "train_type": item.train_type,
                "position": vec_dict(item.position),
            }
            for item in snapshot.consist
        ],
    }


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


def demo_peer_state(
    local: dict[str, Any],
    now: float | None = None,
    track_world: Callable[[str | None, float | None], Any] | None = None,
) -> dict[str, Any]:
    stamp = time.time() if now is None else now
    train = dict(local.get("train") or {})
    local_world = dict(train.get("world_position") or {})
    distance = demo_track_distance(train)
    placed = None
    if track_world is not None and train.get("spline_name") and distance is not None:
        placed = _world_xyz(track_world(train.get("spline_name"), distance))
        if placed is not None and abs(placed[0]) <= 1000 and abs(placed[1]) <= 1000:
            placed = None
    if placed is None:
        mapped = world_on_game_track(
            _as_str(train.get("spline_name")),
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
    train["name"] = "DEMO_CAB"
    train["destination"] = train.get("destination") or "Depo"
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
        "consist": list(local.get("consist") or []),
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
            "speed": train.get("speed"),
            "destination": train.get("destination"),
            "station_id": train.get("station_id"),
            "spline_name": train.get("spline_name"),
            "direction_smer1": train.get("direction_smer1"),
            "wagon_count": wagon_count,
            "consist_id": train.get("consist_id"),
            "map_lon": train.get("map_lon"),
            "map_lat": train.get("map_lat"),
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
            client.settimeout(0.3)
            with self._lock:
                self._clients[client] = {
                    "player_id": None,
                    "name": None,
                    "state": None,
                    "seen": time.time(),
                    "address": f"{addr[0]}:{addr[1]}",
                    "buffer": LineBuffer(),
                }
            threading.Thread(target=self._client_loop, args=(client,), daemon=True).start()

    def _client_loop(self, client: socket.socket) -> None:
        try:
            while not self._stop.is_set():
                try:
                    data = client.recv(65536)
                except TimeoutError:
                    self._drop_stale()
                    continue
                except OSError:
                    break
                if not data:
                    break
                with self._lock:
                    info = self._clients.get(client)
                if info is None:
                    break
                for message in info["buffer"].feed(data):
                    self._handle(client, message)
        finally:
            self._drop_client(client)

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
                }
                self._send_locked(client, welcome)
                self._broadcast_locked(
                    {"schema": MP_SCHEMA, "type": "join", "player_id": player_id, "name": info["name"]},
                    exclude=client,
                )
                self._broadcast_roster_locked()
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
                info["state"] = state
                self._broadcast_locked(state, exclude=client)
                return
            if kind == "ping":
                self._send_locked(client, {"schema": MP_SCHEMA, "type": "pong", "timestamp_ms": now_ms()})

    def roster(self) -> list[dict[str, Any]]:
        with self._lock:
            return self._roster_locked()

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
        dead: list[socket.socket] = []
        for client in self._clients:
            if client is exclude:
                continue
            if not self._send_locked(client, payload):
                dead.append(client)
        for client in dead:
            self._clients.pop(client, None)
            try:
                client.close()
            except OSError:
                pass

    def _send_locked(self, client: socket.socket, payload: dict[str, Any]) -> bool:
        try:
            client.sendall(encode_message(payload))
            return True
        except OSError:
            return False

    def _drop_client(self, client: socket.socket) -> None:
        with self._lock:
            info = self._clients.pop(client, None)
            player_id = None if info is None else info.get("player_id")
            if player_id:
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
        self._sock: socket.socket | None = None
        self._peers: dict[str, dict[str, Any]] = {}
        self._players: dict[str, dict[str, Any]] = {}
        self.connected = False
        self.last_error: str | None = None

    def start(self) -> None:
        self._thread = threading.Thread(target=self._loop, daemon=True)
        self._thread.start()

    def stop(self) -> None:
        self._stop.set()
        sock = self._sock
        if sock is not None:
            try:
                sock.close()
            except OSError:
                pass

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

    def publish(self, state: dict[str, Any]) -> None:
        sock = self._sock
        if sock is None or not self.connected:
            return
        try:
            sock.sendall(encode_message(state))
        except OSError as exc:
            self.last_error = str(exc)
            self.connected = False

    def _loop(self) -> None:
        delay = 0.4
        while not self._stop.is_set():
            try:
                self._connect_once()
                delay = 0.4
            except OSError as exc:
                self.last_error = str(exc)
                self.connected = False
                self._stop.wait(delay)
                delay = min(delay * 1.6, 4.0)

    def _connect_once(self) -> None:
        sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        sock.settimeout(2.0)
        sock.connect((self.host, self.port))
        sock.settimeout(0.3)
        self._sock = sock
        sock.sendall(
            encode_message(
                {
                    "schema": MP_SCHEMA,
                    "type": "hello",
                    "player_id": self.player_id,
                    "name": self.name,
                }
            )
        )
        self.connected = True
        self.last_error = None
        buffer = LineBuffer()
        last_ping = time.time()
        try:
            while not self._stop.is_set():
                if time.time() - last_ping > 1.0:
                    sock.sendall(encode_message({"schema": MP_SCHEMA, "type": "ping"}))
                    last_ping = time.time()
                try:
                    data = sock.recv(65536)
                except TimeoutError:
                    continue
                if not data:
                    break
                for message in buffer.feed(data):
                    self._handle(message)
        finally:
            self.connected = False
            self._sock = None
            with self._lock:
                self._players.clear()
            try:
                sock.close()
            except OSError:
                pass

    def _handle(self, message: dict[str, Any]) -> None:
        kind = message.get("type")
        changed = False
        with self._lock:
            if kind == "welcome":
                for peer in message.get("peers") or []:
                    player_id = _as_str(peer.get("player_id"))
                    if player_id and player_id != self.player_id:
                        stored = dict(peer)
                        stored["received_ms"] = now_ms()
                        self._peers[player_id] = stored
                        changed = True
                self._store_players_locked(message.get("players") or [])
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
                    stored = dict(message)
                    stored["received_ms"] = now_ms()
                    self._peers[player_id] = stored
                    self._players[player_id] = player_record(
                        player_id=player_id,
                        name=_as_str(message.get("name")),
                        state=stored,
                        seen_ms=stored["received_ms"],
                        address=(self._players.get(player_id) or {}).get("address"),
                    )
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
        payload = {
            "schema": MP_SCHEMA,
            "connected": bool(self._client and self._client.connected) or self.demo,
            "relay_connected": bool(self._client and self._client.connected),
            "player_id": self.player_id,
            "name": self.name,
            "self": local,
            "peers": peers,
            "players": players,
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
            try:
                payload = self.mp_payload()
                if self.remote_pipe:
                    self.remote_pipe.publish(payload)
                elif self.remote_path is not None:
                    write_remote_file(payload, self.remote_path)
            except OSError:
                pass
            self._stop.wait(0.05)
