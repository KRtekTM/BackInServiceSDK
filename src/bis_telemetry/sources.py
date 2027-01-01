from __future__ import annotations

import json
import socket
import threading
import time
from pathlib import Path

from .i18n import text
from .ipc import TelemetryPipeServer
from .live import LiveSource, find_shipping_pid, train_type_for
from .mapdata import world_to_lonlat
from .mock import mock_snapshot
from .model import ConsistVehicle, TelemetrySnapshot, Vec3
from .nickname import attach_player_name
from .paths import telemetry_file
from .train_poses import POLL_S, TrainPoses

LIVE_TRAIN_FIELDS = (
    "evc",
    "vehicle_number",
    "consist_id",
    "station_id",
    "last_station",
    "route_code",
    "world_position",
    "position",
    "map_lon",
    "map_lat",
    "spline_name",
    "spline_class",
    "spline_length_front",
    "wheel_distance_front",
    "left_door_open",
    "right_door_open",
    "door_open",
    "sequence_number",
    "passengers",
    "cabin_clock",
    "speed",
    "speed_limit",
    "next_speed_limit",
    "destination",
    "headlights_on",
    "headlight_state",
    # Only the memory knows these: motors, horn and air for the other players.
    "speed_cm_s",
    "sound",
    "announcement",
)


def usable_ue_text(value: str | None) -> str | None:
    if not value:
        return None
    text = str(value).strip()
    if text.startswith(("FName", "FString", "FText")) or "Userdata:" in text:
        return None
    return text


def plausible_world_xy(x: float | None, y: float | None) -> bool:
    if x is None or y is None:
        return False
    return abs(float(x)) > 1000.0 or abs(float(y)) > 1000.0


def apply_map_coords(train) -> None:
    world = train.world_position
    if train.map_lon is not None and train.map_lat is not None:
        return
    if not plausible_world_xy(world.x, world.y):
        return
    mapped = world_to_lonlat(world.x, world.y)
    if mapped:
        train.map_lon, train.map_lat = mapped


def sanitize_ue4ss_snapshot(snapshot: TelemetrySnapshot) -> TelemetrySnapshot:
    for field in ("station_id", "last_station", "route_code", "evc", "vehicle_number", "destination", "consist_id"):
        setattr(snapshot.train, field, usable_ue_text(getattr(snapshot.train, field)))
    apply_map_coords(snapshot.train)
    for train in snapshot.trains:
        for field in ("station_id", "last_station", "route_code", "evc", "vehicle_number", "destination", "consist_id"):
            setattr(train, field, usable_ue_text(getattr(train, field)))
        apply_map_coords(train)
    for vehicle in snapshot.consist:
        apply_map_coords(vehicle)
    return snapshot


def fallback_consist(snapshot: TelemetrySnapshot) -> None:
    if snapshot.consist or not snapshot.train.class_name:
        return
    count = snapshot.train.wagon_count or 1
    train_type = train_type_for(snapshot.train.class_name)
    cars: list[ConsistVehicle] = []
    for index in range(min(16, max(1, count))):
        if train_type == "Ečs":
            role = "wagon" if 0 < index < count - 1 else "cab"
        elif count > 2 and 0 < index < count - 1:
            role = "wagon"
        else:
            role = "cab"
        cars.append(
            ConsistVehicle(
                name=f"{snapshot.train.name or 'car'}-{index + 1}",
                class_name="BP_Train_8171_vagon_C" if role == "wagon" and train_type == "81-71" else snapshot.train.class_name,
                role=role,
                train_type=train_type,
                possessed=index == 0,
                left_door_open=snapshot.train.left_door_open,
                right_door_open=snapshot.train.right_door_open,
            )
        )
    snapshot.consist = cars


