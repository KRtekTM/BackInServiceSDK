"""SDK 0.3 and 0.4 never share a room over Steam. The older side is the released code itself, taken from its tag."""

from __future__ import annotations

import importlib
import io
import random
import subprocess
import sys
import tarfile
from importlib.util import module_from_spec, spec_from_file_location
from pathlib import Path
from types import SimpleNamespace

import pytest
from fake_steam import Net, Player, Port

from bis_telemetry import room_list
from bis_telemetry.peer_room import RoomPlan
from bis_telemetry.room_list import permanent_rooms

RELEASED = "v25714832.0.3.260"
ROOT = Path(__file__).resolve().parents[1]


@pytest.fixture(scope="module")
def released(tmp_path_factory):
    """The package of the last 0.3 under a name of its own; it uses only relative imports."""
    packed = subprocess.run(["git", "archive", "--format=tar", RELEASED, "src/bis_telemetry"], cwd=ROOT, capture_output=True)
    if packed.returncode:
        pytest.skip(f"the tag {RELEASED} is not here")
    folder = tmp_path_factory.mktemp("released")
    with tarfile.open(fileobj=io.BytesIO(packed.stdout)) as tar:
        tar.extractall(folder, filter="data")
    package = folder / "src" / "bis_telemetry"
    spec = spec_from_file_location("bis_released", package / "__init__.py", submodule_search_locations=[str(package)])
    sys.modules["bis_released"] = module = module_from_spec(spec)
    spec.loader.exec_module(module)
    names = ("mp", "peer_room", "room_list")
    yield SimpleNamespace(**{name: importlib.import_module(f"bis_released.{name}") for name in names})
    for name in [name for name in sys.modules if name.split(".")[0] == "bis_released"]:
        del sys.modules[name]


class OldPort(Port):
    ad_class = None

    def list(self) -> None:
        self._later("rooms", [self.ad_class.from_data(ad.to_data(), ad.ad_id) for _, ad in self.net.ads.values()])


@pytest.fixture
def net(monkeypatch, released):
    net = Net(monkeypatch)
    fake = SimpleNamespace(time=net.clock.time, monotonic=net.clock.monotonic)
    monkeypatch.setattr(released.mp, "time", fake)
    monkeypatch.setattr(released.peer_room, "time", fake)

    def old_player(name: str) -> Player:
        player = Player(net, name, name)
        player.port.__class__, player.port.ad_class = OldPort, released.room_list.RoomAd
        player.room = released.peer_room.PeerRoom(player.port, name, clock=net.clock.monotonic, chance=random.Random(name))
        net.players.append(player)
        return player

    net.old_player = old_player
    return net


def choose(net: Net, player: Player, rooms, plans, key: str) -> None:
    """The same as the menu does: the copies this version can join, and a plan for a permanent room."""
    ads = [rooms.RoomAd.from_data(ad.to_data(), ad.ad_id) for _, ad in net.ads.values()]
    player.room.enter(rooms.find_room(ads, key), plan=plans.for_permanent(key) if rooms.permanent_room(key) else None)


def sides(net: Net, released, old_first: bool):
    old = (net.old_player("Stary"), released.room_list, released.peer_room.RoomPlan)
    new = (net.player("Novy"), room_list, RoomPlan)
    return (old, new) if old_first else (new, old)


@pytest.mark.parametrize("old_room", [True, False])
def test_a_room_of_the_other_version_is_shown_but_cannot_be_joined(net, released, old_room):
    (host, _, plans), (guest, rooms, _) = sides(net, released, old_room)
    host.room.enter([], plan=plans("Test", dict.fromkeys(room_list.RULES, True), "", 5))
    net.until(lambda: host.room.status == "inside" and net.ads)
    ads = [rooms.RoomAd.from_data(ad.to_data(), ad.ad_id) for _, ad in net.ads.values()]
    row = rooms.room_rows(ads)[-1]
    assert (row["name"], row["compatible"], row["cells"], row["about"]) == ("Test", False, [], "jiná verze SDK")
    # Only a newer SDK tells its player that it is the room that has to update.
    assert row.get("older", False) is old_room
    # The menu does not let the row be clicked. Who asks for it all the same ends at once.
    choose(net, guest, rooms, plans, ads[0].room_id)
    net.until(lambda: guest.room.error, 1.0)
    assert guest.room.error_reason == "no_connection"
    assert host.inside() == {host.name}


@pytest.mark.parametrize("old_room", [True, False])
def test_who_calls_a_room_of_the_other_version_is_told_why(net, released, old_room):
    """The list may be older than the room, so the host refuses as well."""
    (host, _, plans), (guest, rooms, _) = sides(net, released, old_room)
    host.room.enter([], plan=plans("Test", dict.fromkeys(room_list.RULES, True), "", 5))
    net.until(lambda: host.room.status == "inside" and net.ads)
    ((_, ad),) = net.ads.values()
    seen = rooms.RoomAd.from_data({**ad.to_data(), "protocol": str(rooms.ROOM_PROTOCOL)}, ad.ad_id)
    guest.room.enter([seen])
    net.until(lambda: guest.room.error, 5.0)
    assert guest.room.error_reason == "other_version" and "jinou verzi SDK" in guest.room.error
    net.run(20)
    assert host.room.status == "inside" and host.inside() == {host.name} and guest.me not in host.port.links


@pytest.mark.parametrize("old_first", [True, False])
@pytest.mark.parametrize("key", [room.id for room in permanent_rooms()])
def test_each_version_has_the_permanent_rooms_for_itself(net, released, key, old_first):
    first, second = sides(net, released, old_first)
    for player, rooms, plans in (first, second):
        choose(net, player, rooms, plans, key)
        net.until(lambda player=player: player.room.status == "inside" and player.port.ad)
    assert len(net.ads) == 2 and {ad.permanent for _, ad in net.ads.values()} == {key}
    for player, rooms, _ in (first, second):
        ads = [rooms.RoomAd.from_data(ad.to_data(), ad.ad_id) for _, ad in net.ads.values()]
        assert [ad.host for ad in rooms.find_room(ads, key)] == [player.me], "finds only its own"
    net.run(200)  # each side has looked for other copies of its room several times
    assert first[0].inside() == {first[0].name} and second[0].inside() == {second[0].name}


def test_a_new_administrator_comes_from_the_same_version(net, released):
    key = permanent_rooms()[0].id
    old = [net.old_player(name) for name in ("Stary", "Starsi")]
    new = [net.player(name) for name in ("Novy", "Novejsi")]
    for pair in zip(old, new):
        for player, rooms, plans in zip(pair, (released.room_list, room_list), (released.peer_room.RoomPlan, RoomPlan)):
            choose(net, player, rooms, plans, key)
            net.until(lambda player=player: player.room.status == "inside")
            net.run(3)
    assert old[0].inside() == {"Stary", "Starsi"} and new[0].inside() == {"Novy", "Novejsi"}
    old[0].crash()
    net.until(lambda: old[1].core is not None and old[1].port.ad, 60)
    new[0].crash()
    net.until(lambda: new[1].core is not None and new[1].port.ad, 60)
    net.run(200)
    assert old[1].inside() == {"Starsi"} and new[1].inside() == {"Novejsi"} and len(net.ads) == 2
