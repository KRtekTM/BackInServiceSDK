import time
from pathlib import Path

from bis_telemetry.mock import mock_snapshot
from bis_telemetry.model import TelemetrySnapshot, Vec3
from bis_telemetry.mp import MpClient, MpRelay
from bis_telemetry.notices import load_map
from bis_telemetry.radio import ACT_GAP_S, ANSWER_GAP_S, ANSWERS, ASK_S, DISPATCHER, MESSAGES, REFUSAL, VOICES_DIR, RadioDesk, RadioLog, RadioWatcher, ask_text, beep, handset_pictures, presets, station_of, voices
from bis_telemetry.sounds import recording


def _wait_for(condition) -> bool:
    deadline = time.monotonic() + 3
    while time.monotonic() < deadline:
        if condition():
            return True
        time.sleep(0.02)
    return False


def test_prepared_messages_follow_the_room_and_the_station() -> None:
    dark, lit = presets(False, None), presets(True, "Flora")
    assert len(dark) == len(lit) == 8
    assert dark[0] == "Prosím o rozsvícení světel v tunelech." and lit[0] == "Prosím o zhasnutí světel v tunelech."
    assert dark[3] == "" and lit[3] == "Čekám ve stanici Flora."
    snapshot = mock_snapshot()
    snapshot.player_avatar.mode = "driving"
    snapshot.train.render_position = Vec3(x=-209300.0, y=431000.0, z=12444.0)
    assert station_of(snapshot) == "Flora"
    snapshot.train.render_position = Vec3(x=9e7, y=9e7, z=0.0)
    assert station_of(snapshot) is None
    snapshot.player_avatar.mode, snapshot.player_avatar.position = "onfoot", Vec3(x=-209300.0, y=431000.0, z=12444.0)
    assert station_of(snapshot) == "Flora"


def test_pictures_of_the_handset_are_part_of_the_package() -> None:
    pictures = handset_pictures()
    assert sorted(pictures) == ["base", "normal", "orm", "screen"]
    assert all(Path(path).is_absolute() and Path(path).read_bytes().startswith(b"\x89PNG") for path in pictures.values())


def test_watcher_passes_on_only_what_is_said_during_the_session() -> None:
    watcher = RadioWatcher()
    old, new = {"id": 7, "text": "dřív"}, {"id": 8, "text": "teď", "preset": 2}
    snapshot = TelemetrySnapshot.from_dict({"connected": True, "radio": [old, "x"]})
    assert watcher.update(snapshot) == []
    snapshot.radio = [old, new]
    assert watcher.update(snapshot) == [{"text": "teď", "preset": 2}]
    assert watcher.update(snapshot) == []


def test_desk_holds_back_a_flood_and_remembers_requests() -> None:
    desk = RadioDesk()
    assert desk.say("a", "Eva", {"text": " Dobrý\nden "}, 0) == {"player_id": "a", "name": "Eva", "text": "Dobrý den"}
    assert desk.say("a", "Eva", {"text": "znovu"}, 1) is None
    assert desk.say("b", "Karel", {"text": "", "preset": 1}, 1) is None
    assert desk.requests(1) == {}
    assert desk.say("b", "Karel", {"text": "Prosím", "preset": 1}, 1)
    assert desk.say("a", "Eva", {"text": "x" * 500, "preset": True}, 5)["text"].endswith("…")
    assert desk.requests(5) == {"tunnel_lights": "Karel"}
    assert desk.requests(5000) == {}


def test_dispatcher_answers_first_and_then_it_is_done() -> None:
    desk = RadioDesk()
    ask = lambda player, text, now, **room: desk.say(player, player.title(), {"text": text, "preset": 1}, now, **{"actions": True, **room})
    lights, wash = MESSAGES["lights_on"], MESSAGES["graffiti"]
    assert ask("eva", lights, 0)["text"] == lights and ask("karel", lights, 0.5) and ask("karel", wash, 3)
    assert desk.requests(3) == {}, "nothing is left for the administrator"
    said = voices()[lights]["seconds"]
    assert desk.due(said) == ([], []), "the player speaks first"
    answers, done = desk.due(said + ANSWER_GAP_S)
    assert [item["text"] for item in answers] == [ANSWERS["lights_on"]] and answers[0]["name"] == DISPATCHER and not done
    second = said + ANSWER_GAP_S + voices()[ANSWERS["lights_on"]]["seconds"] + ACT_GAP_S
    assert desk.due(second - 0.1) == ([], [])
    assert desk.due(second) == ([], [("lights_on", "Eva")]), "once, although two asked"
    assert [item["text"] for item in desk.due(second + ANSWER_GAP_S)[0]] == [ANSWERS["graffiti"]]
    assert desk.due(1000)[1] == [("graffiti", "Karel")]

    # Without the chat only the requests go through, and without the actions she is silent.
    assert ask("eva", "Ahoj", 1000, chat=False) is None and ask("eva", lights, 1000, chat=False, actions=False) is None
    assert ask("eva", wash, 1000, chat=False) and ask("karel", lights, 1000, actions=False)
    assert desk.requests(1000) == {"tunnel_lights": "Karel"}


