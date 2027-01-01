"""Rooms and player-to-player data over Steam, next to the TCP relay in ``mp.py``.

Loads the ``steam_api64.dll`` of the installed game through its flat C API; the
SDK never ships a copy. Everything here belongs to one thread: Steam's manual
callback dispatch must not be pumped from two threads at once.

Struct layouts follow Steamworks interfaces SteamMatchMaking009,
SteamNetworkingSockets012 and SteamNetworkingUtils004 on 64-bit Windows.
"""

from __future__ import annotations

import ctypes
import os
import time
from collections.abc import Callable, Iterator, Mapping
from contextlib import contextmanager
from ctypes import (
    POINTER, Structure, byref, c_bool, c_char, c_char_p, c_float, c_int, c_int64,
    c_size_t, c_uint8, c_uint16, c_uint32, c_uint64, c_void_p,
)
from pathlib import Path
from typing import Any

from . import GAME_STEAM_APP_ID
from .i18n import text
from .install import find_game_root

STEAM_DLL_NAME = "steam_api64.dll"

# The game's authors work on their own multiplayer under the same AppID. Only
# rooms that carry this key are ours, and theirs never will.
ROOM_FILTER_KEY = "bis_community_sdk"
ROOM_FILTER_VALUE = "room.v1"
# What a room tells about itself; the meaning is in room_list.RoomAd.
ROOM_KEYS = ("room", "name", "players", "max", "host", "password", "permanent", "rules", "term", "protocol", "sdk", "owner", "half")
# Players never enter the lobby, it only makes the room visible in the list. Steam
# hides a full one, so a few strangers inside must not fill it.
LOBBY_SEATS = 250
# The relays of Valve carry the connection, so nobody learns the address of anybody.
FLAG_RELAYED = 16
IDENTITY_STEAM = 16

LOBBY_PRIVATE = 0
LOBBY_FRIENDS_ONLY = 1
LOBBY_PUBLIC = 2
LOBBY_INVISIBLE = 3

SEND_UNRELIABLE = 0
SEND_RELIABLE = 8

STATE_CONNECTING = 1
STATE_FINDING_ROUTE = 2
STATE_CONNECTED = 3
STATE_CLOSED_BY_PEER = 4
STATE_PROBLEM_LOCALLY = 5

RELAY_READY = 100
RELAY_STATES = {
    -102: "cannot_try", -101: "failed", -100: "previously", -10: "retrying",
    0: "unknown", 1: "never_tried", 2: "waiting", 3: "attempting", 100: "current",
}

CONFIG_SEND_BUFFER_SIZE = 9
CONFIG_SEND_RATE_MIN = 10
CONFIG_SEND_RATE_MAX = 11
CONFIG_NAGLE_TIME = 12
CONFIG_MTU_PACKET_SIZE = 32
CONFIG_RECV_BUFFER_SIZE = 47
CONFIG_RECV_BUFFER_MESSAGES = 48
CONFIG_RECV_MAX_MESSAGE_SIZE = 49
CONFIG_ICE_ENABLE = 104

_RESULT_OK = 1
_CB_LOBBY_MATCH_LIST = 510
_CB_LOBBY_CREATED = 513
_CB_API_CALL_COMPLETED = 703
_CB_CONNECTION_STATUS = 1221

_INIT_NO_CLIENT = 2
_INIT_VERSION_MISMATCH = 3


class SteamUnavailable(RuntimeError):
    """Steam rooms cannot be used now. The text is meant for the player."""

    def __init__(self, code: str, **values: object) -> None:
        super().__init__(text(f"steam.{code}", **values))
        self.code = code


class SteamCallError(RuntimeError):
    """One Steam call failed; the session itself may still be usable."""


class _CallbackMsg(Structure):
    _fields_ = [("user", c_int), ("callback", c_int), ("param", c_void_p), ("size", c_int)]


class _ApiCallCompleted(Structure):
    _fields_ = [("call", c_uint64), ("callback", c_int), ("size", c_uint32)]


