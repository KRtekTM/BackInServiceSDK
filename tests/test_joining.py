"""What a player gets who comes into a room that has been running for a while.

Every kind of state is checked in a room over Steam and on a relay, both with
simulated players and without a network.
"""

from __future__ import annotations

import json

import pytest
from fake_steam import Net, state

from bis_telemetry.brno_organ import PLACE_CM
from bis_telemetry.mp import MpClient, RoomCore
from bis_telemetry.room_list import RULES
from bis_telemetry.wire import WIRE_VERSION

GAME = {"set": "dejvicka_1", "level": 1, "run": 5, "moves": "RRD"}
WORLD = {"world_id": "Metro", "metro_open": False, "events": ["12", "5"], "game_time_sec": 36000.0,
         "signals": {"S1": 5, "S2": 1, "signal:1:2:3": 6}, "gates": {"gate:1:2:3": True, "wicket:4:5:6": False}}


def paint(number: int, **more) -> dict:
    return {"id": number, "at": [1.0, 2.0, 3.0, 0.0, 90.0, 0.0], **more}


class Steam:
    """A room without a server."""

    def __init__(self, monkeypatch, **rules) -> None:
        self.always = lambda: None
        self.net = Net(monkeypatch)
        self.rules = {**dict.fromkeys(RULES, True), **rules}
        self.players = {}

    def join(self, name: str) -> None:
        player = self.players.get(name)
        if player is None:
            player = self.players[name] = self.net.player(name)
            player.publishes = False
        if not self.net.ads:
            player.open(**self.rules)
        else:
            player.join()
        self.run(1)

    def leave(self, name: str) -> None:
        self.players[name].room.leave()
        self.run(3)

    def crash(self, name: str) -> None:
        self.players[name].crash()
        self.net.until(lambda: any(p.on and p.core for p in self.players.values()), 30)
        self.run(8)

    def run(self, seconds: float) -> None:
        for _ in range(round(seconds / 0.25)):
            self.always()
            self.net.run(0.25)

    def client(self, name: str) -> MpClient:
        return self.players[name].client

    @property
    def core(self) -> RoomCore:
        return next(player.core for player in self.players.values() if player.on and player.core)


class Relay:
    """The core of the relay with its clients, only without the sockets."""

    def __init__(self, monkeypatch, **rules) -> None:
        self.always = lambda: None
        self.net = Net(monkeypatch)
        self.core = RoomCore(**{**dict.fromkeys(RULES, True), **rules})
        self.clients: dict[str, MpClient] = {}

    def join(self, name: str) -> None:
        client = self.clients[name] = MpClient("", 0, name, name)
        client.connected = True
        with self.core._lock:
            self.core._open_locked(client, None)
        self.core._take(client, {"type": "hello", "player_id": name, "name": name, "wire": WIRE_VERSION, "rooms": 1})
        self.run(1)

    def leave(self, name: str) -> None:
        self.core._drop_client(self.clients.pop(name))
        self.run(3)

    crash = leave

    def run(self, seconds: float) -> None:
        for step in range(round(seconds / 0.05)):
            if step % 5 == 0:
                self.always()
            self.net.clock.now += 0.05
            for client in self.clients.values():
                for take in (client._take_pending_state, client._take_pending_world):
                    while (message := take()) is not None:
                        self.core._take(client, json.loads(json.dumps({"type": "state", **message})))
                        if take == client._take_pending_state:
                            break
            with self.core._lock:
                self.core._tick_locked(self.net.clock.now)
                frames = [(client, info["outbound"]) for client, info in self.core._clients.items()]
                for info in self.core._clients.values():
                    info["outbound"], info["outbound_bytes"] = [], 0
            for client, items in frames:
                for frame in items:
                    client._handle(json.loads(frame["data"]))

    def client(self, name: str) -> MpClient:
        return self.clients[name]


def world(room, name: str, **changes) -> None:
    """The administrator's game tells how its world is."""
    client = room.client(name)
    client.publish_world({**WORLD, **changes, "epoch": client.world_epoch()})
    room.run(0.5)


def with_gates(room) -> None:
    room.client("Bara").publish_gate_changes("Metro", {"gate:1:2:3": False, "depot:7:8:9": True})


