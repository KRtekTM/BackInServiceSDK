import os
import re
import subprocess
from pathlib import Path

import pytest

from bis_telemetry import i18n


def test_every_script_knows_the_name_of_the_map() -> None:
    # A harness uses the same name as its script, so it cannot notice a wrong one.
    root = Path(__file__).resolve().parents[1]
    scripts = (root / "ue4ss" / "BisGhost" / "Scripts").glob("*.lua")
    used = {(name, path.name) for path in scripts for name in re.findall(r'"(Metromap\w*)"', path.read_text(encoding="utf-8"))}
    assert ("Metromap_03_23", "ghost_depot.lua") in used
    assert {name for name, _ in used} == {"Metromap_03_23"}, used


def test_bisghost_lua_harness() -> None:
    lua_runtime = os.environ.get("BIS_LUA_RUNTIME")
    if not lua_runtime or not Path(lua_runtime).is_file():
        pytest.skip("set BIS_LUA_RUNTIME to the supplied Lua runtime to run the ghost harness")

    root = Path(__file__).resolve().parents[1]
    for harness_name, expected in (
        ("ghost_harness.lua", "BisGhost harness passed"),
        ("ghost_street_harness.lua", "BisGhost street harness passed"),
        ("ghost_portal_harness.lua", "BisGhost portal harness passed"),
        ("ghost_lang_harness.lua", "BisGhost lang harness passed"),
        ("ghost_motion_harness.lua", "BisGhost motion harness passed"),
        ("ghost_world_harness.lua", "BisGhost world harness passed"),
        ("ghost_turnback_signals_harness.lua", "BisGhost turnback signals harness passed"),
        ("ghost_room_harness.lua", "BisGhost room harness passed"),
        ("ghost_rooms_harness.lua", "BisGhost rooms harness passed"),
        ("ghost_start_harness.lua", "BisGhost start harness passed"),
        ("ghost_tunnel_harness.lua", "BisGhost tunnel harness passed"),
        ("ghost_ars_harness.lua", "BisGhost ars harness passed"),
        ("ghost_avatar_harness.lua", "BisGhost avatar harness passed"),
        ("ghost_torch_harness.lua", "BisGhost torch harness passed"),
        ("ghost_graffiti_harness.lua", "BisGhost graffiti harness passed"),
        ("ghost_spray_harness.lua", "BisGhost spray harness passed"),
        ("ghost_handset_harness.lua", "BisGhost handset harness passed"),
        ("ghost_hands_harness.lua", "BisGhost hands harness passed"),
        ("ghost_shop_harness.lua", "BisGhost shop harness passed"),
        ("ghost_inventory_harness.lua", "BisGhost inventory harness passed"),
        ("ghost_widget_harness.lua", "BisGhost widget harness passed"),
        ("ghost_hiss_harness.lua", "BisGhost hiss harness passed"),
        ("ghost_tidy_harness.lua", "BisGhost tidy harness passed"),
        ("ghost_crouch_harness.lua", "BisGhost crouch harness passed"),
        ("ghost_jump_harness.lua", "BisGhost jump harness passed"),
        ("ghost_train_sound_harness.lua", "BisGhost train sound harness passed"),
        ("ghost_train_doors_harness.lua", "BisGhost train doors harness passed"),
        ("ghost_tube_harness.lua", "BisGhost tube harness passed"),
        ("ghost_horn_harness.lua", "BisGhost horn harness passed"),
        ("ghost_passengers_harness.lua", "BisGhost passengers harness passed"),
        ("ghost_crowd_harness.lua", "BisGhost crowd harness passed"),
        ("ghost_arrivals_harness.lua", "BisGhost arrivals harness passed"),
        ("ghost_contact_harness.lua", "BisGhost contact harness passed"),
        ("ghost_notices_harness.lua", "BisGhost notices harness passed"),
        ("ghost_radio_harness.lua", "BisGhost radio harness passed"),
        ("ghost_radio_voice_harness.lua", "BisGhost radio voice harness passed"),
        ("ghost_forager_harness.lua", "BisGhost forager harness passed"),
        ("brno_chore_harness.lua", "BisGhost chore harness passed"),
        ("ghost_vlak_harness.lua", "BisGhost vlak harness passed"),
        ("ghost_tv_harness.lua", "BisGhost tv harness passed"),
        ("brno_note_harness.lua", "BisGhost Brno note harness passed"),
        ("brno_egg_harness.lua", "BisGhost Brno egg harness passed"),
        ("brno_sounds_harness.lua", "BisGhost Brno sounds harness passed"),
        ("brno_organ_harness.lua", "BisGhost Brno organ harness passed"),
        ("brno_organ_range_harness.lua", "BisGhost Brno organ range harness passed"),
        ("brno_vest_harness.lua", "BisGhost Brno vest harness passed"),
        ("brno_leaving_harness.lua", "BisGhost Brno leaving harness passed"),
        ("brno_arrival_harness.lua", "BisGhost Brno arrival harness passed"),
        ("brno_radio_harness.lua", "BisGhost Brno radio harness passed"),
        ("ghost_recording_harness.lua", "BisGhost recording harness passed"),
        ("brno_grinder_harness.lua", "BisGhost Brno grinder harness passed"),
        ("brno_police_harness.lua", "BisGhost Brno police harness passed"),
        ("brno_patrol_harness.lua", "BisGhost Brno patrol harness passed"),
        ("brno_shade_harness.lua", "BisGhost Brno shade harness passed"),
        ("brno_stars_harness.lua", "BisGhost Brno stars harness passed"),
        ("brno_smoke_harness.lua", "BisGhost Brno smoke harness passed"),
        ("brno_flash_harness.lua", "BisGhost Brno flash harness passed"),
        ("brno_burst_harness.lua", "BisGhost Brno burst harness passed"),
        ("brno_beam_harness.lua", "BisGhost Brno beam harness passed"),
        ("brno_letters_harness.lua", "BisGhost Brno letters harness passed"),
        ("brno_space_harness.lua", "BisGhost Brno space harness passed"),
        ("brno_watch_harness.lua", "BisGhost Brno watch harness passed"),
        ("brno_shine_harness.lua", "BisGhost Brno shine harness passed"),
        ("brno_glow_harness.lua", "BisGhost Brno glow harness passed"),
        ("brno_build_harness.lua", "BisGhost Brno build harness passed"),
        ("brno_clocks_harness.lua", "BisGhost Brno clocks harness passed"),
        ("brno_panel_harness.lua", "BisGhost Brno panel harness passed"),
        ("brno_act_harness.lua", "BisGhost Brno act harness passed"),
        ("brno_sing_harness.lua", "BisGhost Brno sing harness passed"),
        ("brno_clap_harness.lua", "BisGhost Brno clap harness passed"),
        ("brno_evening_harness.lua", "BisGhost Brno evening harness passed"),
        ("brno_talk_harness.lua", "BisGhost Brno talk harness passed"),
        ("brno_crew_talk_harness.lua", "BisGhost Brno crew talk harness passed"),
        ("brno_naps_harness.lua", "BisGhost Brno naps harness passed"),
        ("brno_typing_harness.lua", "BisGhost Brno typing harness passed"),
        ("ghost_fireworks_harness.lua", "BisGhost fireworks harness passed"),
        ("ghost_birds_harness.lua", "BisGhost birds harness passed"),
        ("ghost_map_harness.lua", "BisGhost map harness passed"),
        ("ghost_daylight_harness.lua", "BisGhost daylight harness passed"),
        ("ghost_dispatcher_harness.lua", "BisGhost dispatcher harness passed"),
        ("ghost_depot_harness.lua", "BisGhost depot harness passed"),
        ("ghost_cab_harness.lua", "BisGhost cab harness passed"),
        ("ghost_vanish_harness.lua", "BisGhost vanish harness passed"),
        ("ghost_first_harness.lua", "BisGhost first train harness passed"),
        ("ghost_sign_harness.lua", "BisGhost sign harness passed"),
        ("ghost_places_harness.lua", "BisGhost places harness passed"),
        ("ghost_postcard_harness.lua", "BisGhost postcard harness passed"),
        ("ghost_veil_harness.lua", "BisGhost veil harness passed"),
        ("ghost_landing_harness.lua", "BisGhost landing harness passed"),
        ("brno_light_harness.lua", "BisGhost Brno light harness passed"),
        ("brno_wall_harness.lua", "BisGhost Brno wall harness passed"),
    ):
        result = subprocess.run(
            [
                lua_runtime,
                str(root / "tests" / "lua" / harness_name),
                str(root / "ue4ss" / "BisGhost" / "Scripts" / "main.lua"),
            ],
            cwd=root,
            capture_output=True,
            text=True,
            timeout=180,
            check=False,
        )
        assert result.returncode == 0, f"Lua harness {harness_name} failed:\n{result.stdout}\n{result.stderr}"
        assert expected in result.stdout


