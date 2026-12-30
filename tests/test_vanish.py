"""A train vanishes with its driver, for everybody and at the same moment."""

from __future__ import annotations

import time

import pytest
from fake_steam import Net

from bis_telemetry import vanish
from bis_telemetry.mp import MpClient, MpRelay
from bis_telemetry.vanish import ENTRY, LEFT, LOST, MENU, SETTLE_S, Departure, Seen, VanishDesk, told_to_game, vanished_trains


def train(key="t1", **more):
    return {"player_id": "eva", "connected": True, "train": {"class_name": "BP_Train_C", "key": key}, **more}


ON_FOOT = {"connected": True, "train": {}}


def room(desk, now, **players):
    desk.update({name: seen if isinstance(seen, Seen) else Seen(name, 0.0, seen) for name, seen in players.items()}, now)
    return {player: item["reason"] for player, item in desk.vanished.items()}


def inside(now=0.0):
    """Eva has come on foot and has a train from the depot."""
    desk = VanishDesk()
    room(desk, now, eva=ON_FOOT)
    assert room(desk, now + 1, eva=train()) == {}
    return desk


def quiet(desk, start, end, **players):
    for second in range(start, end):
        assert room(desk, float(second), **players) == {}, second


def test_who_enters_with_a_train_loses_it_also_alone():
    desk = VanishDesk()
    assert room(desk, 0, eva=None) == {}, "nothing is known of her yet"
    assert room(desk, 1, eva=train()) == {"eva": ENTRY}
    assert room(desk, 2, eva=train()) == {"eva": ENTRY}, "until her game has taken it away"
    assert room(desk, 3, eva=ON_FOOT) == {}
    assert room(desk, 4, eva=train("t2")) == {}, "one from the depot stays"


def test_loading_is_no_entry_yet():
    desk = VanishDesk()
    assert room(desk, 0, eva=train(connected=False)) == {}
    assert room(desk, 1, eva=train()) == {"eva": ENTRY}


def test_ten_seconds_after_a_dropout():
    desk = inside()
    desk.leave("eva", LOST, 1.0)
    quiet(desk, 2, 11, jan=ON_FOOT)
    assert room(desk, 11, jan=ON_FOOT) == {"eva": LOST}
    assert room(desk, 500, jan=ON_FOOT) == {"eva": LOST} == room(desk, 501, jan=ON_FOOT, eva=train())
    assert room(desk, 502, jan=ON_FOOT, eva=ON_FOOT) == {}


def test_back_in_time_changes_nothing():
    desk = inside()
    desk.leave("eva", LOST, 1.0)
    quiet(desk, 2, 10, jan=ON_FOOT)
    quiet(desk, 10, 60, jan=ON_FOOT, eva=train())


def test_another_train_after_a_long_dropout_is_an_entry():
    desk = inside()
    desk.leave("eva", LOST, 1.0)
    for second in range(2, 20):
        room(desk, float(second), jan=ON_FOOT)
    assert room(desk, 20, jan=ON_FOOT, eva=train("t2")) == {"eva": ENTRY}


def test_leaving_is_at_once_and_a_frozen_game_never():
    desk = inside()
    quiet(desk, 2, 300, eva=train(connected=False))
    desk.leave("eva", LEFT, 300)
    assert room(desk, 300) == {"eva": LEFT}


def test_the_main_menu_at_once_and_a_crash_after_ten_seconds():
    desk = inside()
    assert room(desk, 2, eva=Seen("Eva", 0.0, train(), menu=True)) == {"eva": MENU}
    assert room(desk, 3, eva=train("t3")) == {}, "a new game"
    desk = inside()
    quiet(desk, 2, 12, eva=train(connected=False, gone=True))
    assert room(desk, 12, eva=train(connected=False, gone=True)) == {"eva": LOST}


def test_a_computer_that_slept_does_not_take_the_trains_of_the_others():
    desk = inside()
    assert room(desk, 1000, eva=Seen("Eva", 998.0, train())) == {}
    assert room(desk, 1001, eva=train()) == {}


def test_nonsense_from_a_stranger():
    assert vanished_trains(None) is None and vanished_trains({"a": 1, "b": {"reason": "x", "no": 1}, "c": {"reason": LOST, "no": "1"}}) == {}