def with_train(room) -> None:
    """The game says it over and over."""
    room.always = lambda: drive(room)


def drive(room) -> None:
    told = state((0.0, 0.0), 1.0)
    told["train"] |= {"left_door_open": True, "traffic": {"head": 8503, "sections": {"45": 8004}}}
    told["consist"][1] |= {"open_doors": [2, 5], "saloon_light_on": True, "left_door_open": True}
    room.client("Bara").publish(told)


def two_paintings(room) -> None:
    painter = room.client("Bara")
    painter.publish_graffiti("Metro", paint(1))
    room.run(1)
    painter.publish_graffiti("Metro", paint(2, marker=True))
    room.run(1)
    painter.publish_graffiti("Metro", paint(3, part=0.4, **{"with": painter.player_id, "car": "car_1"}))
    room.run(1)


def washed(room) -> None:
    two_paintings(room)
    room.core.wash_graffiti()


def in_station(room) -> None:
    room.client("Bara").publish_crowd("Metro", {"station": "5:5", "looks": ["man"]}, [1, 1, 1, 10, 20, 30, 90, 0])


def with_note(room) -> None:
    room.client("Bara").publish_note({"id": 5, "text": "Ahoj Brno!"})


def with_organ(room) -> None:
    room.client("Bara").publish_organ({"id": 5, "who": "player", "turn": True, "beat": 4, "line": 0})


def turned(client: MpClient) -> dict | None:
    return (told := client.organ()) and {key: told[key] for key in ("who", "turn", "beat")}


def people(client: MpClient) -> list:
    known = [{"player_id": player["player_id"]} for player in client.players()]
    return [peer["crowd"]["people"] for peer in client.with_people(known) if "crowd" in peer]


def trains(client: MpClient) -> list:
    return [(peer["train"]["traffic"]["sections"], peer["train"]["left_door_open"], peer["train"]["headlights_on"], peer["consist"][1]["open_doors"],
             peer["consist"][1]["saloon_light_on"]) for peer in client.peers().values() if peer.get("consist")]


def of_world(key):
    return lambda client: (client.world_state() or {}).get(key)


# What happens in the room, what a player sees of it, and what that has to be.
KINDS = {
    "signals": (None, of_world("signals"), WORLD["signals"]),
    "gates": (with_gates, of_world("gates"), {"gate:1:2:3": False, "wicket:4:5:6": False, "depot:7:8:9": True}),
    "events": (None, of_world("events"), ["12", "5"]),
    "metro_closed": (None, of_world("metro_open"), False),
    "graffiti": (two_paintings, lambda client: [(piece.get("marker"), piece.get("car"), piece["part"]) for piece in client.graffiti()],
                 [(None, None, 1), (True, None, 1), (None, "car_1", 0.4)]),
    "washed_graffiti": (washed, lambda client: client.graffiti(), []),
    "television": (lambda room: room.client("Bara").publish_tv("Metro", GAME),
                   lambda client: [{key: item[key] for key in GAME} for item in client.tv()], [GAME]),
    "note": (with_note, lambda client: (told := client.note()) and (told["text"], told["name"]), ("Ahoj Brno!", "Bara")),
    "organ": (with_organ, turned, {"who": "player", "turn": True, "beat": 4}),
    "train": (with_train, trains, [({"45": 8004}, True, True, [2, 5], True)]),
    "passengers": (in_station, people, [[1, 1, 1, 10, 20, 30, 90, 0]]),
}


@pytest.mark.parametrize("room_type", [Steam, Relay])
@pytest.mark.parametrize("how", ["later", "after_a_change", "after_a_crash", "again"])
@pytest.mark.parametrize("kind", KINDS)
def test_state_of_the_room_reaches_who_joins(monkeypatch, room_type, how, kind) -> None:
    happen, look, expected = KINDS[kind]
    room = room_type(monkeypatch)
    room.join("Adam")
    world(room, "Adam")
    room.join("Bara")
    if how == "again":
        room.join("Cyril")
        room.leave("Cyril")
    if happen:
        happen(room)
    room.run(2)
    if how == "after_a_change":
        room.leave("Adam")
    elif how == "after_a_crash":
        room.crash("Adam")
    if kind == "passengers":
        room.run(1)
        room.join("Cyril")
        assert look(room.client("Cyril")) == []
        room.client("Cyril").publish_crowd("Metro", {"station": "5:5", "looks": []}, [])
        room.run(1)
    else:
        room.join("Cyril")
    assert look(room.client("Cyril")) == expected
    # And it goes on from there.
    if happen is None:
        world(room, "Bara" if how.startswith("after") else "Adam", signals={"S1": 2}, events=[], metro_open=True)
        assert look(room.client("Cyril")) == {"signals": {"S1": 2}, "events": [], "metro_closed": True}[kind]


