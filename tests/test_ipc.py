import json
import time

from bis_telemetry.ipc import RemotePipeServer, TelemetryPipeServer
from bis_telemetry.sources import Ue4ssSource


def test_telemetry_pipe_keeps_latest_snapshot_in_memory(monkeypatch) -> None:
    monkeypatch.setenv("BIS_TELEMETRY_PIPE", r"\\.\pipe\BackInServiceSDK.telemetry.test")
    server = TelemetryPipeServer()
    server.start()
    try:
        payload = {
            "schema": "bis.telemetry.v1",
            "source": "ue4ss",
            "timestamp_ms": int(time.time() * 1000),
            "connected": True,
            "train": {"speed": 42.0},
        }
        deadline = time.time() + 2
        received = None
        while time.time() < deadline:
            try:
                with open(server.name, "wb") as handle:
                    handle.write(json.dumps(payload).encode("utf-8"))
            except OSError:
                time.sleep(0.05)
                continue
            received, _stamp = server.latest()
            if received:
                break
            time.sleep(0.05)
        assert received is not None
        assert received["train"]["speed"] == 42.0
    finally:
        server.stop()


def test_ue4ss_source_reads_pipe(monkeypatch) -> None:
    monkeypatch.setenv("BIS_TELEMETRY_PIPE", r"\\.\pipe\BackInServiceSDK.telemetry.source")
    monkeypatch.setattr("bis_telemetry.sources.find_shipping_pid", lambda: None)
    source = Ue4ssSource()
    try:
        payload = {
            "schema": "bis.telemetry.v1",
            "source": "ue4ss",
            "timestamp_ms": int(time.time() * 1000),
            "connected": True,
            "train": {"speed": 17.5, "station_id": "A"},
        }
        snapshot = source.read()
        assert snapshot.connected is False
        deadline = time.time() + 2
        while time.time() < deadline:
            try:
                with open(source.hub.name, "wb") as handle:
                    handle.write(json.dumps(payload).encode("utf-8"))
            except OSError:
                time.sleep(0.05)
                continue
            snapshot = source.read()
            if snapshot.connected:
                break
            time.sleep(0.05)
        assert snapshot.connected is True
        assert snapshot.train.speed == 17.5
        assert snapshot.train.station_id == "A"
    finally:
        source.close()


def test_remote_pipe_serves_payload_from_memory(monkeypatch) -> None:
    monkeypatch.setenv("BIS_MP_REMOTE_PIPE", r"\\.\pipe\BackInServiceSDK.remote.test")
    server = RemotePipeServer()
    server.publish({"peers": [{"name": "Demo"}]})
    server.start()
    try:
        payload = None
        deadline = time.time() + 2
        while time.time() < deadline:
            try:
                with open(server.name, "rb") as handle:
                    payload = json.loads(handle.readline().decode("utf-8"))
                break
            except OSError:
                time.sleep(0.05)
        assert payload == {"peers": [{"name": "Demo"}]}
    finally:
        server.stop()
