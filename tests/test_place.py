import json
import os
import re
import subprocess
import sys
import time
import zipfile
from hashlib import sha256
from pathlib import Path

import pytest

from bis_telemetry import __version__, extra, launcher, place, upgrade
from bis_telemetry.i18n import LANGUAGES, text as worded
from bis_telemetry.sdk_menu import SdkMenu
from bis_telemetry.updates import Release, menu_state

NEW = "25714832.9.9.9"
MAIN = "ue4ss/{}/Scripts/main.lua"


def _release(root: Path, version: str, *, python: str = "3.15.3", lua: str = "old") -> Path:
    files = {name: "x" for name in place.NEEDED} | {
        "src/start.pyw": f"# {version}", "src/bis_telemetry/__init__.py": f'GAME_STEAM_BUILD = 25714832\nSDK_VERSION = "{version.partition(".")[2]}"',
        "misc/bis-sdk.ico": "i", "data/prague_metro.json": "{}", "runtime/pythonw.exe": "p",
        "runtime/version.txt": python, MAIN.format("BisTelemetry"): lua, MAIN.format("BisGhost"): lua,
        "src/bis_telemetry/__pycache__/x.pyc": "c",
    }
    for name, text in files.items():
        (root / name).parent.mkdir(parents=True, exist_ok=True)
        (root / name).write_text(text, encoding="utf-8")
    data = root.with_name(f"{root.name}-data")
    data.mkdir(exist_ok=True)
    (data / "a.bin").write_text(lua)
    extra.pack(data, root)
    return root


def _has_data(version: str) -> bool:
    name = extra.wanted(place.version_dir(version) / "src" / "bis_telemetry")
    return (place.home() / "extra" / name / "a.bin").is_file()


def _package(tmp_path: Path, version: str = NEW, **options) -> bytes:
    root = _release(tmp_path / "packed", version, **options)
    with zipfile.ZipFile(tmp_path / "p.zip", "w") as archive:
        for path in root.rglob("*"):
            if path.is_file():
                archive.write(path, path.relative_to(root).as_posix())
    return (tmp_path / "p.zip").read_bytes()


@pytest.fixture
def sdk(monkeypatch, tmp_path):
    """This SDK as if it were installed in its lasting folder, and a game with its scripts."""
    monkeypatch.setenv("BIS_SDK_HOME", str(tmp_path / "home"))
    monkeypatch.setenv("BIS_TELEMETRY_HOME", str(tmp_path / "feed"))
    monkeypatch.setattr("bis_telemetry.install.find_shipping_pid", lambda: None)
    monkeypatch.setattr(place, "_shortcut", lambda path, *_args: path.write_text("lnk"))
    release = _release(tmp_path / "unpacked", __version__)
    monkeypatch.setattr(place, "own_root", lambda: release)
    place.install_self()
    monkeypatch.setattr(place, "own_root", lambda: place.version_dir(__version__).resolve())
    win64 = tmp_path / "game"
    for name in ("BisTelemetry", "BisGhost"):
        script = win64 / "ue4ss" / "Mods" / name / "Scripts" / "main.lua"
        script.parent.mkdir(parents=True)
        script.write_text("old", encoding="utf-8")
    monkeypatch.setattr(upgrade, "game_win64_dir", lambda: win64)
    return win64


def _serve(monkeypatch, body: bytes, **changes) -> Release:
    import io

    monkeypatch.setattr("urllib.request.urlopen", lambda request, timeout, context: io.BytesIO(body))
    return Release(**{"version": NEW, "url": "https://github.com/x", "sha256": sha256(body).hexdigest(), "size": len(body)} | changes)


def _scripts(win64: Path) -> set[str]:
    return {path.read_text(encoding="utf-8") for path in win64.rglob("main.lua")}


def test_installation_has_its_own_python_and_the_game_knows_what_to_start(sdk, tmp_path) -> None:
    home = tmp_path / "home"
    assert place.installed_version() == __version__ and place.is_home() and not place.is_release()
    assert (home / "python" / "3.15.3" / "pythonw.exe").is_file()
    assert _has_data(__version__)
    assert not list((home / "versions").rglob("__pycache__")) and not list(home.rglob("*.part"))
    address, path = (tmp_path / "feed" / "start.txt").read_text().splitlines()
    assert address.startswith("file:///") and address.isascii() and Path(path) == home / "start.lnk"
    place.unregister()
    assert not (tmp_path / "feed" / "start.txt").exists()


