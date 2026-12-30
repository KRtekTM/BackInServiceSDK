"""One route at a time in the depot, for the whole room."""

from __future__ import annotations

import itertools
import time

import pytest
from fake_steam import Net

from bis_telemetry import routes
from bis_telemetry.model import TelemetrySnapshot, TrainTelemetry
from bis_telemetry.mp import MpClient, MpRelay, route_owners, train_traffic
from bis_telemetry.routes import INSIDE, ROUTE, WAITS, RouteDesk, claims_of, codes_of, layout_of, signals_of
from bis_telemetry.vanish import SETTLE_S, VANISH_S

WAITING, SET, TRAIN = ({"85": stage} for stage in (WAITS, ROUTE, INSIDE))


@pytest.fixture
def net(monkeypatch):
    return Net(monkeypatch)


def owner(desk, claims, now, still_open=()):
    desk.update(claims.items(), still_open, now)
    return desk.owners.get("85")


def test_who_asks_first_has_it_until_the_train_is_out():
    desk = RouteDesk()
    assert owner(desk, {"eva": WAITING, "jan": WAITING}, 0) == "eva", "in the same moment too only one"
    assert owner(desk, {"eva": SET, "jan": WAITING}, 1) == "eva"
    assert owner(desk, {"eva": TRAIN, "jan": WAITING}, 500) == "eva", "however long it takes"
    assert owner(desk, {"eva": {}, "jan": WAITING}, 501) == "jan"
    assert owner(desk, {"eva": WAITING, "jan": {}}, 502) == "eva"


def test_a_route_that_cannot_be_set_does_not_hold_up_the_others():
    desk = RouteDesk()
    claims = {"eva": WAITING, "jan": WAITING}
    assert owner(desk, claims, 0) == owner(desk, claims, routes.TURN_S - 1) == "eva"
    assert owner(desk, claims, routes.TURN_S) == "jan"
    assert owner(desk, claims, 2 * routes.TURN_S) == "eva"
    assert owner(desk, {"eva": WAITING}, 1000) == "eva"
    # With a route it is no longer waiting.
    owner(desk, {"eva": SET, "jan": WAITING}, 1001)
    assert owner(desk, {"eva": SET, "jan": WAITING}, 1000 + 5 * routes.TURN_S) == "eva"


def test_who_is_gone_gives_it_back_after_a_while():
    desk = RouteDesk()
    owner(desk, {"eva": TRAIN}, 0)
    assert owner(desk, {"jan": WAITING}, routes.GONE_S - 1) == "eva"
    assert owner(desk, {"eva": SET, "jan": WAITING}, routes.GONE_S) == "eva", "came back in time"
    assert owner(desk, {"jan": WAITING}, 2 * routes.GONE_S) == "jan"


def test_a_silent_game_keeps_a_route_for_a_minute_and_a_standing_train_for_ever():
    desk = RouteDesk()
    owner(desk, {"eva": SET}, 0)
    assert owner(desk, {"eva": None, "jan": WAITING}, routes.SILENT_S - 1) == "eva"
    assert owner(desk, {"eva": None, "jan": WAITING}, routes.SILENT_S) == "jan"
    owner(desk, {"jan": TRAIN}, 61)
    assert owner(desk, {"jan": None, "eva": WAITING}, 9999) == "jan", "its train is in the way"
    assert owner(desk, {"eva": WAITING}, 9999) == "eva"


def test_signals_left_open_are_closed_before_the_next_one():
    desk = RouteDesk()
    owner(desk, {"eva": SET}, 0)
    assert owner(desk, {"jan": WAITING}, 10, {"85"}) is None and "85" in desk.closing()
    assert owner(desk, {"jan": WAITING}, 11) is None, "the other games show it in a moment"
    assert owner(desk, {"jan": WAITING}, 11 + routes.SHUT_S) == "jan" and not desk.closing()
    owner(desk, {}, 30, {"85"})
    assert owner(desk, {"eva": WAITING}, 300, {"85"}) is None, "never two signals open for two trains"
    owner(desk, {"eva": WAITING}, 301)
    assert owner(desk, {"eva": WAITING}, 301.2, {"85"}) is None, "open again"
    owner(desk, {"eva": WAITING}, 302)
    assert owner(desk, {"eva": WAITING}, 303) == "eva"


