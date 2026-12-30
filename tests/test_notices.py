import time

import pytest

from bis_telemetry.cli import build_parser
from bis_telemetry.mock import mock_snapshot
from bis_telemetry.model import Vec3
from bis_telemetry.mp import MpClient, MpRelay
from bis_telemetry.notices import (
    DEFAULT_NOTICES,
    NOTICE_KINDS,
    NoticeBoard,
    NoticeLog,
    NoticeWatcher,
    clean_text,
    game_message,
    parse_notices,
)


@pytest.mark.parametrize(("text", "expected"), [
    ("Vlak narazil!", {"kind": "crashes"}),
    ("Zásah ARS\r\nZtrácíte 500 zkušenostních bodů", {"kind": "violations", "text": "Zásah ARS", "mark": "ars"}),
    ("Perfektní zastavení!\r\nZískáváte 100 zkušenostních bodů", {"kind": "messages", "text": "Perfektní zastavení!"}),
    ("Neprojel/a jste dostatek stanic!", {"kind": "messages", "text": "Neprojel/a jste dostatek stanic!"}),
    ("Kabinu nelze přepnout za jízdy.", None),
    ("Nemáte dostatek peněz.", None),
    ("Provoz metra zahájen.", None),
    ("Získáváte 5 zkušenostních bodů", None),
    ("", None),
])
def test_game_messages_are_sorted_by_what_they_mean_for_others(text: str, expected) -> None:
    assert game_message(text) == expected


@pytest.mark.parametrize(("language", "crash", "ars", "slow", "hint"), [
    ("cs", "Vlak narazil!", "Zásah ARS", "Zpomal!", "Není aktivní žádný úkol pro nápovědu."),
    ("en", "The train has crashed!", "ARS intervention", "Slow down!", "There are no active tasks for help."),
    ("de", "\u00adDer Zug hatte einen Unfall!", "ARS-Einsatz", "Langsam fahren!", "Für diesen Hinweis ist keine Aufgabe aktiv."),
    ("ru", "Поезд разбился!", "Вмешательство ARS", "Сбавьте скорость!", "Ни одно задание помощи не активно."),
    ("uk", "Поїзд зіткнувся!", "Втручання ARS", "Зменшіть швидкість!", "Немає активного завдання для підказки."),
])
def test_game_messages_are_recognised_in_every_language(language, crash, ars, slow, hint) -> None:
    assert game_message(crash, language) == {"kind": "crashes"}
    assert game_message(f"{ars}\r\nZtrácíte 500 zkušenostních bodů", language) == {"kind": "violations", "text": "Zásah ARS", "mark": "ars"}
    assert game_message(slow, language) == {"kind": "messages", "text": "Zpomal!", "mark": "slow_down"}
    assert game_message(hint, language) is None


@pytest.mark.parametrize("language", ["en", "de", "ru", "uk", None])
def test_unknown_message_of_a_game_in_another_language_stays_private(language) -> None:
    assert game_message("You do not have enough money.", language) is None
    assert game_message("Perfektní zastavení!", language) is None
    # The game has some texts in Czech only.
    assert game_message("Vlak narazil!", language) == {"kind": "crashes"}
    assert game_message("Nemáte dostatek peněz.", language) is None
    assert game_message("Projetí návěstidla\nZtrácíte 500 zkušenostních bodů", language) == {"kind": "violations", "text": "Projetí návěstidla"}
    assert game_message("ARS intervention\nYou lose 500 points", language) == {"kind": "violations", "text": "Zásah ARS", "mark": "ars"}


def snapshot(**changes):
    item = mock_snapshot(now=1_700_000_000.0)
    item.multiplayer_train_owned = True
    item.world_id = "Metromap_03_23"
    item.messages, item.crash = [], None
    item.train.ars_warning = False
    for key, value in changes.items():
        setattr(item, key, value)
    return item


def driving(x: float, y: float, speed: float, **changes):
    item = snapshot(**changes)
    item.train.render_position, item.train.speed = Vec3(x=x, y=y, z=0.0), speed
    item.train.world_position = Vec3(x=0.0, y=0.0, z=0.0)
    return item


def test_watcher_reports_only_what_happens_during_the_session() -> None:
    watcher = NoticeWatcher()
    old = {"id": 5, "text": "Vlak narazil!"}
    assert watcher.update(snapshot(messages=[old], crash={"with": "eva", "count": 1}), 0) == []
    ars = {"id": 6, "text": "Zásah ARS\nZtrácíte 500 zkušenostních bodů"}
    assert watcher.update(snapshot(messages=[old, ars], crash={"with": "eva", "count": 1}), 1) == [
        {"kind": "violations", "text": "Zásah ARS", "mark": "ars"}]
    assert watcher.update(snapshot(messages=[old, ars], crash={"with": "eva", "count": 2}), 2) == [
        {"kind": "crashes", "with": "eva"}]
    assert watcher.update(snapshot(messages=[old, ars], crash={"with": "eva", "count": 2}), 3) == []


