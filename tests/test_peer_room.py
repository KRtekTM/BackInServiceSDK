"""Rooms without a server, played by simulated players over a fake Steam."""

from __future__ import annotations

import json
import random

import pytest
from fake_steam import Net, state

from bis_telemetry import peer_room as pr
from bis_telemetry.radio import ANSWERS, MESSAGES
from bis_telemetry.i18n import LANGUAGES
from bis_telemetry.room_list import (
    RULES, RoomAd, find_room, local_name, permanent_rooms, room_rows, rule_states, rules_text, shown_name,
)
from bis_telemetry.roomrules import BlockList


@pytest.fixture
def net(monkeypatch):
    return Net(monkeypatch)


def crew(net, *names, **options):
    """A room opened by the first player, with all the others inside."""
    first, *others = (net.player(name) for name in names)
    first.open(**options)
    for player in others:
        player.join(password=options.get("password", ""))
    everybody = set(names)
    net.until(lambda: all(player.inside() == everybody for player in net.players))
    net.until(lambda: all(player.seen() == everybody - {player.name} for player in net.players))
    return first, *others


def admins(players):
    return [player.name for player in players if player.on and player.core is not None]


def test_players_see_each_other_directly(net):
    a, b, c = crew(net, "Adam", "Bara", "Cyril")
    assert admins(net.players) == ["Adam"]
    # A player cannot say they are somebody else.
    assert all("liar" not in player.inside() | player.seen() for player in net.players)
    before = c.client.peers()[b.id]["train"]["render_position"]["x"]
    net.run(1.0)
    assert 80 < c.client.peers()[b.id]["train"]["render_position"]["x"] - before < 120
    assert c.client.peers()[b.id]["consist"][2]["destination"] == "Hostivař"
    assert b.client.admin()["name"] == "Adam" and a.client.is_world_authority() and not b.client.is_world_authority()
    # The account of nobody is in what the dashboard and the game get.
    shown = json.dumps([b.client.players(), b.client.peers(), b.client.room(), b.client.admin(), a.client.blocked()])
    assert "steam:" not in shown


def test_positions_survive_lost_messages(net):
    net.loss = 0.3
    a, b = crew(net, "Adam", "Bara")
    for _ in range(40):
        net.run(0.25)
        x = b.client.peers()[a.id]["train"]["render_position"]["x"]
        assert abs(x - net.clock.now * 100) < 80


def test_near_positions_come_as_often_as_over_the_relay(net):
    a, b, far = crew(net, "Adam", "Bara", "Cyril")
    far.at = (150_000.0, 0.0)
    net.run(1)
    seen = {a.id: set(), far.id: set()}
    for _ in range(300):
        net.run(0.01, step=0.01)
        for player_id, numbers in seen.items():
            numbers.add(b.client.peers()[player_id]["seq"])
    assert 75 <= len(seen[a.id]) <= 100  # in three seconds
    assert 20 <= len(seen[far.id]) <= 40


def test_password_wrong_right_and_missing(net):
    a, b = net.player("Adam"), net.player("Bara")
    a.open(password="tajné")
    (row,) = [row for row in room_rows(ad for _, ad in net.ads.values()) if not row["permanent"]]
    assert row["password"] and "tajné" not in json.dumps([ad.to_data() for _, ad in net.ads.values()])
    for password, reason in (("", "password_needed"), ("špatné", "wrong_password")):
        b.ask(password=password)
        net.until(lambda: b.room.status == "list")
        assert b.room.error_reason == reason and "eslo" in b.room.error
    b.join(password="tajné")
    assert b.client.role() is None and a.client.role() == "host"


@pytest.mark.parametrize("silence", [5.5, 6.5, 8.0, 9.5, 12.0, 25.0])
@pytest.mark.parametrize("names", [("Adam", "Bara"), ("Adam", "Bara", "Cyril"), ("Dana", "Bara")])
@pytest.mark.parametrize("stalls", [True, False])
def test_password_is_no_obstacle_after_a_dropout(net, silence, names, stalls):
    """Seen in the game: who came back over the same connection was sent away for the missing password."""
    players = first, *others = crew(net, *names, password="tajné")
    pairs = {frozenset((first.me, other.me)) for other in others}
    if stalls:
        first.on = False  # the whole program of the administrator, the connection of Steam stays
    else:
        net.cut |= pairs
    for _ in range(round(silence / 0.05)):
        net.run(0.05)
        assert all(player.room.status == "inside" for player in players), "during the dropout"
    first.on = True
    net.cut -= pairs
    for _ in range(1600):
        net.run(0.05)
        assert all(player.room.status == "inside" for player in players), [player.room.error for player in players]
    assert all(player.inside() == set(names) for player in players) and len(admins(players)) == 1


@pytest.mark.parametrize("password", ["", "tajné"])
@pytest.mark.parametrize("silence", [6, 7, 9])
@pytest.mark.parametrize("names", [("Adam", "Bara"), ("Adam", "Bara", "Cyril")])
@pytest.mark.parametrize("stalls", [True, False])
def test_a_dropout_shorter_than_ten_seconds_does_not_split_the_room(net, silence, names, stalls, password):
    players = first, *others = crew(net, *names, password=password)
    pairs = {frozenset((first.me, other.me)) for other in others}
    room = first.client.room_id
    if stalls:
        first.on = False
    else:
        net.cut |= pairs
    for step in range(20 * (silence + 60)):
        if step == 20 * silence:
            first.on = True
            net.cut -= pairs
        net.run(0.05)
        assert first.core and not any(other.core for other in others), step / 20
        assert all(player.room.status == "inside" and player.client.room_id == room for player in players)
    assert all(player.inside() == set(names) for player in players)


@pytest.mark.parametrize("who", ["administrator", "guest"])
def test_the_train_of_somebody_gone_vanishes_ten_seconds_after_the_dropout(net, who):
    a, b, c = crew(net, "Adam", "Bara", "Cyril")
    net.run(5)
    gone, stays = (a, b) if who == "administrator" else (c, a)
    gone.crash()
    start = net.clock.now
    net.until(lambda: gone.id in (stays.client._vanished_trains or {}), seconds=30)
    # Without the administrator the others have to agree on a new one first.
    assert 9 < net.clock.now - start < (13 if who == "administrator" else 11.5)