def test_a_new_administrator_closes_what_the_last_one_has_left():
    desk = RouteDesk()
    desk.inherit({}, 0, ("jan",), {"85"})
    assert owner(desk, {"eva": WAITING}, 1, {"85"}) is None and not desk.closing(), "it may be Jan's route"
    assert owner(desk, {"eva": WAITING, "jan": {}}, 2, {"85"}) is None and "85" in desk.closing()
    assert owner(desk, {"eva": WAITING, "jan": {}}, 100, {"85"}) is None
    assert owner(desk, {"eva": WAITING, "jan": {}}, 101) is None
    assert owner(desk, {"eva": WAITING, "jan": {}}, 102) == "eva"
    other = RouteDesk()
    other.inherit({}, 0, ("jan",), {"85"})
    assert owner(other, {"eva": WAITING, "jan": SET}, 1, {"85"}) == "jan" and not other.closing(), "it is"


def test_a_new_administrator_first_waits_for_everybody():
    desk = RouteDesk()
    desk.inherit({"80": "eva"}, 0, ("jan", "eva"))
    # Jan got the depot in the last moment of the old administrator, who told nobody else.
    desk.update([("ota", {"85": WAITS})], (), 1)
    assert "85" not in desk.owners, "somebody may have it who has not come yet"
    desk.update([("ota", {"85": WAITS}), ("jan", {"85": ROUTE})], (), 2)
    assert desk.owners == {"80": "eva", "85": "jan"}
    # A frozen game cannot say that its train stands inside.
    desk.update([("ota", {"80": WAITS}), ("jan", {}), ("eva", None)], (), 5 * routes.SILENT_S)
    assert desk.owners == {"80": "eva"}
    desk.update([("ota", {"80": WAITS}), ("eva", {"80": ROUTE})], (), 5 * routes.SILENT_S + 1)
    desk.update([("ota", {"80": WAITS}), ("eva", None)], (), 7 * routes.SILENT_S)
    assert desk.owners == {"80": "ota"}, "once it has said how it is, the usual minute"


def test_a_new_administrator_lends_again_after_a_while():
    desk = RouteDesk()
    desk.inherit({}, 0, ("jan",))
    desk.update([("ota", {"85": WAITS})], (), routes.GONE_S - 1)
    assert not desk.owners
    other = RouteDesk()
    other.inherit({}, 0, ("jan",))
    other.update([("ota", {"85": WAITS}), ("jan", {})], (), 1)
    assert other.owners == {"85": "ota"}, "at once when everybody is here"
    desk.update([("ota", {"85": WAITS})], (), routes.GONE_S)
    assert desk.owners == {"85": "ota"}


def test_the_owner_hears_that_somebody_waits():
    desk = RouteDesk()
    assert desk.update([("a", {"83": ROUTE}), ("b", {})], (), 0) and desk.shown() == {"83": "a"}
    assert desk.update([("a", {"83": ROUTE}), ("b", {"83": WAITS})], (), 1) and desk.shown() == {"83": "a", "83?": "b"}
    assert not desk.update([("a", {"83": ROUTE}), ("b", {"83": WAITS})], (), 60)
    desk.update([("a", {"83": WAITS}), ("b", {"83": WAITS})], (), 61)
    desk.update([("a", {"83": WAITS}), ("b", {"83": WAITS})], (), 76)
    assert desk.shown() == {"83": "b", "83?": "a"}, "whoever did not go is behind the others"


def test_the_turnback_and_the_depot_are_lent_apart():
    desk = RouteDesk()
    desk.update([("a", {"80": ""}), ("b", {"85": ""}), ("c", {"80": ""})], (), 0)
    assert desk.owners == {"80": "a", "85": "b"}
    desk.update([("a", {"80": "#"}), ("b", {}), ("c", {"80": ""})], (), 100)
    assert desk.owners == {"80": "a"}
    desk.update([("a", {}), ("b", {}), ("c", {"80": ""})], (), 101)
    assert desk.owners == {"80": "c"}
    assert claims_of(["80!", "81!", "86", "85"]) == {"80": "!", "81": "!", "85": ""}
    assert layout_of("8001") == layout_of("1520") == "80" and layout_of("1500") is None


