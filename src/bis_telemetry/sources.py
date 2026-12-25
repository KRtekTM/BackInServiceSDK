from __future__ import annotations

import json
import socket
import threading
import time
from pathlib import Path

from .ipc import TelemetryPipeServer
from .live import LiveSource, find_shipping_pid, train_type_for
from .mapdata import world_to_lonlat
from .mock import mock_snapshot
from .model import ConsistVehicle, TelemetrySnapshot, Vec3
from .nickname import attach_player_name
from .paths import telemetry_file

LIVE_TRAIN_FIELDS = (
    "evc",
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
    "destination",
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
    for field in ("station_id", "last_station", "route_code", "evc", "destination", "consist_id"):
        setattr(snapshot.train, field, usable_ue_text(getattr(snapshot.train, field)))
    apply_map_coords(snapshot.train)
    for train in snapshot.trains:
        for field in ("station_id", "last_station", "route_code", "evc", "destination", "consist_id"):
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
    for index in range(max(1, count)):
        if train_type == "Ečs":
            role = "wagon" if 0 < index < count - 1 else "cab"
        elif count > 2 and 0 < index < count - 1:
            role = "wagon"
        else:
            role = "cab"
        cars.append(
            ConsistVehicle(
                name=f"{snapshot.train.name or 'car'}-{index + 1}",
                class_name=snapshot.train.class_name,
                role=role,
                train_type=train_type,
                possessed=index == 0,
                left_door_open=snapshot.train.left_door_open,
                right_door_open=snapshot.train.right_door_open,
            )
        )
    snapshot.consist = cars


def merge_live_snapshot(snapshot: TelemetrySnapshot, live: TelemetrySnapshot) -> TelemetrySnapshot:
    if not live.connected or live.train.class_name is None:
        fallback_consist(snapshot)
        return sanitize_ue4ss_snapshot(snapshot)
    if live.consist:
        snapshot.consist = live.consist
    if live.player_avatar and live.player_avatar.position.x is not None:
        snapshot.player_avatar = live.player_avatar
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
    snapshot.notes.append("Souprava a poloha na mapě jsou doplněné z paměti hry.")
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
                    notes=[f"Waiting for telemetry file: {self.path}"],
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
                    notes=[f"Could not read telemetry file: {exc}"],
                )
            )
        snapshot = TelemetrySnapshot.from_dict(payload)
        age_s = (time.time() * 1000 - snapshot.timestamp_ms) / 1000.0
        if snapshot.timestamp_ms and age_s > self.stale_after_s:
            snapshot.connected = False
            snapshot.notes.append(f"Telemetry file is stale ({age_s:.1f}s).")
        return attach_player_name(snapshot)


class Ue4ssSource:
    def __init__(self, stale_after_s: float = 2.0) -> None:
        self.stale_after_s = stale_after_s
        self.hub = TelemetryPipeServer()
        self.hub.start()
        self._live: LiveSource | None = None
        self._live_lock = threading.Lock()
        self._live_snapshot: TelemetrySnapshot | None = None
        self._live_stop = threading.Event()
        self._live_thread: threading.Thread | None = None

    def close(self) -> None:
        self.hub.stop()
        self._live_stop.set()
        self._live = None
        self._live_thread = None

    def _ensure_live_thread(self) -> None:
        if self._live_thread is not None or find_shipping_pid() is None:
            return
        self._live = LiveSource()
        self._live_thread = threading.Thread(target=self._live_loop, daemon=True)
        self._live_thread.start()

    def _live_loop(self) -> None:
        while not self._live_stop.is_set():
            live = self._live
            if live is None:
                break
            try:
                snapshot = live.read()
            except Exception:
                snapshot = None
            if snapshot is not None:
                with self._live_lock:
                    self._live_snapshot = snapshot
            self._live_stop.wait(0.1)

    def read(self) -> TelemetrySnapshot:
        payload, received_ms = self.hub.latest()
        if payload is None:
            snapshot = TelemetrySnapshot(
                schema="bis.telemetry.v1",
                source="ue4ss",
                timestamp_ms=int(time.time() * 1000),
                connected=False,
                notes=["Waiting for UE4SS telemetry stream."],
            )
        else:
            snapshot = TelemetrySnapshot.from_dict(payload)
            age_s = (time.time() * 1000 - (snapshot.timestamp_ms or received_ms)) / 1000.0
            if age_s > self.stale_after_s:
                snapshot.connected = False
                snapshot.notes.append(f"UE4SS telemetry stream is stale ({age_s:.1f}s).")
        snapshot = sanitize_ue4ss_snapshot(snapshot)
        self._ensure_live_thread()
        with self._live_lock:
            live = self._live_snapshot
        if live is not None:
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
            notes=[f"Waiting for UDP telemetry on {host}:{port}"],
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