def test_a_working_copy_is_neither_a_release_nor_installed(monkeypatch, tmp_path) -> None:
    monkeypatch.setenv("BIS_SDK_HOME", str(tmp_path))
    assert not place.is_release() and not place.is_home() and place.installed_version() is None
    assert not place.hand_over([])


def test_update_is_stored_and_then_used(sdk, monkeypatch, tmp_path) -> None:
    seen, started = [], []
    upgrade.fetch(_serve(monkeypatch, _package(tmp_path, lua="new")), seen.append)
    assert seen[-1] == 100 and upgrade.ready_version() == NEW
    assert _scripts(sdk) == {"old"} and place.installed_version() == __version__, "nothing changes until the game is closed"
    assert _has_data(NEW) and _has_data(__version__) and not list(place.home().rglob(extra.PACKED)), "all came at once"

    class Process:
        def __init__(self, command, **_options) -> None:
            started.append(command)
            (place.home() / "started.txt").write_text(f"{NEW} 5")

        def poll(self):
            return None

    monkeypatch.setattr(upgrade.subprocess, "Popen", Process)
    upgrade.switch([place.BACKGROUND], patience=2)
    assert started[0][1:] == [str(place.home() / "start.pyw"), place.BACKGROUND, upgrade.AFTER_UPDATE]
    assert place.installed_version() == NEW and _scripts(sdk) == {"new"}
    assert place.read_current()["previous"] == __version__ and upgrade.ready_version() is None
    assert (place.home() / "start.pyw").read_text() == f"# {NEW}"


@pytest.mark.parametrize("ending", ["ends", "silent", "no program"])
def test_a_version_that_does_not_start_is_taken_back(sdk, monkeypatch, tmp_path, ending) -> None:
    upgrade.fetch(_serve(monkeypatch, _package(tmp_path, lua="new")))
    killed = []

    class Process:
        def __init__(self, *_args, **_options) -> None:
            if ending == "no program":
                raise FileNotFoundError("pythonw.exe")

        def poll(self):
            return 1 if ending == "ends" else None

        def kill(self) -> None:
            killed.append(True)

        def wait(self, _timeout) -> None:
            pass

    monkeypatch.setattr(upgrade.subprocess, "Popen", Process)
    with pytest.raises(upgrade.UpgradeError):
        upgrade.switch([], patience=0.3)
    assert place.installed_version() == __version__ and _scripts(sdk) == {"old"}
    assert (place.home() / "start.pyw").read_text() == f"# {__version__}"
    assert upgrade.ready_version() is None and upgrade.failed_version() == NEW, "it must not be tried in a circle"
    assert bool(killed) is (ending == "silent")


def test_running_game_keeps_its_scripts(sdk, monkeypatch, tmp_path) -> None:
    upgrade.fetch(_serve(monkeypatch, _package(tmp_path, lua="new")))
    monkeypatch.setattr("bis_telemetry.install.find_shipping_pid", lambda: 5)
    monkeypatch.setattr(upgrade.subprocess, "Popen", lambda *_a, **_k: pytest.fail("started"))
    with pytest.raises(RuntimeError):
        upgrade.switch([], patience=0.3)
    assert _scripts(sdk) == {"old"} and place.installed_version() == __version__


def test_wrong_packages_change_nothing(sdk, monkeypatch, tmp_path) -> None:
    good = _package(tmp_path)
    with zipfile.ZipFile(tmp_path / "evil.zip", "w") as archive:
        archive.writestr("../../evil.txt", "x")
    evil = (tmp_path / "evil.zip").read_bytes()
    other = _package(tmp_path / "other", "25714832.9.9.8")
    for body, changes in ((good, {"sha256": "0" * 64}), (good, {"size": len(good) - 1}), (good[:-5], {}), (evil, {}), (b"x", {}), (other, {})):
        with pytest.raises(upgrade.UpgradeError) as problem:
            upgrade.fetch(_serve(monkeypatch, body, **changes))
        assert problem.value.code == "damaged"
        assert upgrade.ready_version() is None and place.installed_version() == __version__
        assert not (place.home() / "download").exists() and not (tmp_path / "evil.txt").exists()
        assert [path.name for path in (place.home() / "versions").iterdir()] == [__version__]