def merge_live_snapshot(snapshot: TelemetrySnapshot, live: TelemetrySnapshot) -> TelemetrySnapshot:
    # Keep the faster on-foot stream and its timestamp independent of the
    # consist. A newer Lua packet is not a new sample of the memory-read cars.
    snapshot.avatar_timestamp_ms = snapshot.timestamp_ms if snapshot.player_avatar.position.x is not None else None
    snapshot.player_stats = snapshot.player_stats or live.player_stats
    if (not live.connected or live.train.class_name is None
            or (snapshot.train.name and live.train.name and snapshot.train.name != live.train.name)):
        fallback_consist(snapshot)
        return sanitize_ue4ss_snapshot(snapshot)
    if live.consist:
        snapshot.consist = live.consist
        snapshot.timestamp_ms = live.timestamp_ms
        if live.train.render_position.x is not None:
            snapshot.train.render_position = live.train.render_position
            snapshot.train.render_rotation = live.train.render_rotation
    if snapshot.avatar_timestamp_ms is None and live.player_avatar.position.x is not None:
        snapshot.player_avatar = live.player_avatar
        snapshot.avatar_timestamp_ms = live.timestamp_ms
    if live.trains:
        snapshot.trains = live.trains
    for field in ("class_name", "name", "possessed", "wagon_count"):
        value = getattr(live.train, field)
        if value is not None:
            setattr(snapshot.train, field, value)
    for field in LIVE_TRAIN_FIELDS:
        value = getattr(live.train, field)
        if value is not None:
            setattr(snapshot.train, field, value)
    if live.player_name and not snapshot.player_name:
        snapshot.player_name = live.player_name
    if live.connected:
        snapshot.connected = True
    snapshot.notes.append(text("note.from_memory"))
    fallback_consist(snapshot)
    return sanitize_ue4ss_snapshot(snapshot)


class FileSource:
    def __init__(self, path: Path | None = None, stale_after_s: float = 2.0) -> None:
        self.path = path or telemetry_file()
        self.stale_after_s = stale_after_s

    def read(self) -> TelemetrySnapshot:
        if not self.path.exists():
            return attach_player_name(
                TelemetrySnapshot(
                    schema="bis.telemetry.v1",
                    source="file",
                    timestamp_ms=int(time.time() * 1000),
                    connected=False,
                    notes=[text("note.file_waiting", path=self.path)],
                )
            )
        try:
            payload = json.loads(self.path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError) as exc:
            return attach_player_name(
                TelemetrySnapshot(
                    schema="bis.telemetry.v1",
                    source="file",
                    timestamp_ms=int(time.time() * 1000),
                    connected=False,
                    notes=[text("note.file_failed", error=exc)],
                )
            )
        snapshot = TelemetrySnapshot.from_dict(payload)
        age_s = (time.time() * 1000 - snapshot.timestamp_ms) / 1000.0
        if snapshot.timestamp_ms and age_s > self.stale_after_s:
            snapshot.connected = False
            snapshot.notes.append(text("note.file_stale", age=round(age_s, 1)))
        return attach_player_name(snapshot)


