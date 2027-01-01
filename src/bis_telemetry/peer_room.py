"""A room without a server: the players' computers are connected to each other.

The administrator's computer keeps the rules of the room (``PeerCore``, the same
rules as on a relay): who may come in, time, signals, doors, chat. Trains,
characters and passengers go from every player straight to every other.

When the administrator leaves, the player who has been here the longest goes on
with what their computer knows about the room. The founder gets the room back
when they return.

``PeerRoom`` is one player's side of it. It knows nothing about Steam, only a
transport (see ``steam_link``) that carries messages and vouches for who sent
them. One thread calls ``step``; everything else may be called from any thread.
"""

from __future__ import annotations

import copy
import hashlib
import json
import math
import random
import secrets
import threading
import time
import zlib
from collections import deque
from collections.abc import Callable, Iterable
from dataclasses import dataclass, field
from typing import Any

from . import MP_SCHEMA
from .crowd_room import CrowdView, crowd as told_crowd
from .i18n import text
from .model import _as_str
from .mp import (
    MAX_WORLD_OBJECTS, MENU_WORLDS, MP_SEND_INTERVAL_S, MpClient, STOP_ASPECTS, RoomCore, encode_message, merge_peer_state, now_ms, player_record, world_events, world_values,
)
from .notices import DEFAULT_NOTICES
from .radio import BRNO as BRNO_CHANNEL
from .room_list import ROOM_PROTOCOL, RULES, RoomAd, better, copies, permanent_room
from .roomrules import (
    MAX_PLAYERS, BlockList, Visitor, answer_challenge, clean_line, clean_limit, clean_room_name, refusal_text,
)
from .routes import layout_of, signals_of
from .vanish import DEPARTURE, LEFT, LOST
from .wire import WIRE_VERSION, StatePacker

MOVE_S = MP_SEND_INTERVAL_S  # as often as over the relay; the game smooths the movement for this pace
MOVES_S = 600.0  # so many positions per second for everybody near together
CORE_S = 0.05
ALIVE_S = 1.0
SILENT_S = 10.0  # who says nothing for so long is disconnected; a shorter dropout does not split the room
JOIN_S = 15.0
ANSWER_S = 4.0
SEARCH_S = 40.0
CUT_S = 10.0  # searching for so long, the player is told that the connection is lost
ALONE_S = 15.0
RETURN_S = 15.0  # how long the others have to find the new administrator
DIAL_S = 4.0
STRANGER_S = 8.0
DEAD_S = 15.0
AD_S = 2.0
HEIRS = 3  # how many players know what a new administrator needs

MAX_MESSAGE = 1_000_000
PART = 200_000
MAX_CARS = 20
BYTES_S, BYTES_BURST = 300_000.0, 2_000_000.0
MESSAGES_S, MESSAGES_BURST = 80.0, 400.0
FLOOD_S = 60.0
BACK_S = 6.0
APART_S = 180.0  # after a dropout the other half of the room is looked for more often
ADOPT_S = 10.0  # so long the game of a new administrator may take over the signals of the room

TO_CORE, TO_CLIENT, TO_PLAYER = 0, 1, 2
_KIND, _PACKED, _MORE = 3, 4, 8

_ERRORS = (AttributeError, TypeError, ValueError, KeyError, IndexError, OverflowError)


def member_id(peer: str) -> str:
    """The public number of a player. It follows from the account, so nobody can take another's."""
    return "p" + hashlib.sha256(f"bis-player:{peer}".encode()).hexdigest()[:24]


# Messages ------------------------------------------------------------------------


def pack(kind: int, message: dict[str, Any] | bytes) -> list[bytes]:
    data = message if isinstance(message, bytes) else encode_message(message)
    data = data.rstrip(b"\n")
    if len(data) > 300:
        kind, data = kind | _PACKED, zlib.compress(data, 1)
    parts = [data[at:at + PART] for at in range(0, len(data), PART)] or [b""]
    return [bytes([kind | (_MORE if index < len(parts) else 0)]) + part for index, part in enumerate(parts, 1)]


def _no_constant(_name: str) -> None:
    raise ValueError("not a number")


def bounded(value: Any, depth: int = 8) -> bool:
    """Whether a stranger's message has a shape that cannot surprise the rest of the program."""
    if value is None or isinstance(value, bool):
        return True
    if isinstance(value, int):
        return abs(value) < 2**63
    if isinstance(value, float):
        return math.isfinite(value)
    if isinstance(value, str):
        return len(value) <= 4096
    if depth <= 0:
        return False
    if isinstance(value, list):
        return len(value) <= 4096 and all(bounded(item, depth - 1) for item in value)
    return isinstance(value, dict) and len(value) <= MAX_WORLD_OBJECTS and all(
        len(key) <= 128 and bounded(item, depth - 1) for key, item in value.items())


def unpack(kind: int, data: bytes) -> dict[str, Any] | None:
    if kind & _PACKED:
        unzip = zlib.decompressobj()
        try:
            data = unzip.decompress(data, MAX_MESSAGE)
        except zlib.error:
            return None
        if unzip.unconsumed_tail:
            return None
    try:
        message = json.loads(data, parse_constant=_no_constant)
    except (ValueError, RecursionError):
        return None
    return message if isinstance(message, dict) and bounded(message) else None


def clean_row(row: Any) -> dict[str, Any] | None:
    """The position of another player; the train and its cars have to be what the game expects."""
    if not isinstance(row, dict) or type(row.get("seq")) is not int or len(row) > 40:
        return None
    if not all(isinstance(row.get(key, {}), dict) for key in ("train", "player_avatar")):
        return None
    cars = row.get("consist", [])
    if not isinstance(cars, list) or len(cars) > MAX_CARS or not all(isinstance(car, dict) for car in cars):
        return None
    return row


def clean_world(world: Any) -> dict[str, Any] | None:
    if not isinstance(world, dict):
        return None
    result = {key: value for key in ("epoch", "sequence", "revision", "base_revision", "received_ms")
              if type(value := world.get(key)) is int}
    result |= {key: value[:128] for key in ("world_id", "player_id", "selected_host_id") if isinstance(value := world.get(key), str)}
    seconds = world.get("game_time_sec")
    requests, refusals = world.get("signal_requests"), world.get("signal_refusals")
    result |= {
        "schema": MP_SCHEMA, "type": "world_state", "world_id": result.get("world_id"),
        "game_time_sec": seconds if type(seconds) in (int, float) and 0 <= seconds < 86400 else None,
        "metro_open": world.get("metro_open") if type(world.get("metro_open")) is bool else None,
        "clock_behind": world.get("clock_behind") is True, "adopting": world.get("adopting") is True, "events": world_events(world.get("events")),
        "signals": world_values(world.get("signals"), int), "gates": world_values(world.get("gates"), bool),
        "gate_revisions": world_values(world.get("gate_revisions"), int),
        "signal_requests": {key: value for key, value in (requests if isinstance(requests, dict) else {}).items()
                            if isinstance(value, list) and len(value) in (2, 3) and all(type(item) is int for item in value)},
        "signal_refusals": {key: value for key, value in (refusals if isinstance(refusals, dict) else {}).items()
                            if isinstance(value, list) and len(value) == 2 and type(value[0]) is int and isinstance(value[1], str)},
    }
    return result


# The player's side ---------------------------------------------------------------


def known_name(vouched: dict[str, str] | None, peer: str, claimed: object) -> str:
    """The name of a player. What Steam says counts; a claim only where nobody vouches for names."""
    if vouched is None:
        return clean_line(claimed, 48) or text("rooms.player")
    return vouched.get(peer) or text("rooms.no_owner")


