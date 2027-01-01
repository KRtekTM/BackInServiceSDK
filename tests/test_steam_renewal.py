"""One direction of a Steam connection goes dead and the players do not notice: helpers and rooms over a fake Steam."""

from __future__ import annotations

import io
import json
from types import SimpleNamespace

import pytest
from fake_steam import Clock, state

from bis_telemetry import mp, peer_room, steam_helper as sh, steam_transport as st
from bis_telemetry.peer_room import PeerRoom, RoomPlan, member_id
from bis_telemetry.room_list import RULES, RoomAd

DELAY_S, CALL_S, TIMEOUT_S = 0.05, 1.5, 10.0


class Steam:
    """Connections as Steam makes them: each has two ends, and each direction can go dead on its own."""

    def __init__(self) -> None:
        self.clock = Clock()
        self.ends: dict[int, End] = {}
        self.sessions: dict[int, Session] = {}
        self.dead: set[tuple[int, int]] = set()  # (from, to): so it is on every connection made until now
        self.broken: set[tuple[int, int]] = set()  # also on new ones
        self.calls: list[tuple[int, int, int]] = []  # who, whom, port

    def kill(self, sender: int, receiver: int) -> None:
        """One direction dies on the connections that are there; a new one works."""
        for end in self.ends.values():
            if (end.owner, end.peer) == (sender, receiver):
                end.dead = True


class End:
    def __init__(self, owner: int, peer: int, state: int, now: float, listen: int = 0) -> None:
        self.owner, self.peer, self.state, self.listen = owner, peer, state, listen
        self.other = 0
        self.heard = now
        self.dead = False  # what it sends gets lost
        self.lost = False  # something that had to arrive has not, so nothing after it does
        self.inbox: list[tuple[float, bytes, bool]] = []


class Session:
    def __init__(self, steam: Steam, me: int) -> None:
        self.steam, self.me = steam, me
        self.connection_events: list[tuple[int, int, int, int]] = []
        self.later: list[tuple[float, tuple[int, int, int, int]]] = []
        steam.sessions[me] = self

    def _tell(self, number: int, state: int, delay: float) -> None:
        end = self.steam.ends[number]
        self.later.append((self.steam.clock.now + delay, (number, end.listen, state, end.peer)))

    def _through(self, end: End) -> bool:
        return not end.dead and (end.owner, end.peer) not in self.steam.broken

    def pump(self) -> None:
        now = self.steam.clock.now
        for number, end in list(self.steam.ends.items()):
            other = self.steam.ends.get(end.other)
            if end.owner != self.me or end.state != st.STATE_CONNECTED:
                continue
            if other is not None and self._through(other):
                end.heard = now  # Steam itself answers all the time
            elif now - end.heard >= TIMEOUT_S:
                end.state = st.STATE_PROBLEM_LOCALLY
                self._tell(number, end.state, 0.0)
        ready = [event for at, event in self.later if at <= now]
        self.later = [item for item in self.later if item[0] > now]
        for event in ready:
            if event[0] in self.steam.ends:
                if event[2] == st.STATE_CONNECTED:
                    self.steam.ends[event[0]].state, self.steam.ends[event[0]].heard = st.STATE_CONNECTED, now
                self.connection_events.append(event)

    def connect(self, identity, port=0) -> int:
        peer, now, ends = st.steam_id_of(identity), self.steam.clock.now, self.steam.ends
        self.steam.calls.append((self.me, peer, port))
        number = max(ends, default=0) + 1
        ends[number] = End(self.me, peer, st.STATE_CONNECTING, now)
        there = self.steam.sessions.get(peer)
        if there is None or {(self.me, peer), (peer, self.me)} & self.steam.broken:
            self._tell(number, st.STATE_PROBLEM_LOCALLY, TIMEOUT_S)
            return number
        ends[number + 1] = End(peer, self.me, st.STATE_CONNECTING, now, 100 + port)
        ends[number].other, ends[number + 1].other = number + 1, number
        there._tell(number + 1, st.STATE_CONNECTING, CALL_S / 2)
        return number

    def accept(self, number: int) -> int:
        end = self.steam.ends[number]
        self._tell(number, st.STATE_CONNECTED, CALL_S / 2)
        self.steam.sessions[end.peer]._tell(end.other, st.STATE_CONNECTED, CALL_S / 2 + DELAY_S)
        return 1

    def close_connection(self, number: int, linger=False) -> None:
        end = self.steam.ends.pop(number, None)
        other = end and self.steam.ends.get(end.other)
        if other and self._through(end):
            other.state = st.STATE_CLOSED_BY_PEER
            self.steam.sessions[end.peer]._tell(end.other, other.state, DELAY_S)

    def connection_info(self, _number: int):
        return SimpleNamespace(flags=st.FLAG_RELAYED, end_reason=4001, pop_relay=1, pop_remote=2)

    def take(self, number: int):
        end, now = self.steam.ends.get(number), self.steam.clock.now
        if end is None:
            return []
        ready = [(data, reliable) for at, data, reliable in end.inbox if at <= now]
        end.inbox = [item for item in end.inbox if item[0] > now]
        return ready

    def send(self, number: int, data: bytes, flags: int) -> int:
        end = self.steam.ends.get(number)
        if end is None or end.state != st.STATE_CONNECTED:
            return 3
        reliable, other = flags == st.SEND_RELIABLE, self.steam.ends.get(end.other)
        through = other is not None and self._through(end)
        end.lost |= reliable and not through
        if through and not (reliable and end.lost):
            other.inbox.append((self.steam.clock.now + DELAY_S, data, reliable))
        return 1

    def logged_on(self) -> bool:
        return True

    def persona_name(self) -> str:
        return f"Hráč {self.me}"

    name_of = lambda self, account: f"Hráč {account}"
    ask_name = leave_room = lambda self, *_: None