def test_old_versions_are_thrown_away_but_not_the_last_one(sdk) -> None:
    versions = place.home() / "versions"
    for name in ("25714832.0.1.1", "25714832.0.1.2", NEW, "notes"):
        (versions / name).mkdir()
    place.write_current(place.read_current() | {"previous": "25714832.0.1.2"})
    place.clean_up()
    assert {path.name for path in versions.iterdir()} == {__version__, "25714832.0.1.2", NEW, "notes"}


def test_settings_of_python_from_the_store_are_taken_over_once(monkeypatch, tmp_path) -> None:
    monkeypatch.delenv("BIS_TELEMETRY_HOME", raising=False)
    monkeypatch.setenv("LOCALAPPDATA", str(tmp_path))
    hidden = tmp_path / "Packages" / "PythonSoftwareFoundation.Python.3.13_qbz5n2kfra8p0" / "LocalCache" / "Local" / "BackInServiceSDK"
    assert not place.adopt_store_settings()
    hidden.mkdir(parents=True)
    (hidden / "launcher-settings.json").write_text("mine")
    (hidden / "mp_secret_id.txt").write_text("hidden")
    (tmp_path / "BackInServiceSDK").mkdir()
    (tmp_path / "BackInServiceSDK" / "mp_secret_id.txt").write_text("there")
    assert place.adopt_store_settings() and not place.adopt_store_settings()
    assert (tmp_path / "BackInServiceSDK" / "launcher-settings.json").read_text() == "mine"
    assert (tmp_path / "BackInServiceSDK" / "mp_secret_id.txt").read_text() == "there"


def test_menu_downloads_offers_the_restart_and_hears_each_click_once(sdk, monkeypatch, tmp_path) -> None:
    release = _serve(monkeypatch, _package(tmp_path))
    menu = SdkMenu(__version__)
    try:
        assert menu_state()["status"] == "current" and not menu.download()
        menu.offer(release)
        assert menu_state()["status"] == "offer" and menu_state()["new"] == "9.9.9"
        click = {"id": int(time.time() * 1000), "do": "update"}
        menu.hear(click), menu.hear(click), menu.hear({"id": click["id"] + 1, "do": "join"}), menu.hear(None)
        menu.hear({"id": click["id"] - 60_000, "do": "finish"})
        assert menu.asked() == ["update"] and menu.asked() == [] and menu.state()["ack"] == click["id"]
        assert menu.download() and not menu.download() or menu.ready
        menu._thread.join(10)
        assert menu_state()["status"] == "ready" and menu_state()["percent"] == 100
        menu.restart()
        assert menu_state()["status"] == "restarting"
        menu.failed("start")
        assert menu_state()["status"] == "offer" and menu_state()["error"] == "start"
    finally:
        menu.close()
    assert menu_state() is None


def test_without_the_lasting_folder_the_menu_leads_to_the_website(monkeypatch, tmp_path) -> None:
    monkeypatch.setenv("BIS_SDK_HOME", str(tmp_path))
    menu = SdkMenu(__version__)
    menu.offer(Release(NEW, "https://github.com/x", "0" * 64, 5))
    assert menu_state()["status"] == "website" and not menu.download()
    menu.close()


def test_start_script_finds_both_layouts(tmp_path) -> None:
    source = Path(__file__).resolve().parents[1] / "src" / "start.pyw"
    for version in (None, "25714832.0.0.1"):
        base = tmp_path / str(version)
        root = base / "versions" / version if version else base
        package = root / "src" / "bis_telemetry"
        package.mkdir(parents=True)
        (package / "__init__.py").write_text("")
        (package / "launcher.py").write_text("import os\ndef run_launcher(args):\n    print(args, os.environ['BIS_SDK_ROOT'])\n    return 3\n")
        script = (base if version else base / "src") / "start.pyw"
        script.write_text(source.read_text(encoding="utf-8"), encoding="utf-8")
        if version:
            (base / "current.json").write_text(json.dumps({"version": version}))
        done = subprocess.run([sys.executable, "-I", str(script), "--background"], capture_output=True, text=True, timeout=30)
        assert done.returncode == 3 and "--background" in done.stdout and str(root) in done.stdout, done.stderr