def test_the_room_says_which_route_is_lent():
    """So that every game closes the signals of the line that lead into it."""
    assert claims_of(["832in1", "81!1out2", "84#", "=1487"]) == {"83": "", "81": "!", "84": "#"}
    assert codes_of(["832in1", "81!1out2", "84#", "=1487"]) == {"83": "2in1", "81": "1out2"}
    desk = RouteDesk()
    assert desk.update([("a", {"83": WAITS}), ("b", {"83": WAITS})], (), 0, codes={"a": {"83": "2in1"}, "b": {"83": "3out2"}})
    assert desk.shown() == {"83": "a", "83?": "b", "83=": "2in1"} == route_owners(desk.shown())
    desk.update([("a", None), ("b", {"83": WAITS})], (), 1)
    assert desk.shown()["83="] == "2in1", "a silent game still has it"
    heir = RouteDesk()
    heir.inherit(desk.shown(), 2)
    assert heir.owners == {"83": "a"} and heir.shown() == {"83": "a", "83=": "2in1"}
    desk.update([("a", {}), ("b", {"83": WAITS})], (), 3, codes={"b": {"83": "3out2"}})
    assert desk.shown() == {"83": "b", "83=": "3out2"}
    desk.update([("a", {}), ("b", {})], (), 4)
    assert desk.shown() == {}


def test_what_the_train_says_for_the_signals_of_the_others():
    told = train_traffic(TelemetrySnapshot(1, "", 0, True, claims=["83#2in1", "=1487", "nonsense", 5]), TrainTelemetry())
    assert told["claims"] == ["83#2in1"] and told["cover"] == 1487
    assert train_traffic(TelemetrySnapshot(1, "", 0, True, claims=["85"]), TrainTelemetry()).get("cover") is None


def test_the_signal_a_route_on_the_line_has_opened():
    told = train_traffic(TelemetrySnapshot(1, "", 0, True, claims=["83!2in1", "83@4532", "85@8501", "83@x"]), TrainTelemetry())
    assert told["claims"] == ["83!2in1", "83@4532"]
    assert claims_of(told["claims"]) == {"83": "!"}, "an older SDK skips it as well"
    assert signals_of(told["claims"]) == {"4532": "83"} and signals_of(None) == {}


def test_nonsense_is_no_claim():
    assert claims_of(["85", 5, "99!", "85?", None, "x"]) == {"85": ""} and claims_of("85") == claims_of(None) == {}


def test_never_two_owners_whatever_happens():
    """Every order of two drivers asking, driving, leaving and coming back."""
    steps = [{"eva": e, "jan": j} for e, j in itertools.product((None, {}, WAITING, SET, TRAIN), repeat=2)] + [{"eva": SET}, {"jan": SET}, {}]
    for chosen in itertools.product(steps, repeat=3):
        desk = RouteDesk()
        for number, claims in enumerate(chosen):
            had = desk.owners.get("85")
            now = owner(desk, claims, float(number))
            if had and now != had:
                assert claims.get(had) == {}, "only who needs it no more loses it"


def crew(net, *names):
    first, *others = (net.player(name) for name in names)
    first.open()
    for player in others:
        player.join()
    net.until(lambda: all(player.inside() == set(names) for player in net.players))
    return first, *others


def drives(player, claims, section=8551):
    player.traffic = {"section": section, "head": None, "busy": [], "claims": claims}


def shared(*players):
    """The owner of the depot as all of them know it."""
    known = [(player.client.route_owners() or {}).get("85") for player in players]
    return known[0] if len(set(known)) == 1 else known


@pytest.mark.parametrize("order", (("Adam", "Bara"), ("Bara", "Adam"), ("Bara", "Cyril")))
def test_steam_room_the_administrator_asks_like_everybody_else(net, order):
    players = {player.name: player for player in crew(net, "Adam", "Bara", "Cyril")}
    everybody, (first, second) = players.values(), (players[name] for name in order)
    net.run(1)
    assert shared(*everybody) is None
    drives(first, ["85"])
    drives(second, ["85"])
    net.run(2)
    got = shared(*everybody)
    assert got in (first.id, second.id)
    if got == second.id:
        first, second = second, first
    drives(first, ["85#"], 8501)
    net.run(40)
    assert shared(*everybody) == first.id
    drives(first, [], 8521)
    net.run(2)
    assert shared(*everybody) == second.id