@pytest.mark.parametrize(("harness", "expected"), [
    ("telemetry_next_speed_harness.lua", "BisTelemetry next speed harness passed"),
    ("telemetry_torch_harness.lua", "BisTelemetry torch harness passed"),
])
def test_telemetry_lua_harness(harness: str, expected: str) -> None:
    lua_runtime = os.environ.get("BIS_LUA_RUNTIME")
    if not lua_runtime or not Path(lua_runtime).is_file():
        pytest.skip("set BIS_LUA_RUNTIME to the supplied Lua runtime to run the telemetry harness")
    root = Path(__file__).resolve().parents[1]
    result = subprocess.run(
        [
            lua_runtime,
            str(root / "tests" / "lua" / harness),
            str(root / "ue4ss" / "BisTelemetry" / "Scripts" / "main.lua"),
        ],
        cwd=root, capture_output=True, text=True, timeout=180, check=False,
    )
    assert result.returncode == 0, f"{result.stdout}\n{result.stderr}"
    assert expected in result.stdout


def test_overlay_tells_a_connected_sdk_from_a_missing_one() -> None:
    lua_runtime = os.environ.get("BIS_LUA_RUNTIME")
    if not lua_runtime or not Path(lua_runtime).is_file():
        pytest.skip("set BIS_LUA_RUNTIME to the supplied Lua runtime")
    root = Path(__file__).resolve().parents[1]
    script = """
        package.path = arg[1]:match("^(.*[/\\\\])") .. "?.lua;" .. package.path
        local shown
        package.path = arg[1]:match("^(.*[/\\\\])") .. "?.lua;" .. package.path
        package.preload.ghost_widget = function() return {
            create = function(_, text, look) shown, seen = text, look.opacity return {} end, set_text = function(_, text) shown = text end,
            remove = function() shown = nil end, valid = function() return true end,
            fill = function(text, values) return (text:gsub("{version}", values.version)) end} end
        print = function() end
        local overlay = dofile(arg[1])
        overlay.reset()
        overlay.tick(nil, {}, 1) assert(shown == nil)
        overlay.tick(nil, {modes = {telemetry = false, multiplayer = false, launcher = true}}, 1)
        assert(shown:find("SDK připojeno", 1, true))
        overlay.tick(nil, {modes = {telemetry = true, multiplayer = false, launcher = true}}, 2)
        assert(shown == "SDK běží: telemetrie")
        overlay.tick(nil, {modes = {telemetry = true, multiplayer = true}, room = {name = "Večerní směna"}}, 3)
        assert(shown == "SDK běží: telemetrie + multiplayer (Večerní směna)")
        overlay.tick(nil, {modes = {telemetry = true}, news = {version = "25714832.0.3.140"}}, 3)
        assert(shown == "SDK běží: telemetrie\\nVyšla nová verze SDK 0.3.140, stáhni si ji tlačítkem v launcheru")
        assert(seen > 0.8)
        overlay.tick(nil, {modes = {telemetry = true}, news = {version = "25714832.0.3.140"}, sdk = {status = "offer"}}, 3)
        assert(shown == "SDK běží: telemetrie\\nVyšla nová verze SDK 0.3.140, najdeš ji v hlavním menu pod SDK")
        overlay.tick(nil, {modes = {telemetry = true}, news = {scripts = "old"}}, 3)
        assert(shown == "SDK běží: telemetrie\\nSkripty SDK ve hře jsou zastaralé, aktualizuj je v launcheru a restartuj hru")
        overlay.tick(nil, {modes = {telemetry = true}, news = {scripts = "restart", version = "25714832.0.3.140"}}, 3)
        assert(select(2, shown:gsub("\\n", "")) == 2 and shown:find("restartuj hru", 1, true))
        overlay.tick(nil, {modes = {telemetry = true}, news = {}}, 3) assert(shown == "SDK běží: telemetrie" and seen < 0.7)
        overlay.tick(nil, {modes = {}}, 4) assert(shown == nil)
    """
    path = root / "ue4ss" / "BisGhost" / "Scripts" / "ghost_overlay.lua"
    result = subprocess.run([lua_runtime, "-", str(path)], input=script.encode(), capture_output=True, timeout=180)
    assert result.returncode == 0, result.stderr.decode(errors="replace")


