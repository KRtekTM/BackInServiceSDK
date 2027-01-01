import ast
import json
import re
import sys
from pathlib import Path

import pytest

from bis_telemetry import i18n
from bis_telemetry.install import _copy_mod, _copy_mod_scripts, _mod_scripts_outdated
from bis_telemetry.model import TelemetrySnapshot

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "_analysis"))
import build_lua_texts  # noqa: E402

FORMS = {"cs": {"one", "few", "many", "other"}, "en": {"one", "other"}, "de": {"one", "other"},
         "ru": {"one", "few", "many", "other"}, "uk": {"one", "few", "many", "other"}}


def _wordings(value) -> list[str]:
    return list(value.values()) if isinstance(value, dict) else [value]


@pytest.mark.parametrize("language", i18n.LANGUAGES)
def test_every_language_has_the_same_texts_with_the_same_values(language: str) -> None:
    source, own = i18n.texts("cs"), i18n.texts(language)
    assert list(own) == list(source)
    for key, value in own.items():
        assert isinstance(value, dict) == isinstance(source[key], dict), key
        if isinstance(value, dict):
            assert set(value) == FORMS[language] and "count" in i18n.places(key), key
        for wording in _wordings(value):
            assert isinstance(wording, str) and wording.strip(), key
            assert set(i18n.PLACE.findall(wording)) == i18n.places(key), key
            assert "{" not in i18n.PLACE.sub("", wording) and "}" not in i18n.PLACE.sub("", wording), key


def test_approved_czech_texts_have_not_changed() -> None:
    """The Czech wording is approved. Whoever changes it on purpose changes the copy as well."""
    approved = json.loads((ROOT / "tests" / "data" / "texts_cs.json").read_text(encoding="utf-8"))
    assert i18n.texts("cs") == approved


def test_tables_for_the_game_are_up_to_date() -> None:
    for path, content in build_lua_texts.files().items():
        assert path.read_text(encoding="utf-8") == content, "run _analysis/build_lua_texts.py"


def test_the_game_asks_only_for_texts_that_exist() -> None:
    used = set()
    for path in (ROOT / "ue4ss" / "BisGhost" / "Scripts").glob("*.lua"):
        if not path.name.startswith("ghost_text_"):
            used |= set(re.findall(r'"((?:game|brno)\.[a-z0-9_]+(?:\.[a-z0-9_]+)+)"', path.read_text(encoding="utf-8")))
    assert used and used <= set(i18n.texts("cs"))


def test_the_sdk_asks_only_for_texts_that_exist() -> None:
    """A text put together from parts has to have all of them, a whole one has to be there and somebody has to want it."""
    from bis_telemetry.launcher import REFUSALS, UPDATE_ERRORS

    own = set(i18n.texts("cs"))
    source = "\n".join(path.read_text(encoding="utf-8") for path in (ROOT / "src" / "bis_telemetry").glob("*.py"))
    groups = ("launcher", "players", "install", "loadcheck", "firewall", "runtime")
    used = set(re.findall(r'"((?:%s)\.[a-z0-9_]+(?:\.[a-z0-9_]+)*)"' % "|".join(groups), source))
    parts = {f"launcher.update.{error}" for error in UPDATE_ERRORS} | {f"launcher.refused.{code}" for code in (*REFUSALS, "other")}
    parts |= {f"launcher.progress.{state}" for state in ("downloading", "ready")}
    used.discard("launcher.bat")
    assert used | parts == {key for key in own if key.split(".")[0] in groups}
    rooms = (ROOT / "ue4ss" / "BisGhost" / "Scripts" / "ghost_rooms.lua").read_text(encoding="utf-8")
    for name, keys in (("STATES", ("game.sdk.{}.state", "game.sdk.{}.line")), ("ERRORS", ("game.sdk.error.{}",))):
        listed = re.findall(r"(\w+) = true", re.search(rf"local {name} = {{(.+)}}", rooms)[1])
        assert listed and {key.format(one) for one in listed for key in keys} <= own


def test_surprises_in_the_game_stay_secret() -> None:
    """Neither the launcher nor the menu may say what else is in the game before the player finds it."""
    secret = re.compile("brn|брн|krte|крот|maulwurf|\\bmole|vlak!|hóstiba|trolej|obus", re.IGNORECASE)
    for language in i18n.LANGUAGES:
        for key, value in i18n.texts(language).items():
            if key.startswith(("launcher.", "players.", "install.", "loadcheck.", "firewall.", "runtime.", "game.sdk.", "game.menu.")):
                assert not any(map(secret.search, _wordings(value))), (language, key)


