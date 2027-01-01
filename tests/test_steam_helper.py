"""The helper that is signed in to Steam, and the launcher's side of it. No Steam needed."""

from __future__ import annotations

import io
import sys
import time
from types import SimpleNamespace

import pytest

from bis_telemetry import steam_helper as sh, steam_link, steam_transport as st
from bis_telemetry.room_list import RULES, RoomAd
from bis_telemetry.steam_link import SteamLink

ME, OTHER = 50, 70


class Session:
    """The calls of SteamSession the helper makes."""

    def __init__(self) -> None:
        self.connection_events = []
        self.sent, self.closed, self.inbox = [], [], {}
        self.result, self.flags, self.next = 1, st.FLAG_RELAYED, 100
        self.rooms, self.asked = {}, []
        self.name = "Pepa"
        self.names, self.wanted = {}, []

    def pump(self):
        asked, self.asked = self.asked, []
        for answer in asked:
            answer()

    def connect(self, identity):
        self.next += 1
        return self.next

    def accept(self, _connection):
        return 1

    def close_connection(self, connection, linger=False):
        self.closed.append((connection, linger))

    def connection_info(self, _connection):
        return SimpleNamespace(flags=self.flags)

    def take(self, connection):
        return [(data, True) for data in self.inbox.pop(connection, [])]

    def send(self, connection, data, flags):
        if data[:1] == b"\x10":
            return 1  # between the helpers, see test_steam_renewal.py
        if self.result == 1:
            self.sent.append((connection, data, flags))
        return self.result

    def logged_on(self):
        return True

    def persona_name(self):
        return self.name

    def ask_name(self, account):
        self.wanted.append(account)

    def name_of(self, account):
        return self.names.get(account, "")

    def create_room(self, data, done):
        def answer():
            self.rooms[9] = dict(data)
            done(9)
        self.asked.append(answer)

    def update_room(self, lobby, data):
        self.rooms[lobby] = dict(data)

    def leave_room(self, lobby):
        del self.rooms[lobby]

    def list_rooms(self, done):
        self.asked.append(lambda: done(list(self.rooms.items())))


@pytest.fixture
def helper():
    made = sh.Helper(Session(), io.BytesIO(), io.BytesIO())
    made.me = ME
    made.names[ME] = "Pepa"
    return made


def told(helper):
    stream = io.BytesIO(helper.target.getvalue())
    helper.target.seek(0)
    helper.target.truncate()
    frames = []
    while (frame := sh.read_frame(stream)) is not None:
        frames.append(frame)
    return frames


def step(helper, *commands, events=()):
    for command in commands:
        helper.commands.put(command)
    helper.steam.connection_events = list(events)
    helper.step()
    return told(helper)


def connected(helper, number=5):
    step(helper, events=[(number, 1, st.STATE_CONNECTING, OTHER)])
    return step(helper, events=[(number, 1, st.STATE_CONNECTED, OTHER)])


def test_connection_and_messages(helper):
    assert connected(helper) == [{"event": "up", "peer": str(OTHER)}]
    helper.steam.inbox[5] = [b"one", b"two"]
    assert step(helper, (OTHER, b"moves", False), (OTHER, b"said", True)) == [(OTHER, b"one", True), (OTHER, b"two", True)]
    assert helper.steam.sent == [(5, b"moves", st.SEND_UNRELIABLE), (5, b"said", st.SEND_RELIABLE)]
    helper.steam.inbox[5] = [b"last words"]
    assert step(helper, events=[(5, 1, st.STATE_CLOSED_BY_PEER, OTHER)]) == [
        (OTHER, b"last words", True), {"event": "down", "peer": str(OTHER)}]


