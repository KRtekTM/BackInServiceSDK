from __future__ import annotations

import json
import socket
import threading
import time
import urllib.error
import urllib.request
from collections.abc import Collection
from typing import Any

from . import DEFAULT_HTTP_HOST, DEFAULT_HTTP_PORT, DEFAULT_MP_HOST, DEFAULT_MP_PORT, MP_SCHEMA
from .game_rooms import GameRooms
from .i18n import hear, text
from .install import inspect_install
from .live import find_shipping_pid
from .mp import MpRelay, MpSession, StatusFeed, mark_admin
from .nickname import custom_player_name, default_player_name, usable_nickname
from .notices import DEFAULT_NOTICES
from .roomrules import HOST, load_secret_id, relay_blocks, room_rights
from .server import TelemetryStore, serve
from .sources import LiveSource, MockSource, Ue4ssSource
from .steam_link import SteamLink
from .wire import with_map_coordinates


# While a map is being loaded, the game says nothing for a while.
MENU_STALE_S = 5.0


def port_open(host: str, port: int) -> bool:
    sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    sock.settimeout(0.3)
    try:
        return sock.connect_ex((host, port)) == 0
    finally:
        sock.close()


def own_address(host: str) -> bool:
    """Whether the address belongs to this computer: only then it can be bound."""
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
            sock.bind((host, 0))
        return True
    except (OSError, UnicodeError):
        return False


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
    raise ValueError(text("runtime.source", name=kind))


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
        self._status_feed: StatusFeed | None = None
        self._launcher_open = False
        # The rooms in the menu of the game. The launcher listens to the game for them.
        self._lock = threading.RLock()
        self._rooms: GameRooms | None = None
        self._listener: Ue4ssSource | None = None
        self._in_room = False  # the session belongs to a room chosen in the game
        self._menu_heard = -MENU_STALE_S
        self._rooms_stop = threading.Event()
        self._rooms_thread: threading.Thread | None = None
        self.sdk_menu: Any = None  # hears the item "SDK" in the menu of the game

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
        relay_password: str = "",
    ) -> str:
        if self.running:
            raise RuntimeError(text("runtime.server_runs"))
        if port_open(host, port):
            raise RuntimeError(text("runtime.port_taken", port=port))
        if multiplayer or demo:
            self._refuse_in_room()
        with self._lock:
            return self._start(source, host, port, multiplayer, demo, name, start_relay, relay_host, relay_port, relay_password)

    def _start(self, source: str, host: str, port: int, multiplayer: bool, demo: bool, name: str | None, start_relay: bool,
               relay_host: str, relay_port: int, relay_password: str) -> str:
        kind = choose_source(source)
        shared = self._listener if kind == "ue4ss" else None
        reader_source = shared or make_source(kind)
        player_name = default_player_name(name)
        session = None
        started_relay = False

        def reader():
            # A room chosen in the game can begin and end while the webserver runs.
            current = self.session
            return reader_source.read() if current is None else current.latest()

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
                keep_name=custom_player_name(name) is not None,
                password=relay_password,
                secret_id=load_secret_id() if multiplayer else None,
                host_token=lambda: self._host_token(relay_host, relay_port),
            )
            # The session takes over the same feed file.
            self._stop_status_feed()
            session.start()
            reader = session.latest
        store = TelemetryStore(reader)
        store.start()
        try:
            httpd = serve(store, host, port, mp_reader=self.mp_payload, room_actor=self.room_action)
        except OSError as exc:
            store.stop()
            if session:
                session.stop()
            if shared is None and hasattr(reader_source, "close"):
                reader_source.close()
            if started_relay:
                self.stop_relay()
            self._update_status_feed()
            raise RuntimeError(text("runtime.server_failed", error=exc)) from exc
        bound_host, bound_port = httpd.server_address[:2]
        self.host = str(bound_host)
        self.port = int(bound_port)
        self.source_name = kind
        self.httpd = httpd
        self.store = store
        if session is not None:
            self.session = session
        self.source = reader_source
        self._update_status_feed()
        return kind

    def stop(self) -> None:
        with self._lock:
            httpd = self.httpd
            store = self.store
            session = None if self._in_room else self.session
            source = self.source
            self.httpd = None
            self.store = None
            self.source = None
            if store:
                store.stop()
            if session:
                self.session = None
                session.stop()
            self._update_status_feed()
            if self._launcher_open and self._listener is None and isinstance(source, Ue4ssSource):
                self._listener = source  # the menu of the game still talks to it
            elif source is not None and source is not self._listener and hasattr(source, "close"):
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
        tunnel_lights: bool = False,
        ars_limits: bool = True,
        radio_chat: bool = True,
        shared_passengers: bool = True,
        radio_actions: bool = True,
        buy_equipment: bool = True,
        notices: Collection[str] = DEFAULT_NOTICES,
        room_name: str = "",
        room_password: str = "",
        max_players: int | None = None,
    ) -> None:
        if self.relay is not None:
            raise RuntimeError(text("runtime.relay_runs"))
        self._refuse_in_room()
        relay = MpRelay(
            host,
            port,
            disable_ai_trains=disable_ai_trains,
            train_collisions=train_collisions,
            tunnel_lights=tunnel_lights,
            ars_limits=ars_limits,
            radio_chat=radio_chat,
            shared_passengers=shared_passengers,
            radio_actions=radio_actions,
            buy_equipment=buy_equipment,
            notices=notices,
            name=room_name,
            password=room_password,
            max_players=max_players,
            blocks=relay_blocks(),
        )
        try:
            relay.start()
        except OSError as exc:
            raise RuntimeError(text("runtime.relay_failed", address=f"{host}:{port}", error=exc)) from exc
        self.relay = relay
        self.owns_relay = True
        self._update_status_feed()

    def stop_relay(self) -> None:
        relay = self.relay if self.owns_relay else None
        self.relay = None
        self.owns_relay = False
        self._update_status_feed()
        if relay:
            relay.stop()

    def _host_token(self, host: str, port: int) -> str | None:
        """For the relay running here, and for no other: whoever has it is the host."""
        relay = self.relay
        return relay.host_token if relay is not None and port == relay.port and own_address(host) else None

    def room_role(self) -> str | None:
        return HOST if self.relay is not None else self.session.role() if self.session is not None else None

    def blocked_players(self) -> list[dict[str, Any]]:
        return self.relay.blocked() if self.relay is not None else self.session.blocked() if self.session is not None else []

    def room_action(self, action: str, target: str) -> bool:
        """Kicks or blocks a player, or lets a blocked one come again."""
        if self.relay is not None:
            return self.relay.room_action(action, target)
        return self.session is not None and self.session.room_action(action, target)

    def show_launcher(self, is_open: bool) -> None:
        """Let the game show that the SDK is connected even with nothing running."""
        self._launcher_open = is_open
        with self._lock:
            self._update_status_feed()
        if is_open and self._rooms_thread is None:
            self._rooms_stop.clear()
            self._rooms_thread = threading.Thread(target=self._follow_game, daemon=True)
            self._rooms_thread.start()
        elif not is_open and self._rooms_thread is not None:
            self._rooms_stop.set()
            self._rooms_thread.join()
            self._rooms_thread = None
            if self._rooms is not None:
                self._rooms.close()
            with self._lock:
                self._enter_room(None)
                self._rooms = None
                self._drop_listener()

    # Rooms chosen in the menu of the game

    def _refuse_in_room(self) -> None:
        if self._in_room or self._rooms is not None and self._rooms.busy:
            raise RuntimeError(text("runtime.in_room"))

    @property
    def in_steam_room(self) -> bool:
        return self._in_room

    @property
    def offers_rooms(self) -> bool:
        """Whether the menu of the running game has the item with the rooms."""
        return self._menu_payload() is not None

    def _follow_game(self) -> None:
        while not self._rooms_stop.wait(0.05):
            with self._lock:
                source = self._listen()
                payload, received_ms = source.hub.latest() if source is not None else (None, 0)
                fresh = payload is not None and time.time() * 1000 - received_ms < MENU_STALE_S * 1000
                menu = payload.get("menu") if fresh else None
                if isinstance(menu, dict):
                    self._menu_heard = time.monotonic()
                    hear(menu.get("language"))
                    if self._rooms is None:
                        self._rooms = self._make_rooms()
                rooms = self._rooms
            if self.sdk_menu is not None:
                self.sdk_menu.hear(menu)
            if rooms is None:
                continue
            rooms.hear(menu if self.relay is None and (self.session is None or self._in_room) else None)
            rooms.tick()
            with self._lock:
                self._enter_room(rooms.client)

    def _make_rooms(self) -> GameRooms:
        return GameRooms(SteamLink, lambda: find_shipping_pid() is not None, self._game_name)

    def _game_name(self) -> str:
        source = self._game_source()
        payload = source.hub.latest()[0] if source is not None else None
        return usable_nickname((payload or {}).get("player_name")) or default_player_name()

    def _game_source(self) -> Ue4ssSource | None:
        return self.source if isinstance(self.source, Ue4ssSource) else self._listener

    def _listen(self) -> Ue4ssSource | None:
        """The stream from the game, unless another SDK process takes care of the game."""
        foreign = self._status_feed is not None and self._status_feed.foreign
        if foreign and not self._in_room and not isinstance(self.source, Ue4ssSource):
            self._drop_listener()
        elif not foreign and self._game_source() is None:
            self._listener = Ue4ssSource()
        return self._game_source()

    def _drop_listener(self) -> None:
        listener, self._listener = self._listener, None
        if listener is not None and listener is not self.source:
            listener.close()

    def _enter_room(self, client: Any) -> None:
        """Gives the room to the game, or takes it away with ``None``."""
        if self._in_room and self.session.client is not client:
            session, self.session, self._in_room = self.session, None, False
            session.stop()
            self._update_status_feed()
        source = self._game_source()
        if client is not None and self.session is None and source is not None:
            self._stop_status_feed()
            self.session = MpSession(source.read, name=client.name, client=client, rooms=self._menu_payload,
                                     track_world=source.world_on_spline)
            self._in_room = True
            self.session.start()

    def _menu_payload(self) -> dict[str, Any] | None:
        """What the menu of the game draws; ``None`` when it offers no rooms."""
        rooms = self._rooms
        if rooms is None or not self._in_room and (
                self.relay is not None or self.session is not None or time.monotonic() - self._menu_heard > MENU_STALE_S):
            return None
        return rooms.payload()

    def _update_status_feed(self) -> None:
        """Feed the in-game overlay whenever no multiplayer session does it."""
        needed = self.session is None and (self.running or self.relay is not None or self._launcher_open)
        if not needed:
            self._stop_status_feed()
        elif self._status_feed is None:
            self._status_feed = StatusFeed(lambda: self.running, lambda: self.relay, rooms=self._menu_payload)
            self._status_feed.start()

    def _stop_status_feed(self) -> None:
        if self._status_feed is not None:
            self._status_feed.stop()
            self._status_feed = None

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
                    text("note.relay_only" if self.relay is not None else "note.no_multiplayer")
                ],
            }
        payload["relay_running"] = self.relay is not None
        payload["transport"] = "steam" if self._in_room else "tcp"
        if self.relay is not None:
            payload["server_config"] = self.relay.config()
        payload["relay_listen_host"] = None if self.relay is None else self.relay.host
        payload["relay_listen_port"] = None if self.relay is None else self.relay.port
        if self.relay is not None:
            payload["admin"] = self.relay.admin() or payload.get("admin")
            if self.session is None:
                payload["peers"] = [with_map_coordinates(peer) for peer in self.relay.peer_states()]
            payload["players"] = self._players_from_relay(payload)
            payload["room"] = self.relay.room()
        payload["role"] = self.room_role()
        payload["blocked"] = self.blocked_players()
        payload["players"] = room_rights(payload["players"], payload["role"], payload.get("player_id"))
        return mark_admin(payload)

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
                record["stats"] = overlay.get("stats")
                record["sdk"] = overlay.get("sdk")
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
        if kwargs.get("multiplayer") or kwargs.get("demo"):
            self._refuse_in_room()  # before anything stops
        if self.running:
            self.stop()
        return self.start(**kwargs)
