import time
from pathlib import Path

import pytest

from bis_telemetry.mock import mock_snapshot
from bis_telemetry.model import TelemetrySnapshot, Vec3
from bis_telemetry.mp import MpClient, MpRelay, extract_local_state
from bis_telemetry.notices import load_map
from bis_telemetry.radio import ACT_GAP_S, ANSWER_GAP_S, ANSWERS, ASK_S, DISPATCHER, MESSAGES, REFUSAL, VOICES_DIR, RadioDesk, tones, RadioLog, RadioWatcher, ask_text, beep, handset_pictures, message_text, offers, presets, station_of, voices
from bis_telemetry.sounds import recording
from bis_telemetry.wire import StatePacker, expand_state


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
    snapshot.train.speed = 0.0
    assert station_of(snapshot) == "Flora"
    # Only a train that stands there waits in the station, not one in the tunnel in front of it.
    snapshot.train.speed = 30.0
    assert station_of(snapshot) is None
    snapshot.train.speed, snapshot.train.render_position = 0.0, Vec3(x=-209300.0, y=424000.0, z=12444.0)
    assert station_of(snapshot) is None
    snapshot.train.render_position = Vec3(x=9e7, y=9e7, z=0.0)
    assert station_of(snapshot) is None
    snapshot.player_avatar.mode, snapshot.player_avatar.position = "onfoot", Vec3(x=-209300.0, y=431000.0, z=12444.0)
    assert station_of(snapshot) == "Flora"


def test_pictures_of_the_handset_are_part_of_the_package() -> None:
    pictures = handset_pictures()
    assert sorted(pictures) == ["base", "normal", "orm", "screen"]
    assert all(Path(path).is_absolute() and Path(path).read_bytes().startswith(b"\x89PNG") for path in pictures.values())
    brno = handset_pictures(True)
    assert brno["screen"] != pictures["screen"] and Path(brno["screen"]).read_bytes().startswith(b"\x89PNG")
    assert {**brno, "screen": pictures["screen"]} == pictures


def test_watcher_passes_on_only_what_is_said_during_the_session() -> None:
    watcher = RadioWatcher()
    old, new = {"id": 7, "text": "dřív"}, {"id": 8, "text": "teď", "preset": 2}
    snapshot = TelemetrySnapshot.from_dict({"connected": True, "radio": [old, "x"]})
    assert watcher.update(snapshot) == []
    snapshot.radio = [old, new]
    assert watcher.update(snapshot) == [{"text": "teď", "preset": 2}]
    assert watcher.update(snapshot) == []


def test_watcher_does_not_repeat_old_messages_after_the_main_menu() -> None:
    """In the main menu the game reports nothing at all: that says nothing about what was said before."""
    watcher = RadioWatcher()
    old, new = {"id": 7, "text": "dřív"}, {"id": 8, "text": "teď"}
    for world_id in ("StartMenu", None):
        assert watcher.update(TelemetrySnapshot.from_dict({"connected": True, "world_id": world_id})) == []
    game = {"connected": True, "world_id": "Metromap_03_23"}
    assert watcher.update(TelemetrySnapshot.from_dict({**game, "radio": [old]})) == []
    assert watcher.update(TelemetrySnapshot.from_dict({**game, "radio": [old, new]})) == [{"text": "teď", "preset": None}]
    # Whoever has said nothing yet is heard from the first word.
    silent = RadioWatcher()
    assert silent.update(TelemetrySnapshot.from_dict(game)) == []
    assert silent.update(TelemetrySnapshot.from_dict({**game, "radio": [new]})) == [{"text": "teď", "preset": None}]