def test_everything_said_in_brno_has_its_text() -> None:
    scripts, own = ROOT / "ue4ss" / "BisGhost" / "Scripts", i18n.texts("cs")
    plan = (scripts / "brno_act_plan.lua").read_text(encoding="utf-8")
    first, second = (re.findall(r'\{[\d.]+,[\d.]+,"[FLK]","(.+?)"\}', part) for part in plan.split("    ways = {")[0].split("    B = {"))
    spoken = {f"brno.act.{sketch}{number}": text for sketch, lines in (("a", first), ("b", second)) for number, text in enumerate(lines, 1)}
    assert spoken == {key: text for key, text in own.items() if re.fullmatch(r"brno\.act\.[ab]\d+", key)}, "the subtitles are what is recorded"
    talk = (scripts / "brno_talk.lua").read_text(encoding="utf-8")
    names = re.findall(r"\b(?:pitko|krtek|policajtk?a?|hrac_|hlidac|pyrotechnik)\w+", talk.split("talk.LINES = {}")[1].split("talk.places")[0])
    assert {f"brno.talk.{name}" for name in names} | {"brno.talk.drink", "brno.talk.ask"} == {key for key in own if key.startswith("brno.talk.")}
    forager = re.findall(r'"(brno\.forager\.\w+)"', (scripts / "ghost_forager_talk.lua").read_text(encoding="utf-8"))
    assert sorted(forager) == sorted(key for key in own if key.startswith("brno.forager."))


# How many letters fit in their place on the screen, measured from the sizes in ghost_rooms.lua and ghost_map_panel.lua.
PLACES = {
    16: "game.rooms.column_owner game.rooms.refresh game.rooms.back game.rooms.optional game.menu.locked_room game.menu.open_room",
    11: "rule.disable_ai_trains.cell_on rule.disable_ai_trains.cell_off game.rooms.column_trains game.rooms.column_limits rule.ars_limits.cell_on rule.ars_limits.cell_off",
    13: "game.rooms.name game.rooms.most_players",
    10: "game.rooms.column_collisions rule.train_collisions.cell_on rule.train_collisions.cell_off",
    8: "game.rooms.column_lock game.rooms.locked game.rooms.unlocked game.rooms.password",
    7: "game.rooms.column_count",
    39: "room.ostry-provoz room.klidna-smena room.tvrdy-naraz room.volna-trat",
    25: "game.rooms.create_room game.rooms.create game.rooms.join",
    40: "game.rooms.rules game.rooms.choose game.rooms.own_title",
    31: "game.sdk.item game.sdk.title",
    30: "game.sdk.website.button game.sdk.offer.button game.sdk.ready.button",
    24: "game.sdk.open_dashboard",
    17: "game.sdk.back",
    26: "game.sdk.welcome_room",
    34: "game.menu.admin_title game.menu.guest_title game.sdk.welcome game.sdk.welcome_key",
    22: "game.map.your_train game.map.train game.map.your_place",
    28: "game.map.brno game.map.street game.map.open game.map.closed",
    29: "game.map.own_train game.map.other_players game.map.game_trains game.map.you_or_followed game.map.founder game.map.admin",
    38: "game.map.destination game.map.station game.map.speed game.map.limit game.map.doors game.map.number game.map.cars game.map.nearest",
}


@pytest.mark.parametrize("language", i18n.LANGUAGES)
def test_texts_fit_in_their_places(language: str) -> None:
    own = i18n.texts(language)
    for most, keys in PLACES.items():
        for key in keys.split():
            assert len(own[key]) <= most, (key, own[key])
    for key, value in own.items():
        if key.startswith(("rule.", "notice_kind.")) and key.count(".") == 1:
            assert len(value) <= 48, (key, value)
        elif key.startswith("game.menu.") and "title" not in key:
            assert len(value) <= 150, (key, value)  # three lines between the lists of the menu
        elif key.startswith("game.sdk.") and (key.endswith(".line") or ".error." in key):
            assert len(value) <= 98, (key, value)  # one line over the whole screen
        elif key.startswith(("refusal.", "rooms.", "steam.")):
            assert len(value) <= 200, (key, value)
    assert sum(len(own[f"game.map.{key}"]) for key in ("close", "move", "zoom", "next_train", "whole_or_back")) <= 78
    assert len(own["game.map.drives"].format(train="81-71")) <= 17 and max(len(own[f"game.map.{key}"]) for key in ("on_foot", "drives_train", "rides")) <= 17
    assert len(own["game.map.in_own_train"].format(train="81-71")) <= 38
    assert max(len(own["game.map.turnback"].format(station="Dejvická")), len(own["game.map.near"].format(station="Náměstí Míru"))) <= 38
    short = [own[f"game.map.{key}_short"] for key in ("open", "closed")]
    assert len(own["game.map.doors_differ"].format(left=max(short, key=len), right=max(short, key=len))) <= 28