@pytest.mark.parametrize("who", ["administrator", "guest"])
def test_no_train_is_held_longer_than_ten_seconds_after_the_dispatcher_vanished(net, who):
    a, b, c = crew(net, "Adam", "Bara", "Cyril")
    gone, stays = (a, b) if who == "administrator" else (c, a)
    gone.client.publish_dispatcher({"hold": []})
    net.until(lambda: (stays.client.dispatcher() or {}).get("by") == gone.id)
    net.run(5)
    gone.crash()
    start = net.clock.now
    net.until(lambda: stays.client.dispatcher() is None, seconds=30)
    # Without the administrator the others have to agree on a new one first.
    assert 9 < net.clock.now - start < (13 if who == "administrator" else 11.5)


def halves(net, a, b):
    """Two players on their own, each running the same room."""
    net.cut.add(frozenset((a.me, b.me)))
    net.until(lambda: a.inside() == {a.name} and b.inside() == {b.name} and a.core and b.core, seconds=40)


@pytest.mark.parametrize("password", ["", "tajné"])
@pytest.mark.parametrize("seed", range(8))
def test_room_split_in_two_is_one_again_soon(net, password, seed):
    net.random.seed(seed)
    a, b = crew(net, f"Adam{seed}", f"Bara{seed}", password=password)
    net.run(20)
    halves(net, a, b)
    net.run(seed)
    net.cut.clear()
    net.until(lambda: len(admins([a, b])) == 1 and a.inside() == b.inside() == {a.name, b.name}, seconds=30)
    net.run(60)
    assert len(admins([a, b])) == 1 and len(net.ads) == 1 and a.inside() == b.inside() == {a.name, b.name}


@pytest.mark.parametrize("action", ["kick", "block"])
@pytest.mark.parametrize("password", ["", "tajné"])
@pytest.mark.parametrize("names", [("Adam", "Bara"), ("Adam", "Bara", "Cyril")])
@pytest.mark.parametrize("silence", [4, 9, 14, 30])
def test_dropout_does_not_let_the_one_sent_away_back(net, action, password, names, silence):
    a, b, *others = crew(net, *names, password=password)
    net.cut |= {frozenset((other.me, b.me)) for other in (a, *others)}
    net.run(3)
    assert a.client.room_action(action, b.id)
    net.run(silence)
    net.cut.clear()
    for _ in range(2 * (55 - silence) if action == "kick" else 240):  # a kick lasts 60 s
        net.run(0.5)
        assert all("Bara" not in player.inside() for player in (a, *others)) and a.room.status == "inside"
    assert b.room.status == "list" and b.room.error_reason == {"kick": "kicked", "block": "blocked"}[action] and len(net.ads) == 1


@pytest.mark.parametrize("password", ("", "tajné"))
@pytest.mark.parametrize("who", ("administrator", "guest"))
@pytest.mark.parametrize("seconds", (0.5, 3, 8, 20, 30))
def test_when_the_helper_ends_the_player_comes_back_to_the_same_room(net, who, seconds, password):
    a, b, c = net.player("Adam"), net.player("Bara"), net.player("Cyril")
    a.open(password=password)
    room = a.client.room_id
    for player in (b, c):
        player.join(password=password)
    net.until(lambda: all(player.inside() == {"Adam", "Bara", "Cyril"} for player in (a, b, c)))
    lost = a if who == "administrator" else c
    lost.port.helper_ends(seconds)
    net.run(seconds)
    assert lost.room.status == "inside" and not (lost is c and c.core), "nobody without Steam becomes the administrator"
    for _ in range(400):
        net.run(0.5)
        assert lost is a or a.core and not c.core, "the room has its administrator all the time"
    assert all(player.inside() == {"Adam", "Bara", "Cyril"} for player in (a, b, c))
    assert {player.client.room_id for player in (a, b, c)} == {room} and len(net.ads) == 1
    assert [player.name for player in (a, b, c) if player.core] == ["Adam"], "the founder has it again"
    assert next(iter(net.ads.values()))[1].password is bool(password)


@pytest.mark.parametrize("connecting", (0.05, 2.5, 5))
@pytest.mark.parametrize("who", ("administrator", "guest"))
@pytest.mark.parametrize("seconds", (0.5, 3, 8, 15))
def test_only_one_administrator_when_the_helper_ends_and_there_are_two_players(net, who, seconds, connecting):
    a, b = net.player("Adam"), net.player("Bara")
    a.open(password="tajné")
    b.join(password="tajné")
    net.until(lambda: a.inside() == b.inside() == {"Adam", "Bara"})
    room, net.connect_s = a.client.room_id, connecting
    (a if who == "administrator" else b).port.helper_ends(seconds)
    for _ in range(1200):
        net.run(0.05)
        # An administrator away for longer than twelve seconds is replaced, as after any dropout.
        assert who == "administrator" and seconds + connecting > 11 or a.core and not b.core
    assert a.core and not b.core and len(net.ads) == 1
    assert a.inside() == b.inside() == {"Adam", "Bara"} and a.client.room_id == b.client.room_id == room


def test_the_administrator_who_is_really_gone_is_replaced_after_the_helper_ended(net):
    a, b = net.player("Adam"), net.player("Bara")
    a.open()
    b.join()
    net.until(lambda: a.inside() == b.inside() == {"Adam", "Bara"})
    b.port.helper_ends(1)
    a.crash()
    net.until(lambda: b.core is not None, seconds=20)


@pytest.mark.parametrize("action", ("kick", "block"))
def test_who_was_sent_away_meanwhile_does_not_come_back_with_a_new_helper(net, action):
    a, b, c = crew(net, "Adam", "Bara", "Cyril")
    c.port.helper_ends(4)
    net.run(2)
    assert a.client.room_action(action, c.id)
    net.run(30)
    assert c.room.status == "list" and c.room.error_reason == {"kick": "kicked", "block": "blocked"}[action]
    assert "Cyril" not in a.inside() | b.inside() and len(net.ads) == 1


def test_a_player_alone_keeps_the_room_and_it_is_in_the_list_again(net):
    a = net.player("Adam")
    a.open()
    a.port.helper_ends(5)
    net.run(4)
    assert a.core and not net.ads
    net.run(10)
    assert a.core and len(net.ads) == 1
    b = net.player("Bara")
    b.join()


def test_the_helper_ends_on_the_way_in(net):
    a, b = net.player("Adam"), net.player("Bara")
    a.open()
    b.ask()
    b.port.helper_ends(1)
    net.run(30)
    assert b.room.status == "list" and b.room.error and len(net.ads) == 1 and b.core is None
    b.join()