@pytest.mark.parametrize("politely", (True, False))
def test_a_new_administrator_goes_on_with_the_route(net, politely):
    a, b, c = crew(net, "Adam", "Bara", "Cyril")
    drives(c, ["85!"])
    net.run(2)
    drives(b, ["85"])
    a.room.leave() if politely else a.crash()
    for _ in range(300):
        net.run(0.1)
        assert (b.client.route_owners() or {}).get("85") in (c.id, None), "never Bara while Cyril has the route"
    assert shared(b, c) == c.id
    drives(c, [])
    net.run(2)
    assert shared(b, c) == b.id


@pytest.mark.parametrize("politely", (True, False))
def test_the_route_of_an_administrator_who_is_gone_ends(net, politely):
    a, b, c = crew(net, "Adam", "Bara", "Cyril")
    drives(a, ["85!"])
    net.run(2)
    drives(c, ["85"])
    a.room.leave() if politely else a.crash()
    net.run(5)
    if politely:
        assert shared(b, c) == c.id, "the train and its route end at once"
    else:
        assert (c.client.route_owners() or {}).get("85") != c.id
    net.run(35)
    assert shared(b, c) == c.id


# The depot, the turnback behind Dejvicka and one on the line: what the driver says, and his open signals.
PLACES = {"85": (["85!"], ("8502", "8520", "8521")), "80": (["80!"], ("1520",)), "83": (["83!2in1", "83@4532"], ("4532",))}


@pytest.mark.parametrize("layout", PLACES)
@pytest.mark.parametrize("who", ("administrator", "guest"))
@pytest.mark.parametrize("how", ("menu", "politely", "crash", "blocked"))
def test_nobody_gets_the_route_while_the_signals_of_who_is_gone_are_open(net, layout, who, how):
    """Every game has signals of its own: the administrator's does what the room asks for, the others show his."""
    if who == "administrator" and how == "blocked":
        pytest.skip("nobody can block the administrator")
    players = crew(net, "Adam", "Bara", "Cyril")
    a, b, c = players
    gone = a if who == "administrator" else b
    stays = [player for player in players if player is not gone]
    claims, opens = PLACES[layout]
    games = {player: dict.fromkeys(("8501", *opens), 5) for player in players}

    def step():
        for player, signals in games.items():
            if not player.on or player.client is None or player.more:
                continue
            world = player.client.world_state() or {}
            if player.client.is_world_authority():
                signals.update({key: request[1] for key, request in (world.get("signal_requests") or {}).items()})
                player.client.publish_world({"world_id": "Metro", "epoch": player.client.world_epoch(), "metro_open": True, "events": [],
                                             "signals": dict(signals), "gates": {}, "game_time_sec": 36000.0})
            else:
                signals.update(world.get("signals") or {})
        net.run(0.1)

    for _ in range(10):
        step()
    drives(gone, claims)
    games[gone].update(dict.fromkeys(opens, 3))
    if who == "guest":
        gone.client.publish_signal_changes("Metro", dict.fromkeys(opens, 3))
    for _ in range(20):
        step()
    assert all(games[player][opens[0]] == 3 for player in players)
    drives(c, [layout])
    for _ in range(10):
        step()
    if how == "menu":
        gone.more = {"world_id": "StartMenu"}
        for _ in range(10):
            step()
    if how == "crash":
        gone.crash()
    elif how == "blocked":
        assert a.client.room_action("block", gone.id) is not False
    else:
        gone.room.leave()
    lent = False
    for _ in range(400):
        step()
        for player in stays:
            if (player.client.route_owners() or {}).get(layout) == c.id:
                lent = True
                assert all(games[other][key] == 5 for other in stays for key in opens), "his signals are still open"
    assert lent and all((player.client.route_owners() or {}).get(layout) == c.id for player in stays)