def test_watcher_does_not_repeat_old_events_after_the_main_menu() -> None:
    watcher = NoticeWatcher()
    old = {"id": 5, "text": "Vlak narazil!"}
    for world_id in ("StartMenu", None):
        assert watcher.update(snapshot(world_id=world_id), 0) == []
    game = {"world_id": "Metromap_03_23"}
    assert watcher.update(snapshot(**game, messages=[old], crash={"with": "eva", "count": 1}), 1) == []
    assert watcher.update(snapshot(**game, messages=[old], crash={"with": "eva", "count": 2}), 2) == [{"kind": "crashes", "with": "eva"}]
    # The first thing that happens in a new game is not old.
    fresh = NoticeWatcher()
    assert fresh.update(snapshot(**game), 0) == []
    assert fresh.update(snapshot(**game, messages=[old], crash={"with": "eva", "count": 1}), 1) == [
        {"kind": "crashes"}, {"kind": "crashes", "with": "eva"}]


def test_watcher_reports_speeding_of_the_own_train_once() -> None:
    watcher = NoticeWatcher()

    def step(warning: bool, now: float, owned: bool = True):
        item = driving(0.0, 0.0, -83.4, multiplayer_train_owned=owned)
        item.train.ars_warning = warning
        return watcher.update(item, now)

    assert step(False, 0) == []
    assert step(True, 1) == [{"kind": "violations", "speed": 83}]
    assert step(True, 2) == []
    assert step(False, 3) == [] and step(True, 4) == []  # flickering around the limit
    assert step(False, 30) == [] and len(step(True, 31)) == 1
    # A passenger's telemetry shows a train somebody else drives.
    assert step(False, 60, owned=False) == [] and step(True, 61, owned=False) == []


def test_watcher_reports_a_stop_in_a_station_the_train_drove_to() -> None:
    muzeum, tunnel, mustek = (-170842.0, 158409.0), (-150000.0, 133000.0), (-122053.0, 108775.0)
    watcher = NoticeWatcher()
    assert watcher.update(driving(*muzeum, 0.0), 0) == []  # the game began here
    assert watcher.update(driving(*tunnel, 60.0), 1) == []
    assert watcher.update(driving(*tunnel, 0.0), 2) == []
    assert watcher.update(driving(*mustek, 40.0), 3) == []
    assert watcher.update(driving(*mustek, 0.2), 4) == [{"kind": "arrivals", "text": "Můstek"}]
    assert watcher.update(driving(*mustek, 5.0), 5) == []
    assert watcher.update(driving(*mustek, 0.0), 6) == []
    # A game that begins in the sidings behind the station does arrive.
    siding = NoticeWatcher()
    assert siding.update(driving(122244.0, -160136.0, 0.0), 0) == []
    assert siding.update(driving(122244.0, -149000.0, 0.0), 1) == [{"kind": "arrivals", "text": "Dejvická"}]
    # Another map or a jump across it is no arrival.
    assert watcher.update(driving(-365789.0, 806679.0, 0.0), 7) == []


def test_crash_is_told_once_with_everybody_in_it() -> None:
    board = NoticeBoard()
    names = {"a": "Adam", "b": "Bára", "c": "Cyril", "d": "Dan"}
    for player, message in (("a", {"with": "b"}), ("b", {}), ("a", {}), ("b", {"with": "a"}), ("d", {})):
        assert board.reported(player, names[player], {"kind": "crashes", **message}, 10.0) is None
    assert board.due(10.1, names) == []
    assert sorted(item["text"] for item in board.due(11.0, names)) == [
        "Hráč Dan narazil vlakem.", "Srazily se soupravy hráčů Adam a Bára."]
    board.reported("b", "Bára", {"kind": "crashes"}, 12.0)
    assert board.due(13.0, names) == []  # still the same crash
    board.reported("b", "Bára", {"kind": "crashes", "with": "c"}, 20.0)
    board.reported("a", "Adam", {"kind": "crashes", "with": "c"}, 20.1)
    assert board.due(21.0, names)[0]["text"] == "Srazily se soupravy hráčů Adam, Bára a Cyril."