class _LobbyCreated(Structure):
    _fields_ = [("result", c_int), ("lobby", c_uint64)]


class _LobbyMatchList(Structure):
    _fields_ = [("count", c_uint32)]


class Identity(Structure):
    _pack_ = 1
    _fields_ = [("type", c_int), ("size", c_int), ("data", c_uint8 * 128)]


class _IpAddr(Structure):
    _pack_ = 1
    _fields_ = [("ip", c_uint8 * 16), ("port", c_uint16)]


class ConnectionInfo(Structure):
    _fields_ = [
        ("remote", Identity), ("user_data", c_int64), ("listen_socket", c_uint32),
        ("address", _IpAddr), ("_pad", c_uint16), ("pop_remote", c_uint32),
        ("pop_relay", c_uint32), ("state", c_int), ("end_reason", c_int),
        ("end_debug", c_char * 128), ("description", c_char * 128),
        ("flags", c_int), ("_reserved", c_uint32 * 63),
    ]


class _ConnectionStatusChanged(Structure):
    _fields_ = [("connection", c_uint32), ("info", ConnectionInfo), ("old_state", c_int)]


class RealTimeStatus(Structure):
    _fields_ = [
        ("state", c_int), ("ping_ms", c_int), ("quality_local", c_float),
        ("quality_remote", c_float), ("out_packets_s", c_float), ("out_bytes_s", c_float),
        ("in_packets_s", c_float), ("in_bytes_s", c_float), ("send_rate_bytes_s", c_int),
        ("pending_unreliable", c_int), ("pending_reliable", c_int), ("unacked_reliable", c_int),
        ("queue_us", c_int64), ("_reserved", c_uint32 * 16),
    ]


class _RelayStatus(Structure):
    _fields_ = [
        ("available", c_int), ("measuring", c_int), ("config", c_int),
        ("any_relay", c_int), ("debug", c_char * 256),
    ]


class _Message(Structure):
    _fields_ = [
        ("data", c_void_p), ("size", c_int), ("connection", c_uint32), ("peer", Identity),
        ("connection_user_data", c_int64), ("received_us", c_int64), ("number", c_int64),
        ("free", c_void_p), ("release", c_void_p), ("channel", c_int), ("flags", c_int),
        ("user_data", c_int64), ("lane", c_uint16), ("_pad", c_uint16),
    ]


