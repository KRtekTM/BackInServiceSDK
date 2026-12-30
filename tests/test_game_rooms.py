"""The rooms in the menu of the game, with simulated players and without Steam."""

import json
import time

import pytest

from bis_telemetry import game_rooms
from bis_telemetry.game_rooms import GameRooms, OwnRoom
from bis_telemetry.peer_room import RoomPlan
from bis_telemetry.room_list import RULES, permanent_room, permanent_rooms, room_rows
from bis_telemetry.roomrules import BlockList
from fake_steam import Net, Port


CALM = "disable_ai_trains tunnel_lights ars_limits radio_chat"


class Hand:
    """Runs a room like its thread, in the time of the net."""

    def __init__(self, rooms, room) -> None:
        self.rooms, self.room, self.alive, self.next = rooms, room, True, 0.0

    def is_alive(self) -> bool:
        return self.alive

    def join(self, _timeout: float) -> None:
        if self.alive:
            self.end()

    def end(self) -> None:
        self.alive = False
        if self.room.status != "failed":
            self.room._leave()
        self.room.transport.stop()

    def step(self) -> None:
        if not self.alive:
            return
        self.room.step()
        if self.room.status == "failed" or self.rooms._stop.is_set():
            self.end()
        elif self.rooms._clock() >= self.next:
            self.next = self.rooms._clock() + 2.0
            if not self.rooms._wanted():
                self.end()


class Menu(GameRooms):
    """One player at the menu of the game."""

    def __init__(self, net: Net, name: str, path) -> None:
        self.net, self.plays, self.helpers, self.broken = net, True, 0, None
        self.menu = {"open": False}
        self.number = int(time.time() * 1000)
        super().__init__(self.make_port, lambda: self.plays, lambda: name, own=OwnRoom(path / f"{name}.json"),
                         blocks=BlockList(path / f"{name}-blocks.json"), clock=net.clock.monotonic)
        self.me = f"steam:{name}"
        net.players.append(self)

    def make_port(self):
        self.helpers += 1
        port = Port(self.net, self.me)
        if self.broken:
            port.queue = [(0.0, ("failed", self.broken))]
        return port

    def _launch(self, room):
        self.hand = Hand(self, room)
        return self.hand

    def step(self) -> None:
        self.hear(self.menu)
        self.tick()
        if self._thread:
            self.hand.step()

    # what the player does

    def show(self, is_open: bool = True) -> None:
        self.menu = {**self.menu, "open": is_open}

    def do(self, action: str, **values) -> None:
        self.number += 1
        self.menu = {"open": self.menu["open"], "id": self.number, "do": action, **values}
        self.net.run(0.05)

    def status(self) -> str:
        return self.payload()["status"]

    def rows(self) -> dict:
        return {row["name"]: row for row in self.payload().get("rows") or []}

    # for messages of the net
    @property
    def room(self):
        return self._room

    def seen(self) -> set:
        return set()

    @property
    def name(self) -> str:
        return self.me


@pytest.fixture
def net(monkeypatch):
    return Net(monkeypatch)


def test_steam_is_signed_in_only_while_somebody_looks(net, tmp_path) -> None:
    menu = Menu(net, "Adam", tmp_path)
    net.run(5)
    assert menu.helpers == 0 and "rows" not in menu.payload()
    menu.show()
    net.run(1)
    shown = menu.payload()
    assert menu.helpers == 1 and shown["status"] == "list" and shown["loading"] is False
    assert [row["name"] for row in shown["rows"]] == [room.name for room in permanent_rooms()]
    menu.show(False)
    net.run(3)
    assert not menu.hand.alive and not net.ports[menu.me].alive
    menu.show()
    net.run(1)
    assert menu.helpers == 2 and menu.status() == "list"