def test_full_room(net):
    a, b, c = net.player("Adam"), net.player("Bara"), net.player("Cyril")
    a.open(limit=2)
    b.join()
    c.ask()
    net.until(lambda: c.room.status == "list")
    assert c.room.error_reason == "full"
    b.room.leave()
    net.until(lambda: a.inside() == {"Adam"})
    c.join()


def test_kick_reaches_everybody_and_the_player_waits(net):
    a, b, c = crew(net, "Adam", "Bara", "Cyril")
    assert not b.client.room_action("kick", c.id)  # only the administrator
    b.room._to_core({"type": "room_action", "action": "kick", "target": c.id})
    net.run(1)
    assert c.room.status == "inside"
    assert a.client.room_action("kick", c.id)
    net.until(lambda: c.room.status == "list")
    assert c.room.error_reason == "kicked"
    net.until(lambda: b.inside() == {"Adam", "Bara"} and b.seen() == {"Adam"})
    net.until(lambda: c.me not in b.port.links and c.me not in a.port.links)
    c.ask()
    net.until(lambda: c.room.status == "list")
    assert c.room.error_reason == "kicked"


def test_block_holds_for_the_account_and_is_remembered(net, tmp_path):
    blocks = BlockList(tmp_path / "blocks.json")
    a, b = net.player("Adam", blocks=blocks), net.player("Bara")
    a.open()
    b.join()
    a.client.room_action("block", b.id)
    net.until(lambda: b.room.status == "list")
    assert b.room.error_reason == "blocked"
    assert [item["name"] for item in a.client.blocked()] == ["Bara"] and "steam" not in str(a.client.blocked())
    again = net.player("Jiné jméno", account="Bara2")
    again.port.me = again.me  # another account may come
    again.join()
    b.room.rename("Převlečená")
    b.ask()
    net.until(lambda: b.room.status == "list")
    assert b.room.error_reason == "blocked"
    assert "steam:Bara" in BlockList(tmp_path / "blocks.json")


@pytest.mark.parametrize("politely", [True, False])
def test_longest_present_player_takes_over(net, politely):
    a, b, c, d = crew(net, "Adam", "Bara", "Cyril", "Dana", password="heslo", ars_limits=False)
    world = {"world_id": "Metro", "epoch": 0, "game_time_sec": 36000.0, "metro_open": True, "events": ["Skalka"],
             "signals": {"S1": 2}, "gates": {"G1": False}}
    a.client.publish_world(world)
    net.until(lambda: (d.client.world_state() or {}).get("world_id") == "Metro")
    c.client.publish_gate_changes("Metro", {"G1": True})
    net.until(lambda: d.client.world_state()["gates"] == {"G1": True})
    a.client.room_action("kick", d.id)
    net.until(lambda: d.room.status == "list")
    net.run(2)
    since = net.clock.now
    old_term = b.client.term
    a.room.leave() if politely else a.crash()
    net.until(lambda: admins([b, c]) == ["Bara"] and c.client.admin() and c.client.admin()["name"] == "Bara",
              seconds=2 if politely else 12)
    net.until(lambda: c.inside() == {"Bara", "Cyril"} and c.seen() == {"Bara"}, seconds=20)
    state = c.client.world_state()
    assert state["signals"] == {"S1": 2} and state["gates"] == {"G1": True} and state["events"] == ["Skalka"]
    told = state["game_time_sec"] + (net.clock.time() * 1000 - state["clock_received_ms"]) / 1000
    assert abs(told - 36000 - (net.clock.now - since)) < 6
    assert c.client.server_config()["ars_limits"] is False
    assert b.client.term == old_term + 1 and b.client.role() == "admin" and c.client.role() is None
    # The one kicked before still has to wait and a stranger still needs the password.
    d.ask(password="heslo")
    net.until(lambda: d.room.status == "list")
    assert d.room.error_reason == "kicked"
    e = net.player("Eva")
    net.until(lambda: len(net.ads) == 1)
    e.ask()
    net.until(lambda: e.room.status == "list")
    assert e.room.error_reason == "password_needed"
    e.join(password="heslo")
    b.client.publish_world({**world, "epoch": b.client.world_epoch(), "signals": {"S1": 3}})
    net.until(lambda: c.client.world_state()["signals"] == {"S1": 3})
    net.run(3)
    texts = [notice["text"] for notice in c.client.notices()]
    assert "Novým správcem místnosti je hráč Bara." in texts
    assert "Hráč Bara se připojil." not in texts[-3:]


def test_paintings_keep_their_painter_and_are_scrubbed_also_after_a_new_administrator(net):
    a, b, c = crew(net, "Adam", "Bara", "Cyril")
    c.client.publish_graffiti("Metro", {"id": 1, "at": [1, 2, 3, 0, 90, 0], "part": 1})
    everybody = [a, b, c]
    net.until(lambda: all(player.client.graffiti() for player in everybody))
    number = a.client.graffiti()[0]["id"]
    assert all(player.client.graffiti()[0]["player_id"] == c.id for player in everybody)
    b.client.publish_scrub({"id": number, "part": 0})
    c.client.publish_scrub({"id": number, "part": 0.6})
    net.until(lambda: all(player.client.graffiti()[0]["part"] == 0.6 for player in everybody))
    a.room.leave()
    net.until(lambda: admins([b, c]) == ["Bara"] and c.inside() == {"Bara", "Cyril"}, seconds=20)
    assert c.client.graffiti()[0]["player_id"] == c.id
    c.client.publish_scrub({"id": number, "part": 0.2})
    net.until(lambda: b.client.graffiti()[0]["part"] == 0.2)
    c.client.publish_scrub({"id": number, "part": 0})
    net.until(lambda: not b.client.graffiti() and not c.client.graffiti())


def test_who_washes_brno_is_seen_with_the_bucket_until_it_is_done(net):
    a, b = crew(net, "Adam", "Bara")
    b.publishes = False
    for busy in (1, 2, None):
        told = state(b.at, net.clock.now)
        if busy:
            told["player_avatar"]["chore"] = busy
        b.client.publish(told)
        net.until(lambda: a.client.peers()[b.id]["player_avatar"].get("chore") == busy)


