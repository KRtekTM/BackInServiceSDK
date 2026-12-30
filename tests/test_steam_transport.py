"""The Steam transport against a fake DLL. No Steam, no game and no network needed."""

from __future__ import annotations

import ctypes
import os
from types import SimpleNamespace

import pytest

from bis_telemetry import steam_transport as st

OWN_ID = 42


class FakeSteam:
    """The part of steam_api64.dll we use. Functions are plain attributes, as ctypes sets fields on them."""

    def __init__(self, init_result: int = 0, subscribed: bool = True, online: bool = True) -> None:
        self.init_result = init_result
        self.subscribed = subscribed
        self.online = online
        self.log: list[str] = []
        self.app_id_at_init: str | None = None
        self.lobbies: dict[int, dict[bytes, bytes]] = {}
        self.closed: set[int] = set()
        self.filters: list[tuple[bytes, bytes, int]] = []
        self.listed: list[int] = []
        self.queue: list[tuple[int, ctypes.Structure]] = []
        self.results: dict[int, ctypes.Structure] = {}
        self.current: ctypes.Structure | None = None
        self.answers = True
        self.config = {st.CONFIG_SEND_RATE_MAX: 262144}
        self.create_result = 1
        self.released = 0
        self.inbox: list[bytes] = []
        self.keep: list[object] = []
        self.next_call = 100
        for name in st._SIGNATURES:
            short = name.removeprefix("SteamAPI_")
            handler = getattr(self, "do_" + short.split("_")[-1], None)
            setattr(self, name, self._function(short, handler))

    def _function(self, name, handler):
        def function(*args):
            self.log.append(name)
            return handler(*args) if handler else 1
        return function

    def _finish(self, callback: int, result: ctypes.Structure) -> int:
        self.next_call += 1
        if self.answers:
            self.results[self.next_call] = result
            done = st._ApiCallCompleted(self.next_call, callback, ctypes.sizeof(result))
            self.queue.append((st._CB_API_CALL_COMPLETED, done))
        return self.next_call

    def do_InitFlat(self, reason):
        self.app_id_at_init = os.environ.get("SteamAppId")
        reason.value = b"technical detail"
        return self.init_result

    def do_BIsSubscribed(self, _self):
        return self.subscribed

    def do_BLoggedOn(self, _self):
        return self.online

    def do_GetNextCallback(self, _pipe, target):
        if not self.queue:
            return False
        kind, self.current = self.queue.pop(0)
        target._obj.callback = kind
        target._obj.param = ctypes.addressof(self.current)
        return True

    def do_GetAPICallResult(self, _pipe, call, target, size, _expected, failed):
        ctypes.memmove(target, ctypes.addressof(self.results[call]), size)
        failed._obj.value = False
        return True

    def do_CreateLobby(self, _self, _kind, _limit):
        lobby = 1000 + len(self.lobbies)
        self.lobbies[lobby] = {}
        return self._finish(st._CB_LOBBY_CREATED, st._LobbyCreated(self.create_result, lobby))

    def do_LeaveLobby(self, _self, lobby):
        self.lobbies.pop(lobby)

    def do_SetLobbyData(self, _self, lobby, key, value):
        self.lobbies[lobby][key] = value
        return True

    def do_GetLobbyData(self, _self, lobby, key):
        return self.lobbies[lobby].get(key, b"")

    def do_AddRequestLobbyListStringFilter(self, _self, key, value, comparison):
        self.filters.append((key, value, comparison))

    def do_RequestLobbyList(self, _self):
        self.listed = [
            lobby for lobby, data in self.lobbies.items()
            if all(data.get(key) == value for key, value, _ in self.filters)
        ]
        self.filters = []
        return self._finish(st._CB_LOBBY_MATCH_LIST, st._LobbyMatchList(len(self.listed)))

    def do_GetLobbyByIndex(self, _self, index):
        return self.listed[index]

    def do_GetConfigValue(self, _self, key, _scope, _object, _kind, value, _size):
        if key not in self.config:
            return -1
        value._obj.value = self.config[key]
        return 1

    def do_GetRelayNetworkStatus(self, _self, _status):
        return 100

    def do_ReceiveMessagesOnConnection(self, _self, _connection, slots, limit):
        count = 0
        for data in self.inbox[:limit]:
            buffer = ctypes.create_string_buffer(data, len(data))
            message = st._Message(data=ctypes.addressof(buffer), size=len(data))
            self.keep += [buffer, message]
            slots[count] = ctypes.addressof(message)
            count += 1
        self.inbox = self.inbox[limit:]
        return count

    def do_Release(self, _pointer):
        self.released += 1


@pytest.fixture
def steam():
    fake = FakeSteam()
    with st.SteamSession(fake) as session:
        yield SimpleNamespace(fake=fake, session=session)


@pytest.mark.parametrize(("fake", "code"), [
    (FakeSteam(init_result=1), "init_failed"),
    (FakeSteam(init_result=2), "no_steam"),
    (FakeSteam(init_result=3), "old_steam"),
    (FakeSteam(subscribed=False), "no_licence"),
    (FakeSteam(online=False), "offline"),
])
def test_unusable_steam_is_explained(fake, code):
    with pytest.raises(st.SteamUnavailable) as caught:
        st.SteamSession(fake).open()
    assert caught.value.code == code
    assert "technical detail" not in str(caught.value)
    # Only a login that succeeded is logged out again.
    assert ("Shutdown" in fake.log) == (fake.init_result == 0)