def test_the_list_is_asked_for_every_half_a_minute_and_by_the_button(net, tmp_path, monkeypatch) -> None:
    asked = []
    monkeypatch.setattr(Port, "list", lambda self, real=Port.list: (asked.append(net.clock.now), real(self))[1])
    menu = Menu(net, "Adam", tmp_path)
    menu.show()
    net.run(65)
    assert len(asked) == 3 and 29 < asked[1] - asked[0] < 31
    menu.do("refresh")
    net.run(1)
    assert len(asked) == 4


def test_an_empty_permanent_room_is_opened_and_the_next_player_joins_it(net, tmp_path) -> None:
    adam, bara = Menu(net, "Adam", tmp_path), Menu(net, "Bára", tmp_path)
    key = permanent_rooms()[2].id
    adam.show()
    net.run(1)
    adam.do("join", key=key)
    net.until(lambda: adam.status() == "inside", 5)
    assert adam.client.admin()["player_id"] == adam.client.player_id
    adam.show(False)
    net.run(10)
    assert adam.status() == "inside", "the room goes on without the screen"
    bara.show()
    net.run(1)
    assert bara.rows()[permanent_rooms()[2].name]["players"] == 1
    bara.do("join", key=key)
    net.until(lambda: bara.status() == "inside", 5)
    assert bara.client.server_config()["disable_ai_trains"] == permanent_rooms()[2].rules["disable_ai_trains"]
    bara.show(False)
    bara.do("leave")
    net.run(4)
    assert bara.client is None and not bara.hand.alive and "ended" not in bara.payload()
    assert adam.client.names.keys() == {adam.client.player_id}


def test_the_choice_right_after_opening_waits_for_the_list(net, tmp_path) -> None:
    host = net.player("Host")
    host.open("Večerní směna")
    menu = Menu(net, "Adam", tmp_path)
    menu.show()
    net.run(0.05)
    menu.do("join", key=host.core.room_id)
    net.run(0.05)
    assert menu.status() == "joining"
    net.until(lambda: menu.status() == "inside", 5)
    assert menu.client.room()["name"] == "Večerní směna"


def test_a_wrong_password_is_told_and_the_right_one_opens(net, tmp_path) -> None:
    host = net.player("Host")
    host.open("Tajná", password="metro")
    menu = Menu(net, "Adam", tmp_path)
    menu.show()
    net.run(1)
    assert menu.rows()["Tajná"]["password"] is True
    for password, reason in (("", "password_needed"), ("tramvaj", "wrong_password")):
        menu.do("join", key=host.core.room_id, password=password)
        net.until(lambda: menu.status() == "list" and menu.payload()["text"], 10)
        shown = menu.payload()
        assert shown["reason"] == reason and "eslo" in shown["text"] and shown["chosen"] == "Tajná"
    menu.do("join", key=host.core.room_id, password="metro")
    net.until(lambda: menu.status() == "inside", 10)
    assert menu.payload()["text"] == ""


def test_a_room_that_is_gone_or_full_says_so(net, tmp_path) -> None:
    host = net.player("Host")
    host.open("Malá", limit=1)
    menu = Menu(net, "Adam", tmp_path)
    menu.show()
    net.run(1)
    menu.do("join", key=host.core.room_id)
    net.until(lambda: menu.payload()["text"], 10)
    assert menu.payload()["reason"] == "full" and "plná" in menu.payload()["text"]
    key = host.core.room_id
    host.room.leave()
    net.run(1)
    menu.do("join", key=key)
    net.until(lambda: menu.payload()["reason"] == "no_connection", 10)