_P = c_void_p
_SIGNATURES: dict[str, tuple[Any, tuple[Any, ...]]] = {
    "SteamAPI_InitFlat": (c_int, (_P,)),
    "SteamAPI_Shutdown": (None, ()),
    "SteamAPI_GetHSteamPipe": (c_int, ()),
    "SteamAPI_ManualDispatch_Init": (None, ()),
    "SteamAPI_ManualDispatch_RunFrame": (None, (c_int,)),
    "SteamAPI_ManualDispatch_GetNextCallback": (c_bool, (c_int, _P)),
    "SteamAPI_ManualDispatch_FreeLastCallback": (None, (c_int,)),
    "SteamAPI_ManualDispatch_GetAPICallResult": (c_bool, (c_int, c_uint64, _P, c_int, c_int, _P)),
    "SteamAPI_SteamApps_v008": (_P, ()),
    "SteamAPI_ISteamApps_BIsSubscribed": (c_bool, (_P,)),
    "SteamAPI_SteamUser_v023": (_P, ()),
    "SteamAPI_ISteamUser_BLoggedOn": (c_bool, (_P,)),
    "SteamAPI_SteamFriends_v017": (_P, ()),
    "SteamAPI_ISteamFriends_GetPersonaName": (c_char_p, (_P,)),
    "SteamAPI_ISteamFriends_GetFriendPersonaName": (c_char_p, (_P, c_uint64)),
    "SteamAPI_ISteamFriends_RequestUserInformation": (c_bool, (_P, c_uint64, c_bool)),
    "SteamAPI_SteamMatchmaking_v009": (_P, ()),
    "SteamAPI_ISteamMatchmaking_CreateLobby": (c_uint64, (_P, c_int, c_int)),
    "SteamAPI_ISteamMatchmaking_LeaveLobby": (None, (_P, c_uint64)),
    "SteamAPI_ISteamMatchmaking_SetLobbyData": (c_bool, (_P, c_uint64, c_char_p, c_char_p)),
    "SteamAPI_ISteamMatchmaking_GetLobbyData": (c_char_p, (_P, c_uint64, c_char_p)),
    "SteamAPI_ISteamMatchmaking_SetLobbyJoinable": (c_bool, (_P, c_uint64, c_bool)),
    "SteamAPI_ISteamMatchmaking_GetNumLobbyMembers": (c_int, (_P, c_uint64)),
    "SteamAPI_ISteamMatchmaking_GetLobbyMemberLimit": (c_int, (_P, c_uint64)),
    "SteamAPI_ISteamMatchmaking_AddRequestLobbyListStringFilter": (None, (_P, c_char_p, c_char_p, c_int)),
    "SteamAPI_ISteamMatchmaking_AddRequestLobbyListDistanceFilter": (None, (_P, c_int)),
    "SteamAPI_ISteamMatchmaking_AddRequestLobbyListResultCountFilter": (None, (_P, c_int)),
    "SteamAPI_ISteamMatchmaking_RequestLobbyList": (c_uint64, (_P,)),
    "SteamAPI_ISteamMatchmaking_GetLobbyByIndex": (c_uint64, (_P, c_int)),
    "SteamAPI_SteamNetworkingUtils_SteamAPI_v004": (_P, ()),
    "SteamAPI_ISteamNetworkingUtils_InitRelayNetworkAccess": (None, (_P,)),
    "SteamAPI_ISteamNetworkingUtils_GetRelayNetworkStatus": (c_int, (_P, _P)),
    "SteamAPI_ISteamNetworkingUtils_GetConfigValue": (c_int, (_P, c_int, c_int, _P, _P, _P, _P)),
    "SteamAPI_ISteamNetworkingUtils_SetGlobalConfigValueInt32": (c_bool, (_P, c_int, c_int)),
    "SteamAPI_SteamNetworkingSockets_SteamAPI_v012": (_P, ()),
    "SteamAPI_ISteamNetworkingSockets_GetIdentity": (c_bool, (_P, _P)),
    "SteamAPI_ISteamNetworkingSockets_CreateListenSocketP2P": (c_uint32, (_P, c_int, c_int, _P)),
    "SteamAPI_ISteamNetworkingSockets_CloseListenSocket": (c_bool, (_P, c_uint32)),
    "SteamAPI_ISteamNetworkingSockets_ConnectP2P": (c_uint32, (_P, _P, c_int, c_int, _P)),
    "SteamAPI_ISteamNetworkingSockets_AcceptConnection": (c_int, (_P, c_uint32)),
    "SteamAPI_ISteamNetworkingSockets_CloseConnection": (c_bool, (_P, c_uint32, c_int, c_char_p, c_bool)),
    "SteamAPI_ISteamNetworkingSockets_GetConnectionInfo": (c_bool, (_P, c_uint32, _P)),
    "SteamAPI_ISteamNetworkingSockets_GetConnectionRealTimeStatus": (c_int, (_P, c_uint32, _P, c_int, _P)),
    "SteamAPI_ISteamNetworkingSockets_SendMessageToConnection": (c_int, (_P, c_uint32, c_char_p, c_uint32, c_int, _P)),
    "SteamAPI_ISteamNetworkingSockets_ReceiveMessagesOnConnection": (c_int, (_P, c_uint32, _P, c_int)),
    "SteamAPI_SteamNetworkingMessage_t_Release": (None, (_P,)),
}


def steam_identity(steam_id: int) -> Identity:
    identity = Identity(type=IDENTITY_STEAM, size=8)
    ctypes.memmove(identity.data, steam_id.to_bytes(8, "little"), 8)
    return identity