def test_what_the_game_is_told(monkeypatch):
    monkeypatch.setenv("BIS_LANGUAGE", "cs")
    departure = Departure()
    monkeypatch.setattr(vanish, "DEPARTURE", departure)
    item = {"no": 3, "key": "t1", "name": "Eva"}
    told = told_to_game({"eva": {**item, "reason": LEFT}, "jan": {**item, "reason": ENTRY}}, {**item, "reason": LOST})
    assert told["trains"] == {"eva": {"no": 3, "text": "Řidič Eva opustil místnost, a tak jeho vlak zmizel. Přenesli jsme tě do nejbližší stanice: {station}."}}
    assert told["own"]["key"] == "t1" and told["own"]["short"] == "Spojení bylo přerušené déle než 10 sekund, a tak tvůj vlak zmizel."
    assert "{name}" in told["room"] and told["stations"]["mustek"] == "Můstek"
    assert "own" not in told_to_game({}, {**item, "reason": LEFT})
    departure.left(None)
    assert departure.order() is None
    departure.left("t1")
    assert told_to_game({}, None)["own"]["text"].startswith("Po odchodu z místnosti tvůj vlak zmizel.")


@pytest.fixture
def net(monkeypatch):
    monkeypatch.setattr(vanish, "DEPARTURE", Departure())
    from bis_telemetry import peer_room
    monkeypatch.setattr(peer_room, "DEPARTURE", vanish.DEPARTURE)
    return Net(monkeypatch)


def crew(net, *names):
    """Everybody comes on foot and takes a train then."""
    players = [net.player(name) for name in names]
    for player in players:
        player.train = None
    players[0].open()
    for player in players[1:]:
        player.join()
    net.until(lambda: all(player.inside() == set(names) for player in players))
    net.run(2)
    for player in players:
        player.train = f"train-{player.name}"
    net.run(2)
    assert all(shown(player) == set(names) - {player.name} for player in players)
    return players


def shown(player):
    return {peer["name"] for peer in player.client.seen_peers() if peer["train"].get("class_name")}


def gone(player):
    return {item["name"]: item["reason"] for item in player.client.vanished()[0].values()}


def test_steam_leaving(net):
    a, b, c = crew(net, "Adam", "Bara", "Cyril")
    b.room.leave()
    net.run(1)
    assert vanish.DEPARTURE.order()["key"] == "train-Bara"
    for player in (a, c):
        assert shown(player) == {"Adam", "Cyril"} - {player.name} and gone(player) == {"Bara": LEFT}


def test_steam_the_administrator_leaves(net):
    a, b, c = crew(net, "Adam", "Bara", "Cyril")
    a.room.leave()
    net.run(3)
    for player in (b, c):
        assert shown(player) == {"Bara", "Cyril"} - {player.name} and gone(player) == {"Adam": LEFT}
    net.run(40)
    assert shown(b) == {"Cyril"} and shown(c) == {"Bara"}, "who stayed keeps the train"
    assert not b.client.vanished()[1] and not c.client.vanished()[1]


@pytest.mark.parametrize("who", ("Adam", "Bara"))
def test_steam_a_crash(net, who):
    players = {player.name: player for player in crew(net, "Adam", "Bara", "Cyril")}
    players.pop(who).crash()
    net.run(8)
    for player in players.values():
        assert who in shown(player), "it still stands there"
    net.run(7)
    for name, player in players.items():
        assert shown(player) == set(players) - {name} and gone(player) == {who: LOST}
        assert player.client.vanished()[1] is None


def test_steam_back_after_a_dropout(net):
    a, b, c = crew(net, "Adam", "Bara", "Cyril")
    for other in (a, c):
        net.cut.add(frozenset((b.me, other.me)))
    net.run(14)
    assert gone(a) == gone(c) == {"Bara": LOST} and shown(a) == {"Cyril"}
    net.cut.clear()
    for _ in range(4000):
        net.run(0.05)
        assert "Bara" not in shown(a) | shown(c), "never for a moment"
        if (b.client.vanished()[1] or {}).get("key") == "train-Bara" and len(b.inside()) == 3:
            break
    else:
        raise AssertionError("never told")
    b.train = None  # their game has taken it away
    net.run(3)
    assert b.client.vanished()[1] is None
    b.train = "new"
    net.run(3)
    assert "Bara" in shown(a) & shown(c)


def test_steam_a_short_dropout_changes_nothing(net):
    a, b, c = crew(net, "Adam", "Bara", "Cyril")
    for other in (a, c):
        net.cut.add(frozenset((b.me, other.me)))
    for _ in range(12):
        net.run(0.5)
        assert "Bara" in shown(a) & shown(c)
    net.cut.clear()
    for _ in range(60):
        net.run(0.5)
        assert "Bara" in shown(a) & shown(c) and b.client.vanished()[1] is None