def test_names_come_from_steam(helper):
    assert connected(helper) == [{"event": "up", "peer": str(OTHER)}] and helper.steam.wanted == [OTHER]
    helper.steam.names[OTHER] = "Karel"  # Steam has found out
    helper.next_check = 0.0
    assert step(helper) == [{"event": "name", "peer": str(OTHER), "name": "Karel"}]
    helper.next_check = 0.0
    assert step(helper) == []
    helper.steam.name, helper.next_check = "Josef", 0.0
    assert step(helper) == [{"event": "name", "peer": str(ME), "name": "Josef"}]


def test_connection_that_shows_the_address_is_ended(helper):
    helper.steam.flags = 0
    assert connected(helper) == [{"event": "direct", "peer": str(OTHER)}, {"event": "down", "peer": str(OTHER)}]
    assert helper.links == {} and helper.steam.closed


def test_full_buffer_keeps_what_must_arrive(helper):
    connected(helper)
    helper.steam.result = sh._FULL
    step(helper, (OTHER, b"a", True), (OTHER, b"b", True), (OTHER, b"position", False))
    helper.steam.result = 1
    step(helper)
    assert [data for _, data, _ in helper.steam.sent] == [b"a", b"b"]
    helper.steam.result = sh._FULL
    frames = step(helper, *[(OTHER, bytes(500_000), True)] * 9)
    assert frames == [{"event": "down", "peer": str(OTHER)}]


@pytest.mark.parametrize(("me", "kept"), [(ME, 101), (90, 7)])
def test_both_call_each_other_at_once(helper, me, kept):
    helper.me = me
    step(helper, {"do": "connect", "peer": str(OTHER)})
    step(helper, events=[(7, 1, st.STATE_CONNECTING, OTHER)])
    assert helper.links[OTHER].connection == kept


@pytest.mark.parametrize("me", (10, 10**17 + 5))
def test_who_calls_again_after_their_program_ended_gets_through(helper, me):
    helper.me = me
    step(helper, {"do": "connect", "peer": str(OTHER)})
    ours = helper.links[OTHER].connection
    step(helper, events=[(ours, 0, st.STATE_CONNECTED, OTHER)])
    helper.links[OTHER].up_at -= 4.0
    assert step(helper, events=[(5, 1, st.STATE_CONNECTING, OTHER)]) == [], "told with the new connection, so nobody takes over meanwhile"
    assert ours in [connection for connection, _ in helper.steam.closed]
    assert step(helper, events=[(5, 1, st.STATE_CONNECTED, OTHER)]) == [
        {"event": "down", "peer": str(OTHER)}, {"event": "up", "peer": str(OTHER)}]


def test_nobody_without_an_account(helper):
    step(helper, events=[(5, 1, st.STATE_CONNECTING, None), (6, 1, st.STATE_CONNECTING, ME)])
    assert helper.links == {} and [number for number, _ in helper.steam.closed] == [5, 6]


def test_room_in_the_list_follows_the_newest_data(helper):
    step(helper, {"do": "advertise", "data": {"players": "1"}}, {"do": "advertise", "data": {"players": "2"}})
    assert step(helper) == [{"event": "ad", "id": 9}] and helper.steam.rooms == {9: {"players": "2", "owner": "Pepa"}}
    step(helper, {"do": "list"})
    assert step(helper) == [{"event": "rooms", "rooms": [[9, {"players": "2", "owner": "Pepa"}]]}]
    step(helper, {"do": "withdraw"})
    assert helper.steam.rooms == {}


def test_the_room_says_who_keeps_it_now_and_a_permanent_one_nobody(helper):
    step(helper, {"do": "advertise", "data": {"permanent": ""}})
    step(helper)
    helper.steam.name = "Karel"
    step(helper, {"do": "advertise", "data": {"permanent": ""}})
    assert helper.steam.rooms[9]["owner"] == "Karel"
    step(helper, {"do": "advertise", "data": {"permanent": "volno"}})
    assert helper.steam.rooms[9]["owner"] == ""
    step(helper, {"do": "withdraw"})
    assert helper.steam.rooms == {}