@pytest.mark.parametrize("room_type", [Steam, Relay])
@pytest.mark.parametrize("change", [False, True])
def test_the_clock_of_the_room_reaches_who_joins(monkeypatch, room_type, change) -> None:
    room = room_type(monkeypatch)
    room.join("Adam")
    room.join("Bara")
    world(room, "Adam")
    since = room.net.clock.now
    room.run(30)
    if change:
        room.leave("Adam")
    room.join("Cyril")
    told = room.client("Cyril").world_state()
    seconds = told["game_time_sec"] + (room.net.clock.time() * 1000 - told["clock_received_ms"]) / 1000
    assert abs(seconds - 36000 - (room.net.clock.now - since)) < 3


@pytest.mark.parametrize("room_type", [Steam, Relay])
def test_nothing_that_is_over_is_told_again(monkeypatch, room_type) -> None:
    """No old messages, voices or notices for a player who was not there."""
    room = room_type(monkeypatch)
    room.join("Adam")
    room.join("Bara")
    room.client("Bara").publish_radio({"text": "Ahoj"})
    room.run(1)
    assert [item["text"] for item in room.client("Adam").radio()] == ["Ahoj"]
    room.join("Cyril")
    assert room.client("Cyril").radio() == [] and room.client("Cyril").notices() == []


@pytest.mark.parametrize("room_type", [Steam, Relay])
@pytest.mark.parametrize("rule", RULES)
def test_a_rule_reaches_who_joins_also_after_a_change(monkeypatch, room_type, rule) -> None:
    for value in (True, False):
        room = room_type(monkeypatch, **{rule: value})
        room.join("Adam")
        room.join("Bara")
        # Common passengers need stations without the trains of the game.
        expected = {key: True for key in RULES} | {rule: value}
        expected["shared_passengers"] &= expected["disable_ai_trains"]

        def told(name):
            return {key: room.client(name).server_config()[key] for key in RULES}

        assert told("Bara") == expected
        if rule not in ("disable_ai_trains", "train_collisions"):  # those two stay as they were at the beginning
            getattr(room.core, f"set_{rule}")(not value)
            expected[rule] = not value
            room.run(0.5)
            assert told("Bara") == told("Adam") == expected
        room.join("Cyril")
        assert told("Cyril") == expected
        room.leave("Adam")
        assert told("Bara") == told("Cyril") == expected
        room.join("Dana")
        assert told("Dana") == expected


def test_notices_and_the_name_of_the_room_survive_a_change_of_the_administrator(monkeypatch) -> None:
    room = Steam(monkeypatch)
    room.join("Adam")
    room.join("Bara")
    room.core.set_notices(["arrivals"])
    room.run(4)
    room.leave("Adam")
    room.join("Cyril")
    assert room.core.heir()["notices"] == ["arrivals"]
    assert room.client("Cyril").room() == {"name": "Zkušební", "max_players": 35, "password": False}
    room.run(4)
    assert not any("připojil" in item["text"] for item in room.client("Bara").notices())