def test_administrator_decides_what_the_dispatcher_says() -> None:
    desk = RadioDesk()
    ask = lambda player, text, now: desk.say(player, player.title(), {"text": text, "preset": 1}, now)
    lights, wash = MESSAGES["lights_on"], MESSAGES["graffiti"]
    assert ask("eva", lights, 0) and ask("karel", lights, 0) and ask("karel", wash, 5)
    assert desk.ask(1) is None, "the player speaks first"
    first = desk.ask(9)
    assert first == {"id": 1, "name": "Eva", "order": "lights_on"}
    assert ask_text(first) == {"id": 1, "text": "Hráč Eva prosí vysílačkou o rozsvícení světel v tunelech."}
    assert ask_text({"id": 1, "name": "Eva", "order": "x"}) is None and ask_text(None) is None
    desk.decide(1, "ano", 10)
    desk.decide(7, True, 10)
    assert desk.ask(10) == first and desk.due(10) == ([], []) and desk.requests(10) == {"tunnel_lights": "Karel", "graffiti": "Karel"}
    desk.decide(1, True, 10)
    assert desk.requests(10) == {"graffiti": "Karel"} and desk.ask(10)["order"] == "graffiti"
    assert desk.due(10.8)[0][0]["text"] == ANSWERS["lights_on"] and desk.due(20)[1] == [("lights_on", "Eva")]
    desk.decide(2, False, 20)
    answers, done = desk.due(30)
    assert [item["text"] for item in answers] == [REFUSAL] and not done and desk.requests(30) == {}

    # No answer is a refusal, the launcher keeps the request. Who left asks for nothing.
    assert ask("eva", wash, 100) and desk.ask(110) and desk.ask(110 + ASK_S) is None
    assert desk.due(300)[0][0]["text"] == REFUSAL and desk.requests(110 + ASK_S) == {"graffiti": "Eva"}
    assert ask("eva", lights, 400) and desk.ask(410)
    desk.fulfilled("tunnel_lights")
    assert desk.ask(410) is None and ask("eva", lights, 420) and desk.ask(430)
    desk.left("eva")
    assert desk.ask(430) is None


def test_room_does_what_is_asked_for_by_radio(monkeypatch) -> None:
    monkeypatch.setattr("bis_telemetry.radio._spoken_s", lambda text: 0.1)
    monkeypatch.setattr("bis_telemetry.radio.SEND_GAP_S", 0.0)
    relay = MpRelay("127.0.0.1", 0)
    relay.start()
    eva, karel = (MpClient("127.0.0.1", relay.port, name.lower(), name) for name in ("Eva", "Karel"))
    eva.start()
    karel.start()
    try:
        assert _wait_for(lambda: eva.connected and karel.connected)
        eva.publish_radio({"text": MESSAGES["lights_on"], "preset": 1})
        assert _wait_for(lambda: len(karel.radio()) == 2)
        assert not relay.tunnel_lights, "she confirms it first"
        assert [(item["name"], item["text"], "voice" in item) for item in karel.radio()] == [
            ("Eva", MESSAGES["lights_on"], True), (DISPATCHER, ANSWERS["lights_on"], True)]
        assert _wait_for(lambda: relay.tunnel_lights and karel.server_config()["tunnel_lights"] and eva.server_config()["tunnel_lights"])
        assert _wait_for(lambda: karel.notices() and karel.notices()[-1]["text"] == "Hráč Eva vysílačkou rozsvítil tunely.")

        washed, wash = [], relay._wash_locked
        monkeypatch.setattr(relay, "_wash_locked", lambda: washed.append(wash()))
        relay.set_radio_chat(False)
        karel.publish_radio({"text": "slyší mě někdo?"})
        karel.publish_radio({"text": MESSAGES["graffiti"], "preset": 2})
        assert _wait_for(lambda: washed and eva.notices()[-1]["text"] == "Graffiti je umyté, vysílačkou o to požádal hráč Karel.")
        assert [item["text"] for item in eva.radio()[2:]] == [MESSAGES["graffiti"], ANSWERS["graffiti"]]

        # Not allowed any more: the administrator of the room, who came first, is asked.
        relay.set_radio_chat(True)
        relay.set_radio_actions(False)
        assert _wait_for(lambda: karel.server_config()["radio_actions"] is False)
        admin, other = (eva, karel) if relay.admin()["player_id"] == "eva" else (karel, eva)
        other.publish_radio({"text": MESSAGES["lights_off"], "preset": 1})
        assert _wait_for(lambda: relay.radio_requests() == {"tunnel_lights": other.name} and admin.radio_ask())
        assert admin.radio_ask()["text"].endswith("zhasnutí světel v tunelech.") and other.radio_ask() is None
        other.publish_radio({"ask": admin.radio_ask()["id"], "yes": True})
        time.sleep(1)
        assert relay.tunnel_lights and admin.radio_ask() and other.radio()[-1]["text"] == MESSAGES["lights_off"]
        admin.publish_radio({"ask": admin.radio_ask()["id"], "yes": False})
        assert _wait_for(lambda: other.radio()[-1]["text"] == REFUSAL and admin.radio_ask() is None)
        assert relay.tunnel_lights and relay.radio_requests() == {}
        other.publish_radio({"text": MESSAGES["lights_off"], "preset": 1})
        assert _wait_for(lambda: admin.radio_ask())
        admin.publish_radio({"ask": admin.radio_ask()["id"], "yes": True})
        assert _wait_for(lambda: not relay.tunnel_lights) and other.radio()[-1]["text"] == ANSWERS["lights_off"]
        # The administrator needs no permission.
        admin.publish_radio({"text": MESSAGES["lights_on"], "preset": 1})
        assert _wait_for(lambda: relay.tunnel_lights) and admin.radio_ask() is None
    finally:
        eva.stop()
        karel.stop()
        relay.stop()


