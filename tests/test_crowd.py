import json
import time
from pathlib import Path

from bis_telemetry.crowd_room import Crowds, CrowdView, crowd
from bis_telemetry.mock import mock_snapshot
from bis_telemetry.mp import GhostFeed, MpClient, MpRelay, extract_local_state

HERE, THERE = "749:-598", "89:-207"
PERSON = [5, 1, 1, 7000, -5900, 480, 90, 0]


def _wait_for(condition) -> bool:
    deadline = time.monotonic() + 3
    while time.monotonic() < deadline:
        if condition():
            return True
        time.sleep(0.02)
    return False


def _told(station: str, people=()) -> dict:
    return {"station": station, "looks": ["f090"], "people": list(people)}


def test_only_sound_lists_of_people_are_passed_on() -> None:
    assert crowd({"station": HERE, "looks": ["f090"]}, PERSON) == _told(HERE, PERSON)
    assert crowd({"station": "", "looks": []}, PERSON) == {"station": "", "looks": [], "people": []}
    assert crowd(None, PERSON) is None
    assert crowd({"station": HERE, "looks": ["f090"]}, PERSON[:-1]) is None
    assert crowd({"station": HERE, "looks": ["f090"]}, PERSON * 121) is None
    assert crowd({"station": HERE, "looks": ["../x"]}, PERSON) is None
    assert crowd({"station": HERE, "looks": ["f090"]}, [*PERSON[:-1], "1"]) is None


def test_station_belongs_to_who_came_first_and_passes_on() -> None:
    crowds = Crowds()
    assert crowds.update("eva", "map", _told(HERE)) == (True, set())
    assert crowds.update("karel", "map", _told(HERE)) == (True, set())
    assert crowds.update("eva", "map", _told(HERE, PERSON)) == (False, set())
    assert crowds.host("karel") == "eva" and crowds.others("karel") == {"eva"}
    assert crowds.state("karel") == {"station": HERE, "host": "eva", "crowds": {"eva": _told(HERE, PERSON)}}
    crowds.update("petr", "other map", _told(HERE))
    assert crowds.host("petr") == "petr" and crowds.others("petr") == set()
    # Who leaves and returns waits behind the others.
    assert crowds.update("eva", "map", _told(THERE)) == (True, {"karel"})
    assert crowds.host("karel") == "karel" and crowds.host("eva") == "eva"
    crowds.update("eva", "map", _told(HERE))
    assert crowds.host("eva") == "karel"
    assert crowds.leave("karel") == {"eva"} and crowds.host("eva") == "eva"
    assert crowds.update("eva", "map", _told("")) == (False, set()) and crowds.host("eva") is None


def test_view_ignores_people_of_another_station() -> None:
    view = CrowdView()
    view.show({"station": HERE, "host": "eva", "crowds": {"eva": _told(HERE, PERSON)}})
    view.show({"player_id": "petr", "crowd": _told(THERE, PERSON)})
    peers = view.with_people([{"player_id": "eva"}, {"player_id": "petr"}])
    assert peers[0]["crowd"]["people"] == PERSON and "crowd" not in peers[1]
    assert view.place() == {"station": HERE, "host": "eva"}
    view.show({"station": "", "host": None, "crowds": {}})
    assert view.place() is None


def test_relay_shares_a_station_only_with_those_in_it() -> None:
    relay = MpRelay("127.0.0.1", 0, disable_ai_trains=True)
    relay.start()
    eva, karel, petr = clients = [MpClient("127.0.0.1", relay.port, name, name) for name in ("eva", "karel", "petr")]
    for client in clients:
        client.start()
    try:
        assert _wait_for(lambda: all(client.connected for client in clients))
        assert eva.server_config()["shared_passengers"] is True

        def says(client, station, people=()):
            client.publish_crowd("map", {"station": station, "looks": ["f090"]}, list(people))

        says(eva, HERE, PERSON)
        assert _wait_for(lambda: eva.station() == {"station": HERE, "host": "eva"})
        says(petr, THERE)
        says(karel, HERE)
        assert _wait_for(lambda: karel.station() == {"station": HERE, "host": "eva"})
        assert karel.with_people([{"player_id": "eva"}])[0]["crowd"]["people"] == PERSON
        says(eva, HERE, PERSON * 2)
        assert _wait_for(lambda: len(karel.with_people([{"player_id": "eva"}])[0]["crowd"]["people"]) == 16)
        assert "crowd" not in petr.with_people([{"player_id": "eva"}])[0]

        eva.stop()
        assert _wait_for(lambda: karel.station() == {"station": HERE, "host": "karel"})
        assert "crowd" not in karel.with_people([{"player_id": "eva"}])[0]

        relay.set_shared_passengers(False)
        assert _wait_for(lambda: karel.server_config()["shared_passengers"] is False)
        assert karel.station() is None
        says(karel, HERE, PERSON)
        time.sleep(0.2)
        assert karel.station() is None
    finally:
        for client in clients:
            client.stop()
        relay.stop()


def test_people_are_shared_only_without_ai_trains() -> None:
    relay = MpRelay("127.0.0.1", 0)
    assert relay.shared_passengers and relay.config()["shared_passengers"] is False
    assert MpRelay.normalized_config({})["shared_passengers"] is False
    relay.set_shared_passengers(False)
    assert relay.notices() == []


def test_feed_gives_the_people_to_the_game_as_numbers(tmp_path: Path) -> None:
    path = tmp_path / "mp_remote.json"
    feed = GhostFeed(path)
    state = extract_local_state(mock_snapshot(now=1_700_000_000.0), "eva", "Eva")
    feed.publish([{**state, "crowd": {**_told(HERE, PERSON), "revision": 1}}], station={"station": HERE, "host": "eva"})
    payload = json.loads(path.read_text(encoding="utf-8"))
    assert payload["crowd"] == {"station": HERE, "host": "eva"}
    assert payload["peers"][0]["crowd"] == {"station": HERE, "looks": ["f090"]}
    assert payload["peers"][0]["people"] == PERSON
    # New people alone are news, too.
    feed.publish([{**state, "crowd": {**_told(HERE, PERSON * 2), "revision": 2}}], station={"station": HERE, "host": "eva"})
    assert len(json.loads(path.read_text(encoding="utf-8"))["peers"][0]["people"]) == 16