def steam_id_of(identity: Identity) -> int | None:
    """The account Steam vouches for, ``None`` for any other kind of identity."""
    if identity.type != IDENTITY_STEAM or identity.size != 8:
        return None
    return int.from_bytes(bytes(identity.data[:8]), "little")


def find_steam_dll(game_root: Path | None = None) -> Path:
    root = game_root or find_game_root()
    if root is None:
        raise SteamUnavailable("no_game")
    plugins = root / "Engine" / "Plugins"
    found = next(iter(sorted(plugins.rglob(STEAM_DLL_NAME))), None) if plugins.is_dir() else None
    if found is None:
        raise SteamUnavailable("no_dll", file=STEAM_DLL_NAME)
    return found


def load_steam_dll(path: Path) -> Any:
    try:
        return ctypes.CDLL(str(path))
    except OSError as error:
        raise SteamUnavailable("bad_dll", file=STEAM_DLL_NAME) from error


@contextmanager
def _app_id_in_environment(app_id: int) -> Iterator[None]:
    """Name the game for Steam during init only, so programs we start later do not inherit it."""
    names = ("SteamAppId", "SteamGameId")
    before = {name: os.environ.get(name) for name in names}
    try:
        for name in names:
            os.environ[name] = str(app_id)
        yield
    finally:
        for name, value in before.items():
            if value is None:
                os.environ.pop(name, None)
            else:
                os.environ[name] = value