def test_an_own_room_is_remembered_with_its_password_and_blocks(net, tmp_path) -> None:
    adam = Menu(net, "Adam", tmp_path)
    adam.show()
    net.run(1)
    for values, text in (({"name": "  ", "limit": 5}, "Místnost musí mít název."), ({"name": "Moje", "limit": 36}, "Hráčů může být 1 až 35.")):
        adam.do("create", rules=CALM, notices="joins crashes", password="", **values)
        net.run(0.5)
        assert adam.payload()["text"] == text and adam.payload()["reason"] == "form"
    adam.do("create", name="Moje", limit=5, rules=CALM, notices="joins crashes", password="metro")
    net.until(lambda: adam.status() == "inside", 5)
    room_id = adam.own.room_id
    guest = net.player("Guest")
    net.run(3)
    guest.join(room_id, password="metro")
    net.run(1)
    assert adam.client.role() == "host" and adam.client.room_action("block", guest.id)
    net.run(1)
    assert guest.room.error_reason == "blocked"
    adam.show(False)
    adam.do("leave")
    net.run(4)
    assert not net.ads
    # The launcher starts again.
    text = (tmp_path / "Adam.json").read_text(encoding="utf-8")
    assert "metro" not in text and json.loads(text)["room_id"] == room_id
    net.players.remove(adam)
    again = Menu(net, "Adam", tmp_path)
    again.show()
    net.run(1)
    shown = again.payload()
    assert shown["own"]["name"] == "Moje" and shown["own"]["max_players"] == 5 and shown["own"]["notices"] == ["joins", "crashes"]
    assert shown["own"]["rules"] == {rule: rule in CALM.split() for rule in RULES}
    assert "metro" not in json.dumps(shown)
    again.do("create", name="Moje", limit=5, rules=CALM, notices="joins crashes", keep_password=shown["own"]["password"], password="")
    net.until(lambda: again.status() == "inside" and net.ads, 5)
    ad = next(ad for _, ad in net.ads.values())
    assert ad.room_id == room_id and ad.password is shown["own"]["password"]
    guest.ask(room_id, password="metro")
    net.run(3)
    assert guest.room.error_reason == "blocked"


def test_the_founder_comes_back_to_the_room_others_kept(net, tmp_path) -> None:
    adam = Menu(net, "Adam", tmp_path)
    adam.show()
    net.run(1)
    adam.do("create", name="Moje", limit=5, rules=CALM, notices="joins crashes", password="metro")
    net.until(lambda: adam.status() == "inside" and net.ads, 5)
    guest = net.player("Guest")
    guest.join(adam.own.room_id, password="metro")
    adam.do("leave")
    net.until(lambda: guest.core is not None, 10)
    net.run(3)
    adam.do("refresh")
    net.run(1)
    row = adam.rows()["Moje"]
    assert row["own"] is True and row["password"] is True and row["players"] == 1, "the founder sees that it is locked"
    adam.do("join", key=row["key"])   # without a password
    net.until(lambda: adam.status() == "inside", 10)
    net.until(lambda: adam.room.core is not None, 20)
    assert adam.client.role() == "host" and guest.room.status == "inside"


def test_being_sent_away_ends_the_room_and_is_told(net, tmp_path) -> None:
    host = net.player("Host")
    host.open("Večerní směna")
    menu = Menu(net, "Adam", tmp_path)
    menu.show()
    net.run(1)
    menu.do("join", key=host.core.room_id)
    net.until(lambda: menu.status() == "inside", 5)
    menu.show(False)
    net.run(1)
    host.client.room_action("kick", menu.client.player_id)
    net.run(4)
    shown = menu.payload()
    assert menu.client is None and "vyhodil" in shown["ended"]["text"] and not menu.hand.alive
    menu.show()
    net.run(1)
    assert menu.payload()["text"] == "" and menu.status() == "list"


def test_a_failure_of_steam_is_told_and_tried_again(net, tmp_path) -> None:
    menu = Menu(net, "Adam", tmp_path)
    menu.broken = "Steam neběží."
    menu.show()
    menu.do("join", key=permanent_rooms()[0].id)
    net.run(2)
    assert menu.payload()["text"] == "Steam neběží." and menu.status() == "failed" and menu.helpers == 1
    net.run(10)
    assert menu.helpers == 1
    menu.broken = None
    menu.do("refresh")
    net.run(1)
    assert menu.helpers == 2 and menu.status() == "list" and menu.payload()["text"] == ""


