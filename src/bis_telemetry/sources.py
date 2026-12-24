from __future__ import annotations

import json
import socket
import time
from pathlib import Path

from .live import LiveSource
from .mock import mock_snapshot
from .model import TelemetrySnapshot
from .paths import telemetry_file


class FileSource:
    def __init__(self, path: Path | None = None, stale_after_s: float = 2.0) -> None:
        self.path = path or telemetry_file()
        self.stale_after_s = stale_after_s

    def read(self) -> TelemetrySnapshot:
        if not self.path.exists():
            return TelemetrySnapshot(
                schema="bis.telemetry.v1",
                source="file",
                timestamp_ms=int(time.time() * 1000),
                connected=False,
                notes=[f"Waiting for telemetry file: {self.path}"],
            )
        try:
            payload = json.loads(self.path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError) as exc:
            return TelemetrySnapshot(
                schema="bis.telemetry.v1",
                source="file",
                timestamp_ms=int(time.time() * 1000),
                connected=False,
                notes=[f"Could not read telemetry file: {exc}"],
            )
        snapshot = TelemetrySnapshot.from_dict(payload)
        age_s = (time.time() * 1000 - snapshot.timestamp_ms) / 1000.0
        if snapshot.timestamp_ms and age_s > self.stale_after_s:
            snapshot.connected = False
            snapshot.notes.append(f"Telemetry file is stale ({age_s:.1f}s).")
        return snapshot


class MockSource:
    def read(self) -> TelemetrySnapshot:
        return mock_snapshot()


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