@pytest.mark.parametrize("founder_asks", (True, False))
@pytest.mark.parametrize("cut_s", (1, 4, 7, 9, 10, 11, 12, 15, 19, 21, 24, 35, 60))
def test_a_room_in_two_halves_and_together_again(net, cut_s, founder_asks):
    """As in the game on 2026-12-30: each half has an administrator, who for a while lends nothing new."""
    players = a, b = crew(net, "Adam", "Bara")
    has, waits = (b, a) if founder_asks else (a, b)
    a.train = b.train = None
    net.run(1)
    a.train, b.train = "train-a", "train-b"
    drives(has, ["85#"], 8520)
    net.run(2)
    drives(waits, ["85"])
    net.run(2)
    assert shared(a, b) == has.id
    trains = {player: player.train for player in players}
    apart = net.clock.now
    net.cut.add(frozenset((a.me, b.me)))
    together, held = None, {player: False for player in players}
    for _ in range(round((cut_s + 160) / 0.05)):
        net.run(0.05)
        now = net.clock.now
        if now - apart >= cut_s:
            net.cut.clear()
            # Two rooms find each other in the public list, which they read about once a minute.
            one = len(a.inside()) == len(b.inside()) == 2 and (a.core is None) != (b.core is None)
            together = (together or now) if one else None
        for player in players:
            owners = player.client.route_owners() or {}
            held[player] |= routes.HOLD in owners
            told = player.client.vanished()[1]
            if told and told["key"] == trains[player]:
                player.train = None  # the game takes it away
                drives(player, [])
            if player is waits and owners.get("85") == waits.id and together is None:
                assert now - apart >= SETTLE_S - 1 or has.train is None, "the other train may still be there"
        if together and now - together > 3:
            assert not all(player.train and (player.client.route_owners() or {}).get("85") == player.id for player in players)
    assert together and len(a.inside()) == len(b.inside()) == 2
    assert routes.HOLD not in a.client.route_owners() and routes.HOLD not in b.client.route_owners(), "not for ever"
    if cut_s <= 4:
        assert a.train and b.train and shared(a, b) == has.id
    if cut_s <= 9:
        assert not (a.train is None and b.train is None)
    if cut_s >= 15:
        assert held[a] and held[b] and (a.train is None) != (b.train is None), "one of the trains stays"
        assert shared(a, b) == (waits.id if waits.train else has.id if has.train and has.traffic["claims"] else None)


@pytest.mark.parametrize("who", ("administrator", "guest"))
@pytest.mark.parametrize("seconds", (0.5, 4, 8, 12, 20, 30))
def test_never_two_routes_when_the_helper_of_the_owner_ends(net, seconds, who):
    a, b, c = crew(net, "Adam", "Bara", "Cyril")
    has, waits = (a, c) if who == "administrator" else (b, c)
    a.train = b.train = c.train = None
    net.run(1)
    for place, player in enumerate((a, b, c)):
        player.at, player.train = (0.0, place * 1_000_000.0), f"train-{player.name}"  # far from each other
    drives(has, ["85#"], 8520)
    net.run(2)
    drives(waits, ["85"])
    net.run(2)
    assert shared(a, b, c) == has.id
    has.port.helper_ends(seconds)
    ended = net.clock.now
    for _ in range(round(200 / 0.05)):
        net.run(0.05)
        told = has.client.vanished()[1]
        if told and told["key"] == f"train-{has.name}":
            has.train = None  # the game takes it away
            drives(has, [])
        if (waits.client.route_owners() or {}).get("85") == waits.id:
            assert has.train is None or net.clock.now - ended >= VANISH_S, "his train is still there for everybody"
        if net.clock.now - ended > seconds + 60 and has.train:
            assert (waits.client.route_owners() or {}).get("85") != waits.id
    assert len({player.client.room_id for player in (a, b, c)}) == 1 and shared(a, b, c) == (has.id if has.train else waits.id)


def test_for_a_while_nothing_new_is_lent_when_somebody_drops_out(net):
    a, b, c = crew(net, "Adam", "Bara", "Cyril")
    a.train = b.train = c.train = None
    net.run(1)
    b.train, c.train = "train-b", "train-c"
    net.run(2)
    b.crash()
    crashed = net.clock.now
    net.run(3)
    drives(c, ["85"])
    while net.clock.now - crashed < SETTLE_S - 1:
        net.run(0.5)
        assert "85" not in c.client.route_owners()
    net.run(3)
    assert shared(a, c) == c.id
    # Who leaves in peace holds up nobody.
    drives(c, [])
    net.run(2)
    d = net.player("Dana")
    d.join()
    net.run(2)
    d.room.leave()
    drives(c, ["85"])
    net.run(2)
    assert shared(a, c) == c.id