def test_two_administrators_in_a_row_disappear(net):
    a, b, c, d = crew(net, "Adam", "Bara", "Cyril", "Dana")
    a.crash()
    b.crash()
    net.until(lambda: admins([c, d]) == ["Cyril"] and d.client.admin() and d.client.admin()["name"] == "Cyril", seconds=40)
    net.until(lambda: d.inside() == {"Cyril", "Dana"}, seconds=30)


def test_a_player_alone_with_the_administrator_goes_on(net):
    a, b = crew(net, "Adam", "Bara")
    a.crash()
    net.until(lambda: admins([b]) == ["Bara"], seconds=20)
    net.until(lambda: len(net.ads) == 1)


def test_founder_gets_the_room_and_blocking_back(net):
    a, b, c, d = crew(net, "Adam", "Bara", "Cyril", "Dana")
    a.client.room_action("block", d.id)
    net.until(lambda: d.room.status == "list")
    net.run(2)
    a.room.leave()
    net.until(lambda: admins([b, c]) == ["Bara"] and c.client.admin()["name"] == "Bara")
    # The successor only kicks: also when their program says otherwise.
    b.client.room_action("block", c.id)
    net.run(1)
    assert c.room.status == "inside" and b.client.blocked() == []
    d.ask()
    net.until(lambda: d.room.status == "list")
    assert d.room.error_reason == "blocked"
    net.run(2)
    a.join()
    net.until(lambda: admins([a, b, c]) == ["Adam"])
    net.until(lambda: all(p.client.admin() and p.client.admin()["name"] == "Adam" for p in (a, b, c)))
    net.until(lambda: all(p.inside() == {"Adam", "Bara", "Cyril"} for p in (a, b, c)))
    assert a.client.role() == "host" and b.client.role() is None
    assert [item["name"] for item in a.client.blocked()] == ["Dana"]
    a.client.room_action("unblock", a.client.blocked()[0]["id"])
    net.run(3)
    d.join()


def test_events_of_the_administrator_hold_for_everybody_and_for_who_comes_later(net):
    a, b = crew(net, "Adam", "Bara")
    world = {"world_id": "Metro", "epoch": 0, "game_time_sec": 36000.0, "metro_open": True, "signals": {}, "gates": {}}
    told = lambda player: (player.client.world_state() or {}).get("events")
    a.client.publish_world({**world, "events": ["5", "9"]})
    net.until(lambda: told(b) == ["5", "9"])
    # What the game of another player drew is not taken.
    b.client.publish_world({**world, "events": ["12"]})
    # A game that does not say its events for a while changes nothing.
    a.client.publish_world({**world, "events": None, "game_time_sec": 36001.0, "signals": {"S": 1}})
    net.until(lambda: b.client.world_state()["signals"] == {"S": 1})
    c = net.player("Cyril")
    net.until(lambda: len(net.ads) == 1)
    c.join()
    net.until(lambda: told(c) is not None)
    assert told(a) == told(b) == told(c) == ["5", "9"]
    a.room.leave()
    net.until(lambda: admins([b, c]) == ["Bara"])
    net.run(3)
    assert told(b) == told(c) == ["5", "9"]
    a.join()
    net.until(lambda: admins([a, b, c]) == ["Adam"], seconds=20)
    net.run(3)
    assert told(a) == told(b) == told(c) == ["5", "9"]
    a.client.publish_world({**world, "epoch": a.client.world_epoch(), "events": []})
    net.until(lambda: told(b) == told(c) == [])


@pytest.mark.parametrize("loading_s", [0, 2, 9])
def test_the_time_of_the_room_runs_on_when_the_founder_returns_with_another(net, loading_s):
    """The game of the founder starts at its own time; the room does not go back to it."""
    a, b, c = crew(net, "Adam", "Bara", "Cyril")
    games = {}  # player -> (time of day, since when) in their game

    def play(seconds):
        for _ in range(round(seconds * 2)):
            for player, (start, since) in games.items():
                if player.on and player.client and net.clock.now >= since:
                    player.client.publish_world({
                        "world_id": "Metro", "epoch": player.client.world_epoch(), "metro_open": True, "events": [],
                        "game_time_sec": start + net.clock.now - since, "signals": {}, "gates": {}})
            net.run(0.5)

    def told(player):
        world = player.client.world_state()
        return world["game_time_sec"] + (net.clock.time() * 1000 - world["clock_received_ms"]) / 1000

    begin = net.clock.now
    for player in (a, b, c):
        games[player] = (57600.0, begin)
    play(5)
    a.room.leave()
    del games[a]
    play(270)
    a.join()
    games[a] = (57600.0, net.clock.now + loading_s)
    for _ in range(60):
        play(0.5)
        assert abs(told(c) - 57600 - (net.clock.now - begin)) < 4
    assert admins([a, b, c]) == ["Adam"]


def test_the_game_of_the_returning_founder_takes_over_the_room(net):
    """A game that has just begun knows neither the time nor the routes of the room."""
    a, b, c = crew(net, "Adam", "Bara", "Cyril")
    begin = net.clock.now
    room = {"S1": 3, "S2": 5}

    def publish(player, start, signals, world_id="Metro"):
        player.client.publish_world({"world_id": world_id, "epoch": player.client.world_epoch(), "metro_open": True, "events": [],
                                     "game_time_sec": start + net.clock.now - begin, "signals": signals, "gates": {}})
        net.run(0.5)

    def check():
        world = c.client.world_state()
        told = world["game_time_sec"] + (net.clock.time() * 1000 - world["clock_received_ms"]) / 1000
        assert abs(told - 43200 - (net.clock.now - begin)) < 4 and world["signals"] == room and world["world_id"] == "Metro"

    for player in (a, b):
        for _ in range(8):
            publish(player, 43200, room)
        if player is a:
            a.room.leave()
            net.until(lambda: admins([b, c]) == ["Bara"])
    a.join()
    net.until(lambda: admins([a, b, c]) == ["Adam"])
    net.run(1)
    check()
    # While the map is loading, the game already has a clock but no name of its map.
    for _ in range(4):
        publish(a, 57600, {}, None)
        check()
    for start in (57600, 57600, 57600):
        publish(a, start, {"S1": 5, "S2": 5})
        check()
    assert a.client.world_state()["clock_behind"] and a.client.world_state()["adopting"]
    for _ in range(4):
        publish(a, 43200, room)
        check()
    assert not a.client.world_state()["clock_behind"] and not a.client.world_state()["adopting"]
    # From now on it is again the game of the administrator that decides.
    for _ in range(22):
        publish(a, 43200, {"S1": 5, "S2": 5})
    assert c.client.world_state()["signals"] == {"S1": 5, "S2": 5}
    for _ in range(3):
        publish(a, 72000, {"S1": 5, "S2": 5})
    assert c.client.world_state()["game_time_sec"] > 71000


