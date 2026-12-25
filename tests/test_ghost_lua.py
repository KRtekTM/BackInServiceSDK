import os
import subprocess
from pathlib import Path

import pytest


def test_bisghost_lua_harness() -> None:
    lua_runtime = os.environ.get("BIS_LUA_RUNTIME")
    if not lua_runtime or not Path(lua_runtime).is_file():
        pytest.skip("set BIS_LUA_RUNTIME to the supplied Lua runtime to run the ghost harness")

    root = Path(__file__).resolve().parents[1]
    result = subprocess.run(
        [
            lua_runtime,
            str(root / "tests" / "lua" / "ghost_harness.lua"),
            str(root / "ue4ss" / "BisGhost" / "Scripts" / "main.lua"),
        ],
        cwd=root,
        capture_output=True,
        text=True,
        timeout=30,
        check=False,
    )
    assert result.returncode == 0, f"Lua harness failed:\n{result.stdout}\n{result.stderr}"
    assert "BisGhost harness passed" in result.stdout