class PeerCrowdView(CrowdView):
    """The administrator says who is in the station; the people come from the players themselves."""

    def __init__(self) -> None:
        self._told: dict[str, dict[str, Any]] = {}
        self._members: set[str] = set()
        super().__init__()

    def clear(self) -> None:
        super().clear()
        self._told, self._members = {}, set()

    def show(self, message: dict[str, Any]) -> None:
        crowds = message.get("crowds")
        if isinstance(crowds, dict):
            self.station, self.host = str(message.get("station") or ""), _as_str(message.get("host"))
            self._members = set(crowds)
            self._choose()

    def told(self, player_id: str, value: Any) -> None:
        told = told_crowd(value, value.get("people") if isinstance(value, dict) else None)
        if told is not None:
            self._revision += 1
            self._told[player_id] = {**told, "revision": self._revision}
            self._choose()

    def forget(self, player_id: str) -> None:
        self._told.pop(player_id, None)
        self._members.discard(player_id)
        self._choose()

    def _choose(self) -> None:
        self._crowds = {key: told for key in self._members
                        if (told := self._told.get(key)) and self.station and told["station"] == self.station}

    @property
    def members(self) -> set[str]:
        return set(self._members)


class PeerClient(MpClient):
    """What a player knows about the room. ``PeerRoom`` feeds it instead of a socket."""

    def __init__(self, me: str, name: str, password: str = "", vouched: dict[str, str] | None = None) -> None:
        super().__init__("", 0, member_id(me), name, password=password)
        self.me = me
        self.password = password
        self.members: dict[str, str] = {}  # public number -> peer
        self.order: dict[str, int] = {}
        self.names: dict[str, str] = {}
        self.vouched = vouched  # peer -> the name from Steam, shared with the room
        self.founder = self.permanent = self.room_id = ""
        self._brno = False  # whether this player is there
        self.term, self.apart = 1, 0
        self._crowds: PeerCrowdView = PeerCrowdView()
        self._last: dict[str, dict[str, Any]] = {}  # of everybody inside, also of who is silent for a while

    @property
    def steam_name(self) -> str | None:
        return None if self.vouched is None else self.name

    def start(self) -> None:
        pass  # the room runs already

    def stop(self) -> None:
        pass  # leaving is up to the room

    def room_key(self) -> str:
        return self.room_id

    def publish(self, state: dict[str, Any]) -> None:
        self._brno = RoomCore._in_brno({"state": state})
        super().publish(state)

    def publish_radio(self, message: dict[str, Any]) -> None:
        """The administrator does not know who is where, so the channel is told with the message. And
        when it was said: a dropout can hold it back."""
        if "ask" not in message:
            message = {**message, "said_ms": round(time.monotonic() * 1000), **({"channel": BRNO_CHANNEL} if self._brno else {})}
        super().publish_radio(message)

    def take_messages(self) -> list[dict[str, Any]]:
        messages = []
        while (message := self._take_pending_world()) is not None:
            messages.append(message)
        return messages

    def tell(self, message: dict[str, Any]) -> None:
        """A message from the administrator, who is a stranger."""
        kind = message.get("type")
        if kind == "state" or kind == "states":
            return  # positions come from the players themselves
        if kind == "radio" and (message.get("channel") == BRNO_CHANNEL) != self._brno:
            return  # said on the other channel, and not to be found there later either
        if kind == "world_state":
            message = clean_world(message) or {}
        elif kind in ("welcome", "world_host"):
            message = {**message, "world": clean_world(message.get("world")), "peers": []}
        elif kind == "join":
            return  # the list of players comes right after it and says more
        try:
            self._handle(message)
        except _ERRORS:
            pass

    def moved(self, player_id: str, row: dict[str, Any]) -> None:
        try:
            self._handle({**row, "type": "state", "player_id": player_id, "name": self.names.get(player_id, "")})
        except _ERRORS:
            pass
        with self._lock:
            if state := self._peers.get(player_id):
                self._last[player_id] = state

    def stands(self, state: dict[str, Any]) -> None:
        """What this player tells the others of himself."""
        with self._lock:
            # Most of them carry only what moves, without the section the train is in.
            self._last[self.player_id] = merge_peer_state(self._last.get(self.player_id), state) or state

    def last_states(self) -> list[dict[str, Any]]:
        with self._lock:
            return [{**state, "player_id": player_id} for player_id, state in self._last.items() if player_id in self.members]

    def renamed(self, peer: str, name: str) -> None:
        player_id = member_id(peer)
        with self._lock:
            if peer == self.me:
                self.name = name
            if player_id in self.members:
                self.names[player_id] = name
                self._players[player_id] = {**self._players[player_id], "name": name}
                if player_id in self._peers:
                    self._peers[player_id] = {**self._peers[player_id], "name": name}

    def crowd_of(self, player_id: str, value: Any) -> None:
        with self._lock:
            self._crowds.told(player_id, value)

    def in_station(self) -> set[str]:
        with self._lock:
            return self._crowds.members

    def forget(self, player_id: str) -> None:
        """A new connection starts to count its messages from one."""
        with self._lock:
            self._peers.pop(player_id, None)
            self._last.pop(player_id, None)
            self._crowds.forget(player_id)

    def place_of(self, player_id: str) -> tuple[float, float, Any] | None:
        with self._lock:
            state = self._peers.get(player_id)
        return RoomCore._location(state) if state else None

    def _show_room_locked(self, welcome: dict[str, Any]) -> None:
        super()._show_room_locked(welcome)
        room = welcome["room"]
        self.founder, self.permanent = (_as_str(room.get(key)) or "" for key in ("founder", "permanent"))
        self.room_id = str(room["room_id"])
        self.term = room["term"] if type(room.get("term")) is int and 0 < room["term"] < 10**8 else 1
        self.apart = room["apart"] if type(room.get("apart")) is int and 0 <= room["apart"] < 10**5 else 0

    def _store_players_locked(self, players: list[Any]) -> None:
        self.members, self.order, self.names, self._players = {}, {}, {}, {}
        for item in players[:MAX_PLAYERS * 2]:
            peer, player_id = (item.get(key) for key in ("peer", "player_id")) if isinstance(item, dict) else (None, None)
            if not isinstance(peer, str) or player_id != member_id(peer):
                continue
            joined = item.get("joined")
            self.members[player_id] = peer
            self.order[player_id] = joined if type(joined) is int else 10**9
            self.names[player_id] = known_name(self.vouched, peer, item.get("name"))
            record = player_record(player_id=player_id, name=self.names[player_id], seen_ms=now_ms())
            if player_id == self.founder:
                record["host"] = True
            self._players[player_id] = record


# The administrator's side --------------------------------------------------------