def test_a_founder_whose_game_cannot_take_over_the_signals_decides_after_a_while(net):
    a, b = crew(net, "Adam", "Bara")
    world = {"world_id": "Metro", "metro_open": True, "events": [], "game_time_sec": 43200.0, "gates": {}}
    for player, signals in ((a, {"S1": 3}), (b, {"S1": 3})):
        player.client.publish_world({**world, "epoch": player.client.world_epoch(), "signals": signals})
        net.run(1)
        if player is a:
            a.room.leave()
            net.until(lambda: admins([b]) == ["Bara"], seconds=20)
    a.join()
    net.until(lambda: admins([a, b]) == ["Adam"])
    for second in range(20):
        a.client.publish_world({**world, "epoch": a.client.world_epoch(), "signals": {"S1": 5}})
        net.run(1)
        if second in (3, 19):
            assert b.client.world_state()["signals"] == {"S1": 3 if second == 3 else 5}


def test_founder_who_disappears_right_after_the_return(net):
    a, b, c = crew(net, "Adam", "Bara", "Cyril")
    a.room.leave()
    net.until(lambda: admins([b, c]) == ["Bara"])
    a.join()
    net.until(lambda: b.core is None)
    a.crash()
    net.until(lambda: admins([b, c]) == ["Bara"] and b.inside() == c.inside() == {"Bara", "Cyril"}, seconds=40)
    net.until(lambda: b.seen() == {"Cyril"} and c.seen() == {"Bara"})


def test_nobody_sends_the_founder_away(net):
    a, b, c = crew(net, "Adam", "Bara", "Cyril")
    a.room.leave()
    net.until(lambda: admins([b, c]) == ["Bara"])
    net.run(3)
    a.join()
    b.client.room_action("kick", a.id)
    net.run(1)
    assert a.room.status == "inside"


def test_lost_connection_to_the_administrator_alone_does_not_split_the_room(net):
    a, b, c, d = crew(net, "Adam", "Bara", "Cyril", "Dana")
    net.cut.add(frozenset((a.me, b.me)))
    net.run(12)
    assert admins(net.players) == ["Adam"]
    net.cut.clear()
    net.until(lambda: b.room.admin == a.me and all(len(p.inside()) == 4 for p in net.players), seconds=40)
    assert admins(net.players) == ["Adam"]


def test_room_that_fell_apart_joins_again(net):
    a, b, c, d = crew(net, "Adam", "Bara", "Cyril", "Dana")
    for left in (a, b):
        for right in (c, d):
            net.cut.add(frozenset((left.me, right.me)))
    net.until(lambda: admins(net.players) == ["Adam", "Cyril"], seconds=30)
    net.cut.clear()
    net.until(lambda: len(admins(net.players)) == 1 and all(len(p.inside()) == 4 for p in net.players), seconds=240)
    assert len(net.ads) == 1


def test_permanent_room_is_opened_by_the_first_player(net):
    room = permanent_rooms()[1]
    a, b = net.player("Adam"), net.player("Bara")
    a.join(room.id, plan=pr.RoomPlan.for_permanent(room.id))
    net.until(lambda: net.ads)
    b.join(room.id, plan=pr.RoomPlan.for_permanent(room.id))
    assert admins(net.players) == ["Adam"] and a.client.role() == "admin"
    assert b.client.server_config()["ars_limits"] and not b.client.server_config()["train_collisions"]
    a.client.room_action("block", b.id)
    net.run(1)
    assert b.room.status == "inside"
    a.room.leave()
    net.until(lambda: admins(net.players) == ["Bara"])
    a.join(room.id)
    net.run(5)
    assert admins(net.players) == ["Bara"]  # nobody founded it, so nobody gets it back


def test_same_permanent_room_opened_twice_at_once(net):
    room = permanent_rooms()[0]
    players = [net.player(name) for name in ("Adam", "Bara", "Cyril", "Dana")]
    for player in players:
        player.ask(room.id, plan=pr.RoomPlan.for_permanent(room.id))
    net.until(lambda: len(admins(players)) == 4)
    net.until(lambda: len(admins(players)) == 1 and all(len(p.inside()) == 4 for p in players), seconds=240)
    net.run(3)
    assert len(net.ads) == 1 and next(iter(net.ads.values()))[1].players == 4


def test_ad_of_a_dead_room(net):
    room = permanent_rooms()[0]
    a, b = net.player("Adam"), net.player("Bara")
    a.join(room.id, plan=pr.RoomPlan.for_permanent(room.id))
    net.until(lambda: net.ads)
    stale = dict(net.ads)
    a.crash()
    net.ads.update(stale)
    b.join(room.id, plan=pr.RoomPlan.for_permanent(room.id))
    assert admins([b]) == ["Bara"]
    c = net.player("Cyril")
    c.room.enter([ad for _, ad in stale.values()])
    net.until(lambda: c.room.status == "list")
    assert c.room.error_reason == "no_connection"


def test_last_player_closes_the_room(net):
    a, b = crew(net, "Adam", "Bara")
    a.room.leave()
    net.until(lambda: admins([b]) == ["Bara"])
    b.room.leave()
    net.run(1)
    assert net.ads == {}


def test_players_are_called_as_on_steam(net):
    net.names = {"steam:1": "Karel", "steam:2": "Karel", "steam:3": "Jana"}
    a, b, c = (net.player(f"Z profilu {number}", account=str(number)) for number in (1, 2, 3))
    a.open()
    b.join()
    c.join()
    names = {a.id: "Karel", b.id: "Karel", c.id: "Jana"}
    net.until(lambda: all(player.client.names == names for player in (a, b, c)))
    net.until(lambda: all(player.seen() == {names[other.id] for other in (a, b, c) if other is not player} for player in (a, b, c)))
    assert [player.client.steam_name for player in (a, b, c)] == ["Karel", "Karel", "Jana"]
    # A name from the game or a claim to be somebody else changes nothing.
    b.room.rename("Jana")
    b.room._to_core({"type": "name", "name": "Jana"})
    net.run(2.0)
    assert a.client.names == c.client.names == names
    # A new name on Steam does.
    net.names["steam:3"] = "Hana"
    for player in (a, b, c):
        player.port.tell_name("steam:3")
    net.until(lambda: all(player.client.names[c.id] == "Hana" for player in (a, b, c)) and c.client.steam_name == "Hana")
    # The right one of two equal names is sent away.
    assert a.client.room_action("kick", b.id)
    net.until(lambda: b.room.status == "list" and a.client.names == {a.id: "Karel", c.id: "Hana"})