@pytest.mark.parametrize("call", (False, True))
def test_a_late_message_is_not_a_fast_one(call) -> None:
    """After a dropout everything that has waited comes at once. The gap counts for the one who speaks."""
    desk = RadioDesk()

    def say(said_ms, now, player="p1"):
        message = {"text": f"Zpráva {said_ms}", "said_ms": said_ms}
        said = desk.call(player, message, now) if call else desk.say(player, "Bára", message, now)
        return said and said["text"]

    assert [say(at, 100.0) for at in (90_000, 93_100, 96_200)] == ["Zpráva 90000", "Zpráva 93100", "Zpráva 96200"]
    assert say(96_200, 100.1) is None, "each one once"
    assert say(97_000, 100.2) is None, "too soon after the last one by the clock of who speaks"
    assert say(99_300, 103.3), "as if nothing had happened"


def test_a_strange_clock_opens_no_door_to_a_flood() -> None:
    desk = RadioDesk()
    said = [now for now in range(0, 600) if desk.say("p1", "Bára", {"text": "Ahoj", "said_ms": now * 60_000}, now / 10)]
    assert len(said) <= 5 + 60 / 2, "a few at once and then one in two seconds"
    # A clock that goes back or tells nonsense shuts nobody up, and the old rule holds.
    for at, stamp in ((100, 5), (103, 4), (106, "x"), (109, True), (112, -1), (115, 10**30), (118, None)):
        assert desk.say("p1", "Bára", {"text": "Ahoj", "said_ms": stamp}, at)
        assert not desk.say("p1", "Bára", {"text": "Ahoj", "said_ms": stamp}, at + 1)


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
    said = voices()["lights_on"]["seconds"]
    assert desk.due(said) == ([], []), "the player speaks first"
    answers, done = desk.due(said + ANSWER_GAP_S)
    assert [item["text"] for item in answers] == [ANSWERS["lights_on"]] and answers[0]["name"] == DISPATCHER and not done
    second = said + ANSWER_GAP_S + voices()["answer_lights_on"]["seconds"] + ACT_GAP_S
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


def test_everybody_reads_the_radio_in_their_own_language(monkeypatch) -> None:
    desk, log = RadioDesk(), RadioLog()
    said = desk.say("a", "Eva", {"text": "Bitte!", "mark": "graffiti", "preset": 2}, 0, actions=True)
    assert said == {"player_id": "a", "name": "Eva", "text": MESSAGES["graffiti"], "mark": "graffiti"}, "the mark counts, an older version reads Czech"
    log.add(said, "b", 1000)
    # An older relay passes on only the Czech sentence, and an older player asks with it.
    log.add({"player_id": "a", "name": "Eva", "text": "Čekám ve stanici Hradčanská."}, "b", 1000)
    log.add(desk.due(1000)[0][0], "b", 1000)
    log.add({"player_id": "c", "name": "Dispečerka", "text": "Ahoj", "mark": "../x"}, "b", 1000)
    monkeypatch.setenv("BIS_LANGUAGE", "de")
    items = log.latest()
    assert [item["text"] for item in items] == ["Bitte die Graffiti entfernen.", "Ich warte an der Station Hradčanská.",
                                                message_text("answer_graffiti", "de"), "Ahoj"]
    assert [item["name"] for item in items] == ["Eva", "Eva", "Disponentin", "Dispečerka"]
    assert [item.get("voice") for item in items] == [voices()["graffiti"], voices()["station_hradcanska"], voices()["answer_graffiti"], None]
    assert ask_text({"id": 1, "name": "{name}", "order": "graffiti"})["text"].startswith("Spieler {name} bittet")
    monkeypatch.setenv("BIS_LANGUAGE", "ru")
    assert log.latest()[1]["text"] == "Жду на станции Градчанска (Hradčanská)."
    for mark in (["graffiti"], {}, 5, "waiting", "ask.graffiti", "dispatcher", "station_", "x" * 5000):
        assert desk.say(f"p{mark}", "Eva", {"text": "Ahoj", "mark": mark}, 0) == {"player_id": f"p{mark}", "name": "Eva", "text": "Ahoj"}


