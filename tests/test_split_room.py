"""Who keeps the train when a room that fell apart is one again.

One rule: the half with more players stays, and of two equal ones the half that has kept its
administrator, unless it was the administrator's own computer that lost Steam or slept. Who
comes to the other half has dropped out and loses the train.
"""

from __future__ import annotations

import itertools

import pytest

from bis_telemetry import vanish
from bis_telemetry.room_list import RULES, RoomAd, better, find_room
from bis_telemetry.vanish import LOST, Departure
from fake_steam import Net
from test_vanish import crew, shown


@pytest.fixture
def net(monkeypatch):
    monkeypatch.setattr(vanish, "DEPARTURE", Departure())
    from bis_telemetry import peer_room
    monkeypatch.setattr(peer_room, "DEPARTURE", vanish.DEPARTURE)
    return Net(monkeypatch)


def pairs(*halves):
    """Nobody of one half hears anybody of another."""
    return {frozenset((one.me, other.me)) for a, b in itertools.combinations(halves, 2) for one in a for other in b}


def after(net, players, seconds=90):
    """The room is one again; tells who lost their train on the way, like a game that takes it away."""
    lost = set()
    for _ in range(round(seconds / 0.05)):
        net.run(0.05)
        for player in players:
            own = player.client.vanished()[1] if player.client else None
            if own and own["key"] == player.train:
                assert own["reason"] == LOST
                lost.add(player.name)
                player.train = None
    names = {player.name for player in players}
    assert all(player.inside() == names for player in players)
    assert sum(player.core is not None for player in players) == 1
    for player in players:
        assert shown(player) == names - lost - {player.name}, "everybody sees the same trains"
    return lost


@pytest.mark.parametrize("seed", range(3))
@pytest.mark.parametrize("silence", (12, 14, 17, 30, 70))
@pytest.mark.parametrize("names", (("Adam", "Bara"), ("Dana", "Bara")))
def test_of_two_players_the_administrator_stays(net, names, silence, seed):
    """Tried on Steam: the one who came back kept the train and the administrator lost a parked one."""
    net.random.seed(seed)
    a, b = crew(net, *names)
    net.run(seed)
    net.cut = pairs([a], [b])
    net.run(silence)
    net.cut = set()
    assert after(net, [a, b]) == {b.name}
    assert a.core, "the founder keeps the room"


@pytest.mark.parametrize("silence", (5, 7, 9))
def test_a_short_dropout_takes_nothing(net, silence):
    a, b = crew(net, "Adam", "Bara")
    net.cut = pairs([a], [b])
    net.run(silence)
    net.cut = set()
    assert after(net, [a, b]) == set()


@pytest.mark.parametrize("silence", (14, 30))
@pytest.mark.parametrize("halves, lost", (
    ((("Adam", "Cyril"), ("Bara",)), {"Bara"}),
    ((("Adam", "Bara"), ("Cyril", "Dana")), {"Cyril", "Dana"}),   # equal: the one with the administrator
    ((("Adam",), ("Bara", "Cyril")), {"Adam"}),                   # the administrator alone is who dropped out
    ((("Adam",), ("Bara", "Cyril", "Dana")), {"Adam"}),
    ((("Adam", "Bara"), ("Cyril", "Dana", "Emil")), {"Adam", "Bara"}),
    ((("Adam", "Bara"), ("Cyril",), ("Dana",)), {"Cyril", "Dana"}),  # each on their own
    ((("Adam",), ("Bara",), ("Cyril",)), {"Bara", "Cyril"}),
))
def test_more_players(net, halves, lost, silence):
    everybody = {player.name: player for player in crew(net, *sorted(itertools.chain(*halves)))}
    net.cut = pairs(*([everybody[name] for name in half] for half in halves))
    net.run(silence)
    net.cut = set()
    assert after(net, list(everybody.values()), 240) == lost


@pytest.mark.parametrize("why", ("steam", "sleep"))
def test_an_administrator_whose_own_computer_was_away_has_dropped_out(net, why):
    a, b = crew(net, "Adam", "Bara")
    net.cut = pairs([a], [b])
    if why == "steam":
        a.port._later("online", False)
    else:
        a.on = False
    net.run(20)
    net.cut, a.on = set(), True
    if why == "steam":
        a.port._later("online", True)
    assert after(net, [a, b]) == {"Adam"}


def test_the_second_dropout_goes_by_the_same_rule(net):
    a, b = crew(net, "Adam", "Bara")
    for _ in range(3):
        net.cut = pairs([a], [b])
        net.run(14)
        net.cut = set()
        assert after(net, [a, b]) == {"Bara"}
        b.train = "another"
        net.run(3)
        assert shown(a) == {"Bara"}


def test_also_when_the_administrator_is_not_the_first_one(net):
    """Adam has gone, so Bára runs the room and stays when Cyril drops out."""
    a, b, c = crew(net, "Adam", "Bara", "Cyril")
    a.crash()
    net.run(30)
    net.players.remove(a)
    net.cut = pairs([b], [c])
    net.run(14)
    net.cut = set()
    assert after(net, [b, c]) == {"Cyril"}


def ad(**changes):
    return RoomAd(**{"room_id": "a" * 32, "name": "Test", "players": 2, "max_players": 5, "host": "steam:1", "ad_id": 5,
                     "rules": dict.fromkeys(RULES, True), **changes})


def test_the_rule_is_the_same_from_both_sides():
    kept, taken = ad(ad_id=7), ad(ad_id=3, term=2, apart=1)
    for one, other in ((kept, taken), (ad(here=2, term=2, apart=1), ad(here=1, players=3)), (taken, ad(ad_id=4, term=2, apart=1))):
        assert better(one, other) and not better(other, one)
        assert find_room([other, one], "a" * 32)[0] == one
    copy = RoomAd.from_data(ad(here=2, apart=3).to_data(), 5)
    assert (copy.here, copy.apart) == (2, 3)
    for nonsense in ("", "x", "-1", "9" * 5000):
        assert RoomAd.from_data({**ad().to_data(), "half": nonsense}, 5) == ad()