def test_nobody_vouched_for_is_unknown_and_a_successor_keeps_the_names(net):
    net.names = {"steam:1": "Karel", "steam:2": "Jana"}
    a, b, c = (net.player(f"Lhář {number}", account=str(number)) for number in (1, 2, 3))
    a.open()
    b.join()
    c.join()
    names = {a.id: "Karel", b.id: "Jana", c.id: "neznámý"}
    net.until(lambda: all(player.client.names == names for player in (a, b, c)))
    a.crash()
    net.until(lambda: admins(net.players) == ["Lhář 2"], 60)
    net.until(lambda: b.client.names == c.client.names == {b.id: "Jana", c.id: "neznámý"}, 60)


def test_the_administrator_cannot_call_somebody_else_differently(net):
    net.names = {"steam:1": "Karel", "steam:2": "Jana"}
    a, b = net.player("a", account="1"), net.player("b", account="2")
    a.open()
    b.join()
    b.client._store_players_locked([{"peer": a.me, "player_id": a.id, "name": "Jana", "joined": 1}])
    assert b.client.names == {a.id: "Karel"}


def test_people_in_a_station_go_directly(net):
    a, b, c = crew(net, "Adam", "Bara", "Cyril")
    people = [1, 1, 1, 10, 20, 30, 90, 0]
    b.client.publish_crowd("Metro", {"station": "5:5", "looks": ["man"]}, people)
    net.run(1)
    c.client.publish_crowd("Metro", {"station": "5:5", "looks": []}, [])
    net.until(lambda: any("crowd" in peer for peer in c.client.with_people(list(c.client.peers().values()))))
    (peer,) = [peer for peer in c.client.with_people(list(c.client.peers().values())) if "crowd" in peer]
    assert peer["player_id"] == b.id and peer["crowd"]["people"] == people
    assert c.client.station() == {"station": "5:5", "host": b.id} == b.client.station()
    b.client.publish_crowd("Metro", {"station": "5:5", "looks": ["man"]}, people * 2)
    net.run(0.5)
    assert len(c.client.with_people([{"player_id": b.id}])[0]["crowd"]["people"]) == 16
    b.client.publish_crowd("Metro", {"station": "", "looks": []}, [])
    net.until(lambda: c.client.station() == {"station": "5:5", "host": c.id})
    assert a.client.station() is None


def test_chat_and_options(net):
    a, b, c = crew(net, "Adam", "Bara", "Cyril")
    b.client.publish_radio({"text": "Ahoj"})
    net.until(lambda: any(item["text"] == "Ahoj" and item["name"] == "Bara" for item in c.client.radio()))
    a.core.set_ars_limits(False)
    net.until(lambda: c.client.server_config()["ars_limits"] is False)


PRAGUE, SQUARE = (120000.0, -150000.0), (948100.0, -949400.0)


def go(player, at):
    """On foot, without driving on by itself; ``None`` is a place nobody knows."""
    player.publishes = False
    point = at and {"x": at[0], "y": at[1], "z": 0.0}
    player.client.publish({"world_id": "Metro", "player_avatar": {"mode": "onfoot", "world_position": point}})


def heard(player, brno):
    return [item["text"] for item in player.client.radio(brno)]


@pytest.mark.parametrize("there", [("Adam", "Bara"), ("Bara", "Cyril")])
def test_radio_stays_in_brno_or_in_prague(net, there):
    """Adam is the administrator, whose computer does not know where the others are."""
    players = crew(net, "Adam", "Bara", "Cyril", "Dana")
    for player in players:
        go(player, None if player.name == "Dana" else SQUARE if player.name in there else PRAGUE)
    net.run(1)
    said = {True: [], False: []}
    for speaker in players:
        speaker.client.publish_radio({"text": f"Tady {speaker.name}"})
        net.run(6)
        said[speaker.name in there].append(f"Tady {speaker.name}")
        for player in players:
            here = player.name in there
            assert heard(player, here) == said[here] and heard(player, not here) == [], (speaker.name, player.name)


def test_radio_of_the_other_channel_is_not_found_later(net):
    a, b, c = crew(net, "Adam", "Bara", "Cyril")
    for player, at in ((a, PRAGUE), (b, SQUARE), (c, PRAGUE)):
        go(player, at)
    b.client.publish_radio({"text": "Z Brna"})
    net.run(6)
    c.client.publish_radio({"text": "Z Prahy"})
    net.run(6)
    go(b, PRAGUE)
    go(c, SQUARE)
    d = net.player("Dana")
    d.publishes = False
    d.join()
    net.until(lambda: "Dana" in a.inside())
    go(d, SQUARE)
    net.run(3)
    assert heard(b, False) == heard(c, True) == heard(d, True) == heard(d, False) == []
    b.client.publish_radio({"text": "Zase doma"})
    net.run(6)
    assert heard(a, False) == ["Z Prahy", "Zase doma"] and heard(b, False) == ["Zase doma"]
    assert heard(c, False) == ["Z Prahy"] and heard(c, True) == [], "Cyril is in Brno now"


@pytest.mark.parametrize("speaker", [0, 1])
@pytest.mark.parametrize("brno", [False, True])
def test_no_dispatcher_hears_brno(net, speaker, brno):
    players = crew(net, "Adam", "Bara", "Cyril", radio_actions=True)
    a, _, c = players
    go(a, PRAGUE)
    go(c, PRAGUE)
    go(players[speaker], SQUARE if brno else PRAGUE)
    order = next(iter(ANSWERS))
    players[speaker].client.publish_radio({"text": MESSAGES[order], "preset": 2})
    net.run(40)
    assert (ANSWERS[order] in heard(c, False)) == (not brno)
    assert heard(c, False) if not brno else not heard(c, False)
    if brno:
        assert a.core.radio_requests() == {} and a.client.radio_ask() is None