# Every state of the text in the corner: what the SDK sends, and the texts it is made of.
CORNER = {
    "launcher without a menu": ("modes = {launcher = true}", "{connected}"),
    "launcher, rooms in the menu": ("modes = {launcher = true}, rooms = {}", "{connected}"),
    "telemetry": ("modes = {telemetry = true, launcher = true}", "{running:telemetry}"),
    "multiplayer": ("modes = {multiplayer = true}", "{running:multiplayer}"),
    "both in a room": ('modes = {telemetry = true, multiplayer = true}, room = {name = "R {parts} %1"}', "{running:both}"),
    "new version": ('modes = {telemetry = true}, news = {version = "25714832.0.3.140"}', "{running:telemetry}\n{new_version}"),
    "new version in the menu": ('modes = {telemetry = true}, news = {version = "25714832.0.3.140"}, sdk = {status = "offer"}', "{running:telemetry}\n{news}"),
    "old scripts": ('modes = {launcher = true}, rooms = {}, news = {scripts = "old"}', "{connected}\n{old_scripts}"),
    "scripts wait for a restart": ('modes = {telemetry = true}, news = {scripts = "restart"}', "{running:telemetry}\n{restart}"),
    "new version and old scripts": ('modes = {launcher = true}, news = {version = "25714832.0.3.140", scripts = "old"}', "{connected}\n{new_version}\n{old_scripts}"),
}