def test_steam_entering_with_a_train(net):
    a, b = net.player("Adam"), net.player("Bara")
    a.train, b.train = "alone-a", "alone-b"
    a.open()
    net.run(1)
    assert a.client.vanished()[1]["reason"] == ENTRY, "the founder too, and also alone"
    a.train = None
    net.run(1)
    b.join()
    for _ in range(60):
        net.run(0.05)
        assert not shown(a), "nobody sees it"
    assert b.client.vanished()[1]["key"] == "alone-b" and gone(a) == {"Bara": ENTRY}


def test_steam_menu_frozen_and_ended_game(net):
    a, b, c = crew(net, "Adam", "Bara", "Cyril")
    b.more = {"connected": False}
    net.run(60)
    assert "Bara" in shown(a) & shown(c), "frozen or loading"
    b.more = {}
    net.run(1)
    b.more, b.train = {"world_id": "StartMenu"}, None
    net.run(1)
    assert gone(a) == {"Bara": MENU} and "Bara" not in shown(a) | shown(c)
    c.more = {"connected": False, "gone": True}
    net.run(9)
    assert "Cyril" in shown(a)
    net.run(3)
    assert gone(a) == {"Bara": MENU, "Cyril": LOST} and "Cyril" not in shown(a)


def test_steam_sent_away(net):
    a, b, c = crew(net, "Adam", "Bara", "Cyril")
    a.client.room_action("kick", b.id)
    net.run(1)
    assert vanish.DEPARTURE.order()["key"] == "train-Bara" and gone(c) == {"Bara": LEFT}


def test_relay(monkeypatch):
    from bis_telemetry import mp
    departure = Departure()
    monkeypatch.setattr(mp, "DEPARTURE", departure)
    relay = MpRelay("127.0.0.1", 0)
    relay.start()
    names = ("eva", "jan", "petr")
    players = {name: MpClient("127.0.0.1", relay.port, name, name) for name in names}
    trains = dict.fromkeys(names)
    stopped = set()

    def tell():
        for name, player in players.items():
            if name not in stopped:
                key = trains[name]
                player.publish({"type": "state", "player_id": name, "name": name, "world_id": "Metro", "connected": True, "consist": [],
                                "train": {"class_name": "BP_Train_C", "key": key} if key else {}})

    def wait(ready, seconds=5.0):
        deadline = time.monotonic() + seconds
        while not ready():
            assert time.monotonic() < deadline
            tell()
            time.sleep(0.02)

    def seen(name):
        return {peer["player_id"] for peer in players[name].seen_peers() if peer["train"].get("class_name")}

    try:
        for player in players.values():
            player.start()
        wait(lambda: all(player.connected for player in players.values()))
        started = time.monotonic()
        wait(lambda: time.monotonic() - started > 0.5)
        trains.update({name: f"t-{name}" for name in names})
        wait(lambda: seen("eva") == {"jan", "petr"})
        players["jan"].stop()
        stopped.add("jan")
        wait(lambda: {k: v["reason"] for k, v in players["eva"].vanished()[0].items()} == {"jan": LEFT}, 2.0)
        assert departure.order()["key"] == "t-jan" and seen("eva") == {"petr"}
        # Without a goodbye the train waits.
        stopped.add("petr")
        players["petr"].game_ended = True
        players["petr"].stop()
        started = time.monotonic()
        wait(lambda: time.monotonic() - started > 4)
        assert seen("eva") == {"petr"}
        wait(lambda: players["eva"].vanished()[0].get("petr", {}).get("reason") == LOST, 10.0)
        assert not seen("eva") and departure.order()["key"] == "t-jan"
    finally:
        for player in players.values():
            player.stop()
        relay.stop()


def test_nobody_sets_out_when_the_new_administrator_comes_after_the_train_has_vanished():
    """The room is taken over 12 s after the last word of the other half, which still runs."""
    desk = VanishDesk()
    desk.inherit({}, [{"player_id": "a", "connected": True, "train": {"class_name": "T", "key": "train-a"}}], {"a": "Adam", "b": "Bara"}, 112.0)
    desk.leave("a", LOST, 100.0)
    desk.update({"b": Seen("Bara", 0.0, {"connected": True})}, 112.0)
    assert desk.vanished["a"]["key"] == "train-a" and desk.unsure(112.0)
    assert desk.unsure(100.0 + SETTLE_S - 0.1) and not desk.unsure(100.0 + SETTLE_S)
