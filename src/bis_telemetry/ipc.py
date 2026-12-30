from __future__ import annotations

import ctypes
import json
import os
import threading
import time
from ctypes import WinDLL, byref, get_last_error, wintypes
from typing import Any

from .i18n import text

PIPE_ACCESS_INBOUND = 0x00000001
PIPE_ACCESS_OUTBOUND = 0x00000002
PIPE_ACCESS_DUPLEX = 0x00000003
PIPE_TYPE_BYTE = 0x00000000
PIPE_WAIT = 0x00000000
PIPE_UNLIMITED_INSTANCES = 255
ERROR_PIPE_CONNECTED = 535
ERROR_BROKEN_PIPE = 109
ERROR_NO_DATA = 232
INVALID_HANDLE_VALUE = wintypes.HANDLE(-1).value
BUFFER_SIZE = 1_000_000

kernel32 = WinDLL("kernel32", use_last_error=True)
kernel32.CreateNamedPipeW.restype = wintypes.HANDLE
kernel32.CreateNamedPipeW.argtypes = [
    wintypes.LPCWSTR,
    wintypes.DWORD,
    wintypes.DWORD,
    wintypes.DWORD,
    wintypes.DWORD,
    wintypes.DWORD,
    wintypes.DWORD,
    wintypes.LPVOID,
]
kernel32.ConnectNamedPipe.argtypes = [wintypes.HANDLE, wintypes.LPVOID]
kernel32.ConnectNamedPipe.restype = wintypes.BOOL
kernel32.DisconnectNamedPipe.argtypes = [wintypes.HANDLE]
kernel32.DisconnectNamedPipe.restype = wintypes.BOOL
kernel32.ReadFile.argtypes = [
    wintypes.HANDLE,
    wintypes.LPVOID,
    wintypes.DWORD,
    wintypes.LPDWORD,
    wintypes.LPVOID,
]
kernel32.ReadFile.restype = wintypes.BOOL
kernel32.WriteFile.argtypes = [
    wintypes.HANDLE,
    wintypes.LPCVOID,
    wintypes.DWORD,
    wintypes.LPDWORD,
    wintypes.LPVOID,
]
kernel32.WriteFile.restype = wintypes.BOOL
kernel32.FlushFileBuffers.argtypes = [wintypes.HANDLE]
kernel32.FlushFileBuffers.restype = wintypes.BOOL
kernel32.CloseHandle.argtypes = [wintypes.HANDLE]
kernel32.CloseHandle.restype = wintypes.BOOL


def telemetry_pipe_name() -> str:
    return os.environ.get("BIS_TELEMETRY_PIPE", r"\\.\pipe\BackInServiceSDK.telemetry")


def remote_pipe_name() -> str:
    return os.environ.get("BIS_MP_REMOTE_PIPE", r"\\.\pipe\BackInServiceSDK.remote")


def _create_pipe(name: str, access: int) -> int:
    handle = kernel32.CreateNamedPipeW(
        name,
        access,
        PIPE_TYPE_BYTE | PIPE_WAIT,
        PIPE_UNLIMITED_INSTANCES,
        BUFFER_SIZE,
        BUFFER_SIZE,
        0,
        None,
    )
    if handle == INVALID_HANDLE_VALUE or handle is None:
        raise OSError(get_last_error(), text("runtime.pipe_failed", name=name))
    return handle


def _connect(handle: int) -> bool:
    if kernel32.ConnectNamedPipe(handle, None):
        return True
    return get_last_error() == ERROR_PIPE_CONNECTED


def _read_all(handle: int) -> bytes:
    chunks: list[bytes] = []
    buf = ctypes.create_string_buffer(65536)
    read = wintypes.DWORD()
    while True:
        ok = kernel32.ReadFile(handle, buf, len(buf), byref(read), None)
        if not ok:
            err = get_last_error()
            if err in {ERROR_BROKEN_PIPE, ERROR_NO_DATA}:
                break
            break
        if read.value == 0:
            break
        chunks.append(buf.raw[: read.value])
        if sum(len(chunk) for chunk in chunks) > BUFFER_SIZE:
            break
    return b"".join(chunks)


def _write_all(handle: int, payload: bytes) -> None:
    written = wintypes.DWORD()
    offset = 0
    while offset < len(payload):
        chunk = payload[offset:]
        ok = kernel32.WriteFile(handle, chunk, len(chunk), byref(written), None)
        if not ok or written.value == 0:
            break
        offset += written.value
    kernel32.FlushFileBuffers(handle)


def _close(handle: int) -> None:
    kernel32.DisconnectNamedPipe(handle)
    kernel32.CloseHandle(handle)


def _wake(name: str, mode: str) -> None:
    try:
        with open(name, mode):
            pass
    except OSError:
        pass


class TelemetryPipeServer:
    def __init__(self, name: str | None = None) -> None:
        self.name = name or telemetry_pipe_name()
        self._lock = threading.Lock()
        self._payload: dict[str, Any] | None = None
        self._received_ms = 0
        self._stop = threading.Event()
        self._thread = threading.Thread(target=self._loop, daemon=True)
        self._started = False

    def start(self) -> None:
        if self._started:
            return
        self._stop.clear()
        self._thread = threading.Thread(target=self._loop, daemon=True)
        self._thread.start()
        self._started = True

    def stop(self) -> None:
        if not self._started:
            return
        self._stop.set()
        _wake(self.name, "wb")
        self._thread.join(timeout=1.5)
        self._started = False

    def latest(self) -> tuple[dict[str, Any] | None, int]:
        with self._lock:
            payload = None if self._payload is None else dict(self._payload)
            return payload, self._received_ms

    def _loop(self) -> None:
        while not self._stop.is_set():
            handle = None
            try:
                handle = _create_pipe(self.name, PIPE_ACCESS_INBOUND)
                if not _connect(handle):
                    continue
                if self._stop.is_set():
                    break
                raw = _read_all(handle)
                if not raw:
                    continue
                payload = json.loads(raw.decode("utf-8"))
                if isinstance(payload, dict):
                    with self._lock:
                        self._payload = payload
                        self._received_ms = int(time.time() * 1000)
            except (OSError, UnicodeDecodeError, json.JSONDecodeError):
                time.sleep(0.01)
            finally:
                if handle is not None:
                    _close(handle)


class RemotePipeServer:
    def __init__(self, name: str | None = None) -> None:
        self.name = name or remote_pipe_name()
        self._lock = threading.Lock()
        self._payload = b"{}\n"
        self._stop = threading.Event()
        self._thread = threading.Thread(target=self._loop, daemon=True)
        self._started = False

    def start(self) -> None:
        if self._started:
            return
        self._stop.clear()
        self._thread = threading.Thread(target=self._loop, daemon=True)
        self._thread.start()
        self._started = True

    def stop(self) -> None:
        if not self._started:
            return
        self._stop.set()
        _wake(self.name, "rb")
        self._thread.join(timeout=1.5)
        self._started = False

    def publish(self, payload: dict[str, Any]) -> None:
        encoded = json.dumps(payload, ensure_ascii=False, separators=(",", ":")).encode("utf-8") + b"\n"
        with self._lock:
            if encoded == self._payload:
                return
            self._payload = encoded

    def _loop(self) -> None:
        while not self._stop.is_set():
            handle = None
            try:
                handle = _create_pipe(self.name, PIPE_ACCESS_DUPLEX)
                if not _connect(handle):
                    continue
                if self._stop.is_set():
                    break
                with self._lock:
                    payload = self._payload
                _write_all(handle, payload)
            except OSError:
                time.sleep(0.01)
            finally:
                if handle is not None:
                    _close(handle)
