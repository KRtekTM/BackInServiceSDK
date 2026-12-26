from __future__ import annotations

import json
import socket
import threading
import urllib.error
import urllib.request
from typing import Any

from . import DEFAULT_HTTP_HOST, DEFAULT_HTTP_PORT, DEFAULT_MP_HOST, DEFAULT_MP_PORT, MP_SCHEMA
from .install import inspect_install
from .live import find_shipping_pid
from .mp import MP_GHOST_INTERVAL_S, GhostFeed, MpRelay, MpSession
from .nickname import default_player_name
from .server import TelemetryStore, serve
from .sources import LiveSource, MockSource, Ue4ssSource


def port_open(host: str, port: int) -> bool:
    sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    sock.settimeout(0.3)
    try:
        return sock.connect_ex((host, port)) == 0
    finally:
        sock.close()


def fetch_json(url: str, timeout: float = 0.6) -> dict[str, Any] | None:
    try:
        with urllib.request.urlopen(url, timeout=timeout) as response:
            payload = json.loads(response.read().decode("utf-8"))
    except (urllib.error.URLError, TimeoutError, json.JSONDecodeError, OSError):
        return None
    return payload if isinstance(payload, dict) else None


def choose_source(mode: str) -> str:
    if mode in {"live", "mock", "ue4ss"}:
        return mode
    status = inspect_install()
    if status.telemetry_mod:
        return "ue4ss"
    if find_shipping_pid() is not None:
        return "live"
    return "mock"


def make_source(kind: str):
    if kind == "mock":
        return MockSource()
    if kind == "live":
        return LiveSource()
    if kind == "ue4ss":
        return Ue4ssSource()
    raise ValueError(f"Neznámý zdroj telemetrie: {kind}")