@pytest.mark.skipif(sys.platform != "win32", reason="Windows only")
def test_second_launcher_calls_the_first(monkeypatch, tmp_path) -> None:
    from bis_telemetry.single import Calls, call_running

    monkeypatch.setenv("BIS_TELEMETRY_HOME", str(tmp_path / str(os.getpid())))
    assert not call_running(show=True)
    calls = Calls()
    assert call_running(show=False) and not calls.called()
    assert call_running(show=True) and calls.called() and not calls.called()
    calls.close()
    assert not call_running(show=True)


def test_welcome_table_has_every_rule() -> None:
    from bis_telemetry.room_list import RULES, rule_rows

    assert ["Limity ARS", "povoleny"] in rule_rows({"ars_limits": True})
    assert ["Tunely", "tmavé"] in rule_rows({}) and len(rule_rows({})) == len(RULES)


COMPILER = Path(os.environ.get("SystemRoot", "C:/Windows")) / "Microsoft.NET" / "Framework64" / "v4.0.30319" / "csc.exe"


@pytest.mark.skipif(not COMPILER.is_file(), reason="needs the compiler of Windows")
@pytest.mark.parametrize("installed", [False, True])
def test_starter_starts_python_next_to_it(tmp_path, installed) -> None:
    base = tmp_path / "Ondřej s mezerou"
    source = Path(__file__).resolve().parents[1] / "src" / "starter" / "BackInServiceSDK.cs"
    # A small program in place of Python tells what it was started with.
    python = base / ("python/3.15.3" if installed else "runtime") / "pythonw.exe"
    script = base / ("start.pyw" if installed else "src/start.pyw")
    for path in (python, script):
        path.parent.mkdir(parents=True, exist_ok=True)
    script.write_text("")
    starter, fake, heard = base / place.STARTER, tmp_path / "fake.cs", base / "heard.txt"
    fake.write_text('using System.IO; class P { static void Main(string[] a) { File.WriteAllLines("heard.part", a); File.Move("heard.part", "heard.txt"); } }')
    for out, code in ((starter, source), (python, fake)):
        subprocess.run([COMPILER, "/nologo", "/target:winexe", "/codepage:65001", f"/out:{out}", code], check=True, capture_output=True, timeout=60)
    if installed:
        (base / "current.json").write_text(json.dumps({"version": "25714832.0.0.1", "python": "3.15.3", "previous": None, "ready": {"version": NEW, "python": "9"}}))
    assert subprocess.run([starter, "--background"], timeout=30).returncode == 0
    deadline = time.monotonic() + 10
    while not heard.exists() and time.monotonic() < deadline:
        time.sleep(0.05)
    assert heard.read_text(encoding="utf-8").splitlines() == [str(script), "--background"]
    script.unlink()
    assert subprocess.run([starter, "--background"], timeout=30).returncode == 1


@pytest.mark.skipif(not COMPILER.is_file(), reason="needs the compiler of Windows")
def test_starter_says_in_five_languages_that_files_are_missing(tmp_path) -> None:
    """It cannot use the files with texts: they are among the missing ones. The program is only built here."""
    source = Path(__file__).resolve().parents[1] / "src" / "starter" / "BackInServiceSDK.cs"
    assert source.read_bytes().startswith(b"\xef\xbb\xbf"), "the compiler knows from it that this is UTF-8"
    said = dict(re.findall(r'case "(cs|de|ru|uk)":(?: case "sk":)?\s+return "(.+?)";', source.read_text(encoding="utf-8-sig")))
    said["en"] = re.search(r'default:\s+return "(.+?)";', source.read_text(encoding="utf-8-sig"))[1]
    assert set(said) == {"cs", "en", "de", "ru", "uk"} and len(set(said.values())) == 5
    program = tmp_path / "starter.exe"
    subprocess.run([COMPILER, "/nologo", "/target:winexe", f"/out:{program}", source], check=True, capture_output=True, timeout=60)
    built = program.read_bytes()
    for language, text in said.items():
        assert "ZIP" in text and text.encode("utf-16-le") in built, language


@pytest.mark.skipif(sys.platform != "win32", reason="Windows only")
def test_installed_files_are_not_marked_as_downloaded(sdk, tmp_path) -> None:
    root = _release(tmp_path / "zip", NEW, python="3.15.4")
    for name in (place.STARTER, "src/start.pyw", "runtime/pythonw.exe"):
        Path(f"{root / name}:Zone.Identifier").write_text("[ZoneTransfer]\nZoneId=3\n")
    place.use(NEW, place.store(root, NEW))
    for path in (place.home() / place.STARTER, place.version_dir(NEW) / "src" / "start.pyw", place.home() / "python" / "3.15.4" / "pythonw.exe"):
        assert path.is_file() and not Path(f"{path}:Zone.Identifier").exists()