def test_the_end_of_the_game_signs_out(net, tmp_path) -> None:
    menu = Menu(net, "Adam", tmp_path)
    menu.show()
    net.run(1)
    menu.do("join", key=permanent_rooms()[0].id)
    net.until(lambda: menu.status() == "inside", 5)
    menu.plays = False  # it crashed, so the last thing it said was that the screen is open
    net.run(4)
    assert not menu.hand.alive and menu.helpers == 1 and not net.ads
    net.run(40)
    assert menu.helpers == 1


def test_old_clicks_and_nonsense_do_nothing(net, tmp_path) -> None:
    menu = Menu(net, "Adam", tmp_path)
    for said in (None, 5, {"open": "yes"}, {"open": False, "id": "x", "do": "join"},
                 {"id": 5, "do": "join", "key": permanent_rooms()[0].id}, {"id": int(time.time() * 1000), "do": "join", "key": ["x"]}):
        menu.menu = said if isinstance(said, dict) else {}
        menu.hear(said)
        menu.tick()
    menu.hear({"id": int(time.time() * 1000) + 5, "do": "create", "name": 5, "limit": "x", "rules": None})
    assert menu.payload()["text"] == "Místnost musí mít název."


def test_the_list_never_shows_who_is_behind_a_room(net, tmp_path) -> None:
    host = net.player("Host", account="76500000000000001")
    host.open("Večerní směna")
    menu = Menu(net, "Adam", tmp_path)
    menu.show()
    net.run(1)
    assert "76500000000000001" not in json.dumps(menu.payload())
    assert len(room_rows([])) == 4 and RoomPlan("x", {}).room_id == ""


def test_every_combination_of_rules_reaches_the_room_the_list_and_a_guest(net, tmp_path) -> None:
    adam, guest = Menu(net, "Adam", tmp_path), net.player("Guest")
    for number in (0, 255, *(1 << bit for bit in range(8)), 0b10101010, 0b01100110):
        rules = {rule: bool(number >> bit & 1) for bit, rule in enumerate(RULES)}
        adam.show()
        net.run(1)
        adam.do("create", name="Moje", limit=5, password="", notices="arrivals",
                rules=" ".join(rule for rule, on in rules.items() if on))
        net.until(lambda: adam.status() == "inside" and net.ads, 5)
        assert next(ad for _, ad in net.ads.values()).rules == rules
        guest.join(adam.own.room_id)
        net.run(1)
        config = guest.client.server_config()
        # Common passengers need stations without the trains of the game.
        together = rules["shared_passengers"] and rules["disable_ai_trains"]
        assert {rule: config[rule] for rule in RULES} == {**rules, "shared_passengers": together}
        assert adam.room.core.heir()["notices"] == ["arrivals"]
        guest.room.leave()
        adam.show(False)
        adam.do("leave")
        net.run(4)
        assert OwnRoom(tmp_path / "Adam.json").rules == rules


def test_the_first_rules_and_those_of_an_older_sdk(tmp_path) -> None:
    fresh = OwnRoom(tmp_path / "none.json")
    assert fresh.rules == permanent_room("ostry-provoz").rules
    assert fresh.notices == ["joins", "admin", "crashes", "violations", "arrivals"]
    old = tmp_path / "old.json"
    old.write_text(json.dumps({"room_id": "a" * 32, "name": "Moje", "max_players": 5, "rules": "volna-trat"}), encoding="utf-8")
    assert OwnRoom(old).rules == permanent_room("volna-trat").rules
    old.write_text(json.dumps({"rules": {"ars_limits": False, "tunnel_lights": "x", "other": True}, "notices": ["joins", 5, "other"]}), encoding="utf-8")
    assert OwnRoom(old).rules == {**permanent_room("ostry-provoz").rules, "ars_limits": False}
    assert OwnRoom(old).notices == ["joins"]


def test_a_form_without_rules_is_refused(net, tmp_path) -> None:
    adam = Menu(net, "Adam", tmp_path)
    adam.show()
    net.run(1)
    adam.do("create", name="Moje", limit=5, password="", rules=7)
    net.run(0.5)
    assert adam.payload()["reason"] == "form" and not net.ads