@pytest.mark.parametrize("room_type", [Steam, Relay])
@pytest.mark.parametrize("what", ["change", "switched"])
def test_a_quiet_station_stays_common(monkeypatch, room_type, what) -> None:
    """A game tells about the people only when something is different."""
    room = room_type(monkeypatch)
    for name in ("Adam", "Bara", "Cyril"):
        room.join(name)
    in_station(room)
    room.run(1)
    room.client("Cyril").publish_crowd("Metro", {"station": "5:5", "looks": []}, [])
    room.run(1)
    assert people(room.client("Cyril"))
    if what == "change":
        room.leave("Adam")
    else:
        room.core.set_shared_passengers(False)
        room.run(1)
        assert not people(room.client("Cyril"))
        room.core.set_shared_passengers(True)
        room.run(1)
        # That the session does itself, see ``MpSession._publish_crowd``.
        in_station(room)
        room.client("Cyril").publish_crowd("Metro", {"station": "5:5", "looks": []}, [])
    room.run(2)
    assert people(room.client("Cyril")) == [[1, 1, 1, 10, 20, 30, 90, 0]]


@pytest.mark.parametrize("room_type", [Steam, Relay])
def test_the_horn_of_a_train_is_heard_and_falls_silent(monkeypatch, room_type) -> None:
    """Over Steam some of the messages about a train get lost on the way."""
    room = room_type(monkeypatch)
    room.join("Adam")
    room.join("Bara")
    room.net.loss = 0.3
    held = [0]

    def drive() -> None:
        told = state((0.0, 0.0), 1.0)
        told["train"] |= {"sound": [0.5, -12.5, 0.0, held[0], 0], "speed_cm_s": 0.0}
        room.client("Bara").publish(told)

    room.always = drive
    for pressed in (0, 1, 0, 1, 0):
        held[0] = pressed
        room.run(3)
        assert [peer["train"]["sound"] for peer in room.client("Adam").peers().values() if peer.get("train")] == [[0.5, -12.5, 0.0, pressed, 0]]


@pytest.mark.parametrize("room_type", [Steam, Relay])
@pytest.mark.parametrize("how", ["leave", "crash"])
def test_the_organ_stops_when_its_player_is_gone_with_the_room(monkeypatch, room_type, how) -> None:
    room = room_type(monkeypatch)
    for name in ("Adam", "Bara", "Cyril"):
        room.join(name)
    room.client("Adam").publish_organ({"id": 5, "who": "player", "turn": True, "beat": 4, "line": 0})
    room.run(1)
    assert turned(room.client("Cyril"))["turn"]
    getattr(room, how)("Adam")
    assert not turned(room.client("Bara"))["turn"] and not turned(room.client("Cyril"))["turn"]
    room.client("Cyril").publish_organ({"id": 6, "who": "player", "turn": True, "beat": 8, "line": 0})
    room.run(1)
    assert turned(room.client("Bara")) == {"who": "player", "turn": True, "beat": 8}


def test_the_organ_stops_when_its_player_does_not_come_back_to_the_new_administrator(monkeypatch) -> None:
    room = Steam(monkeypatch)
    for name in ("Adam", "Bara", "Cyril"):
        room.join(name)
    room.client("Cyril").publish_organ({"id": 5, "who": "player", "turn": True, "beat": 4, "line": 0})
    room.run(1)
    room.players["Cyril"].crash()
    room.crash("Adam")
    room.net.run(60)
    assert not turned(room.client("Bara"))["turn"]


@pytest.mark.parametrize("who", ["Adam", "Bara"])
@pytest.mark.parametrize("room_type", [Steam, Relay])
def test_the_grinder_waits_until_nobody_is_at_the_organ(monkeypatch, room_type, who) -> None:
    """Adam is the administrator."""
    room = room_type(monkeypatch)
    for name in ("Adam", "Bara", "Cyril"):
        room.join(name)
    x, y = PLACE_CM

    def stands(at) -> None:
        told = state((0.0, 0.0), 1.0)
        told["player_avatar"] = {"mode": "onfoot", "world_position": at and {"x": at[0], "y": at[1], "z": 10240.0}}
        room.client(who).publish(told)
        room.run(1)

    def sent_back(number: int) -> bool:
        room.client("Cyril").publish_organ({"id": number, "who": "grinder", "turn": True, "beat": 4, "line": 0})
        room.run(1)
        return turned(room.client("Adam"))["turn"]

    room.client("Cyril").publish_organ({"id": 5, "who": "grinder", "turn": False, "beat": 4, "line": 1})
    room.run(1)
    stands((x + 300, y - 400))
    assert not sent_back(6), "Cyril has not seen them there"
    # A game that is stuck for a while is still in the room, though nobody draws its player any more.
    room.run(5)
    assert not sent_back(7)
    stands((x + 900, y))
    assert sent_back(8)
    stands((x, y))
    room.client("Cyril").publish_organ({"id": 9, "who": "grinder", "turn": False, "beat": 4, "line": 1})
    room.run(1)
    if who == "Bara":
        room.leave("Bara")
        assert sent_back(10), "nobody waits for whoever has left"