def test_prepared_message_leaves_the_game_with_its_mark() -> None:
    watcher = RadioWatcher()
    snapshot = TelemetrySnapshot.from_dict({"connected": True, "world_id": "Metro", "radio": []})
    assert watcher.update(snapshot) == []
    snapshot.radio = [{"id": 1, "text": "Bitte die Graffiti entfernen.", "preset": 2, "mark": "graffiti"},
                      {"id": 2, "text": "Bitte die Graffiti entfernen.", "preset": 2},   # scripts of an older version
                      {"id": 3, "text": "Danke und gute Fahrt!"}]                       # written by the player
    asked = {"text": MESSAGES["graffiti"], "preset": 2, "mark": "graffiti"}
    assert watcher.update(snapshot) == [asked, asked, {"text": "Danke und gute Fahrt!", "preset": None}]


def test_log_numbers_messages_and_knows_the_own_ones() -> None:
    log = RadioLog()
    for number in range(7):
        log.add({"player_id": "a", "name": "Eva", "text": str(number)}, "a" if number == 6 else "b", 1000)
    items = log.latest()
    assert [item["text"] for item in items] == ["2", "3", "4", "5", "6"]
    assert items[-1]["own"] is True and items[0]["own"] is False
    assert len({item["id"] for item in items}) == 5


def test_message_has_the_time_of_the_room_when_it_was_sent() -> None:
    log = RadioLog()
    for clock in (45365.5, 300, None, "12:36", True, 86400, float("nan")):
        log.add({"player_id": "a", "name": "Eva", "text": "Ahoj", "game_time_sec": clock}, "b", 1000)
    assert [item.get("time") for item in log.latest()] == [None] * 5
    log.add({"player_id": "a", "name": "Eva", "text": "Ahoj", "game_time_sec": 45365.5}, "b", 1000)
    log.add({"player_id": "a", "name": "Eva", "text": "Ahoj", "game_time_sec": 300}, "b", 1000)
    assert [item.get("time") for item in log.latest()][-2:] == ["12:36", "0:05"]


def test_every_prepared_message_has_its_recording() -> None:
    stations = {str(station["name"]) for station in load_map()["game_stations"]}
    said = {mark for lit in (False, True) for station in stations for mark in offers(lit, station)}
    spoken = set(voices()) - set(offers(False, None, True))  # those of Brno may have none yet
    assert said | {f"answer_{order}" for order in ANSWERS} | {"answer_no"} == spoken and len(voices()) + 3 == len(list(VOICES_DIR.glob("*.wav"))) >= 27
    assert set(tones()) == {"start", "finish"} and all(spec["seconds"] < 0.4 for spec in tones().values())
    assert all(1 < spec["seconds"] < 7 for spec in voices().values()) and 0 < beep()["seconds"] < 1
    # The game tells the sounds apart only by their length.
    package = VOICES_DIR.parent
    lengths = sorted(recording(file)["seconds"] for file in package.rglob("*.wav"))
    assert all(later - sooner > 0.002 for sooner, later in zip(lengths, lengths[1:]))

    log = RadioLog()
    log.add({"player_id": "a", "name": "Eva", "text": "Díky a šťastnou cestu!"}, "b", 1000)
    log.add({"player_id": "a", "name": "Eva", "text": "Díky!"}, "b", 1000)
    spoken, written = log.latest()
    assert spoken["voice"] == voices()["thanks"] and "voice" not in written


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
        assert "time" not in eva.radio()[0]  # nobody has told the time of the room yet
        assert eva.room_key() == karel.room_key() != ""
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


def test_brno_has_its_own_messages_and_no_dispatcher() -> None:
    there = presets(True, "Flora", True)
    assert len(there) == 8 == len(set(there)) and not set(there) & set(presets(True, "Flora"))
    # Nothing there tells the way back.
    assert not any(word in text.lower() for text in there for word in ("prah", "hříb", "zpátky", "zpět", "hóstib"))
    desk = RadioDesk()
    assert desk.say("a", "Eva", {"text": MESSAGES["graffiti"], "preset": 2}, 0, actions=True, brno=True)
    assert desk.requests(1) == {} and desk.due(100) == ([], [])