class Port:
    """What ``SteamLink`` does, with the helper in the same process."""

    knows_names = False

    def __init__(self, steam: Steam, me: int) -> None:
        self.steam, self.me = steam, me
        self.log: list[dict] = []
        self.ready = False
        self.begin()

    def begin(self) -> None:
        self.helper = sh.Helper(Session(self.steam, self.me), io.BytesIO(), io.BytesIO())
        self.helper.me, self.helper.renewals = self.me, 100 + sh.RENEW_PORT

    def poll(self):
        if not self.ready:
            self.ready = True
            return [("ready", f"steam:{self.me}")]
        self.helper.step()
        self.helper.target.seek(0)
        events = []
        while (frame := sh.read_frame(self.helper.target)) is not None:
            if isinstance(frame, tuple):
                events.append(("data", f"steam:{frame[0]}", frame[1]))
            else:
                self.log.append(frame)
                if frame["event"] in ("up", "down"):
                    events.append((frame["event"], "steam:" + frame["peer"]))
        self.helper.target = io.BytesIO()
        return events

    def told(self, kind: str) -> list[dict]:
        return [frame for frame in self.log if frame["event"] == kind]

    def connect(self, peer): self.helper.commands.put({"do": "connect", "peer": peer[6:]})
    def close(self, peer): self.helper.commands.put({"do": "close", "peer": peer[6:]})
    def send(self, peer, data, reliable): self.helper.commands.put((int(peer[6:]), data, reliable))
    def advertise(self, _ad): pass
    def withdraw(self): pass
    def list(self): pass
    def stop(self): pass


class Player:
    def __init__(self, steam: Steam, me: int) -> None:
        self.steam, self.me, self.id = steam, f"steam:{me}", member_id(f"steam:{me}")
        self.port = Port(steam, me)
        self.room = PeerRoom(self.port, f"Hráč {me}", clock=steam.clock.monotonic)

    def step(self) -> None:
        if self.room.client is not None:
            self.room.client.publish(state((0.0, 0.0), self.steam.clock.now))
        self.room.step()


@pytest.fixture
def steam(monkeypatch):
    made = Steam()
    fake = SimpleNamespace(time=made.clock.time, monotonic=made.clock.monotonic, sleep=lambda _s: None)
    for module in (mp, peer_room, sh):
        monkeypatch.setattr(module, "time", fake)
    return made


def run(steam, players, seconds, each=lambda: None) -> None:
    for _ in range(round(seconds / 0.05)):
        steam.clock.now += 0.05
        for player in players:
            player.step()
        each()


def together(steam, founder=50, guest=70):
    a, b = Player(steam, founder), Player(steam, guest)
    run(steam, (a, b), 0.2)
    a.room.enter([], plan=RoomPlan("Test", dict.fromkeys(RULES, True)))
    run(steam, (a, b), 1)
    b.room.enter([RoomAd(a.room.core.room_id, "Test", 1, 35, a.me, rules=dict.fromkeys(RULES, True), ad_id=1)])
    run(steam, (a, b), 8)
    assert b.room.status == "inside" and len(a.room.client.members) == 2
    return a, b