@pytest.mark.parametrize("how", ["leave", "crash"])
def test_a_new_administrator_knows_who_is_at_the_organ(monkeypatch, how) -> None:
    """Over Steam the core gets no positions: they come from what the players tell each other."""
    room = Steam(monkeypatch)
    for name in ("Adam", "Bara", "Cyril", "Dana"):
        room.join(name)

    def goes(name: str, x: float) -> None:
        for step in range(4):  # all but the first one say only what has moved
            told = state((0.0, 0.0), 1.0)
            told["player_avatar"] = {"mode": "onfoot", "world_position": {"x": x + step * 20, "y": PLACE_CM[1], "z": 10240.0}}
            room.client(name).publish(told)
            room.run(0.25)

    def sent_back(number: int) -> bool:
        room.client("Dana").publish_organ({"id": number, "who": "grinder", "turn": True, "beat": 4, "line": 0})
        room.run(1)
        return turned(room.client("Dana"))["turn"]

    room.client("Dana").publish_organ({"id": 5, "who": "grinder", "turn": False, "beat": 4, "line": 1})
    goes("Cyril", PLACE_CM[0])
    assert not any(info.get("state") for info in room.core._clients.values())
    assert not sent_back(6)
    getattr(room, how)("Adam")
    assert not sent_back(7), "nobody has moved since"
    goes("Cyril", PLACE_CM[0] + 900)
    goes("Bara", PLACE_CM[0])
    assert not sent_back(8)
    goes("Bara", PLACE_CM[0] - 900)
    assert sent_back(9)


@pytest.mark.parametrize(("room_type", "how"), [(Steam, None), (Relay, None), (Steam, "leave"), (Steam, "crash")])
def test_the_grinder_goes_on_after_a_minute(monkeypatch, room_type, how) -> None:
    """Cyril only stands there; ``how`` the administrator goes away in the middle of the minute."""
    room = room_type(monkeypatch)
    for name in ("Adam", "Bara", "Cyril"):
        room.join(name)
    places = {"Bara": PLACE_CM[0] + 5000, "Cyril": PLACE_CM[0] + 400}

    def stand() -> None:
        for name, x in places.items():
            told = state((0.0, 0.0), 1.0)
            told["player_avatar"] = {"mode": "onfoot", "world_position": {"x": x, "y": PLACE_CM[1], "z": 10240.0}}
            room.client(name).publish(told)

    def says(name: str, number: int, who: str, turn: bool) -> bool:
        room.client(name).publish_organ({"id": number, "who": who, "turn": turn, "beat": 4, "line": 0})
        room.run(1)
        return all(turned(room.client(other)) == {"who": who, "turn": turn, "beat": 4} for other in places)

    room.always = stand
    assert says("Cyril", 5, "grinder", False)
    room.run(25)
    if how:
        getattr(room, how)("Adam")
    room.join("Dana")
    ages = [room.client(name).organ()["age"] for name in ("Bara", "Cyril", "Dana")]
    assert min(ages) > 25 and max(ages) - min(ages) < 1.5, "whoever comes late counts the same minute"
    assert not says("Bara", 6, "grinder", True), "not yet"
    room.run(max(0, 60 - room.client("Bara").organ()["age"]))
    assert says("Dana", 7, "grinder", True)
    # Bara comes: he makes room for her, she turns and lets go, and the minute begins anew.
    places["Bara"] = PLACE_CM[0] + 300
    assert says("Bara", 8, "grinder", False) and says("Bara", 9, "player", True)
    room.run(65)
    assert not says("Cyril", 10, "grinder", True) and says("Bara", 11, "player", False)
    room.run(50)
    assert not says("Cyril", 12, "grinder", True)
    room.run(10)
    assert says("Cyril", 13, "grinder", True)