class SteamSession:
    """One Steam login of this process under the game's AppID."""

    def __init__(self, dll: Any = None, app_id: int = GAME_STEAM_APP_ID) -> None:
        self._dll = dll
        self.app_id = app_id
        self._open = False
        self._pipe = 0
        self._completed: set[int] = set()
        self._asked: dict[int, tuple[int, type[Structure], Callable[[Any], None], float]] = {}
        # Connection, listen socket (0 for our own calls), state, account of the other side.
        self.connection_events: list[tuple[int, int, int, int | None]] = []

    def __enter__(self) -> SteamSession:
        self.open()
        return self

    def __exit__(self, *_exc: object) -> None:
        self.close()

    def _call(self, name: str, *args: Any) -> Any:
        return getattr(self._dll, name)(*args)

    def open(self) -> None:
        if self._open:
            return
        if self._dll is None:
            self._dll = load_steam_dll(find_steam_dll())
        for name, (result, arguments) in _SIGNATURES.items():
            try:
                function = getattr(self._dll, name)
            except AttributeError as error:
                raise SteamUnavailable("old_dll") from error
            function.restype = result
            function.argtypes = list(arguments)
        reason = ctypes.create_string_buffer(1024)
        with _app_id_in_environment(self.app_id):
            result = self._call("SteamAPI_InitFlat", reason)
        if result != 0:
            raise self._init_error(result, reason.value.decode("utf-8", "replace"))
        self._open = True
        try:
            self._call("SteamAPI_ManualDispatch_Init")
            self._pipe = self._call("SteamAPI_GetHSteamPipe")
            self._apps = self._interface("SteamAPI_SteamApps_v008")
            self._user = self._interface("SteamAPI_SteamUser_v023")
            self._friends = self._interface("SteamAPI_SteamFriends_v017")
            self._matchmaking = self._interface("SteamAPI_SteamMatchmaking_v009")
            self._utils = self._interface("SteamAPI_SteamNetworkingUtils_SteamAPI_v004")
            self._sockets = self._interface("SteamAPI_SteamNetworkingSockets_SteamAPI_v012")
            if not self._call("SteamAPI_ISteamApps_BIsSubscribed", self._apps):
                raise SteamUnavailable("no_licence")
            if not self._call("SteamAPI_ISteamUser_BLoggedOn", self._user):
                raise SteamUnavailable("offline")
        except BaseException:
            self.close()
            raise

    def close(self) -> None:
        if self._open:
            self._open = False
            self._completed.clear()
            self._asked.clear()
            self._call("SteamAPI_Shutdown")

    @staticmethod
    def _init_error(result: int, reason: str) -> SteamUnavailable:
        if result == _INIT_NO_CLIENT:
            return SteamUnavailable("no_steam")
        if result == _INIT_VERSION_MISMATCH:
            return SteamUnavailable("old_steam")
        error = SteamUnavailable("init_failed")
        error.add_note(reason)
        return error

    def _interface(self, accessor: str) -> int:
        pointer = self._call(accessor)
        if not pointer:
            raise SteamUnavailable("no_interface")
        return pointer

    # Callbacks

    def pump(self) -> None:
        """Take everything Steam has for us. Call often, at least ten times a second."""
        self._call("SteamAPI_ManualDispatch_RunFrame", self._pipe)
        message = _CallbackMsg()
        while self._call("SteamAPI_ManualDispatch_GetNextCallback", self._pipe, byref(message)):
            try:
                if message.callback == _CB_API_CALL_COMPLETED:
                    done = ctypes.cast(message.param, POINTER(_ApiCallCompleted)).contents
                    if done.call in self._asked:
                        self._completed.add(done.call)
                elif message.callback == _CB_CONNECTION_STATUS:
                    change = ctypes.cast(message.param, POINTER(_ConnectionStatusChanged)).contents
                    self.connection_events.append((
                        change.connection, change.info.listen_socket, change.info.state, steam_id_of(change.info.remote)))
            finally:
                self._call("SteamAPI_ManualDispatch_FreeLastCallback", self._pipe)
        self._answer()

    def wait(self, ready: Callable[[], bool], timeout: float, step: float = 0.02) -> bool:
        deadline = time.monotonic() + timeout
        while True:
            self.pump()
            if ready():
                return True
            if time.monotonic() >= deadline:
                return False
            time.sleep(step)

    def _ask(self, call: int, expected: int, kind: type[Structure], done: Callable[[Any], None], timeout: float = 15.0) -> None:
        """Steam answers later. Waiting for it here would stop the data of the players."""
        if call:
            self._asked[call] = (expected, kind, done, time.monotonic() + timeout)
        else:
            done(None)

    def _answer(self) -> None:
        for call, (expected, kind, done, deadline) in list(self._asked.items()):
            if call in self._completed:
                self._completed.discard(call)
                target, failed = kind(), c_bool(False)
                got = self._call(
                    "SteamAPI_ManualDispatch_GetAPICallResult", self._pipe, call,
                    byref(target), ctypes.sizeof(target), expected, byref(failed),
                )
                answer = target if got and not failed.value else None
            elif time.monotonic() >= deadline:
                answer = None
            else:
                continue
            del self._asked[call]
            done(answer)

    # Rooms

    def create_room(self, data: Mapping[str, str], done: Callable[[int | None], None], kind: int = LOBBY_PUBLIC) -> None:
        """Puts a room in the list; ``done`` gets its number later, from ``pump``."""
        def created(result: _LobbyCreated | None) -> None:
            lobby = result.lobby if result is not None and result.result == _RESULT_OK else 0
            if lobby:
                try:
                    self.update_room(lobby, data)
                except SteamCallError:
                    self.leave_room(lobby)
                    lobby = 0
            done(lobby or None)

        self._ask(self._call("SteamAPI_ISteamMatchmaking_CreateLobby", self._matchmaking, kind, LOBBY_SEATS),
                  _CB_LOBBY_CREATED, _LobbyCreated, created)

    def update_room(self, lobby: int, data: Mapping[str, str]) -> None:
        for key, value in {**data, ROOM_FILTER_KEY: ROOM_FILTER_VALUE}.items():
            if not self._call(
                "SteamAPI_ISteamMatchmaking_SetLobbyData", self._matchmaking, lobby, key.encode(), value.encode("utf-8"),
            ):
                raise SteamCallError(text("steam.call.room_data"))

    def read_room(self, lobby: int) -> dict[str, str] | None:
        """What the room says about itself, written by other players; ``None`` if it is not ours."""
        def read(key: str) -> str:
            value = self._call("SteamAPI_ISteamMatchmaking_GetLobbyData", self._matchmaking, lobby, key.encode())
            return (value or b"").decode("utf-8", "replace")

        return {key: read(key) for key in ROOM_KEYS} if read(ROOM_FILTER_KEY) == ROOM_FILTER_VALUE else None

    def list_rooms(self, done: Callable[[list[tuple[int, dict[str, str]]] | None], None], limit: int = 200) -> None:
        """Asks for the open rooms; ``done`` gets them later, or ``None`` when Steam does not answer."""
        equal, worldwide = 0, 3
        self._call(
            "SteamAPI_ISteamMatchmaking_AddRequestLobbyListStringFilter", self._matchmaking,
            ROOM_FILTER_KEY.encode(), ROOM_FILTER_VALUE.encode(), equal,
        )
        self._call("SteamAPI_ISteamMatchmaking_AddRequestLobbyListDistanceFilter", self._matchmaking, worldwide)
        self._call("SteamAPI_ISteamMatchmaking_AddRequestLobbyListResultCountFilter", self._matchmaking, limit)

        def matched(result: _LobbyMatchList | None) -> None:
            if result is None:
                done(None)
                return
            lobbies = [self._call("SteamAPI_ISteamMatchmaking_GetLobbyByIndex", self._matchmaking, index)
                       for index in range(min(result.count, limit))]
            done([(lobby, data) for lobby in lobbies if (data := self.read_room(lobby)) is not None])

        self._ask(self._call("SteamAPI_ISteamMatchmaking_RequestLobbyList", self._matchmaking),
                  _CB_LOBBY_MATCH_LIST, _LobbyMatchList, matched)

    def set_joinable(self, lobby: int, joinable: bool) -> bool:
        return self._call("SteamAPI_ISteamMatchmaking_SetLobbyJoinable", self._matchmaking, lobby, joinable)

    def member_count(self, lobby: int) -> int:
        return self._call("SteamAPI_ISteamMatchmaking_GetNumLobbyMembers", self._matchmaking, lobby)

    def member_limit(self, lobby: int) -> int:
        return self._call("SteamAPI_ISteamMatchmaking_GetLobbyMemberLimit", self._matchmaking, lobby)

    def leave_room(self, lobby: int) -> None:
        self._call("SteamAPI_ISteamMatchmaking_LeaveLobby", self._matchmaking, lobby)

    def persona_name(self) -> str:
        """The name this player has on Steam now."""
        return (self._call("SteamAPI_ISteamFriends_GetPersonaName", self._friends) or b"").decode("utf-8", "replace")

    def ask_name(self, account: int) -> None:
        """Lets Steam find out the name of a player who is no friend. Without the picture."""
        self._call("SteamAPI_ISteamFriends_RequestUserInformation", self._friends, account, True)

    def name_of(self, account: int) -> str:
        """The name of another player on Steam, empty until Steam knows it."""
        name = (self._call("SteamAPI_ISteamFriends_GetFriendPersonaName", self._friends, account) or b"").decode("utf-8", "replace")
        return "" if name == "[unknown]" else name

    # Player-to-player data

    def logged_on(self) -> bool:
        return self._call("SteamAPI_ISteamUser_BLoggedOn", self._user)

    def relay_only(self) -> None:
        """Forbids direct connections, which would show the players' addresses to each other."""
        self.set_config_int(CONFIG_ICE_ENABLE, 0)
        if self.config_int(CONFIG_ICE_ENABLE) != 0:
            raise SteamUnavailable("not_private")

    def start_relay_network(self) -> None:
        self._call("SteamAPI_ISteamNetworkingUtils_InitRelayNetworkAccess", self._utils)

    def relay_status(self) -> dict[str, Any]:
        status = _RelayStatus()
        code = self._call("SteamAPI_ISteamNetworkingUtils_GetRelayNetworkStatus", self._utils, byref(status))
        return {
            "code": code, "state": RELAY_STATES.get(code, str(code)), "measuring": bool(status.measuring),
            "config": RELAY_STATES.get(status.config, str(status.config)),
            "any_relay": RELAY_STATES.get(status.any_relay, str(status.any_relay)),
        }

    def config_int(self, key: int) -> int:
        global_scope = 1
        value, kind, size = c_int(0), c_int(0), c_size_t(ctypes.sizeof(c_int))
        result = self._call(
            "SteamAPI_ISteamNetworkingUtils_GetConfigValue", self._utils, key, global_scope,
            None, byref(kind), byref(value), byref(size),
        )
        if result <= 0:
            raise SteamCallError(text("steam.call.setting", setting=key, result=result))
        return value.value

    def set_config_int(self, key: int, value: int) -> bool:
        return self._call("SteamAPI_ISteamNetworkingUtils_SetGlobalConfigValueInt32", self._utils, key, value)

    def own_identity(self) -> Identity:
        identity = Identity()
        if not self._call("SteamAPI_ISteamNetworkingSockets_GetIdentity", self._sockets, byref(identity)):
            raise SteamCallError(text("steam.call.identity"))
        return identity

    def listen(self, port: int = 0) -> int:
        socket = self._call("SteamAPI_ISteamNetworkingSockets_CreateListenSocketP2P", self._sockets, port, 0, None)
        if not socket:
            raise SteamCallError(text("steam.call.listen"))
        return socket

    def close_listen(self, socket: int) -> bool:
        return self._call("SteamAPI_ISteamNetworkingSockets_CloseListenSocket", self._sockets, socket)

    def connect(self, identity: Identity, port: int = 0) -> int:
        connection = self._call(
            "SteamAPI_ISteamNetworkingSockets_ConnectP2P", self._sockets, byref(identity), port, 0, None,
        )
        if not connection:
            raise SteamCallError(text("steam.call.connect"))
        return connection

    def accept(self, connection: int) -> int:
        return self._call("SteamAPI_ISteamNetworkingSockets_AcceptConnection", self._sockets, connection)

    def close_connection(self, connection: int, reason: int = 1000, linger: bool = False) -> bool:
        """With ``linger`` Steam still delivers what was sent reliably before."""
        return self._call(
            "SteamAPI_ISteamNetworkingSockets_CloseConnection", self._sockets, connection, reason, None, linger,
        )

    def connection_info(self, connection: int) -> ConnectionInfo | None:
        info = ConnectionInfo()
        found = self._call(
            "SteamAPI_ISteamNetworkingSockets_GetConnectionInfo", self._sockets, connection, byref(info),
        )
        return info if found else None

    def connection_status(self, connection: int) -> RealTimeStatus | None:
        status = RealTimeStatus()
        result = self._call(
            "SteamAPI_ISteamNetworkingSockets_GetConnectionRealTimeStatus", self._sockets, connection,
            byref(status), 0, None,
        )
        return status if result == _RESULT_OK else None

    def send(self, connection: int, data: bytes, flags: int = SEND_UNRELIABLE) -> int:
        """Send one message. Returns Steam's EResult: 1 is accepted, 25 means the send buffer is full."""
        return self._call(
            "SteamAPI_ISteamNetworkingSockets_SendMessageToConnection", self._sockets, connection,
            data, len(data), flags, None,
        )

    def receive(self, connection: int, limit: int = 64) -> list[bytes]:
        return [data for data, _ in self.take(connection, limit)]

    def take(self, connection: int, limit: int = 64) -> list[tuple[bytes, bool]]:
        """The messages that have come, each with whether it was sent as one that must arrive."""
        slots = (c_void_p * limit)()
        count = self._call(
            "SteamAPI_ISteamNetworkingSockets_ReceiveMessagesOnConnection", self._sockets, connection, slots, limit,
        )
        received = []
        for pointer in slots[:max(count, 0)]:
            try:
                message = ctypes.cast(pointer, POINTER(_Message)).contents
                received.append((ctypes.string_at(message.data, message.size), bool(message.flags & SEND_RELIABLE)))
            finally:
                self._call("SteamAPI_SteamNetworkingMessage_t_Release", pointer)
        return received