def corner_text(wanted: str, language: str) -> str:
    """The expected text, put together without the Lua code."""
    def say(key: str, **values: object) -> str:
        return i18n.text(f"game.overlay.{key}", language, **values)

    telemetry, multiplayer = say("telemetry"), say("multiplayer")
    texts = {"running:telemetry": say("running", parts=telemetry), "running:multiplayer": say("running", parts=multiplayer),
             "running:both": say("running", parts=f"{telemetry} + {multiplayer} (R {{parts}} %1)"),
             "new_version": say("new_version", version="0.3.140"), "news": i18n.text("game.sdk.news", language, version="0.3.140")}
    texts |= {key: say(key) for key in ("connected", "old_scripts", "restart")}
    for key, text in texts.items():
        wanted = wanted.replace("{" + key + "}", text)
    return wanted


def test_the_corner_speaks_every_language_in_every_state() -> None:
    """Also when the language changes while the text is shown."""
    lua_runtime = os.environ.get("BIS_LUA_RUNTIME")
    if not lua_runtime or not Path(lua_runtime).is_file():
        pytest.skip("set BIS_LUA_RUNTIME to the supplied Lua runtime")
    path = Path(__file__).resolve().parents[1] / "ue4ss" / "BisGhost" / "Scripts" / "ghost_overlay.lua"
    states = "".join(f"{{{sent}}},\n" for sent, _ in CORNER.values())
    script = """
        package.path = arg[1]:match("^(.*[/\\\\])") .. "?.lua;" .. package.path
        local said, shown, created
        package.preload.ghost_unreal = function() return {object = function() return {} end, result = function() return {ToString = function() return said end} end} end
        package.preload.ghost_widget = function() return {
            create = function(_, text) shown, created = text, created + 1 return {} end, set_text = function(_, text) shown = text end,
            remove = function() shown = nil end, valid = function() return true end} end
        local write = io.write
        print = function() end
        local lang, overlay, now = require("ghost_lang"), dofile(arg[1]), 0
        for _, state in ipairs({""" + states + """}) do
            overlay.reset()
            created = 0
            for _, code in ipairs({"cs", "en", "de", "ru", "uk"}) do
                said, now = code, now + 1000
                lang.tick(now)
                overlay.tick(nil, state, now)
                write(shown, "\\0")
            end
            assert(created == 1, "the text is written again in the same place")
        end
        overlay.tick(nil, {}, now) assert(shown == nil, "without the SDK the corner is empty")
    """
    result = subprocess.run([lua_runtime, "-", str(path)], input=script.encode(), capture_output=True, timeout=30)
    assert result.returncode == 0, result.stderr.decode(errors="replace")
    shown = result.stdout.decode().replace("\r\n", "\n").split("\0")[:-1]
    expected = [corner_text(wanted, language) for _, wanted in CORNER.values() for language in i18n.LANGUAGES]
    assert shown == expected
    for index in range(0, len(shown), 5):
        assert len(set(shown[index:index + 5])) == 5, "each language has its own words"
    if chosen := os.environ.get("BIS_SHOW_CORNER"):
        Path(chosen).write_text("\n---\n".join(shown), encoding="utf-8")
