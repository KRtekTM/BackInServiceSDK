from __future__ import annotations

import json
import urllib.error
import urllib.request

from . import DEFAULT_HTTP_HOST, DEFAULT_HTTP_PORT
from .model import TelemetrySnapshot


class TelemetryClient:
    """HTTP client for custom hardware or cab software."""

    def __init__(
        self,
        host: str = DEFAULT_HTTP_HOST,
        port: int = DEFAULT_HTTP_PORT,
        timeout_s: float = 1.0,
    ) -> None:
        self.url = f"http://{host}:{port}/telemetry"
        self.timeout_s = timeout_s

    def read(self) -> TelemetrySnapshot:
        try:
            with urllib.request.urlopen(self.url, timeout=self.timeout_s) as response:
                payload = json.loads(response.read().decode("utf-8"))
        except (urllib.error.URLError, TimeoutError, json.JSONDecodeError) as exc:
            return TelemetrySnapshot(
                schema="bis.telemetry.v1",
                source="http",
                timestamp_ms=0,
                connected=False,
                notes=[f"HTTP telemetry unavailable: {exc}"],
            )
        return TelemetrySnapshot.from_dict(payload)
