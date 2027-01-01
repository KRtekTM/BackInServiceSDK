"""Players in one process: a transport like ``SteamLink`` with a clock of its own, so a minute takes no time."""

from __future__ import annotations

import random
from types import SimpleNamespace

from bis_telemetry import mp, peer_room
from bis_telemetry.peer_room import PeerRoom, RoomPlan, member_id
from bis_telemetry.room_list import RULES, RoomAd, find_room

DELAY_S = 0.04
TIMEOUT_S = 10.0  # how long Steam needs to notice that a computer is gone


class Clock:
    def __init__(self) -> None:
        self.now = 1000.0

    def monotonic(self) -> float:
        return self.now

    def time(self) -> float:
        return 1_700_000_000.0 + self.now


class Net:
    """All the computers and the public list."""

    def __init__(self, monkeypatch, seed: int = 1) -> None:
        self.clock = Clock()
        self.random = random.Random(seed)
        self.ports: dict[str, Port] = {}
        self.ads: dict[int, tuple[str, RoomAd]] = {}
        self.next_ad = 100
        self.loss = 0.0  # of the unreliable messages
        self.cut: set[frozenset[str]] = set()  # pairs that cannot talk
        self.connect_s = DELAY_S  # how long a new connection takes
        self.players: list[Player] = []
        self.names: dict[str, str] = {}  # peer -> what Steam calls them; empty when Steam vouches for nobody
        fake = SimpleNamespace(time=self.clock.time, monotonic=self.clock.monotonic)
        monkeypatch.setattr(mp, "time", fake)
        monkeypatch.setattr(peer_room, "time", fake)

    def player(self, name: str, account: str = "", **options) -> Player:
        player = Player(self, name, account or name, **options)
        self.players.append(player)
        return player

    def run(self, seconds: float, step: float = 0.05) -> None:
        for _ in range(round(seconds / step)):
            self.clock.now += step
            for port in self.ports.values():
                port.check()
            for player in self.players:
                player.step()

    def until(self, ready, seconds: float = 30.0) -> None:
        for _ in range(round(seconds / 0.05)):
            if ready():
                return
            self.run(0.05)
        raise AssertionError(f"not within {seconds} s: " + "; ".join(
            f"{p.name}: {p.room.status} {p.room.error or ''} {sorted(p.seen())}" for p in self.players))


class Port:
    def __init__(self, net: Net, me: str) -> None:
        self.net, self.me = net, me
        self.knows_names = bool(net.names)
        self.queue: list[tuple[float, tuple]] = [(0.0, ("ready", me))]
        self.links: dict[str, float] = {}  # peer -> when the other side was last there
        self.ad = 0
        self.alive = True
        self.back_at: float | None = None
        self.sent_bytes: dict[str, int] = {}
        self.sent = 0
        net.ports[me] = self

    def _later(self, *event) -> None:
        self.queue.append((self.net.clock.now + DELAY_S, event))

    def helper_ends(self, seconds: float) -> None:
        """The program between the launcher and Steam ends without a word and another one starts."""
        self.withdraw()
        self.queue, self.links, self.alive = [(0.0, ("restarting",))], {}, False
        self.back_at = self.net.clock.now + seconds

    def tell_name(self, peer: str) -> None:
        if self.net.names.get(peer):
            self._later("name", peer, self.net.names[peer])

    def _reaches(self, peer: str) -> bool:
        other = self.net.ports.get(peer)
        return other is not None and other.alive and frozenset((self.me, peer)) not in self.net.cut

    def check(self) -> None:
        if self.back_at is not None and self.net.clock.now >= self.back_at:
            self.back_at, self.alive = None, True
            self.queue.append((0.0, ("ready", self.me)))
        for peer, seen in list(self.links.items()):
            if self._reaches(peer) and self.me in self.net.ports[peer].links:
                self.links[peer] = self.net.clock.now
            elif self.net.clock.now - seen > TIMEOUT_S:
                del self.links[peer]
                self._later("down", peer)

    def poll(self) -> list[tuple]:
        ready = [event for at, event in self.queue if at <= self.net.clock.now]
        self.queue = [item for item in self.queue if item[0] > self.net.clock.now]
        # A call that nobody took ends in silence when they have called here in the meantime, see steam_helper.
        return [event[:2] if event[0] == "down" else event for event in ready if event[0] != "down" or len(event) == 2 or event[1] not in self.links]

    def wait(self, _seconds: float) -> None:
        pass

    def connect(self, peer: str) -> None:
        if peer in self.links or not self.alive:
            return
        if not self._reaches(peer):
            self.queue.append((self.net.clock.now + TIMEOUT_S, ("down", peer, "never up")))
            return
        for port, other in ((self, peer), (self.net.ports[peer], self.me)):
            if other in port.links:
                port.queue.append((self.net.clock.now + self.net.connect_s, ("down", other)))
            port.links[other] = self.net.clock.now
            port.queue.append((self.net.clock.now + self.net.connect_s, ("up", other)))
            port.tell_name(other)

    def close(self, peer: str) -> None:
        self.links.pop(peer, None)
        other = self.net.ports.get(peer)
        if self._reaches(peer) and self.me in other.links:
            del other.links[self.me]
            other._later("down", self.me)

    def send(self, peer: str, data: bytes, reliable: bool) -> None:
        assert len(data) <= 512 * 1024
        self.sent_bytes[peer] = self.sent_bytes.get(peer, 0) + len(data)
        self.sent += 1
        if peer in self.links and self._reaches(peer) and (reliable or self.net.random.random() >= self.net.loss):
            self.net.ports[peer]._later("data", self.me, data)

    def advertise(self, ad: RoomAd) -> None:
        assert self.alive, "nobody would hear it"
        if not self.ad:
            self.net.next_ad += 1
            self.ad = self.net.next_ad
            self._later("ad", self.ad)
        data = ad.to_data()
        assert all(isinstance(value, str) for value in data.values())
        self.net.ads[self.ad] = (self.me, RoomAd.from_data(data, self.ad))

    def withdraw(self) -> None:
        self.net.ads.pop(self.ad, None)
        self.ad = 0

    def list(self) -> None:
        if not self.alive:
            return
        self._later("rooms", [ad for _, ad in self.net.ads.values()])

    def stop(self) -> None:
        self.withdraw()
        self.alive = False