def test_log_numbers_messages_and_knows_the_own_ones() -> None:
    log = RadioLog()
    for number in range(6):
        log.add({"player_id": "a", "name": "Eva", "text": str(number)}, "a" if number == 5 else "b", 1000)
    items = log.latest()
    assert [item["text"] for item in items] == ["2", "3", "4", "5"]
    assert items[-1]["own"] is True and items[0]["own"] is False
    assert len({item["id"] for item in items}) == 4


def test_every_prepared_message_has_its_recording() -> None:
    stations = {str(station["name"]) for station in load_map()["game_stations"]}
    said = {text for lit in (False, True) for station in stations for text in presets(lit, station)}
    assert said | set(ANSWERS.values()) | {REFUSAL} == set(voices()) and len(voices()) + 1 == len(list(VOICES_DIR.glob("*.wav"))) == 25
    assert all(1 < spec["seconds"] < 7 for spec in voices().values()) and 0 < beep()["seconds"] < 1
    # The game tells the sounds apart only by their length.
    package = VOICES_DIR.parent
    lengths = sorted(recording(file)["seconds"] for file in package.rglob("*.wav"))
    assert all(later - sooner > 0.002 for sooner, later in zip(lengths, lengths[1:]))

    log = RadioLog()
    log.add({"player_id": "a", "name": "Eva", "text": "Díky a šťastnou cestu!"}, "b", 1000)
    log.add({"player_id": "a", "name": "Eva", "text": "Díky!"}, "b", 1000)
    spoken, written = log.latest()
    assert spoken["voice"] == voices()["Díky a šťastnou cestu!"] and "voice" not in written


def test_room_hears_the_radio_until_it_is_switched_off() -> None:
    relay = MpRelay("127.0.0.1", 0, radio_actions=False)
    relay.start()
    eva, karel = (MpClient("127.0.0.1", relay.port, name.lower(), name) for name in ("Eva", "Karel"))
    karel.start()
    try:
        assert _wait_for(lambda: karel.connected)  # the administrator of the room
        eva.start()
        assert _wait_for(lambda: eva.connected and karel.connected)
        eva.publish_radio({"text": "Prosím o umytí graffiti.", "preset": 2})
        assert _wait_for(lambda: eva.radio() and karel.radio())
        assert [(item["name"], item["text"], item["own"]) for item in karel.radio()] == [("Eva", "Prosím o umytí graffiti.", False)]
        assert eva.radio()[0]["own"] is True
        assert relay.radio_requests() == {"graffiti": "Eva"}
        relay.wash_graffiti()
        assert relay.radio_requests() == {}

        relay.set_radio_chat(False)
        assert _wait_for(lambda: karel.server_config()["radio_chat"] is False)
        karel.publish_radio({"text": "slyší mě někdo?"})
        time.sleep(0.3)
        assert len(eva.radio()) == 1
    finally:
        eva.stop()
        karel.stop()
        relay.stop()