def test_room_closed_before_steam_has_made_it(helper):
    step(helper, {"do": "advertise", "data": {"players": "1"}}, {"do": "withdraw"})
    step(helper)
    assert helper.steam.rooms == {}


# The launcher's side, with another program instead of the helper

ECHO = """
import sys
from bis_telemetry.steam_helper import read_frame, write_data, write_json
source, target = sys.stdin.buffer, sys.stdout.buffer
write_json(target, {"event": "ready", "me": "50"}); target.flush()
while (frame := read_frame(source)) is not None:
    if isinstance(frame, tuple):
        write_data(target, *frame[:2], True)
    elif frame["do"] == "advertise":
        write_json(target, {"event": "rooms", "rooms": [[4, frame["data"]], [5, {"name": "nonsense"}]]})
    elif frame["do"] == "connect":
        write_json(target, {"event": "up", "peer": frame["peer"]})
        write_json(target, {"event": "name", "peer": frame["peer"], "name": "  Dlouhá " + "přezdívka " * 9})
        write_json(target, {"event": "name", "peer": frame["peer"], "name": "\u200b"})
    elif frame["do"] == "quit":
        break
    elif frame["do"] == "withdraw":
        sys.exit(3)
    target.flush()
"""


def events(link, count, seconds=10.0):
    found, end = [], time.monotonic() + seconds
    while len(found) < count and time.monotonic() < end:
        link.wait(0.05)
        found += link.poll()
    return found


def test_launcher_talks_to_the_helper():
    link = SteamLink([sys.executable, "-c", ECHO])
    try:
        assert events(link, 1) == [("ready", "steam:50")]
        ad = RoomAd("a" * 32, "Večer", 1, 5, "steam:50", rules=dict.fromkeys(RULES, True), ad_id=4)
        link.connect("steam:70")
        link.send("steam:70", bytes(range(256)) * 1000, True)
        link.advertise(ad)
        assert events(link, 5) == [("up", "steam:70"), ("name", "steam:70", "Dlouhá přezdívka přezdív…"), ("name", "steam:70", "neznámý"), ("data", "steam:70", bytes(range(256)) * 1000), ("rooms", [ad])]
    finally:
        link.stop()
    assert not link.running and link.poll() == []


ENDED = "Spojení se Steamem skončilo. Zkontroluj, že Steam běží, a zkus to znovu."


@pytest.fixture
def log(monkeypatch, tmp_path):
    monkeypatch.setenv("BIS_TELEMETRY_HOME", str(tmp_path))
    monkeypatch.setenv("BIS_STEAM_LOG", "1")
    monkeypatch.setattr(steam_link, "PAUSES_S", (0.0, 0.05, 0.1))
    return steam_link.helper_log()


def test_helper_that_ends_by_itself_starts_again(log):
    link = SteamLink([sys.executable, "-c", ECHO])
    assert events(link, 1) == [("ready", "steam:50")]
    link.withdraw()
    assert events(link, 2) == [("restarting",), ("ready", "steam:50")]
    link.connect("steam:70")
    assert events(link, 3)[0] == ("up", "steam:70"), "the new one works"
    link._process.kill()
    assert events(link, 2) == [("restarting",), ("ready", "steam:50")], "every time, for the connections are gone"
    link.stop()
    assert not link.running and events(link, 1, 0.5) == []
    lines = log.read_text(encoding="utf-8").splitlines()
    assert len(lines) == 2 and "without a word, exit code 3; starts again: 1" in lines[0] and "starts again: 2" in lines[1]


def test_a_player_gets_no_file_about_it(log, monkeypatch):
    monkeypatch.delenv("BIS_STEAM_LOG")
    link = SteamLink([sys.executable, "-c", ECHO])
    link.withdraw()
    assert events(link, 3) == [("ready", "steam:50"), ("restarting",), ("ready", "steam:50")]
    link.stop()
    assert not log.exists()