@pytest.mark.parametrize("layout, opens", (("81", "1500"), ("82", "4528"), ("83", "4532"), ("84", "4535")))
def test_the_founder_who_comes_back_does_not_know_the_route_he_left(net, layout, opens):
    """He goes to the menu with a route and founds the room again. His new game knows of no route
    and takes no notice of what the room asked for before it began, but the signal is still open."""
    a, b = crew(net, "Adam", "Bara")
    signals, old, plays = {opens: 5}, set(), True

    def play(seconds):
        end = net.clock.now + seconds
        while net.clock.now < end:
            world = a.client.world_state() or {} if a.client is not None and a.client.is_world_authority() else None
            if plays and world is not None:
                if world.get("adopting"):
                    signals.update(world.get("signals") or {})
                requests = world.get("signal_requests") or {}
                if "new" in old:
                    old.clear()
                    old.update(request[0] for request in requests.values())
                signals.update({key: request[1] for key, request in requests.items() if request[0] not in old})
                a.client.publish_world({"world_id": "Metro", "epoch": a.client.world_epoch(), "metro_open": True, "events": [],
                                        "signals": dict(signals), "gates": {}, "game_time_sec": 36000.0})
            net.run(0.1)

    play(1)
    drives(a, [f"{layout}!2in1", f"{layout}@{opens}"], 1111)
    signals[opens] = 3
    play(3)
    assert b.client.world_state()["signals"][opens] == 3
    plays, a.more = False, {"world_id": "StartMenu"}
    play(9)
    a.room.leave()
    net.until(b.client.is_world_authority)
    a.join()
    net.until(lambda: a.client.is_world_authority())
    play(20)
    plays, a.more, signals = True, {}, {opens: 5}
    old.add("new")
    drives(a, [], None)
    play(20)
    assert signals[opens] == b.client.world_state()["signals"][opens] == 5


def test_the_next_administrator_knows_which_warnings_the_sdk_has_set(net):
    """1514 shows one from the beginning, the game wants it so."""
    a, b = crew(net, "Adam", "Bara")
    signals = {"1498": 4, "1499": 6, "1514": 4}

    def play(seconds):
        end = net.clock.now + seconds
        while net.clock.now < end:
            for player in (a, b):
                if player.client is not None and player.client.is_world_authority():
                    player.client.publish_world({"world_id": "Metro", "epoch": player.client.world_epoch(), "metro_open": True, "events": [],
                                                 "signals": dict(signals), "gates": {}, "game_time_sec": 36000.0})
            net.run(0.1)

    def told(player):
        return {key for key in player.client.route_owners() if key.startswith("^")}

    play(2)
    drives(b, ["^1514"], None)
    play(2)
    assert not told(a) and not told(b), "only the administrator's game sets the signals"
    drives(b, [], None)
    drives(a, ["^1498"], None)
    play(2)
    assert told(a) == told(b) == {"^1498"}
    a.room.leave()
    net.until(b.client.is_world_authority)
    play(5)
    assert told(b) == {"^1498"}
    signals.update({"1498": 1, "1499": 1})
    play(2)
    assert not told(b)


def test_the_next_administrator_hears_of_all_open_signals(net):
    a, b, c = crew(net, "Adam", "Bara", "Cyril")
    with a.core.lock:
        a.core._line_routes = {"4532": ("83", c.id), "2532": ("82", c.id), "4530": ("83", b.id)}
    assert a.core.heir()["line_routes"] == {c.id: ["83@4532", "82@2532"], b.id: ["83@4530"]}


def test_a_frozen_game_and_a_crash(net):
    a, b, c = crew(net, "Adam", "Bara", "Cyril")
    drives(b, ["85#"], 8520)
    net.run(2)
    drives(c, ["85"])
    b.publishes = False
    net.run(20)
    assert shared(a, c) == b.id
    b.crash()
    net.until(lambda: shared(a, c) == c.id, seconds=30)