def test_what_was_said_during_a_dropout_comes_whole_and_in_order(net, monkeypatch):
    """Seen on Steam: of two messages that had waited for the connection only the first one came."""
    a, b, c = crew(net, "Adam", "Bara", "Cyril")
    sent, waiting = b.port.send, []
    monkeypatch.setattr(b.port, "send", lambda *what: waiting.append(what) if what[2] else None)
    for text in ("první", "druhá", "třetí"):
        b.client.publish_radio({"text": text})
        net.run(3)
    monkeypatch.setattr(b.port, "send", sent)
    for what in waiting:
        sent(*what)
    net.run(1)
    for player in (a, b, c):
        assert [item["text"] for item in player.client.radio()] == ["první", "druhá", "třetí"]
    b.client.publish_radio({"text": "moc"})
    b.client.publish_radio({"text": "rychle"})
    net.run(1)
    assert [item["text"] for item in a.client.radio()][3:] == ["moc"]


def test_a_strange_channel_is_prague(net):
    a, b, c = crew(net, "Adam", "Bara", "Cyril")
    for player, at in ((a, SQUARE), (b, PRAGUE), (c, PRAGUE)):
        go(player, at)
    for number, channel in enumerate(("A", "b", ["B"], {"B": 1}, 1, None)):
        b.client.publish_radio({"text": f"Zpráva {number}", "channel": channel})
        net.run(6)
    assert heard(c, False)[-1] == "Zpráva 5" and heard(a, True) == heard(c, True) == []


def test_35_players(net):
    names = [f"Hráč {number:02}" for number in range(1, 36)]
    players = [net.player(name, account=str(number)) for number, name in enumerate(names)]
    for number, player in enumerate(players):
        # Ten near each other, the others along the line.
        player.at = (number * 1000.0 if number < 10 else number * 60_000.0, 0.0)
    players[0].open()
    for player in players[1:]:
        player.ask()
    net.until(lambda: all(len(player.inside()) == 35 for player in players), seconds=20)
    net.until(lambda: all(len(player.seen()) == 34 for player in players), seconds=20)
    late = net.player("Pozdě")
    late.ask()
    net.until(lambda: late.room.status == "list")
    assert late.room.error_reason == "full"
    net.run(3)
    for player in players:
        player.port.sent_bytes.clear()
        player.port.sent = 0
    net.run(5)
    # Steam lets 256 KiB/s through one connection.
    assert max(max(player.port.sent_bytes.values()) for player in players) / 5 < 262_144 / 4
    totals = [sum(player.port.sent_bytes.values()) / 5 for player in players]
    assert max(totals) < 400_000
    near, far = players[1].port.sent_bytes[players[2].me], players[1].port.sent_bytes[players[34].me]
    assert near > 2 * far
    players[0].crash()
    net.until(lambda: admins(players) == [names[1]], seconds=15)
    net.until(lambda: all(len(player.inside()) == 34 and player.room.admin == players[1].me for player in players[1:]), seconds=30)
    net.run(5)
    assert all(player.room.status == "inside" and len(player.seen()) == 33 for player in players[1:])


# Strangers -----------------------------------------------------------------------


def test_flood_ends_the_connection(net):
    a, b, c = crew(net, "Adam", "Bara", "Cyril")
    for _ in range(600):
        c.port.send(a.me, bytes([pr.TO_PLAYER]) + b'{"alive":1}', True)
    net.until(lambda: a.inside() == {"Adam", "Bara"})
    assert admins([a, b]) == ["Adam"]


def test_nonsense_does_not_hurt(net):
    a, b, c = crew(net, "Adam", "Bara", "Cyril")
    rng = random.Random(7)
    bomb = pr.zlib.compress(b"[" * 5_000_000)
    messages = [
        b"", b"\x00", b"\xff" * 40, bytes([pr.TO_PLAYER | 4]) + bomb, bytes([pr.TO_CORE]) + b"[" * 100_000,
        *(bytes([kind]) + json.dumps(value).encode() for kind in range(4) for value in (
            [], {}, {"type": None}, {"type": "hello"}, {"type": "hello", "room": [], "protocol": 1},
            {"type": "successor", "peer": c.me, "room": a.client.room_id}, {"type": "welcome", "room": {}},
            {"type": "refused", "reason": "blocked"}, {"type": "world_host", "selected_host_id": c.id, "world_epoch": 9},
            {"type": "world_state", "world_id": {}, "signals": []}, {"type": "crowd", "crowd": []},
            {"type": "room_action", "action": "kick", "target": b.id}, {"type": "roster", "players": [1, {"peer": 5}]},
            {"row": {"seq": 10**9, "train": [], "consist": 5}}, {"row": {"seq": True}}, {"crowd": {"station": 5}},
            {"row": {"seq": 10**9, "consist": [{}] * 50}}, {"type": "name", "name": {}}, {"type": "heir", "blocked": 5},
        )),
        b'\x02{"row":{"seq":99999999,"train":{"speed":NaN}}}',
        *(bytes(rng.randrange(256) for _ in range(rng.randrange(200))) for _ in range(100)),
    ]
    for data in messages:
        for target in (a, b):
            c.port.send(target.me, data, True)
        net.run(0.05)
    net.run(2)
    assert a.room.status == b.room.status == "inside" and admins([a, b]) == ["Adam"]
    assert b.client.admin()["name"] == "Adam" and a.client.role() == "host" and "Bara" in a.seen() and "Adam" in b.seen()


def test_stranger_who_never_introduces_themselves_is_disconnected(net):
    a, b = crew(net, "Adam", "Bara")
    stranger = net.player("Cizí")
    net.run(0.2)
    for target in (a, b):
        stranger.port.connect(target.me)
    net.run(1)
    stranger.port.send(b.me, b'\x02{"row":{"seq":1,"train":{}}}', True)
    net.run(16)
    assert stranger.me not in a.port.links and stranger.me not in b.port.links
    assert a.inside() == {"Adam", "Bara"}


# The list ------------------------------------------------------------------------


def ad(**changes) -> RoomAd:
    values = {"room_id": "a" * 32, "name": "Večerní směna", "players": 3, "max_players": 10, "host": "steam:1", "ad_id": 5,
              "rules": dict.fromkeys(pr.RULES, False)}
    return RoomAd(**{**values, **changes})