FAILS = """
import sys
from pathlib import Path
from bis_telemetry.steam_helper import read_frame, write_json
here = Path(sys.argv[1])
number = int(here.read_text()) if here.exists() else 0
here.write_text(str(number + 1))
if number:
    write_json(sys.stdout.buffer, {"event": "failed", "code": "no_steam", "text": "Steam neběží."})
else:
    write_json(sys.stdout.buffer, {"event": "ready", "me": "50"})
sys.stdout.buffer.flush()
"""


def test_without_steam_it_gives_up_and_says_why(log, tmp_path):
    link = SteamLink([sys.executable, "-c", FAILS, str(tmp_path / "starts")])
    assert events(link, 3) == [("ready", "steam:50"), ("restarting",), ("failed", "Steam neběží.")]
    assert events(link, 1, 0.5) == [] and (tmp_path / "starts").read_text() == "4", "the first one and three more"
    assert log.read_text(encoding="utf-8").splitlines()[-1].endswith("Steam no_steam, exit code 0; starts again: no")
    link.stop()


def test_helper_that_never_signed_in_is_not_started_again(log, tmp_path):
    (tmp_path / "starts").write_text("1")
    link = SteamLink([sys.executable, "-c", FAILS, str(tmp_path / "starts")])
    assert events(link, 1) == [("failed", "Steam neběží.")] and events(link, 1, 0.5) == []
    assert (tmp_path / "starts").read_text() == "2" and not log.exists()
    link.stop()


def test_the_player_ends_it_while_it_waits_to_start_again(log, monkeypatch):
    monkeypatch.setattr(steam_link, "PAUSES_S", (30.0,))
    link = SteamLink([sys.executable, "-c", ECHO])
    link.withdraw()
    assert events(link, 2) == [("ready", "steam:50"), ("restarting",)]
    began = time.monotonic()
    link.stop()
    link._reader.join(5.0)
    assert not link._reader.is_alive() and time.monotonic() - began < 5 and link.poll() == []


def test_the_reason_names_nobody_and_the_file_stays_small(log, monkeypatch, capfdbinary):
    class Steam:
        def __enter__(self):
            raise OSError("access violation, Karel, steam:1234567, heslo")

        def __exit__(self, *_):
            pass

    target = io.BytesIO()
    monkeypatch.setattr(sh.st, "SteamSession", Steam)
    monkeypatch.setattr(sh.sys, "stdin", SimpleNamespace(buffer=io.BytesIO()))
    monkeypatch.setattr(sh.sys, "stdout", SimpleNamespace(buffer=target))
    monkeypatch.setattr(sh.os, "dup2", lambda *_: None)
    assert sh.main() == 1
    target.seek(0)
    why = sh.read_frame(target)
    assert why["event"] == "broken" and why["why"].startswith("OSError ") and "steam_helper.py:" in why["why"]
    assert not any(secret in why["why"] for secret in ("Karel", "1234567", "heslo"))
    for number in range(150):
        steam_link._note(f"{number} " + "x" * 1000)
    lines = log.read_text(encoding="utf-8").splitlines()
    assert len(lines) == steam_link.LOG_LINES and " 149 " in lines[-1] and log.stat().st_size < 40_000


ORPHAN = """
import subprocess, sys, time
from bis_telemetry import steam_helper as sh
class Steam:
    connection_events = []
    def __enter__(self): return self
    def __exit__(self, *_): pass
    def own_identity(self): return sh.st.steam_identity(50)
    def __getattr__(self, name): return lambda *a, **k: None
    def logged_on(self): return True
sh.Helper(Steam(), sys.stdin.buffer, sys.stdout.buffer).run()
"""


def test_helper_ends_with_the_launcher():
    link = SteamLink([sys.executable, "-c", ORPHAN])
    assert events(link, 1) == [("ready", "steam:50")]
    # What Windows does when the launcher is killed: its end of the pipe closes.
    link._process.stdin.close()
    assert link._process.wait(5.0) == 0