def test_radio_does_not_reach_from_brno_to_prague() -> None:
    relay = MpRelay("127.0.0.1", 0)
    relay.start()
    players = [MpClient("127.0.0.1", relay.port, name.lower(), name) for name in ("Eva", "Karel", "Petr")]
    try:
        for player in players:
            player.start()
        assert _wait_for(lambda: all(player.connected for player in players))
        eva, karel, petr = players
        with relay._lock:
            for info in relay._clients.values():
                x = 120000.0 if info.get("player_id") == "karel" else 948100.0
                snapshot = mock_snapshot()
                snapshot.player_avatar.mode = "onfoot"
                snapshot.player_avatar.position = Vec3(x=x, y=-949400.0 if x > 900000 else -150000.0, z=0.0)
                info["state"] = expand_state(StatePacker().pack(extract_local_state(snapshot, info["player_id"], info["name"])))
        eva.publish_radio({"text": "Jste tu někdo?"})
        assert _wait_for(lambda: eva.radio(True) and petr.radio(True))
        karel.publish_radio({"text": "Prosím o umytí graffiti.", "preset": 2})
        assert _wait_for(lambda: karel.radio())
        time.sleep(0.3)
        assert [item["text"] for item in karel.radio()] == ["Prosím o umytí graffiti."]
        assert [item["text"] for item in petr.radio(True)] == ["Jste tu někdo?"] and len(eva.radio(True)) == 1
        assert eva.radio() == petr.radio() == karel.radio(True) == [], "nor among the older messages after a trip"
    finally:
        for player in players:
            player.stop()
        relay.stop()


def test_the_desk_of_the_hall_speaks_as_the_control_centre(monkeypatch) -> None:
    said = RadioWatcher._said({"id": 1, "text": MESSAGES["lights_on"], "desk": True})
    assert said == {"text": MESSAGES["lights_on"], "desk": True}, "no request of a player"
    desk, log = RadioDesk(), RadioLog()
    heard = desk.call("a", said, 10.0)
    assert heard == {"player_id": "a", "name": "Dispečink", "text": MESSAGES["lights_on"], "desk": True}
    assert desk.call("a", said, 11.0) is None and not desk.requests(11.0) and desk.ask(20.0) is None
    log.add(heard, "a", 1)
    assert [(item["name"], item["own"], item["dispatcher"], "desk" in item, "voice" in item) for item in log.latest()] == [("Dispečink", True, True, False, False)]
    monkeypatch.setattr("bis_telemetry.radio.language", lambda: "en")
    assert log.latest()[0]["name"] == "Control centre" and log.latest()[0]["text"] == MESSAGES["lights_on"]


def test_prepared_messages_of_the_desk_are_read_in_every_language(monkeypatch) -> None:
    desk, log = RadioDesk(), RadioLog()
    for at, more in enumerate(({"hall": "wait", "train": 5}, {"hall": "understood", "who": "Eva"}, {"hall": "all_stay"}, {"hall": "wait"}, {"hall": "nonsense"})):
        # The game sends what its player reads; the room gets it in Czech, for the mark says what it is.
        said = RadioWatcher._said({"id": at, "text": "Own words", "desk": True, **more})
        log.add(desk.call("a", said, 10.0 * at), "b", at + 1)
    assert [item["text"] for item in log.latest()] == ["Vlak 05, rozumím. Stůjte a vyčkejte na povolující návěst.", "Eva, rozumím. Konec.",
        "Tady dispečink. Vlaky ve stanicích zůstanou stát, dokud se neozvu.", "Own words", "Own words"]
    for lang, first in (("en", "Train 05, understood."), ("de", "Zug 05, verstanden."), ("ru", "Поезд 05, понял."), ("uk", "Поїзд 05, зрозуміло.")):
        monkeypatch.setattr("bis_telemetry.radio.language", lambda lang=lang: lang)
        texts = [item["text"] for item in log.latest()]
        assert texts[0].startswith(first) and texts[3:] == ["Own words"] * 2 and "dispečink" not in texts[2]