def test_permanent_rooms_come_first_then_the_fullest():
    fixed = permanent_rooms()[2]
    rows = room_rows([ad(), ad(room_id="b" * 32, name="Plno", players=9), ad(room_id="c" * 32, name="Stará", players=30, max_players=35, protocol=99),
                      ad(room_id="d" * 32, permanent=fixed.id, name="cokoli", players=4, ad_id=8)])
    assert [row["name"] for row in rows] == ["Ostrý provoz", "Klidná směna", "Tvrdý náraz - pozor na AI vlaky!", "Volná trať",
                                             "Stará", "Plno", "Večerní směna"]
    assert [row["players"] for row in rows[:4]] == [0, 0, 4, 0]
    assert [row["compatible"] for row in rows] == [True] * 4 + [False, True, True]
    assert "steam" not in json.dumps(rows)
    assert rows[0]["cells"] == ["bez provozu", "zapnuty", "povoleny"] and rows[3]["cells"] == ["bez provozu", "vypnuty", "bez limitů"]
    assert rows[2]["cells"][0] == "v provozu" and rows[4]["cells"] == []


def test_copies_of_a_room_are_one_row():
    ads = [ad(players=2, ad_id=9), ad(players=5, ad_id=10, term=2), ad(players=2, ad_id=3)]
    rows = [row for row in room_rows(ads) if not row["permanent"]]
    assert len(rows) == 1 and rows[0]["players"] == 5
    assert [item.ad_id for item in find_room(ads, "a" * 32)] == [10, 3, 9]
    assert find_room(ads, permanent_rooms()[0].id) == []


@pytest.mark.parametrize("change", [
    {"players": "many"}, {"players": "-1"}, {"players": "11"}, {"max": "36"}, {"max": "0"}, {"name": " \n "}, {"room": "x"},
    {"host": "http://x"}, {"rules": "1"}, {"permanent": "neznámá"}, {"term": "0"}, {"players": "9" * 5000},
])
def test_nonsense_in_the_list_is_skipped(change):
    data = ad().to_data()
    assert RoomAd.from_data(data, 5) == ad()
    assert RoomAd.from_data(data | change) is None
    assert RoomAd.from_data({key: value for key, value in data.items() if key != next(iter(change))}) is None or "name" not in change


def test_a_stranger_cannot_change_a_permanent_room():
    fixed = permanent_rooms()[0]
    read = RoomAd.from_data(ad(permanent=fixed.id, name="Falešná", password=True).to_data())
    assert read.name == "Ostrý provoz" and read.rules == fixed.rules and not read.password


def test_a_room_of_players_says_who_keeps_it():
    fixed = permanent_rooms()[0]
    data = ad().to_data()
    assert "owner" not in data  # only the helper of Steam adds it
    read = [RoomAd.from_data(data | {"owner": "  Pepa\n z\u202e Brna "}, 1), RoomAd.from_data(data | {"room": "b" * 32}, 2),
            RoomAd.from_data(ad(permanent=fixed.id, room_id="c" * 32).to_data() | {"owner": "Pepa"}, 3)]
    rows = {row["key"]: row for row in room_rows(read)}
    assert rows["a" * 32]["owner"] == "Pepa z Brna"
    assert rows["b" * 32]["owner"] == "neznámý" and rows["b" * 32]["compatible"], "an older SDK does not say it"
    assert all("owner" not in row for row in rows.values() if row["permanent"])


@pytest.mark.parametrize(("name", "shown"), [
    ("Pepa", "Pepa"), ("a" * 24, "a" * 24), ("a" * 25, "a" * 24 + "…"), ("a" * 9000, "a" * 24 + "…"), ("漢" * 40, "漢" * 12 + "…"),
    ("<b>x</b> {0} %s", "<b>x</b> {0} %s"), ("a\u0301\u0301\u0301\u0301b", "a\u0301\u0301b"), ("\u202eabc\u200f", "abc"),
    ("", ""), (" \t\n", ""), ("\u200b\u2060", ""), ("\u3164\u2800", ""), ("\u0301", ""), (None, ""), (5, ""),
])
def test_a_name_from_a_stranger_fits_its_row(name, shown):
    assert shown_name(name, 24) == shown


def test_a_room_with_a_name_nobody_sees_is_not_in_the_list():
    assert RoomAd.from_data(ad().to_data() | {"name": "\u3164\u3164"}) is None
    assert RoomAd.from_data(ad().to_data() | {"name": "漢" * 90}).name.endswith("…")


def test_the_list_of_rooms_speaks_the_language_of_the_player(monkeypatch) -> None:
    monkeypatch.setenv("BIS_LANGUAGE", "de")
    own = ad(room_id="b" * 32, name="Klidná směna u Evy")
    permanent, *_, last = room_rows([own])
    assert (permanent["key"], permanent["name"], permanent["cells"]) == ("ostry-provoz", "Ernstbetrieb", ["keine", "an", "an"])
    assert last["name"] == "Klidná směna u Evy" and last["owner"] == "unbekannt", "players name their rooms themselves"
    assert local_name("Volná trať") == "Freie Strecke" and local_name("Volná trať 2") == "Volná trať 2"


@pytest.mark.parametrize("language", LANGUAGES)
def test_rules_of_a_room_fit_under_the_table_in_every_language(language, monkeypatch) -> None:
    monkeypatch.setenv("BIS_LANGUAGE", language)
    for rules in (dict.fromkeys(RULES, True), {}):
        assert max(map(len, rules_text(rules).split("\n"))) <= 120


def test_every_rule_of_a_room_is_said_in_words_on_and_off() -> None:
    on, off = rule_states(dict.fromkeys(RULES, True)), rule_states({})
    assert on == ["bez provozu AI vlaků", "kolize zapnuty", "limity ARS povoleny", "tunely osvětlené",
                  "se společnými cestujícími", "vybavení z obchodu", "chat zapnutý", "přímé interakce povoleny"]
    assert off == ["s provozem AI vlaků", "kolize vypnuty", "bez limitů ARS", "tunely tmavé",
                   "bez společných cestujících", "vybavení hned k dispozici", "chat vypnutý", "přímé interakce zakázány"]
    for rules in (dict.fromkeys(RULES, True), {}):
        lines = rules_text(rules).split("\n")
        assert ", ".join(lines) == ", ".join(rule_states(rules))
        assert len(lines) == 2 and max(map(len, lines)) < 105  # what fits under a room in the game, see ghost_rooms.lua