# The one who is not heard: the founder, who runs the room, or the guest; the lower number or the higher.
@pytest.mark.parametrize("accounts", [(50, 70), (70, 50)])
@pytest.mark.parametrize("mute", ["founder", "guest", "both"])
def test_one_direction_dies_and_nobody_in_the_room_notices(steam, accounts, mute):
    a, b = together(steam, *accounts)
    for sender, receiver in {"founder": [(a, b)], "guest": [(b, a)], "both": [(a, b), (b, a)]}[mute]:
        steam.kill(sender.port.me, receiver.port.me)
    longest = {a: 0.0, b: 0.0}

    def look():
        assert a.room.core is not None and b.room.core is None and b.room.admin == a.me, "the role does not move"
        assert b.id in a.room.client.members and a.id in b.room.client.members
        for player, other in ((a, b), (b, a)):
            longest[player] = max(longest[player], steam.clock.now - player.room._links[other.me].heard)
            assert other.id in player.room.client._standing and not player.room.client._vanished_trains, "the train stays"

    run(steam, (a, b), 40, look)
    assert max(longest.values()) < 7.5, "well within the ten seconds of Ondřej's rule"
    assert not a.port.told("down") and not b.port.told("down")
    assert len(steam.calls) - 1 == len([call for call in steam.calls if call[2] == sh.RENEW_PORT]) <= 2
    assert len(steam.ends) == 2, "the old connection is closed on both sides"


@pytest.mark.parametrize("mute", [(50, 70), (70, 50)])
def test_what_must_arrive_arrives_once_and_in_order(steam, mute):
    helpers = {me: Port(steam, me) for me in (50, 70)}
    got = {50: [], 70: []}
    number = 0

    def turn(seconds, speak=True):
        nonlocal number
        for _ in range(round(seconds / 0.05)):
            steam.clock.now += 0.05
            for me, port in helpers.items():
                got[me] += [event[2] for event in port.poll() if event[0] == "data"]
                if speak:
                    port.send(f"steam:{120 - me}", json.dumps([me, number]).encode(), True)
            number += speak

    turn(0.1, False)
    helpers[50].connect("steam:70")
    turn(3, False)
    turn(5)
    steam.kill(*mute)
    turn(20)
    steam.kill(*mute[::-1])
    turn(20)
    turn(2, False)
    for me in (50, 70):
        assert got[me] == [json.dumps([120 - me, index]).encode() for index in range(number)]
    assert [len(port.told("renewed")) for port in helpers.values()] == [2, 2]


@pytest.mark.parametrize("mute", [(50, 70), (70, 50)])
def test_silent_for_ten_seconds_is_still_disconnected(steam, mute):
    a, b = together(steam)
    steam.broken.add(mute)
    began = steam.clock.now
    run(steam, (a, b), 9)
    assert not a.port.told("down") and not b.port.told("down") and b.room.admin == a.me
    run(steam, (a, b), 2)
    assert (a if mute[0] == 70 else b).port.told("down")
    assert len([call for call in steam.calls if call[2] == sh.RENEW_PORT]) == 1, f"no loop, {steam.clock.now - began}"


def test_a_bad_network_does_not_make_connections_in_a_loop(steam):
    a, b = together(steam)

    def bad():  # silent for 5 s out of every 6
        (steam.broken.add if steam.clock.now % 6 < 5 else steam.broken.discard)((50, 70))

    run(steam, (a, b), 120, bad)
    assert len([call for call in steam.calls if call[2] == sh.RENEW_PORT]) <= 120 / sh.RENEW_AGAIN_S + 1
    assert a.room.core is not None and b.room.admin == a.me and not b.port.told("down")


def test_who_leaves_while_the_connection_is_renewed_is_gone(steam):
    a, b = together(steam)
    steam.kill(50, 70)
    run(steam, (a, b), 4.6)
    assert b.port.helper.links[50].next is not None
    b.room.leave()
    run(steam, (a, b), 3)
    assert b.id not in a.room.client.members and not a.port.helper.links and len(steam.ends) == 0


def test_a_new_program_is_no_renewal(steam):
    a, b = together(steam)
    run(steam, (a, b), 5)
    b.port.begin()  # its helper has ended and another one runs
    b.port.connect(a.me)
    run(steam, (a, b), 4)
    assert a.port.told("down"), "it knows nothing of the room, so it has to come in again"


def test_a_stranger_cannot_go_on_with_a_connection_that_is_not_there(steam):
    port = Port(steam, 50)
    other = Session(steam, 70)
    port.poll()
    other.connect(st.steam_identity(50), sh.RENEW_PORT)
    for _ in range(60):
        steam.clock.now += 0.05
        assert not [event for event in port.poll() if event[0] != "data"]
    assert port.helper.links == {} and len(steam.ends) == 1


def test_who_confirms_nothing_costs_no_memory(steam, monkeypatch):
    monkeypatch.setattr(sh, "MAX_BACKLOG", 1000)
    port, silent = Port(steam, 50), Session(steam, 70)
    port.poll()
    port.connect("steam:70")
    for _ in range(100):
        steam.clock.now += 0.05
        silent.pump()
        for number, _listen, what, _account in silent.connection_events:
            if what == st.STATE_CONNECTING:
                silent.accept(number)
        silent.connection_events = []
        port.poll()
        port.send("steam:70", bytes(100), True)
    assert port.helper.links[70].kept is None