class Ue4ssSource:
    def __init__(self, stale_after_s: float = 2.0) -> None:
        self.stale_after_s = stale_after_s
        self.hub = TelemetryPipeServer()
        self.hub.start()
        self._live: LiveSource | None = None
        self._live_lock = threading.Lock()
        self._live_snapshot: TelemetrySnapshot | None = None
        self._live_address: int | None = None
        self._poses: TrainPoses | None = None
        self._live_stop = threading.Event()
        self._live_thread: threading.Thread | None = None

    def close(self) -> None:
        self.hub.stop()
        self._live_stop.set()

    def _ensure_live_thread(self) -> None:
        if self._live_thread is not None or find_shipping_pid() is None:
            return
        self._live = LiveSource()
        self._live_thread = threading.Thread(target=self._live_loop, daemon=True)
        self._live_thread.start()
        self._poses = TrainPoses(self._live)
        threading.Thread(target=self._watch_poses, args=(self._poses,), daemon=True).start()

    def _watch_poses(self, poses: TrainPoses) -> None:
        while not self._live_stop.is_set():
            payload, received_ms = self.hub.latest()
            address = (payload or {}).get("train_actor_address")
            watched = (type(address) is int and 0x10000 <= address <= 0x7FFFFFFFFFFF
                       and time.time() * 1000 - received_ms < self.stale_after_s * 1000)
            try:
                if watched:
                    poses.poll(address)
                else:
                    poses.forget()
            except Exception:  # the game may be just closing
                poses.forget()
            time.sleep(POLL_S if watched else 0.05)

    def _live_loop(self) -> None:
        live = self._live
        if live is None:
            return
        try:
            self._update_live_snapshots(live)
        finally:
            live.close()

    def _update_live_snapshots(self, live: LiveSource) -> None:
        while not self._live_stop.is_set():
            started = time.monotonic()
            payload, received_ms = self.hub.latest()
            hint = (payload or {}).get("train_actor_address")
            fresh = time.time() * 1000 - received_ms < self.stale_after_s * 1000
            try:
                if type(hint) is int and fresh:
                    snapshot = live.read_train(hint) if 0x10000 <= hint <= 0x7FFFFFFFFFFF else None
                elif fresh and payload is not None:
                    snapshot = live.read()  # older BisTelemetry scripts
                else:
                    snapshot = None
            except Exception:
                snapshot = None
            with self._live_lock:
                address = hint if type(hint) is int else None
                if (address != self._live_address or not fresh or self._live_snapshot is None
                        or (snapshot is not None and snapshot.consist)):
                    self._live_snapshot = snapshot
                    self._live_address = address
            self._live_stop.wait(max(0.005, 0.02 - (time.monotonic() - started)))

    def read(self) -> TelemetrySnapshot:
        payload, received_ms = self.hub.latest()
        if payload is None:
            snapshot = TelemetrySnapshot(
                schema="bis.telemetry.v1",
                source="ue4ss",
                timestamp_ms=int(time.time() * 1000),
                connected=False,
                notes=[text("note.stream_waiting")],
            )
        else:
            snapshot = TelemetrySnapshot.from_dict(payload)
            # Stamp the receive of this actual game-thread observation. The
            # Lua wall clock has only second resolution on Windows.
            snapshot.timestamp_ms = received_ms
            age_s = (time.time() * 1000 - received_ms) / 1000.0
            if age_s > self.stale_after_s:
                snapshot.connected = False
                snapshot.notes.append(text("note.stream_stale", age=round(age_s, 1)))
        snapshot = sanitize_ue4ss_snapshot(snapshot)
        self._ensure_live_thread()
        address = (payload or {}).get("train_actor_address")
        with self._live_lock:
            live = self._live_snapshot if address == self._live_address else None
        if live is not None and time.time() * 1000 - live.timestamp_ms <= self.stale_after_s * 1000:
            if self._poses is not None:
                live = self._poses.apply(live, address)
            snapshot = merge_live_snapshot(snapshot, live)
        else:
            fallback_consist(snapshot)
        return attach_player_name(snapshot)

    def world_on_spline(self, spline_name: str | None, distance: float | None) -> Vec3:
        self._ensure_live_thread()
        live = self._live
        if live is None:
            return Vec3()
        try:
            return live.world_on_spline(spline_name, distance)
        except Exception:
            return Vec3()


class MockSource:
    def __init__(self, shift: float = 0.0) -> None:
        self.shift = shift

    def read(self) -> TelemetrySnapshot:
        return mock_snapshot(shift=self.shift)


class UdpSource:
    def __init__(self, host: str = "127.0.0.1", port: int = 27101) -> None:
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.sock.bind((host, port))
        self.sock.settimeout(0.2)
        self._last = TelemetrySnapshot(
            schema="bis.telemetry.v1",
            source="udp",
            timestamp_ms=int(time.time() * 1000),
            connected=False,
            notes=[text("note.udp_waiting", address=f"{host}:{port}")],
        )

    def read(self) -> TelemetrySnapshot:
        try:
            data, _addr = self.sock.recvfrom(65535)
        except TimeoutError:
            return self._last
        except OSError:
            return self._last
        try:
            payload = json.loads(data.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError):
            return self._last
        self._last = TelemetrySnapshot.from_dict(payload)
        return self._last