def test_columns_of_the_table_of_rooms_hold_their_texts() -> None:
    """Measured in the game: a letter takes 13 at the size 16 and 12 at 14, and 14 stay free behind the text.
    PLACES has how many letters each column gets."""
    rooms = (ROOT / "ue4ss" / "BisGhost" / "Scripts" / "ghost_rooms.lua").read_text(encoding="utf-8")
    columns = {name: (int(width), int(size)) for name, width, key, size in re.findall(r'\{"(\w+)", (\d+), "(game\.rooms\.column_\w+)", (\d+)\}', rooms)}
    most = {"name": 39, "owner": 14, "count": 7, "lock": 8, "trains": 11, "collisions": 10, "limits": 11}
    assert columns.keys() == most.keys() and sum(width for width, _ in columns.values()) <= 1400 - 2 * 16 - 10
    for name, (width, size) in columns.items():
        assert most[name] * (13 if size == 16 else 12) + 14 <= width, name


def test_locales_are_part_of_the_package_and_of_the_release() -> None:
    assert '"locales/*"' in (ROOT / "pyproject.toml").read_text(encoding="utf-8")
    script = (ROOT / "publish-release.ps1").read_text(encoding="utf-8-sig")
    assert '$relative.StartsWith("locales/"' in script
    for language in i18n.LANGUAGES:
        assert script.count(f'locales/{language}.json"') == 2


def test_spare_languages_values_and_numbers(monkeypatch) -> None:
    own = {"cs": {"list.and": " a ", "a": "{name} má {count}", "only": "česky", "n": {"one": "{count} vůz", "few": "{count} vozy", "many": "{count} vozu", "other": "{count} vozů"}},
           "en": {"list.and": " and ", "a": "{name} has {count}", "b": "English"}, "de": {"a": "{name} hat {count}"}, "ru": {}, "uk": {}}
    monkeypatch.setattr(i18n, "texts", own.__getitem__)
    assert i18n.text("a", "de", name="{count}", count=2.5) == "{count} hat 2,5"
    assert i18n.text("a", "en", name=["Eva", "Jan", "Petr"], count=2.5) == "Eva, Jan and Petr has 2.5"
    assert i18n.text("b", "de") == "English" and i18n.text("only", "ru") == "česky"
    assert [i18n.text("n", "ru", count=count) for count in (1, 4, 5, 1.5, 2.0)] == ["1 vůz", "4 vozy", "5 vozů", "1,5 vozu", "2 vozy"]
    assert i18n.text("a", name="Eva", count=1) == "Eva má 1"
    with pytest.raises(KeyError):
        i18n.text("nothing")


def test_forms_after_numbers() -> None:
    for language in ("ru", "uk"):
        assert [i18n.plural(language, n) for n in (1, 21, 2, 24, 5, 11, 12, 14, 111, 0, 0.5)] == [
            "one", "one", "few", "few", "many", "many", "many", "many", "many", "many", "other"]
    assert [i18n.plural("cs", n) for n in (1, 2, 4, 5, 0, 21, 1.5)] == ["one", "few", "few", "other", "other", "other", "many"]
    assert [i18n.plural("de", n) for n in (1, 2, 0, 1.5)] == ["one", "other", "other", "other"]


def test_language_is_read_from_the_settings_of_the_game(tmp_path: Path) -> None:
    assert i18n.saved_language(tmp_path) is None
    (tmp_path / "Windows").mkdir()
    (tmp_path / "Windows" / "GameUserSettings.ini").write_text("[Internationalization]\nCulture=de-DE\n", encoding="utf-8")
    assert i18n.saved_language(tmp_path) == "de"
    menu = tmp_path / "MenuSystemConfig.json"
    menu.write_text('{"GameLanguage":"uk"}', encoding="utf-8")
    assert i18n.saved_language(tmp_path) == "uk"
    for broken in ('{"GameLanguage":5}', "[]", "{", '{"GameLanguage":"fr"}'):
        menu.write_text(broken, encoding="utf-8")
        assert i18n.saved_language(tmp_path) == "de"


def test_running_game_goes_before_its_saved_settings(monkeypatch) -> None:
    monkeypatch.delenv("BIS_LANGUAGE")
    monkeypatch.setattr(i18n, "_heard", None)
    monkeypatch.setattr(i18n, "_saved", (float("-inf"), None))
    monkeypatch.setattr(i18n, "saved_language", lambda: "de")
    assert i18n.language() == "de"
    snapshot = TelemetrySnapshot.from_dict({"language": "ru"})
    i18n.hear(snapshot.language)
    i18n.hear(None)
    i18n.hear("xx")
    assert i18n.language() == "ru"
    assert TelemetrySnapshot.from_dict({"language": ["ru"]}).language is None


def test_web_page_gets_the_texts() -> None:
    page = i18n.page("game.overlay.")
    assert page["language"] == "cs" and page["texts"]["game.overlay.telemetry"] == "telemetrie"
    assert all(key.startswith("game.overlay.") for key in page["texts"])