class BridgeRuntime:
    def __init__(self) -> None:
        self.host = DEFAULT_HTTP_HOST
        self.port = DEFAULT_HTTP_PORT
        self.source_name = "auto"
        self.httpd = None
        self.store: TelemetryStore | None = None
        self.session: MpSession | None = None
        self.source = None
        self.relay: MpRelay | None = None
        self.owns_relay = False
        self._ghost_feed: GhostFeed | None = None
        self._ghost_stop = threading.Event()
        self._ghost_thread: threading.Thread | None = None

    @property
    def running(self) -> bool:
        return self.httpd is not None

    @property
    def dashboard_url(self) -> str:
        return f"http://{self.host}:{self.port}/"

    def start(
        self,
        *,
        source: str = "auto",
        host: str = DEFAULT_HTTP_HOST,
        port: int = DEFAULT_HTTP_PORT,
        multiplayer: bool = False,
        demo: bool = False,
        name: str | None = None,
        start_relay: bool = False,
        relay_host: str = DEFAULT_MP_HOST,
        relay_port: int = DEFAULT_MP_PORT,
    ) -> str:
        if self.running:
            raise RuntimeError("Webserver už běží.")
        if port_open(host, port):
            raise RuntimeError(f"Port {port} už používá jiný program.")
        kind = choose_source(source)
        reader_source = make_source(kind)
        player_name = default_player_name(name)
        session = None
        reader = reader_source.read
        started_relay = False
        if multiplayer or demo:
            if multiplayer and start_relay and not self.relay_running:
                bind_host = "0.0.0.0" if relay_host in {"127.0.0.1", "localhost"} else relay_host
                self.start_relay(bind_host, relay_port)
                started_relay = True
            session = MpSession(
                reader_source.read,
                name=player_name,
                relay_host=relay_host if multiplayer else None,
                relay_port=relay_port if multiplayer else None,
                demo=demo,
                track_world=getattr(reader_source, "world_on_spline", None),
            )
            session.start()
            reader = session.latest
        store = TelemetryStore(reader)
        store.start()
        try:
            httpd = serve(store, host, port, mp_reader=self.mp_payload)
        except OSError as exc:
            store.stop()
            if session:
                session.stop()
            if hasattr(reader_source, "close"):
                reader_source.close()
            if started_relay:
                self.stop_relay()
            raise RuntimeError(f"Webserver se nepodařilo spustit: {exc}") from exc
        bound_host, bound_port = httpd.server_address[:2]
        self.host = str(bound_host)
        self.port = int(bound_port)
        self.source_name = kind
        self.httpd = httpd
        self.store = store
        self.session = session
        self.source = reader_source
        if session is None and self.relay is not None:
            self._start_relay_ghost_feed()
        return kind

    def stop(self) -> None:
        httpd = self.httpd
        store = self.store
        session = self.session
        source = self.source
        self.httpd = None
        self.store = None
        self.session = None
        self.source = None
        self._stop_relay_ghost_feed()
        if store:
            store.stop()
        if session:
            session.stop()
        if source is not None and hasattr(source, "close"):
            source.close()
        if httpd:
            httpd.shutdown()
            httpd.server_close()

    def start_relay(
        self,
        host: str = "0.0.0.0",
        port: int = DEFAULT_MP_PORT,
        *,
        disable_ai_trains: bool = False,
        train_collisions: bool = False,
    ) -> None:
        if self.relay is not None:
            raise RuntimeError("Relay už běží.")
        relay = MpRelay(
            host,
            port,
            disable_ai_trains=disable_ai_trains,
            train_collisions=train_collisions,
        )
        try:
            relay.start()
        except OSError as exc:
            raise RuntimeError(f"Relay se nepodařilo spustit na {host}:{port}: {exc}") from exc
        self.relay = relay
        self.owns_relay = True
        if self.running and self.session is None:
            self._start_relay_ghost_feed()

    def stop_relay(self) -> None:
        relay = self.relay if self.owns_relay else None
        self.relay = None
        self.owns_relay = False
        if self.session is None:
            self._stop_relay_ghost_feed()
        if relay:
            relay.stop()

    def _start_relay_ghost_feed(self) -> None:
        if self._ghost_feed is not None:
            return
        self._ghost_feed = GhostFeed()
        self._ghost_feed.start()
        self._ghost_stop.clear()
        self._ghost_thread = threading.Thread(
            target=self._publish_relay_remote_state,
            daemon=True,
        )
        self._ghost_thread.start()

    def _stop_relay_ghost_feed(self) -> None:
        self._ghost_stop.set()
        thread = self._ghost_thread
        self._ghost_thread = None
        if thread is not None:
            thread.join()
        if self._ghost_feed is not None:
            self._ghost_feed.stop()
            self._ghost_feed = None

    def _publish_relay_remote_state(self) -> None:
        while not self._ghost_stop.is_set():
            relay, feed = self.relay, self._ghost_feed
            if relay is None or feed is None:
                break
            feed.publish(
                relay.peer_states(),
                relay.world_state(),
                modes={"telemetry": self.running, "multiplayer": True},
                config=relay.config(),
            )
            self._ghost_stop.wait(MP_GHOST_INTERVAL_S)

    @property
    def relay_running(self) -> bool:
        return self.relay is not None

    def mp_payload(self) -> dict[str, Any]:
        if self.session is not None:
            payload = self.session.mp_payload()
        else:
            payload = {
                "schema": MP_SCHEMA,
                "session_running": False,
                "connected": False,
                "relay_connected": False,
                "relay_host": None,
                "relay_port": None,
                "peers": [],
                "players": [],
                "notes": [
                    "Relay is running without a local multiplayer client session."
                    if self.relay is not None
                    else "Multiplayer session is not running."
                ],
            }
        payload["relay_running"] = self.relay is not None
        if self.relay is not None:
            payload["server_config"] = self.relay.config()
        payload["relay_listen_host"] = None if self.relay is None else self.relay.host
        payload["relay_listen_port"] = None if self.relay is None else self.relay.port
        if self.relay is not None:
            if self.session is None:
                payload["peers"] = self.relay.peer_states()
            payload["players"] = self._players_from_relay(payload)
        return payload

    def _players_from_relay(self, payload: dict[str, Any]) -> list[dict[str, Any]]:
        self_id = payload.get("player_id")
        session_players = {
            item.get("player_id"): item
            for item in payload.get("players") or []
            if item.get("player_id")
        }
        players = []
        for item in self.relay.roster() if self.relay is not None else []:
            record = dict(item)
            overlay = session_players.get(record.get("player_id"))
            if overlay and overlay.get("has_state") and not record.get("has_state"):
                record["train"] = overlay.get("train") or record.get("train")
                record["consist_count"] = overlay.get("consist_count")
                record["has_state"] = True
                record["connected"] = overlay.get("connected")
                record["clock"] = overlay.get("clock")
                record["name"] = overlay.get("name") or record.get("name")
            record["self"] = bool(self_id and record.get("player_id") == self_id)
            players.append(record)
        for item in payload.get("players") or []:
            if item.get("demo"):
                players.append(item)
        if not players and payload.get("players"):
            return list(payload.get("players") or [])
        return players

    def reload(self, **kwargs) -> str:
        if self.running:
            self.stop()
        return self.start(**kwargs)