def test_relay_refuses_the_second_route_also_from_an_older_sdk():
    relay = MpRelay("127.0.0.1", 0)
    relay.start()
    host, eva, jan = (MpClient("127.0.0.1", relay.port, name, name) for name in ("host", "eva", "jan"))

    def wait(ready):
        deadline = time.monotonic() + 5
        while not ready() and time.monotonic() < deadline:
            time.sleep(0.02)
        assert ready()

    def tells(player, **traffic):
        player.publish({"type": "state", "player_id": player.player_id, "name": player.name, "world_id": "Metro", "consist": [],
                        "train": {"class_name": "BP_Train_C", "traffic": {"section": 8551, "head": None, "busy": [], **traffic}}})

    try:
        for player in (host, eva, jan):
            player.start()
            wait(lambda: player.connected)
        host.publish_world({"epoch": 0, "world_id": "Metro", "signals": {"8501": 5, "8502": 5, "8521": 5}, "gates": {}})
        tells(eva, claims=["85"])
        wait(lambda: host.route_owners() == jan.route_owners() == {"85": "eva"})
        # Jan's older SDK knows nothing of it, but the room does not show the route.
        tells(jan)
        eva.publish_signal_changes("Metro", {"8501": 3, "8521": 3})
        jan.publish_signal_changes("Metro", {"8502": 3, "8521": 3})
        wait(lambda: len((jan.world_state() or {}).get("signal_refusals") or {}) == 2)
        assert {item[1] for item in jan.world_state()["signal_refusals"].values()} == {"jan"}
        time.sleep(0.3)
        assert "8502" not in host.world_state()["signal_requests"]
        # Nor does Jan's Stop end the route of Eva.
        jan.publish_signal_changes("Metro", {"8521": 5})
        time.sleep(0.4)
        assert host.world_state()["signal_requests"]["8521"][1] == 3
        tells(eva, claims=[], section=8521)
        wait(lambda: host.route_owners() == {})
    finally:
        for player in (host, eva, jan):
            player.stop()
        relay.stop()


def test_the_host_of_a_relay_blocks_the_administrator_who_has_a_route():
    """In a Steam room the founder is the administrator; at the relay somebody else can be."""
    relay = MpRelay("127.0.0.1", 0)
    relay.start()
    eva, jan, ota = clients = [MpClient("127.0.0.1", relay.port, name, name) for name in ("eva", "jan", "ota")]
    signals = {client: {"8501": 5, "8502": 5, "8520": 5, "8521": 5} for client in clients}
    claims = {eva: ["85!"], jan: ["85"], ota: []}

    def step():
        for client in clients:
            if not client.connected:
                continue
            client.publish({"type": "state", "player_id": client.player_id, "name": client.name, "world_id": "Metro", "consist": [],
                            "train": {"class_name": "BP_Train_C", "traffic": {"section": 8551, "head": None, "busy": [], "claims": claims[client]}}})
            world = client.world_state() or {}
            if client.is_world_authority():
                signals[client].update({key: request[1] for key, request in (world.get("signal_requests") or {}).items()})
                client.publish_world({"epoch": client.world_epoch(), "world_id": "Metro", "signals": dict(signals[client]), "gates": {}})
            else:
                signals[client].update(world.get("signals") or {})
        time.sleep(0.05)

    def wait(ready):
        deadline = time.monotonic() + 8
        while not ready() and time.monotonic() < deadline:
            step()
        assert ready()

    try:
        for client in clients:
            client.start()
            wait(lambda: client.connected)
        wait(eva.is_world_authority)
        signals[eva].update({"8502": 3, "8520": 3, "8521": 3})
        wait(lambda: jan.route_owners() == {"85": "eva", "85?": "jan"} and signals[ota]["8502"] == signals[jan]["8502"] == 3)
        assert relay.room_action("block", "eva")
        wait(lambda: not eva.connected)
        for _ in range(200):
            lent = (jan.route_owners() or {}).get("85") == "jan"
            assert not lent or signals[jan]["8502"] == signals[ota]["8502"] == 5, "her signals are still open"
            if lent:
                break
            step()
        assert lent
        assert all(signals[client][key] == 5 for client in (jan, ota) for key in signals[client])
    finally:
        for client in clients:
            client.stop()
        relay.stop()