def test_dll_without_a_needed_function():
    fake = FakeSteam()
    del fake.SteamAPI_ISteamMatchmaking_CreateLobby
    with pytest.raises(st.SteamUnavailable) as caught:
        st.SteamSession(fake).open()
    assert caught.value.code == "old_dll"
    assert "InitFlat" not in fake.log


def test_missing_game_and_missing_or_broken_dll(tmp_path, monkeypatch):
    monkeypatch.setattr(st, "find_game_root", lambda: None)
    with pytest.raises(st.SteamUnavailable) as caught:
        st.find_steam_dll()
    assert caught.value.code == "no_game"
    with pytest.raises(st.SteamUnavailable) as caught:
        st.find_steam_dll(tmp_path)
    assert caught.value.code == "no_dll"
    dll = tmp_path / "Engine" / "Plugins" / "Any" / st.STEAM_DLL_NAME
    dll.parent.mkdir(parents=True)
    dll.write_bytes(b"not a library")
    assert st.find_steam_dll(tmp_path) == dll
    with pytest.raises(st.SteamUnavailable) as caught:
        st.load_steam_dll(dll)
    assert caught.value.code == "bad_dll"


def test_app_id_is_set_only_during_login(monkeypatch):
    monkeypatch.delenv("SteamAppId", raising=False)
    monkeypatch.setenv("SteamGameId", "7")
    fake = FakeSteam()
    with st.SteamSession(fake):
        assert fake.app_id_at_init == "3331320"
        assert "SteamAppId" not in os.environ
        assert os.environ["SteamGameId"] == "7"
    assert fake.log.count("Shutdown") == 1


ROOM = {"name": "Zkušební", "players": "1", "max": "10"}


def answered(session, ask, *arguments):
    """What Steam says later to a question."""
    answers = []
    ask(*arguments, answers.append)
    assert answers == []
    session.pump()
    return answers[0] if answers else "nothing"


def test_room_is_created_found_and_left(steam):
    lobby = answered(steam.session, steam.session.create_room, ROOM)
    ((found, data),) = answered(steam.session, steam.session.list_rooms)
    assert found == lobby and data == dict.fromkeys(st.ROOM_KEYS, "") | ROOM
    steam.session.update_room(lobby, ROOM | {"players": "2"})
    assert steam.session.read_room(lobby)["players"] == "2"
    steam.session.leave_room(lobby)
    assert answered(steam.session, steam.session.list_rooms) == []


def test_rooms_of_the_games_authors_are_never_listed(steam):
    steam.fake.lobbies[1] = {b"name": b"Official", b"players": b"1", b"max": b"4"}
    assert answered(steam.session, steam.session.list_rooms) == []
    assert steam.session.read_room(1) is None


def test_failed_and_unanswered_room_requests(steam, monkeypatch):
    steam.fake.create_result = 2
    assert answered(steam.session, steam.session.create_room, ROOM) is None
    steam.fake.answers = False
    assert answered(steam.session, steam.session.list_rooms) == "nothing"
    later = st.time.monotonic() + 60
    monkeypatch.setattr(st, "time", SimpleNamespace(monotonic=lambda: later))
    answers = []
    steam.session.list_rooms(answers.append)
    steam.session.pump()
    later += 60
    steam.session.pump()
    assert answers == [None]


def test_connection_events_say_which_account_it_is(steam):
    change = st._ConnectionStatusChanged(connection=5)
    change.info.listen_socket = 9
    change.info.state = st.STATE_CONNECTING
    steam.fake.queue.append((st._CB_CONNECTION_STATUS, change))
    named = st._ConnectionStatusChanged(connection=6)
    named.info.remote = st.steam_identity(77)
    steam.fake.queue.append((st._CB_CONNECTION_STATUS, named))
    steam.session.pump()
    assert steam.session.connection_events == [(5, 9, st.STATE_CONNECTING, None), (6, 0, 0, 77)]
    assert steam.fake.log.count("ManualDispatch_FreeLastCallback") == 2


def test_direct_connections_have_to_be_off(steam):
    with pytest.raises(st.SteamCallError):
        steam.session.relay_only()  # this Steam does not know the setting
    steam.fake.config[st.CONFIG_ICE_ENABLE] = 2
    steam.fake.SteamAPI_ISteamNetworkingUtils_SetGlobalConfigValueInt32 = lambda *_: False
    with pytest.raises(st.SteamUnavailable) as caught:
        steam.session.relay_only()
    assert caught.value.code == "not_private"
    steam.fake.config[st.CONFIG_ICE_ENABLE] = 0
    steam.session.relay_only()


def test_messages_are_copied_and_released(steam):
    steam.fake.inbox = [b"one", b"", b"a\0b"]
    assert steam.session.receive(5) == [b"one", b"", b"a\0b"]
    assert steam.fake.released == 3


def test_limits_and_relay_status(steam):
    assert steam.session.config_int(st.CONFIG_SEND_RATE_MAX) == 262144
    with pytest.raises(st.SteamCallError):
        steam.session.config_int(12345)
    assert steam.session.relay_status()["state"] == "current"


def test_struct_sizes_match_the_steamworks_headers():
    sizes = {
        st._CallbackMsg: 24, st._ApiCallCompleted: 16, st._LobbyCreated: 16, st.Identity: 136,
        st.ConnectionInfo: 696, st._ConnectionStatusChanged: 712, st.RealTimeStatus: 120,
        st._RelayStatus: 272, st._Message: 216,
    }
    assert {kind.__name__: ctypes.sizeof(kind) for kind in sizes} == {k.__name__: v for k, v in sizes.items()}