def test_board_follows_the_choice_and_limits_a_noisy_player() -> None:
    board = NoticeBoard({"violations"})
    assert board.joined("Adam") is None and board.new_admin("Adam") is None
    assert board.reported("a", "Adam", {"kind": "arrivals", "text": "Muzeum"}, 0) is None
    assert board.reported("a", "Adam", {"kind": "admin", "text": "já"}, 0) is None
    assert board.reported("a", "Adam", {"kind": "violations", "speed": 83}, 0) == {
        "kind": "violations", "text": "Hráč Adam překročil povolenou rychlost (83 km/h).",
        "mark": "speeding_at", "values": {"name": "Adam", "speed": 83}}
    told = [board.reported("a", "Adam", {"kind": "violations", "text": f"č. {i}"}, 1) for i in range(20)]
    assert sum(item is not None for item in told) == 7
    assert board.reported("a", "Adam", {"kind": "violations", "text": "x"}, 20) is not None
    assert DEFAULT_NOTICES == set(NOTICE_KINDS) - {"messages"}
    assert parse_notices("all") == set(NOTICE_KINDS) and parse_notices("none") == frozenset()
    assert parse_notices("joins, crashes") == {"joins", "crashes"}
    with pytest.raises(ValueError):
        parse_notices("joins,cokoliv")


def test_text_is_one_short_line_and_the_log_forgets() -> None:
    assert clean_text("a\r\n\x00b\t c") == "a b c"
    assert len(clean_text("ž" * 500)) == 120
    log = NoticeLog()
    for index in range(9):
        log.add({"text": f"{index}"}, 0.0, 1000)
    ids = [item["id"] for item in log.latest(1.0)]
    assert ids == sorted(set(ids)) and len(ids) == 6
    assert log.latest(100.0) == []


def test_relay_tells_the_room_about_players_and_the_new_administrator() -> None:
    def wait_for(predicate) -> None:
        deadline = time.monotonic() + 3
        while time.monotonic() < deadline and not predicate():
            time.sleep(0.01)
        assert predicate()

    def texts(source) -> list[str]:
        return [item["text"] for item in source.notices()]

    relay = MpRelay("127.0.0.1", 0)
    relay.start()
    clients = [MpClient("127.0.0.1", relay.port, f"id-{name}", name) for name in ("Adam", "Bára", "Cyril")]
    adam, bara, cyril = clients
    try:
        for client in clients:
            client.start()
            wait_for(lambda: client.connected)
        wait_for(lambda: len(texts(adam)) == 2)
        assert texts(adam) == ["Hráč Bára se připojil.", "Hráč Cyril se připojil."]
        assert texts(cyril) == []  # nobody is told about their own arrival

        cyril.publish_notice({"kind": "violations", "text": "Zásah ARS"})
        wait_for(lambda: "Hráč Cyril: Zásah ARS" in texts(bara))
        assert "Hráč Cyril: Zásah ARS" not in texts(cyril)
        bara.publish_notice({"kind": "crashes", "with": "id-Cyril"})
        wait_for(lambda: all("Srazily se soupravy hráčů Bára a Cyril." in texts(client) for client in clients))

        relay.set_notices(NOTICE_KINDS)
        bara.publish_notice({"kind": "arrivals", "text": "Muzeum"})
        wait_for(lambda: "Hráč Bára přijel do stanice Muzeum." in texts(cyril))

        adam.stop()
        wait_for(lambda: all(texts(client)[-2:] == ["Hráč Adam se odpojil.", "Novým správcem místnosti je hráč Bára."]
                             for client in (bara, cyril)))
        assert texts(relay)[-1] == "Novým správcem místnosti je hráč Bára."
    finally:
        for client in clients:
            client.stop()
        relay.stop()


def test_room_is_always_told_about_changed_options() -> None:
    relay = MpRelay("127.0.0.1", 0, notices=())
    relay.start()
    client = MpClient("127.0.0.1", relay.port, "eva", "Eva")
    client.start()
    try:
        deadline = time.monotonic() + 3
        while time.monotonic() < deadline and not client.connected:
            time.sleep(0.02)
        relay.set_tunnel_lights(False)  # nothing changes, nothing is told
        relay.set_tunnel_lights(True)
        relay.set_tunnel_lights(False)
        relay.set_ars_limits(False)
        expected = ["Tunely se rozsvítily.", "Tunely zhasly.", "Limity ARS jsou vypnuté, rychlost nehlídají."]
        while time.monotonic() < deadline and len(client.notices()) < 3:
            time.sleep(0.02)
        assert [item["text"] for item in client.notices()] == expected
        assert [item["text"] for item in relay.notices()] == expected
    finally:
        client.stop()
        relay.stop()