class PeerCore(RoomCore):
    vouched: dict[str, str] | None = None

    """The rules of the room on the administrator's computer. A client is a peer."""

    def __init__(self, me: str, room_id: str, *, founder: str = "", permanent: str = "", term: int = 1, apart: int = 0,
                 **options: Any) -> None:
        super().__init__(**options)
        self.apart = apart  # how often the room has lost its administrator in a dropout, see room_list.better
        self.me, self.room_id, self.founder, self.permanent, self.term = me, room_id, founder, permanent, term
        self._order: dict[str, int] = {}
        # Players of the previous administrator who have not found this one yet.
        self._expected: dict[str, tuple[str, str]] = {}
        self._joined = 1000
        # The signals of the room until the game of the new administrator shows them, and until when at most.
        self._adopted: dict[str, int] = {}
        self._adopt_until: float | None = None
        # The players tell their places to each other and not to the core.
        self.places: Callable[[], list[dict[str, Any]]] = list

    def _player_states_locked(self) -> list[dict[str, Any]]:
        return self.places()

    @property
    def lock(self) -> threading.Lock:
        return self._lock

    def inherit(self, client: PeerClient, heir: dict[str, Any], gone: str | None, now: float,
                left: bool = False, heard: float | None = None) -> None:
        """Goes on with the room as the player's computer knows it."""
        with client._lock:
            world, graffiti, tv = client._world, client._graffiti, client._tv
            note, organ, hall = client._note, client._organ, client._hall
            routes = client._route_owners or {}
            vanished = dict(client._vanished_trains or {})
            standing = [{**state, "player_id": player_id} for player_id, state in client._last.items() if player_id in client.members]
            order, names, members, epoch = dict(client.order), dict(client.names), dict(client.members), client._world_epoch
        own = member_id(self.me)
        with self._lock:
            self._order = {**order, own: -1}
            self._joined = max([1000, *(number for number in order.values() if number < 10**8)])
            self._expected = {player_id: (peer, names[player_id]) for player_id, peer in members.items()
                              if player_id not in (own, gone)}
            self._rules.expect_kicked(heir.get("kicked"))
            self._wall.pieces = [{**piece, "player_id": piece.get("player_id") or ""} for piece in graffiti]
            self._tv = tv
            self._hall = copy.copy(hall)  # the client goes on with its own
            if gone and hall.dispatcher == gone:
                self._hall.heard = now if heard is None else heard  # his ten seconds run since then
            shown = (world or {}).get("signals") or {}
            still_open = {layout for key, state in shown.items() if state not in STOP_ASPECTS and (layout := layout_of(key))}
            told = heir.get("line_routes")
            said = list(told.items()) if isinstance(told, dict) else []
            for state in standing:
                traffic = (state.get("train") or {}).get("traffic")
                said.append((state["player_id"], traffic.get("claims") if isinstance(traffic, dict) else None))
            self._line_routes = {key: (layout, player_id) for player_id, claims in said for key, layout in signals_of(claims).items()}
            self._line_routes = {key: item for key, item in self._line_routes.items() if key in shown and shown[key] not in STOP_ASPECTS}
            still_open |= {layout for layout, _ in self._line_routes.values()}
            self._desk.inherit(routes, now, self._expected, still_open)
            self._trains.inherit(vanished, standing, names, now)
            if gone:
                self._trains.leave(gone, LEFT if left else LOST, now if heard is None else heard)
            self._note.state, self._organ.state = note, organ
            # Nobody turns the crank for a player who left with the room.
            if organ and organ["by"] not in (own, *self._expected):
                self._organ.leave(organ["by"], time.monotonic())
            self._world_epoch = epoch + 1
            if world and world.get("world_id"):
                gates = world.get("gates") or {}
                revision = max([int(world.get("revision") or 0), *world.get("gate_revisions", {}).values()]) + 1
                self._room_world_id = world["world_id"]
                self._room_gates = dict(gates)
                self._gate_revisions = dict(world.get("gate_revisions") or {})
                self._gate_sent_revisions = dict.fromkeys(gates, revision)
                self._world_revision = self._world_full_revision = revision
                if world.get("game_time_sec") is not None:
                    since = (now_ms() - world.get("clock_received_ms", now_ms())) / 1000
                    self._clock.report(world["game_time_sec"] + since, now, True)
                self._clock.new_admin(now, keep=True)
                # Who was in the room all the time shows its signals already.
                self._adopted, self._adopt_until = {} if gone else dict(world.get("signals") or {}), None
                self._world = {**{key: world.get(key) for key in ("world_id", "metro_open", "events", "signals")},
                               "schema": MP_SCHEMA, "type": "world_state", "player_id": own, "selected_host_id": own,
                               "epoch": self._world_epoch, "sequence": -1, "gates": dict(gates), "received_ms": now_ms(),
                               "gate_revisions": dict(self._gate_revisions), "revision": revision}

    def _signals_locked(self, signals: dict[str, int]) -> dict[str, int]:
        """A game that has just begun does not know the routes: it takes them over from the room first."""
        if not self._adopted or not signals:
            return self._adopted or signals
        now = time.monotonic()
        if self._adopt_until is None:
            self._adopt_until = now + ADOPT_S
        if now >= self._adopt_until or all(signals.get(key) == state for key, state in self._adopted.items()):
            self._adopted = {}
            return signals
        return {**signals, **self._adopted}

    def _world_now_locked(self) -> dict[str, Any] | None:
        world = super()._world_now_locked()
        return world and {**world, "adopting": bool(self._adopted)}

    def _said_in_brno(self, info: dict[str, Any], message: dict[str, Any]) -> bool:
        return message.get("channel") == BRNO_CHANNEL

    def _hears(self, info: dict[str, Any], brno: bool) -> bool:
        return True  # everybody chooses by where they are, see PeerClient.tell

    def heir(self) -> dict[str, Any]:
        """What only the administrator knows and the next one will need."""
        with self._lock:
            opened: dict[str, list[str]] = {}
            for key, (layout, player_id) in self._line_routes.items():
                opened.setdefault(player_id, []).append(f"{layout}@{key}")
            return {"schema": MP_SCHEMA, "type": "heir", "blocked": self._rules.blocks.dump(),
                    "kicked": self._rules.kicked(), "notices": sorted(self._board.enabled),
                    "line_routes": opened}

    def present(self) -> dict[str, str]:
        """Everybody inside, also those who are still looking for the new administrator."""
        with self._lock:
            return {**{player_id: peer for player_id, (peer, _) in self._expected.items()}, **self._inside_locked()}

    def _inside_locked(self) -> dict[str, str]:
        return {info["player_id"]: peer for peer, info in self._clients.items() if info["player_id"] and not info.get("refused")}

    def knows(self, peer: str) -> bool:
        with self._lock:
            return peer in self._clients

    def admitted(self, peer: str) -> bool:
        with self._lock:
            info = self._clients.get(peer)
            return info is not None and bool(info["player_id"]) and not info.get("refused")

    def open(self, peer: str) -> None:
        with self._lock:
            if peer not in self._clients:
                self._open_locked(peer, None)

    def drop(self, peer: str) -> None:
        self._drop_client(peer)

    def bye(self, peer: str, lost: bool) -> None:
        with self._lock:
            if peer in self._clients and not lost:
                self._clients[peer]["left"] = True
        self._drop_client(peer)

    def heard(self, peer: str) -> None:
        """Whatever comes from a computer shows that it is there, not only what is for the administrator."""
        with self._lock:
            if peer in self._clients:
                self._clients[peer]["seen"] = time.time()

    def rename(self, peer: str, name: Any) -> None:
        with self._lock:
            info = self._clients.get(peer)
            name = known_name(self.vouched, peer, name)
            if info and info["player_id"] and name != info["name"]:
                info["name"] = name
                self._broadcast_roster_locked()

    def missing(self, heard: dict[str, float]) -> None:
        """Who fell silent together with the old administrator is in the other half of the room."""
        with self._lock:
            for player_id, since in heard.items():
                self._trains.leave(player_id, LOST, since)

    def end_waiting(self) -> None:
        """Whoever has not come by now has left together with the old administrator."""
        with self._lock:
            late, self._expected = self._expected, {}
            for player_id in late:
                self._trains.leave(player_id, LOST, time.monotonic() - RETURN_S)
            for player_id, (_, name) in late.items():
                self._announce_locked(self._board.left(player_id, name))
                if self._organ.leave(player_id, time.monotonic()):
                    self._tell_organ_locked()
            if late:
                self._broadcast_roster_locked()

    def announce_change(self, left: str, name: str) -> None:
        with self._lock:
            if left:
                self._announce_locked(self._board.left("", left))
            self._announce_locked(self._board.new_admin(name))

    def tick(self, now: float) -> None:
        with self._lock:
            self._tick_locked(now)

    def outgoing(self) -> list[tuple[str, list[bytes], bool]]:
        """What to send to whom, and whether it is the last thing before the connection ends."""
        with self._lock:
            result = []
            for peer, info in self._clients.items():
                if info["outbound"] or info.get("refused") or info["closing"]:
                    result.append((peer, [frame["data"] for frame in info["outbound"]], bool(info.get("refused") or info["closing"])))
                    info["outbound"], info["outbound_bytes"] = [], 0
            return result

    # What differs from a relay

    def _info_locked(self) -> dict[str, Any]:
        return {**super()._info_locked(), "room_id": self.room_id, "founder": self.founder,
                "permanent": self.permanent, "term": self.term, "apart": self.apart}

    def _visitor(self, info: dict[str, Any], message: dict[str, Any]) -> Visitor:
        peer = next(peer for peer, other in self._clients.items() if other is info)
        player_id = member_id(peer)
        return Visitor(player_id, known_name(self.vouched, peer, message.get("name")), peer, player_id == self.founder)

    def welcome(self, peer: str) -> bool:
        """Whether the player is not kicked or blocked here."""
        with self._lock:
            return self._rules.welcome_back(Visitor(member_id(peer), "", peer, member_id(peer) == self.founder))

    def _source(self, client: Any, info: dict[str, Any]) -> str:
        return client

    def _admit_locked(self, client: Any, info: dict[str, Any], visitor: Visitor, message: dict[str, Any]) -> bool:
        if client == self.me or visitor.player_id in self._expected and self._rules.welcome_back(visitor):
            return True
        return super()._admit_locked(client, info, visitor, message)

    def _present_locked(self) -> set[str]:
        return super()._present_locked() | self._expected.keys()

    def _alone_locked(self) -> bool:
        return not self._expected and super()._alone_locked()

    def _connected_locked(self, player_id: str, exclude: Any = None) -> bool:
        return player_id in self._expected or super()._connected_locked(player_id, exclude)

    def _name_locked(self, name: str, player_id: str) -> str:
        """Two accounts may have the same nickname; everything goes by the account."""
        return name

    def _joined_locked(self, info: dict[str, Any]) -> None:
        if "joined" not in info and info["player_id"] in self._order:
            info["joined"] = self._order[info["player_id"]]
        super()._joined_locked(info)
        self._expected.pop(info["player_id"], None)

    def _act_locked(self, role: str | None, action: object, target: object) -> bool:
        return target != member_id(self.me) and super()._act_locked(role, action, target)

    def _roster_locked(self) -> list[dict[str, Any]]:
        inside = [(info["player_id"], peer, info["name"], info.get("joined", 0))
                  for peer, info in self._clients.items() if info["player_id"] and not info.get("refused")]
        coming = [(player_id, peer, name, self._order.get(player_id, 0)) for player_id, (peer, name) in self._expected.items()]
        return [{"player_id": player_id, "peer": peer, "name": name, "joined": joined}
                for player_id, peer, name, joined in inside + coming]

    def _handle_crowd_locked(self, info: dict[str, Any], message: dict[str, Any]) -> None:
        """Only who is in which station; the people themselves go between the players."""
        world_id, told = _as_str(message.get("world_id")), told_crowd(message.get("crowd"), [])
        if not info["player_id"] or told is None or not self.config()["shared_passengers"]:
            return
        if not world_id or world_id in MENU_WORLDS:
            told["station"] = ""
        came, left = self._crowds.update(info["player_id"], world_id or "", {"station": told["station"], "looks": [], "people": []})
        self._tell_station_locked(left | ({info["player_id"]} if left or came or not told["station"] else set()))
        if came:
            self._tell_station_locked(self._crowds.others(info["player_id"]))


