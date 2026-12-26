import os
import subprocess
from pathlib import Path

import pytest

from bis_telemetry.paths import mp_remote_file, sdk_home

ROOT = Path(__file__).resolve().parents[1]


@pytest.fixture(autouse=True)
def _player(monkeypatch) -> None:
    for name in ("BIS_MP_REMOTE_FILE", "BIS_MP_REMOTE_PIPE", "BIS_TELEMETRY_HOME"):
        monkeypatch.delenv(name, raising=False)
    monkeypatch.setenv("USERPROFILE", r"C:\Users\Kelimek")
    monkeypatch.setenv("LOCALAPPDATA", r"C:\Users\Kelimek\AppData\Local")


def test_only_the_file_for_the_game_leaves_appdata(monkeypatch) -> None:
    assert mp_remote_file() == Path(r"C:\Users\Kelimek\.backinservice-sdk\mp_remote.json")
    assert sdk_home() == Path(r"C:\Users\Kelimek\AppData\Local\BackInServiceSDK")  # settings stay
    monkeypatch.setenv("BIS_TELEMETRY_HOME", r"D:\sdk")
    assert mp_remote_file() == Path(r"D:\sdk\mp_remote.json")
    assert sdk_home() == Path(r"D:\sdk")


@pytest.mark.parametrize("home", [None, r"D:\sdk"])
def test_the_mod_reads_the_file_the_launcher_writes(monkeypatch, home) -> None:
    lua = os.environ.get("BIS_LUA_RUNTIME")
    if not lua or not Path(lua).is_file():
        pytest.skip("set BIS_LUA_RUNTIME to the supplied Lua runtime")
    if home:
        monkeypatch.setenv("BIS_TELEMETRY_HOME", home)
    script = (ROOT / "ue4ss" / "BisGhost" / "Scripts" / "main.lua").read_text(encoding="utf-8")
    functions = script[script.index("local function env(") : script.index("local pipe = ")]
    result = subprocess.run([lua, "-e", functions + "\nprint(feed_path())"], capture_output=True, text=True, timeout=30)
    assert result.returncode == 0, result.stderr
    assert Path(result.stdout.strip()) == mp_remote_file()