def test_relay_command_takes_the_kinds_of_notices():
    parser = build_parser()
    assert parser.parse_args(["mp-relay"]).notices == DEFAULT_NOTICES
    assert parser.parse_args(["mp-relay", "--notices", "joins,arrivals"]).notices == {"joins", "arrivals"}
    with pytest.raises(SystemExit):
        parser.parse_args(["mp-relay", "--notices", "nonsense"])


def test_everybody_reads_the_notices_in_their_own_language(monkeypatch) -> None:
    board, log = NoticeBoard(NOTICE_KINDS), NoticeLog()
    board.reported("a", "Adam", {"kind": "crashes", "with": "b"}, 0)
    board.reported("c", "Cyril", {"kind": "crashes", "with": "b"}, 0)
    told = [board.joined("{names}"), board.reported("a", "Adam", {"kind": "arrivals", "text": "Hradčanská"}, 0),
            board.reported("a", "Adam", {"kind": "violations", "text": "ARS-Einsatz"}, 0),
            *board.due(1, {"a": "Adam", "b": "Bára", "c": "Cyril"}), {"kind": "messages", "text": "Něco nového", "mark": "from_the_future"}]
    assert [item["text"] for item in told] == ["Hráč {names} se připojil.", "Hráč Adam přijel do stanice Hradčanská.", "Hráč Adam: Zásah ARS",
                                               "Srazily se soupravy hráčů Adam, Bára a Cyril.", "Něco nového"], "older versions read Czech"
    for item in told:
        log.add(item, 0, 1000)
    monkeypatch.setenv("BIS_LANGUAGE", "uk")
    assert [item["text"] for item in log.latest(1)] == [
        "Гравець {names} приєднався.", "Гравець Adam прибув на станцію Градчанська (Hradčanská).", "Гравець Adam: Втручання ARS",
        "Зіткнулися поїзди гравців Adam, Bára та Cyril.", "Něco nového"]


@pytest.mark.parametrize("notice", [
    {"mark": "joined"}, {"mark": "joined", "values": []}, {"mark": "joined", "values": {"name": ["Eva"]}}, {"mark": "joined", "values": {"name": " \n"}},
    {"mark": "speeding_at", "values": {"name": "Eva", "speed": "83"}}, {"mark": "speeding_at", "values": {"name": "Eva", "speed": True}},
    {"mark": "speeding_at", "values": {"name": "Eva", "speed": 10**9}}, {"mark": "crash_together", "values": {"names": "Eva"}},
    {"mark": "crash_together", "values": {"names": ["Eva", 5]}}, {"mark": "crash_together", "values": {"names": ["Eva"] * 500}},
    {"mark": ["joined"], "values": {"name": "Eva"}}, {"mark": "../radio.thanks"}, {"mark": "x" * 100000},
])
def test_marks_from_the_network_are_not_trusted(notice, monkeypatch) -> None:
    monkeypatch.setenv("BIS_LANGUAGE", "de")
    log = NoticeLog()
    log.add({**notice, "text": "Přiložená věta"}, 0, 1000)
    log.add({"mark": "joined", "values": {"name": "E\n" * 500, "other": {}}}, 0, 1000)
    first, second = log.latest(1)
    assert first["text"] == "Přiložená věta"
    assert second["text"].startswith("Spieler E E") and len(second["text"]) <= 240 and "\n" not in second["text"]


def test_hint_of_an_older_player_in_another_language_is_not_passed_on() -> None:
    board = NoticeBoard(NOTICE_KINDS)
    assert board.reported("a", "Adam", {"kind": "messages", "text": "Help activated."}, 0) is None
    assert board.reported("a", "Adam", {"kind": "messages", "text": "Kabinu nelze přepnout za jízdy."}, 0) is None


def test_watcher_uses_the_language_the_game_tells(monkeypatch) -> None:
    def said(language, text):
        watcher = NoticeWatcher()
        watcher.update(snapshot(language=language), 0)
        return watcher.update(snapshot(language=language, messages=[{"id": 1, "text": text}]), 1)

    assert said("en", "You do not have enough money.") == [] and said("en", "The train has crashed!") == [{"kind": "crashes"}]
    assert said(None, "Perfektní zastavení!") == [{"kind": "messages", "text": "Perfektní zastavení!"}], "from the saved settings"
    monkeypatch.setattr("bis_telemetry.notices.game_language", lambda: None)
    assert said(None, "Perfektní zastavení!") == []