# Czech that is not a text for the player: names of things in the game, characters of fonts and keys,
# words the SDK looks for in the messages of the game, what is written on things (the panel in Brno, the
# screen of Vlak, the monitors of the dispatchers), names of people, the sketches as they are recorded, and the name of the project.
NO_TEXTS = set("""
__init__.py mp.py notices.py place.py
brno_act.lua brno_act_plan.lua brno_sing_plan.lua brno_laptop.lua brno_note.lua ghost_forager.lua ghost_dispatch_data.lua ghost_dispatch_text.lua
brno_note.py brno_radio.py dashboard.html live.py ghost_map_data.lua ghost_radio.lua ghost_train.lua ghost_tv.lua mock.py sources.py
""".split())
CZECH = re.compile("[áčďéěíňóřšťúůýž]", re.IGNORECASE)


def _czech(path: Path) -> bool:
    source = path.read_text(encoding="utf-8")
    if path.suffix == ".py":
        tree = ast.parse(source)
        notes = {id(node.value) for node in ast.walk(tree) if isinstance(node, ast.Expr)}
        return any(isinstance(node, ast.Constant) and isinstance(node.value, str) and id(node) not in notes and CZECH.search(node.value)
                   for node in ast.walk(tree))
    if path.suffix == ".lua":
        found = re.finditer(r'--[^\n]*|"((?:\\.|[^"\\\n])*)"', source)
        return any(match[1] and CZECH.search(match[1]) for match in found)
    return bool(CZECH.search(source))


def test_no_new_czech_text_outside_the_locales() -> None:
    files = [*(ROOT / "src" / "bis_telemetry").glob("*.py"), ROOT / "src" / "bis_telemetry" / "dashboard.html",
             *(path for path in (ROOT / "ue4ss").rglob("*.lua") if not path.name.startswith("ghost_text_"))]
    found = {path.name for path in files if _czech(path)}
    assert found - NO_TEXTS == set(), "put the texts into src/bis_telemetry/locales"
    assert NO_TEXTS - found == set(), "these have no Czech any more, take them out of the list"


def test_tables_are_installed_and_updated_with_the_scripts(tmp_path: Path) -> None:
    source, tables = ROOT / "ue4ss", [path.name for path in build_lua_texts.files()]
    _copy_mod(tmp_path, "BisGhost", source)
    installed = tmp_path / "BisGhost" / "Scripts"
    assert all((installed / name).is_file() for name in [*tables, "ghost_lang.lua"])
    (installed / tables[0]).write_text("return {}", encoding="utf-8")
    assert _mod_scripts_outdated(tmp_path / "BisGhost", source / "BisGhost") is True
    _copy_mod_scripts(tmp_path, "BisGhost", source)
    assert _mod_scripts_outdated(tmp_path / "BisGhost", source / "BisGhost") is False


def test_the_readme_of_the_package_names_the_buttons_in_every_language() -> None:
    script = (ROOT / "publish-release.ps1").read_bytes()
    assert script.startswith(b"\xef\xbb\xbf"), "without the mark Windows PowerShell reads the Czech part wrong"
    czech = re.search(r"\$releaseReadme = @'\r?\n(.+?)\r?\n'@", script.decode("utf-8-sig"), re.DOTALL)[1]
    assert "English, Deutsch, Русский, Українська" in czech.splitlines()[2], "it says at the beginning that the others are below"
    others = re.split(r"^# (.+)\n", (ROOT / "misc" / "release-readme.md").read_text(encoding="utf-8"), flags=re.MULTILINE)
    assert others[1::2] == ["English", "Deutsch", "Русский", "Українська"]
    parts = dict(zip(("cs", "en", "de", "ru", "uk"), (czech.replace("\r\n", "\n"), *others[2::2]), strict=True))
    shape = [len(re.findall(mark, parts["cs"], re.MULTILINE)) for mark in ("^## ", "^- ", r"^\d\. ")]
    secret = re.compile("brn|брн|krte|крот|maulwurf|mole|hóstiba|trolej|obus", re.IGNORECASE)
    for language, part in parts.items():
        named = {name.casefold() for name in re.findall(r"\*\*(.+?)\*\*", part)}
        for key in ("launcher.one.install", "launcher.one.play", "launcher.firewall.allow", "game.sdk.item", "game.sdk.ready.button"):
            assert i18n.text(key, language).casefold() in named, (language, key)
        assert [len(re.findall(mark, part, re.MULTILINE)) for mark in ("^## ", "^- ", r"^\d\. ")] == shape, language
        assert set(re.findall(r"`(.+?)`", part)) == set(re.findall(r"`(.+?)`", parts["cs"])), language
        assert not secret.search(part), language
