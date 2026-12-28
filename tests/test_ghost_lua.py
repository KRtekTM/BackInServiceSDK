import os
import subprocess
from pathlib import Path

import pytest


def test_bisghost_lua_harness() -> None:
    lua_runtime = os.environ.get("BIS_LUA_RUNTIME")
    if not lua_runtime or not Path(lua_runtime).is_file():
        pytest.skip("set BIS_LUA_RUNTIME to the supplied Lua runtime to run the ghost harness")

    root = Path(__file__).resolve().parents[1]
    for harness_name, expected in (
        ("ghost_harness.lua", "BisGhost harness passed"),
        ("ghost_motion_harness.lua", "BisGhost motion harness passed"),
        ("ghost_world_harness.lua", "BisGhost world harness passed"),
        ("ghost_room_harness.lua", "BisGhost room harness passed"),
        ("ghost_tunnel_harness.lua", "BisGhost tunnel harness passed"),
        ("ghost_ars_harness.lua", "BisGhost ars harness passed"),
        ("ghost_avatar_harness.lua", "BisGhost avatar harness passed"),
        ("ghost_torch_harness.lua", "BisGhost torch harness passed"),
        ("ghost_graffiti_harness.lua", "BisGhost graffiti harness passed"),
        ("ghost_spray_harness.lua", "BisGhost spray harness passed"),
        ("ghost_handset_harness.lua", "BisGhost handset harness passed"),
        ("ghost_shop_harness.lua", "BisGhost shop harness passed"),
        ("ghost_widget_harness.lua", "BisGhost widget harness passed"),
        ("ghost_hiss_harness.lua", "BisGhost hiss harness passed"),
        ("ghost_crouch_harness.lua", "BisGhost crouch harness passed"),
        ("ghost_jump_harness.lua", "BisGhost jump harness passed"),
        ("ghost_passengers_harness.lua", "BisGhost passengers harness passed"),
        ("ghost_crowd_harness.lua", "BisGhost crowd harness passed"),
        ("ghost_arrivals_harness.lua", "BisGhost arrivals harness passed"),
        ("ghost_contact_harness.lua", "BisGhost contact harness passed"),
        ("ghost_notices_harness.lua", "BisGhost notices harness passed"),
        ("ghost_radio_harness.lua", "BisGhost radio harness passed"),
        ("ghost_radio_voice_harness.lua", "BisGhost radio voice harness passed"),
        ("ghost_forager_harness.lua", "BisGhost forager harness passed"),
        ("ghost_vlak_harness.lua", "BisGhost vlak harness passed"),
        ("ghost_tv_harness.lua", "BisGhost tv harness passed"),
        ("ghost_fireworks_harness.lua", "BisGhost fireworks harness passed"),
        ("ghost_map_harness.lua", "BisGhost map harness passed"),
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
            timeout=30,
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
        cwd=root, capture_output=True, text=True, timeout=30, check=False,
    )
    assert result.returncode == 0, f"{result.stdout}\n{result.stderr}"
    assert expected in result.stdout


def test_overlay_tells_a_connected_sdk_from_a_missing_one() -> None:
    lua_runtime = os.environ.get("BIS_LUA_RUNTIME")
    if not lua_runtime or not Path(lua_runtime).is_file():
        pytest.skip("set BIS_LUA_RUNTIME to the supplied Lua runtime")
    root = Path(__file__).resolve().parents[1]
    script = """
        local shown
        package.preload.ghost_widget = function() return {
            create = function(_, text) shown = text return {} end, set_text = function(_, text) shown = text end,
            remove = function() shown = nil end, valid = function() return true end} end
        print = function() end
        local overlay = dofile(arg[1])
        overlay.reset()
        overlay.tick(nil, {}, 1) assert(shown == nil)
        overlay.tick(nil, {modes = {telemetry = false, multiplayer = false, launcher = true}}, 1)
        assert(shown:find("SDK připojeno", 1, true))
        overlay.tick(nil, {modes = {telemetry = true, multiplayer = false, launcher = true}}, 2)
        assert(shown == "SDK běží: telemetrie")
        overlay.tick(nil, {modes = {}}, 3) assert(shown == nil)
    """
    path = root / "ue4ss" / "BisGhost" / "Scripts" / "ghost_overlay.lua"
    result = subprocess.run([lua_runtime, "-", str(path)], input=script.encode(), capture_output=True, timeout=30)
    assert result.returncode == 0, result.stderr.decode(errors="replace")