# The room ------------------------------------------------------------------------


@dataclass(frozen=True)
class RoomPlan:
    """A room somebody wants to open."""

    name: str
    rules: dict[str, bool]
    password: str = ""
    max_players: int = MAX_PLAYERS
    permanent: str = ""
    room_id: str = ""
    notices: Collection[str] = DEFAULT_NOTICES

    @classmethod
    def for_permanent(cls, room_id: str) -> RoomPlan:
        room = permanent_room(room_id)
        assert room is not None
        return cls(room.name, dict(room.rules), "", room.max_players, room.id)


@dataclass
class _Link:
    """The connection with one player."""

    since: float
    heard: float
    parts: list[bytes] = field(default_factory=list)
    parts_kind: int = -1
    bytes_left: float = BYTES_BURST
    messages_left: float = MESSAGES_BURST
    counted: float = 0.0
    said: float = 0.0
    row_no: int = 0
    due: float = 0.0
    full_seq: int | None = None  # the newest complete state of the other player
    crowd: Any = None
    heir: Any = None


class PeerRoom:
    def __init__(self, transport: Any, name: str, *, blocks: BlockList | None = None,
                 clock: Callable[[], float] = time.monotonic, chance: random.Random | None = None) -> None:
        self.transport = transport
        self.name = name
        self.blocks = blocks if blocks is not None else BlockList()
        self._clock = clock
        self._chance = chance or random.Random()
        self._todo: deque[Callable[[], None]] = deque()
        self.me = ""
        # starting, list, joining, inside, failed
        self.status = "starting"
        self.error: str | None = None
        self.error_reason: str | None = None
        self.ads: list[RoomAd] | None = None
        self.client: PeerClient | None = None
        self.core: PeerCore | None = None
        self.online = True
        self.vouched: dict[str, str] | None = {} if getattr(transport, "knows_names", False) else None
        self._links: dict[str, _Link] = {}
        self._flooders: dict[str, float] = {}
        self._dialed: dict[str, float] = {}
        self._redial: set[str] = set()  # who was connected when this player's own connection to Steam ended
        self._redial_until = math.inf
        self._sound = self._clock()  # when this computer was last awake and on Steam
        self._reset()

    def _reset(self) -> None:
        self.client = self.core = None
        self.admin: str | None = None
        self._courted: str | None = None  # whom this player asks to be let in
        self._courted_room = ""
        self._court_until = math.inf
        self._hello_at = math.inf
        self._password = ""
        self._targets: deque[RoomAd] = deque()
        self._plan: RoomPlan | None = None
        self._lost: tuple[str, float] | None = None
        self._lost_heard = 0.0
        self._lost_left = False  # the administrator has said goodbye
        self._game_ended = False
        self._moved = False  # this player goes on in a room that has a new administrator
        self._appointed: str | None = None
        self._votes: dict[str, float] = {}
        self._dead: set[str] = set()
        self._heir: dict[str, Any] = {}
        self._moving = False
        self._took_over = math.inf
        self._news: tuple[str, str] | None = None
        self._founder_back: float | None = None
        self._ad: RoomAd | None = None
        self._ad_id = 0
        self._ad_at = 0.0
        self._look_at = math.inf
        self._apart_until = -math.inf
        self._back_until = -math.inf  # who has just come back moves to the others and not they here
        self._packer = StatePacker()
        self._at: tuple[float, float, Any] | None = None
        self._row_no = self._full_no = 0
        self._row: dict[str, Any] | None = None
        self._full: dict[str, Any] | None = None
        self._full_seq: int | None = None
        self._crowd: tuple[int, dict[str, Any]] | None = None
        self._place: tuple[Any, Any] | None = None  # what the administrator knows
        self._here: tuple[Any, Any] | None = None  # where the game of this player is
        self._said_name = ""
        self._next = dict.fromkeys(("move", "core", "ping", "links", "heirs"), 0.0)

    # For the menu and the launcher, from any thread

    def refresh(self) -> None:
        """Asks for the list of rooms; it appears in ``ads``."""
        self._todo.append(self.transport.list)

    def enter(self, ads: Iterable[RoomAd], password: str = "", plan: RoomPlan | None = None) -> None:
        """Joins the first of the copies that answers; without any it opens the room of ``plan``."""
        targets = [ad for ad in ads if ad.compatible]
        self.status, self.error, self.error_reason = "joining", None, None
        self._todo.append(lambda: self._enter(targets, password, plan))

    def leave(self) -> None:
        self._todo.append(self._go)

    def _go(self) -> None:
        """By the player's own choice, so the train goes as well."""
        if self.client is not None and self.status == "inside" and not self._game_ended:
            DEPARTURE.left(self.client.own_train)
        self._leave()

    def rename(self, name: str) -> None:
        if self.vouched is None:
            self.name = name

    def _named(self, peer: str, name: str) -> None:
        """Steam says what somebody is called, or that they have a new name."""
        if self.vouched is None:
            return
        self.vouched[peer] = name
        if peer == self.me:
            self.name = name
        if self.client is not None:
            self.client.renamed(peer, name)
        if self.core is not None:
            self.core.rename(peer, name)

    # The loop

    def step(self) -> None:
        now = self._clock()
        if self.online:
            if self.core is not None and now - self._sound >= SILENT_S:
                # It was this computer that dropped out: more than the others, who have only lost their administrator.
                self.core.apart += 2
                self._back_until = now + BACK_S
                self._fell_apart(now)
            self._sound = now
        for event in self.transport.poll():
            self._event(event, now)
        while self._todo and (self.me or self.status == "failed"):
            self._todo.popleft()()
        if self.status not in ("joining", "inside"):
            return
        self._court(now)
        if self.core is not None:
            self._keep_room(now)
        if self.client is not None and self.status == "inside":
            if self.admin is None:
                self._search(now)
            elif self.admin != self.me and not self._alive(self.admin, now):
                self._lose(now)
        if self.client is not None and self.status == "inside":
            self._speak(now)
            if now >= self._next["links"]:
                self._next["links"] = now + 0.5
                self._mind_links(now)
        self._flush_core()

    def _event(self, event: tuple[Any, ...], now: float) -> None:
        kind = event[0]
        if kind == "data":
            self._data(event[1], event[2], now)
        elif kind == "up":
            self._links[event[1]] = _Link(now, now, counted=now)
            self._redial.discard(event[1])
            if self.client is not None:
                self.client.forget(member_id(event[1]))
            if event[1] == self._courted:
                self._hello_at = now
        elif kind == "down":
            if event[1] == self.admin and self.core is None:
                self._lose(now)  # also when the next connection is here at once: they no longer know this player
            self._links.pop(event[1], None)
            if self.core is not None and self.core.knows(event[1]):
                self._fell_apart(now)
                self.core.drop(event[1])
            if event[1] == self._courted:
                self._hello_at = math.inf
        elif kind == "name":
            self._named(event[1], event[2])
        elif kind == "restarting":
            # Like a dropout: the same room is looked for as soon as Steam is back. Who was only on
            # the way in has to try again, or could open the room a second time.
            self.online = False
            self._redial |= self._links.keys()
            self._redial_until = math.inf
            for peer in list(self._links):
                self._event(("down", peer), now)
            self._dialed.clear()
            self._ad, self._ad_id, self._ad_at = None, 0, math.inf  # the list has to hear of it anew
            if self.status == "joining":
                self._fail(text("steam.ended"))
        elif kind == "ready":
            self.me, self.online, self._ad_at = event[1], True, now
            self._redial_until = now + SEARCH_S
            if self._lost is not None:
                self._lost = (self._lost[0], now)  # nobody could be called until now
            if self.vouched is not None:
                self.name = self.vouched.get(self.me) or text("rooms.no_owner")
            if self.status == "starting":
                self.status = "list"
        elif kind == "failed":
            self._reset()
            self._links.clear()
            self.error = event[1]
            self.status = "failed"
        elif kind == "online":
            self.online = event[1]
        elif kind == "ad":
            self._ad_id = event[1]
            if not event[1]:
                self._ad, self._ad_at = None, now + 5.0
        elif kind == "rooms" and event[1] is not None:
            self.ads = event[1]
            self._merge(event[1], now)

    # Messages

    def _send(self, peer: str, kind: int, message: dict[str, Any], reliable: bool = True) -> None:
        if peer in self._links:
            self._send_parts(peer, pack(kind, message), reliable)

    def _send_parts(self, peer: str, parts: list[bytes], reliable: bool) -> None:
        link = self._links.get(peer)
        if link is not None:
            link.said = self._clock()
            for part in parts:
                self.transport.send(peer, part, reliable)

    def _to_core(self, message: dict[str, Any]) -> None:
        if self.core is not None:
            self.core._take(self.me, message)
        elif self.admin:
            self._send(self.admin, TO_CORE, message)

    def _data(self, peer: str, data: bytes, now: float) -> None:
        link = self._links.get(peer)
        if link is None or not data:
            return
        link.heard = now
        if self.core is not None:
            self.core.heard(peer)
        passed, link.counted = now - link.counted, now
        link.bytes_left = min(BYTES_BURST, link.bytes_left + passed * BYTES_S) - len(data)
        link.messages_left = min(MESSAGES_BURST, link.messages_left + passed * MESSAGES_S) - 1
        if link.bytes_left < 0 or link.messages_left < 0:
            self._flooders[peer] = now + FLOOD_S
            self._cut(peer)
            return
        kind, body = data[0], data[1:]
        if kind & _MORE or link.parts:
            if link.parts and kind & ~_MORE != link.parts_kind:
                link.parts = []  # positions may come in between the parts, but those are never parted
                if kind & _MORE:
                    return
            else:
                link.parts_kind = kind & ~_MORE
                link.parts.append(body)
                if sum(map(len, link.parts)) > MAX_MESSAGE:
                    self._cut(peer)
                    return
                if kind & _MORE:
                    return
                body, link.parts = b"".join(link.parts), []
        message = unpack(kind, body)
        if message is None:
            return
        try:
            if kind & _KIND == TO_CORE:
                self._from_player(peer, message, now)
            elif kind & _KIND == TO_CLIENT:
                self._from_admin(peer, message, now)
            elif kind & _KIND == TO_PLAYER:
                self._from_peer(peer, link, message)
        except _ERRORS:
            pass  # a stranger's nonsense

    def _cut(self, peer: str) -> None:
        self.transport.close(peer)
        self._event(("down", peer), self._clock())

    def _from_player(self, peer: str, message: dict[str, Any], now: float) -> None:
        kind = message.get("type")
        if kind == "hello":
            self._hello(peer, message, now)
        elif self.core is not None and self.core.admitted(peer):
            if kind == "name":
                self.core.rename(peer, message.get("name"))
            elif kind == "bye":
                self.core.bye(peer, message.get("lost") is True)
            elif kind != "state":
                self.core._take(peer, message)

    def _hello(self, peer: str, message: dict[str, Any], now: float) -> None:
        reason = None
        if self._flooders.get(peer, 0.0) > now:
            reason = "too_many_tries"
        elif message.get("protocol") != ROOM_PROTOCOL:
            reason = "other_version"
        elif self.core is not None:
            if message.get("room") != self.core.room_id:
                reason = "gone"
            elif self._moving or message.get("runs") is True and now < self._back_until:
                reason = "moving"
        elif self.client is None or message.get("room") != self.client.room_id or member_id(peer) not in self.client.members:
            reason = "gone"
        if reason:
            self._send(peer, TO_CLIENT, {"type": "refused", "reason": reason})
        elif self.core is None:
            # They have lost the administrator, too. That is a vote for this player.
            self._votes[peer] = now
            self._send(peer, TO_CLIENT, {"type": "still"})
        else:
            self.core.open(peer)
            self.core._take(peer, {**message, "wire": WIRE_VERSION, "rooms": 1})

    def _from_admin(self, peer: str, message: dict[str, Any], now: float) -> None:
        kind, client = message.get("type"), self.client
        if client is None or peer not in (self.admin, self._courted, self.me):
            return
        if peer == self._courted and peer != self.admin:
            if kind == "challenge":
                proof = answer_challenge(client.password, message, client.player_id) if client.password else None
                if proof is None:
                    self._refused({"reason": "password_needed"}, now)
                else:
                    self._say_hello(peer, proof)
            elif kind == "refused":
                self._refused(message, now)
            elif kind == "still":
                self._hello_at, self._court_until = now + 0.5, now + ANSWER_S
            elif kind == "welcome":
                self._welcomed(peer, message, now)
        elif kind == "welcome" and peer == self.me:
            self._welcomed(peer, message, now)
        elif kind == "refused":
            DEPARTURE.left(client.own_train)  # sent away counts as leaving
            self._fail(refusal_text(message, client.name), message.get("reason"))
        elif kind == "successor":
            if isinstance(message.get("peer"), str) and isinstance(message.get("room"), str):
                self._follow(message["peer"], message["room"], now, message.get("left") is True)
        elif kind == "heir":
            self._heir = message
        elif kind != "welcome":
            client.tell(message)

    def _from_peer(self, peer: str, link: _Link, message: dict[str, Any]) -> None:
        player_id, client = member_id(peer), self.client
        if client is None or player_id not in client.members:
            return
        if "row" in message:
            row, base = clean_row(message["row"]), message.get("base")
            if row is None or base is not None and base != link.full_seq:
                return  # it says what differs from a state that has not come yet
            if base is None:
                link.full_seq = row["seq"]
            client.moved(player_id, row)
        elif "crowd" in message:
            client.crowd_of(player_id, message["crowd"])

    # Coming in

    def _enter(self, targets: list[RoomAd], password: str, plan: RoomPlan | None) -> None:
        if self.status == "failed":
            return
        self._go()
        self.status, self.error, self.error_reason = "joining", None, None
        self._targets, self._password, self._plan = deque(targets), password, plan
        self._next_target(self._clock())

    def _next_target(self, now: float) -> None:
        if self._targets:
            ad = self._targets.popleft()
            if ad.host == self.me:  # an old copy of the list
                self._next_target(now)
                return
            self.client = PeerClient(self.me, self.name, self._password, self.vouched)
            self._call(ad.host, ad.room_id, now, JOIN_S)
        elif self._plan is not None:
            self._open(self._plan, now)
        else:
            self._fail(text("rooms.no_connection"), "no_connection")

    def _call(self, peer: str, room_id: str, now: float, patience: float) -> None:
        """Asks a player to let this one into the room they run."""
        self._courted, self._courted_room, self._court_until = peer, room_id, now + patience
        self._hello_at = now
        if peer not in self._links:
            self._hello_at = math.inf
            self._dialed[peer] = now
            self.transport.connect(peer)

    def _say_hello(self, peer: str, proof: str | None = None) -> None:
        self._said_name = self.name
        self._send(peer, TO_CORE, {"type": "hello", "name": self.name, "room": self._courted_room, "protocol": ROOM_PROTOCOL,
                                   **({"moved": True} if self._moved or self._moving else {}),
                                   **({"runs": True} if self._moving else {}), **({"proof": proof} if proof else {})})

    def _court(self, now: float) -> None:
        if self._courted is None:
            return
        if now >= self._hello_at and self._courted in self._links:
            self._hello_at = math.inf
            self._say_hello(self._courted)
        elif now >= self._court_until:
            self._refused({"reason": "no_answer"}, now)

    def _refused(self, message: dict[str, Any], now: float) -> None:
        """The one this player asked does not let them in."""
        peer, reason = self._courted, message.get("reason")
        self._courted, self._hello_at, self._court_until = None, math.inf, math.inf
        if self._moving:
            self._moving = False
            if reason in ("kicked", "blocked"):
                self._fail(refusal_text(message, self.name), reason)
                return
            self._look_at = now + (self._chance.uniform(2, 4) if now < self._apart_until else self._chance.uniform(5, 15))
        elif self.status == "joining":
            if peer and self.core is None:
                self._cut(peer)
            if reason in ("no_answer", "gone", "moving", "full") and (self._targets or self._plan):
                if reason == "full" and not self._targets:
                    self._fail(refusal_text(message), reason)
                    return
                self._next_target(now)
            elif reason == "no_answer":
                self._fail(text("rooms.no_connection"), "no_connection")
            else:
                self._fail(refusal_text(message, self.name), reason)
        elif reason in ("no_answer", "gone", "moving"):
            if peer:
                self._dead.add(peer)
            if peer == self._appointed:
                self._appointed = None
        else:
            self._fail(refusal_text(message, self.name), reason)

    def _welcomed(self, peer: str, message: dict[str, Any], now: float) -> None:
        client, room = self.client, message.get("room")
        assert client is not None
        if not isinstance(room, dict) or not isinstance(room.get("room_id"), str) or not 0 < len(room["room_id"]) <= 64:
            return
        if self._moving and peer != self.me:
            # The other copy of this room took this player in: all the others follow.
            self._step_down(peer, self._courted_room, stay=False)
        self._moving = False
        self.admin, self.status = peer, "inside"
        self._courted, self._hello_at, self._court_until = None, math.inf, math.inf
        self._lost, self._appointed, self._dead, self._heir = None, None, set(), {}
        self._votes.clear()
        self._place, self._moved = None, False
        client.tell(message)
        client.connected, client.last_error = True, None

    # Running the room

    def _options(self, rules: dict[str, bool]) -> dict[str, bool]:
        return {rule: bool(rules.get(rule)) for rule in RULES}

    def _open(self, plan: RoomPlan, now: float) -> None:
        self.client = PeerClient(self.me, self.name, plan.password, self.vouched)
        self.core = PeerCore(
            self.me, plan.room_id or secrets.token_hex(16), founder="" if plan.permanent else member_id(self.me),
            permanent=plan.permanent, name=plan.name, password=plan.password, max_players=clean_limit(plan.max_players) or MAX_PLAYERS,
            blocks=BlockList() if plan.permanent else self.blocks, notices=plan.notices, **self._options(plan.rules),
        )
        self._start_core(now)

    def _start_core(self, now: float) -> None:
        assert self.core is not None and self.client is not None
        self.core.places = self.client.last_states
        self._ad, self._ad_id, self._ad_at, self._look_at = None, 0, now, now + self._chance.uniform(2, 4)
        self._founder_back = None
        self.core.vouched = self.vouched
        self.core.open(self.me)
        self.core._take(self.me, {"type": "hello", "name": self.name, "wire": WIRE_VERSION, "rooms": 1})
        self._said_name = self.name
        self._flush_core()

    def _take_over(self, now: float, gone: str | None) -> None:
        client, heir = self.client, self._heir
        assert client is not None
        room = client._room or {}
        own = client.founder == client.player_id
        blocks = self.blocks if own else BlockList()
        blocks.load(heir.get("blocked"))
        notices = heir.get("notices")
        config = client.server_config()
        self.core = PeerCore(
            self.me, client.room_id, founder=client.founder, permanent=client.permanent, term=client.term + 1,
            apart=client.apart + bool(gone and not self._lost_left),
            name=room.get("name") or "", password=client.password if room.get("password") else "",
            max_players=room.get("max_players"), blocks=blocks,
            notices=notices if isinstance(notices, list) else DEFAULT_NOTICES, **self._options(config),
        )
        gone_id = member_id(gone) if gone else None
        gone_name = client.names.get(gone_id or "", "")
        self.core.inherit(client, heir, gone_id, now, self._lost_left, self._lost_heard)
        if gone and not self._lost_left:
            links = ((peer, self._links.get(peer)) for peer in self.core.present().values() if peer != self.me)
            self.core.missing({member_id(peer): link.heard if link else self._lost_heard
                               for peer, link in links if not self._alive(peer, now)})
        self._courted, self._hello_at, self._court_until = None, math.inf, math.inf
        self._took_over = now
        self._start_core(now)
        if gone and not self._lost_left:
            self._fell_apart(now)
        self._news = (gone_name, client.names.get(client.player_id, self.name))

    def _flush_core(self) -> None:
        core = self.core
        if core is None:
            return
        packed: dict[int, list[bytes]] = {}  # the same message mostly goes to everybody
        outgoing = core.outgoing()
        for peer, frames, last in outgoing:
            for data in frames:
                if peer == self.me:
                    self._from_admin(self.me, json.loads(data), self._clock())
                    continue
                if id(data) not in packed:
                    packed[id(data)] = pack(TO_CLIENT, data)
                self._send_parts(peer, packed[id(data)], True)
            if last:
                core.drop(peer)
                if peer != self.me:
                    self._cut(peer)
                    self._fell_apart(self._clock())  # the message may have got lost
            if self.core is not core:
                return

    def _keep_room(self, now: float) -> None:
        core = self.core
        assert core is not None and self.client is not None
        if now >= self._next["core"]:
            self._next["core"] = now + CORE_S
            core.tick(now)
        if self._news is not None and now - self._took_over >= 2.0:
            # Now the others are here to hear it.
            core.announce_change(*self._news)
            self._news = None
        if now - self._took_over >= RETURN_S:
            self._took_over = math.inf
            core.end_waiting()
        if now >= self._next["heirs"]:
            self._next["heirs"] = now + 1.0
            self._tell_heirs(core, now)
        founder = self.client.members.get(self.client.founder)
        if founder and founder != self.me and core.admitted(founder) and self._alive(founder, now):
            self._founder_back = self._founder_back or now
            if now - self._founder_back >= 1.0 and not self._moving:
                self._step_down(founder, core.room_id, stay=True)
                return
        else:
            self._founder_back = None
        ad = RoomAd(core.room_id, core.room()["name"], min(len(core.present()), core.room()["max_players"] or MAX_PLAYERS),
                    core.room()["max_players"] or MAX_PLAYERS, self.me, core.room()["password"],
                    {rule: getattr(core, rule) for rule in RULES}, core.permanent, core.term,
                    here=self._here_now(core, now), apart=core.apart)
        if ad != self._ad and now >= self._ad_at:
            self._ad, self._ad_at = ad, now + AD_S
            self.transport.advertise(ad)
        if now >= self._look_at:
            self._look_at = now + (self._chance.uniform(4, 6) if now < self._apart_until else self._chance.uniform(45, 75))
            self.transport.list()

    def _here_now(self, core: PeerCore, now: float) -> int:
        return 1 + sum(peer != self.me and core.admitted(peer) and self._alive(peer, now) for peer in core.present().values())

    def _tell_heirs(self, core: PeerCore, now: float) -> None:
        heir = core.heir()
        known = {**heir, "kicked": sorted(heir["kicked"])}  # the seconds alone are no news
        for peer in self._in_order(now)[:HEIRS]:
            link = self._links[peer]
            if link.heir != known:
                link.heir = known
                self._send(peer, TO_CLIENT, heir)

    def _in_order(self, now: float) -> list[str]:
        """The other players who can be reached, the longest present first."""
        client = self.client
        assert client is not None
        return [client.members[player_id] for player_id in sorted(client.members, key=lambda key: (client.order[key], key))
                if client.members[player_id] != self.me and self._alive(client.members[player_id], now)]

    def _merge(self, ads: list[RoomAd], now: float) -> None:
        """Two players may have opened the same permanent room at once, or a room fell apart for a while."""
        core = self.core
        if core is None or self._moving or self._ad is None or not self._ad_id:
            return
        others = [ad for ad in copies(ads, core.room_id, core.permanent) if ad.host != self.me and ad.ad_id != self._ad_id]
        # Sent away during a dropout, somebody runs a copy without knowing it. Nobody moves there, they are told here.
        unwanted = [ad for ad in others if not core.welcome(ad.host)]
        others = [ad for ad in others if ad not in unwanted]
        core.term = max([core.term, *(ad.term + 1 for ad in unwanted if ad.term < 10**6)])
        core.apart = min([core.apart, *(ad.apart for ad in unwanted)])
        mine = RoomAd(**{**vars(self._ad), "players": len(core.present()), "ad_id": self._ad_id,
                         "here": self._here_now(core, now), "apart": core.apart})
        if others and better(others[0], mine):
            self._moving = True
            self._call(others[0].host, others[0].room_id, now, JOIN_S)

    def _fell_apart(self, now: float) -> None:
        """Somebody went silent: they may run the same room on their own now."""
        self._apart_until = now + APART_S
        self._look_at = min(self._look_at, now + self._chance.uniform(2, 4))

    def _step_down(self, successor: str, room_id: str, stay: bool, left: bool = False) -> None:
        """Somebody else runs the room from now on."""
        core = self.core
        assert core is not None and self.client is not None
        self._flush_core()
        self._send(successor, TO_CLIENT, core.heir())
        message = {"type": "successor", "peer": successor, "room": room_id, "left": left}
        for peer in sorted(core.present().values(), key=lambda peer: peer != successor):
            if peer != self.me:
                self._send(peer, TO_CLIENT, message)
        self.transport.withdraw()
        self.core = None
        self._ad, self._ad_id, self._took_over, self._look_at, self._news = None, 0, math.inf, math.inf, None
        if stay:
            self._follow(successor, room_id, self._clock())

    # Finding a new administrator

    def _alive(self, peer: str, now: float) -> bool:
        link = self._links.get(peer)
        return link is not None and now - link.heard < SILENT_S

    def _lose(self, now: float) -> None:
        assert self.admin is not None
        link = self._links.get(self.admin)
        self._lost_heard, self._lost_left = link.heard if link else now, False
        self._lost, self.admin = (self.admin, now), None
        self._dead = set()

    def _follow(self, successor: str, room_id: str, now: float, left: bool = False) -> None:
        """The administrator said who comes after them."""
        assert self.client is not None
        if self.admin is not None:
            self._lose(now)
        self._lost_left = left
        if successor == self.me:
            if room_id == self.client.room_id:
                # A founder who has just returned takes the room from one who stays.
                stays = self.client.founder == self.client.player_id
                self._take_over(now, None if stays or self._lost is None else self._lost[0])
            return
        self._appointed, self._moved = successor, True
        self._call(successor, room_id, now, ANSWER_S if self._alive(successor, now) else JOIN_S)

    def _search(self, now: float) -> None:
        client = self.client
        assert client is not None and self._lost is not None
        old, since = self._lost
        own = old == self.me  # this player gave the room to somebody who then disappeared
        if now - since > SEARCH_S:
            self._fail(text("rooms.lost"), "lost")
            return
        if now - since > CUT_S:
            client.connected = False
        if self._appointed is not None:
            return  # ``_court`` tells when they do not answer
        if not own and self._alive(old, now) and old not in self._dead:
            if self._courted != old:
                self._call(old, client.room_id, now, ANSWER_S)  # the connection is back
            return
        if not own and self.online and old not in self._links and now - self._dialed.get(old, -math.inf) >= DIAL_S:
            self._dialed[old] = now
            self.transport.connect(old)
        others = [peer for peer in self._in_order(now) if peer != old and peer not in self._dead]
        first = next((peer for peer in others if (client.order[member_id(peer)], member_id(peer))
                      < (client.order.get(client.player_id, 0), client.player_id)), None)
        if first is not None:
            if self._courted != first:
                self._call(first, client.room_id, now, ANSWER_S)
            return
        self._courted, self._hello_at, self._court_until = None, math.inf, math.inf
        votes = sum(now - self._votes.get(peer, -math.inf) < 3.0 for peer in others)
        nobody = not others and len(client.members.keys() - {client.player_id, member_id(old)}) == 0
        if self.online and (others and votes + 1 > (len(others) + 1) / 2 and now - since > 1.0
                            or nobody and old not in self._redial and now - since > 2.0 or now - since > ALONE_S):
            self._take_over(now, None if own else old)

    # Leaving

    def _leave(self) -> None:
        now = self._clock()
        if self.core is not None and self.client is not None:
            heirs = [peer for peer in self._in_order(now) if self.core.admitted(peer)]
            if heirs:
                self._step_down(heirs[0], self.core.room_id, stay=False, left=not self._game_ended)
            else:
                self.transport.withdraw()
        elif self.admin:
            self._send(self.admin, TO_CORE, {"type": "bye", "lost": self._game_ended})
        for peer in list(self._links):
            self.transport.close(peer)
        self._links.clear()
        if self.client is not None:
            self.client.connected = False
        self._reset()
        self._redial.clear()  # nobody from the old room is called from another one
        if self.status != "failed":
            self.status = "list"

    def _fail(self, why: str, reason: object = None) -> None:
        # First the reason: others look at the status from their own threads.
        self.error, self.error_reason = why, _as_str(reason)
        self._leave()

    # What this player tells the others

    def _speak(self, now: float) -> None:
        client = self.client
        assert client is not None
        messages = client.take_messages() if self.admin else []
        for message in messages:
            if message["type"] == "crowd":
                self._tell_crowd(message)
            else:
                self._to_core(message)
        if not client.server_config()["shared_passengers"]:
            self._here = self._place = None  # the administrator forgets it as well
        elif self.admin and self._here != self._place:
            # Also to a new administrator: the game itself tells only what has changed.
            self._place = self._here
            self._to_core({"type": "crowd", "world_id": self._here[0], "crowd": {"station": self._here[1], "looks": []}})
        if self.admin and now >= self._next["ping"]:
            self._next["ping"] = now + 1.0
            client._room_time.asked(time.time() * 1000)
            self._to_core({"type": "ping"})
            if self.name != self._said_name:
                self._said_name = client.name = self.name
                self._to_core({"type": "name", "name": self.name})
                if self.core is not None:
                    self.core.rename(self.me, self.name)
        if now >= self._next["move"]:
            self._next["move"] = max(self._next["move"] + MOVE_S, now + MOVE_S / 3)
            self._move(client, now)

    def _tell_crowd(self, message: dict[str, Any]) -> None:
        told = message.get("crowd") or {}
        self._here = (message.get("world_id"), told.get("station"))
        number = self._crowd[0] + 1 if self._crowd else 1
        self._crowd = (number, {**told, "people": message.get("people") or []}) if self._here[1] else None

    def _move(self, client: PeerClient, now: float) -> None:
        state = client._take_pending_state()
        if state is not None:
            client.stands(state)
            row = self._packer.pack(state)
            row = {key: value for key, value in row.items() if key not in ("player_id", "name", "schema", "type")}
            self._row_no += 1
            if not state.get("dynamic"):
                self._full, self._full_no, self._full_seq = row, self._row_no, row["seq"]
            self._row = row
            self._at = RoomCore._location(state) or self._at
        here = {"at": self._at}
        together = client.in_station()
        intervals = {player_id: PeerCore._update_interval(here, {"at": client.place_of(player_id)}) for player_id in client.members}
        # In a crowd each of the near ones gets a little less, so that the upload stays small.
        near = sum(interval == 0 for interval in intervals.values()) / MOVES_S
        for player_id, peer in list(client.members.items()):
            link = self._links.get(peer)
            if peer == self.me or link is None:
                continue
            if self._full is not None and link.row_no != self._row_no and now >= link.due:
                if self._full_no > link.row_no:
                    self._send(peer, TO_PLAYER, {"row": self._full})
                if self._row_no > self._full_no:
                    self._send(peer, TO_PLAYER, {"row": self._row, "base": self._full_seq}, False)
                link.row_no = self._row_no
                # A little less than the batches take, so that none is skipped by a hair.
                link.due = now + (intervals[player_id] or (near if near > MOVE_S else 0)) * 0.9
            if self._crowd is not None and player_id in together and link.crowd != self._crowd[0]:
                link.crowd = self._crowd[0]
                self._send(peer, TO_PLAYER, {"crowd": self._crowd[1]})
            elif player_id not in together:
                link.crowd = None
            if now - link.said >= ALIVE_S:
                self._send(peer, TO_PLAYER, {"alive": 1}, False)

    def _mind_links(self, now: float) -> None:
        """Connects to everybody in the room and to nobody else."""
        client = self.client
        assert client is not None
        members = set(client.members.values())
        if now >= self._redial_until:
            self._redial.clear()
        for peer in members | self._redial:
            if (peer != self.me and peer not in self._links and self.online
                    and (self.me < peer or peer in self._redial)  # the others do not know that they are to call
                    and now - self._dialed.get(peer, -math.inf) >= DIAL_S and self._flooders.get(peer, 0.0) <= now):
                self._dialed[peer] = now
                self.transport.connect(peer)
        needed = members | {self.admin, self._courted, self._lost[0] if self._lost else None}
        for peer, link in list(self._links.items()):
            knocking = self.core is not None and self.core.admitted(peer)
            patience = JOIN_S if self.core is not None and self.core.knows(peer) else STRANGER_S
            # Everybody says something every second, so a silent connection is only a leftover: it is made again.
            if peer not in needed and not knocking and now - link.since > patience or now - link.heard > DEAD_S:
                self._cut(peer)

    # As a program

    def run(self, stop: threading.Event, wanted: Callable[[], bool] = lambda: True) -> None:
        """Until ``stop`` is set or nobody wants the rooms any more, for example because the game has ended."""
        next_check = 0.0
        try:
            while not stop.is_set() and self.status != "failed":
                self.step()
                now = self._clock()
                if now >= next_check:
                    next_check = now + 2.0
                    if not wanted():
                        self._game_ended = True
                        break
                self.transport.wait(0.01)
        finally:
            if self.status != "failed":
                self._go()
            self.transport.stop()


__all__ = ["PeerRoom", "RoomPlan", "PeerClient", "PeerCore", "member_id", "clean_room_name"]