@pytest.mark.parametrize("left", ["other files", "no data", "no script", "the same"])
def test_new_package_replaces_the_copy_left_by_a_failed_installation(sdk, monkeypatch, tmp_path, left) -> None:
    """The number of the version is the same, so it does not say which of the two is right."""
    package = _release(tmp_path / "again", __version__, lua="old" if left == "the same" else "new")
    if left == "no data":
        extra.shutil.rmtree(place.home() / "extra")
    elif left == "no script":
        (place.version_dir(__version__) / "src" / "start.pyw").unlink()
    monkeypatch.setattr(place, "own_root", lambda: package)
    started, stored = [], []
    monkeypatch.setattr(place.subprocess, "Popen", lambda command, **_options: started.append(command))
    bring = place._bring
    monkeypatch.setattr(place, "_bring", lambda source, target, *names: (stored.append(target.name), bring(source, target, *names)))
    assert launcher._open_installed([]) and len(started) == 1
    assert stored == ([] if left == "the same" else [__version__])
    assert place.same(package, place.version_dir(__version__)) and _has_data(__version__)
    assert [path.name for path in (place.home() / "versions").iterdir()] == [__version__]


def test_older_package_opens_the_newer_sdk(sdk, monkeypatch, tmp_path) -> None:
    place.use(NEW, place.store(_release(tmp_path / "newer", NEW), NEW))
    package = _release(tmp_path / "again", __version__, lua="other")
    monkeypatch.setattr(place, "own_root", lambda: package)
    monkeypatch.setattr(place.subprocess, "Popen", lambda *_a, **_k: None)
    assert launcher._open_installed([]) and place.installed_version() == NEW


@pytest.mark.skipif(sys.platform != "win32", reason="Windows only")
def test_shortcut_has_the_name_in_the_language_of_the_player(sdk, monkeypatch, tmp_path) -> None:
    # The real shortcuts, but in folders of this test.
    monkeypatch.undo()
    monkeypatch.setenv("LOCALAPPDATA", str(tmp_path / "local"))
    monkeypatch.setenv("APPDATA", str(tmp_path / "roaming"))
    monkeypatch.delenv("BIS_SDK_HOME", raising=False)
    monkeypatch.setenv("BIS_TELEMETRY_HOME", str(tmp_path / "feed"))
    release = tmp_path / "unpacked"
    monkeypatch.setattr(place, "own_root", lambda: release)
    menu = tmp_path / "roaming" / "Microsoft" / "Windows" / "Start Menu" / "Programs"
    menu.mkdir(parents=True)
    assert place.home().is_relative_to(tmp_path)
    for language in ("cs", "ru", "en"):
        monkeypatch.setenv("BIS_LANGUAGE", language)
        place.install_self()
        assert [path.name for path in menu.iterdir()] == [f"{worded('dashboard.title', language).replace(': ', ' – ')}.lnk"]
        assert next(menu.iterdir()).stat().st_size > 100 and (place.home() / "start.lnk").is_file()
    place.unregister()
    assert list(menu.iterdir()) == [] and len(LANGUAGES) == 5


def test_update_renames_the_shortcut_with_a_former_name(monkeypatch, tmp_path) -> None:
    monkeypatch.setenv("APPDATA", str(tmp_path))
    monkeypatch.delenv("BIS_SDK_HOME", raising=False)
    for language in LANGUAGES:
        monkeypatch.setenv("BIS_LANGUAGE", language)
        shown = place.menu_shortcut()
        shown.parent.mkdir(parents=True, exist_ok=True)
        assert not set('<>:"/\\|?*') & set(shown.name)
        place.rename_shortcut()
        assert list(shown.parent.iterdir()) == [], "a shortcut that the player threw away does not come back"
        for name in place.FORMER_NAMES[:2]:
            (shown.parent / f"{name}.lnk").write_text("lnk")
        place.rename_shortcut()
        assert [path.name for path in shown.parent.iterdir()] == [shown.name]
        place._drop_menu_shortcuts()