class Player:
    def __init__(self, net: Net, name: str, account: str, **options) -> None:
        self.net, self.name = net, name
        self.me = f"steam:{account}"
        self.port = Port(net, self.me)
        self.port.tell_name(self.me)
        self.room = PeerRoom(self.port, name, clock=net.clock.monotonic, chance=random.Random(name), **options)
        self.at = (0.0, 0.0)
        self.on = True
        self.publishes = True
        self.traffic: dict | None = None
        self.train: str | None = ""  # its key, "" from an older SDK, None on foot
        self.more: dict = {}
        self.next = 0.0

    @property
    def id(self) -> str:
        return member_id(self.me)

    @property
    def core(self):
        return self.room.core

    @property
    def client(self):
        return self.room.client

    def step(self) -> None:
        if not self.on:
            return
        client = self.room.client
        if client is not None and self.publishes:
            told = state(self.at, self.net.clock.now)
            if self.traffic is not None:
                told["train"]["traffic"] = self.traffic
            if self.train is None:
                told |= {"train": {}, "consist": []}
            elif self.train:
                told["train"]["key"] = self.train
            client.publish({**told, **self.more})
            client.seen_peers()  # as the session does for the game
        self.room.step()

    def open(self, name: str = "Zkušební", password: str = "", limit: int = 35, **rules) -> None:
        self.room.enter([], plan=RoomPlan(name, {**dict.fromkeys(RULES, True), **rules}, password, limit))
        self.net.until(lambda: self.room.status == "inside" and self.net.ads)

    def ask(self, key: str = "", password: str = "", plan: RoomPlan | None = None) -> None:
        """Chooses a room in the list; without a key the only one."""
        ads = [ad for _, ad in self.net.ads.values()]
        self.room.enter(find_room(ads, key) if key else ads, password, plan)

    def join(self, *args, **options) -> None:
        self.ask(*args, **options)
        self.net.until(lambda: self.room.status != "joining")
        assert self.room.status == "inside", self.room.error

    def crash(self) -> None:
        """The computer is gone without a word."""
        self.on = self.port.alive = False
        self.net.ads.pop(self.port.ad, None)

    def seen(self) -> set[str]:
        """The names of the others whose trains move here now."""
        return {self.room.client.names.get(key) for key in self.room.client.peers()} if self.room.client else set()

    def inside(self) -> set[str]:
        return set(self.room.client.names.values()) if self.room.client else set()


def state(at: tuple[float, float], now: float) -> dict:
    x, y = at[0] + now * 100, at[1]  # everybody drives
    point = {"x": x, "y": y, "z": 0.0}
    turn = {"x": 0.0, "y": 90.0, "z": 0.0}
    car = {"class_name": "BP_Train_C", "world_position": point, "render_position": point, "rotation": turn,
           "render_rotation": turn, "headlights_on": True, "destination": "Hostivař"}
    return {"player_id": "liar", "name": "liar", "world_id": "Metro", "train": {**car, "speed": 40.0, "wagon_count": 3},
            "consist": [dict(car) for _ in range(3)], "player_avatar": {"world_position": point, "mode": "train"}}
