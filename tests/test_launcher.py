import time
import tkinter as tk
from types import SimpleNamespace

import pytest

from bis_telemetry import GAME_STEAM_BUILD, PROJECT_NAME, __version__
from bis_telemetry.firewall import FirewallState
from bis_telemetry.install import inspect_install
from bis_telemetry.launcher import LauncherApp, ViewSwitch, parse_http_port
from bis_telemetry.i18n import LANGUAGES, text
from bis_telemetry.loadcheck import LoadCheck
from bis_telemetry.notices import NOTICE_KINDS
from bis_telemetry.runtime import BridgeRuntime
from bis_telemetry.preferences import load_launcher_settings, save_launcher_settings
from bis_telemetry.upgrade import UpgradeError
from bis_telemetry.updates import Release, game_news, tell_game


@pytest.fixture(autouse=True)
def _own_settings(monkeypatch, tmp_path) -> None:
    """Neither read nor change the settings of the person running the tests."""
    monkeypatch.setenv("BIS_TELEMETRY_HOME", str(tmp_path / "launcher-home"))


@pytest.fixture(autouse=True)
def _every_block(monkeypatch) -> None:
    """Most tests are about the blocks that only the expert view has."""
    monkeypatch.setattr("bis_telemetry.launcher.first_view", lambda _settings: "expert")


@pytest.fixture(autouse=True)
def _no_firewall_change(monkeypatch) -> None:
    """The tests must never ask Windows for a change."""

    def refuse(*_args) -> None:
        raise AssertionError("firewall change in a test")

    monkeypatch.setattr("bis_telemetry.firewall._run_as_admin", refuse)
    monkeypatch.setattr("bis_telemetry.firewall.read_rules", dict)


@pytest.fixture(autouse=True)
def _no_running_game(monkeypatch) -> None:
    """A game that runs on this computer has its own messages for the window."""
    monkeypatch.setattr("bis_telemetry.launcher.check_loaded", lambda _status: LoadCheck())


@pytest.fixture(autouse=True)
def _no_version_check(monkeypatch) -> None:
    """The tests must not depend on the internet and the latest release."""
    monkeypatch.setattr("bis_telemetry.launcher.find_newer_release", lambda: None)


def _button_image_names(button) -> tuple[str, ...]:
    return tuple(str(name) for name in button.cget("image"))


def test_parse_http_port() -> None:
    assert parse_http_port("27100") == 27100
    assert parse_http_port(" 27121 ") == 27121
    with pytest.raises(RuntimeError):
        parse_http_port("abc")
    with pytest.raises(RuntimeError):
        parse_http_port("0")
    with pytest.raises(RuntimeError):
        parse_http_port("70000")


def test_launcher_window_builds() -> None:
    app = LauncherApp()
    try:
        app.update_idletasks()
        assert app.title() == PROJECT_NAME
        assert app._icon_path is not None
        assert app._icon_path.name == "bis-sdk.ico"
        assert app._icon_path.is_file()
        assert app.version_var.get() == f"Hra build {GAME_STEAM_BUILD} · SDK {__version__}"
        assert app.uninstall_btn.cget("text") == "Odinstalovat"
        assert app.server_btn.cget("text") == "Spustit telemetrický webserver"
        assert app.reload_btn.cget("text") == "Znovu načíst"
        assert app.open_btn.cget("text") == "Otevřít dashboard"
        assert app.launch_btn.cget("text") == "Spustit hru"
        assert app.relay_btn.cget("text") == "Spustit multiplayer relay"
        assert app.client_btn.cget("text") == "Připojit klienta"
        icon_buttons = (
            app.launch_btn,
            app.install_btn,
            app.uninstall_btn,
            app.server_btn,
            app.reload_btn,
            app.open_btn,
            app.relay_btn,
            app.client_btn,
            app.reload_name_btn,
        )
        for button in icon_buttons:
            assert button.cget("image")
            assert str(button.cget("compound")) == "left"
        assert app.demo_check.master.master.cget("text") == "Multiplayer relay"
        app._sync_controls()
        assert str(app.reload_btn.cget("state")) == "disabled"
        status = inspect_install()
        if not status.ue4ss_installed:
            install_text = "Nainstalovat UE4SS"
        elif status.telemetry_mod_outdated or status.ghost_mod_outdated:
            stale_names = []
            if status.telemetry_mod and status.telemetry_mod_outdated is True:
                stale_names.append("telemetrie")
            if status.ghost_mod and status.ghost_mod_outdated is True:
                stale_names.append("multiplayer")
            install_text = "Aktualizovat: " + " + ".join(stale_names)
        elif not status.telemetry_mod or not status.ghost_mod:
            missing_names = []
            if not status.telemetry_mod:
                missing_names.append("telemetrie")
            if not status.ghost_mod:
                missing_names.append("multiplayer")
            install_text = "Doinstalovat: " + " + ".join(missing_names)
        else:
            install_text = "Vybrané skripty jsou aktuální"
        assert app.install_btn.cget("text") == install_text
        game_ready = status.game_found and not status.game_running
        installed = status.ue4ss_installed
        scripts_need_action = (
            not installed
            or status.telemetry_mod_outdated is True
            or status.ghost_mod_outdated is True
            or not status.telemetry_mod
            or not status.ghost_mod
        )
        assert str(app.install_btn.cget("state")) == (
            "normal" if game_ready and scripts_need_action else "disabled"
        )
        assert str(app.uninstall_btn.cget("state")) == ("normal" if game_ready and installed else "disabled")
        assert str(app.launch_btn.cget("state")) == ("disabled" if status.game_running else "normal")
        assert app.port_var.get() == "27100"
        assert app.relay_bind_var.get() == "0.0.0.0"
        assert app.relay_port_var.get() == "27110"
        assert app.client_host_var.get() == "127.0.0.1"
        assert app.client_port_var.get() == "27110"
        assert app.mp_var.get() is False
        assert app.name_var.get()
        assert app.winfo_height() <= app.winfo_reqheight() + 8
        assert app.winfo_width() >= 980
        assert app.winfo_height() <= 600  # compact, fits a 768 pixel high screen
        for group in (app.relay_group, app.client_group):
            assert group.winfo_height() <= group.winfo_reqheight() + 16  # no empty space
        assert app._selected_notices() == set(NOTICE_KINDS) - {"messages"}
    finally:
        app.destroy()


def test_window_is_compact_in_every_language_and_follows_the_game(monkeypatch) -> None:
    app = LauncherApp()
    try:
        for language in LANGUAGES:
            monkeypatch.setenv("BIS_LANGUAGE", language)
            app._newer_version = "25714832.0.9.123"
            app._follow_language()
            app._offer_new_version()
            app.name_var.set("Můj nick")
            for view, widest, highest in (("simple", 700, 400), ("expert", 1180, 640)):
                app.view_var.set(view)
                app._show_view()
                app.update()
                size = view, language, app.winfo_width(), app.winfo_height(), app.winfo_reqwidth(), app.winfo_reqheight()
                assert app.winfo_reqwidth() <= widest and app.winfo_reqheight() <= highest, size
                assert app.winfo_width() >= app.winfo_reqwidth() and app.winfo_height() <= app.winfo_reqheight() + 8, size
            assert app.launch_btn.cget("text") == text("launcher.launch", language)
            assert app.version_var.get() == text("launcher.version", language, build=GAME_STEAM_BUILD, version=__version__) + text(
                "launcher.newer", language, version="25714832.0.9.123")
            assert app.name_var.get() == "Můj nick" and app.name_entry.get() == "Můj nick"
            assert app.update_btn.winfo_manager()
    finally:
        app.destroy()


def test_switch_shows_both_views_and_fills_the_open_one(monkeypatch) -> None:
    root = tk.Tk()
    root.withdraw()
    try:
        for language in LANGUAGES:
            monkeypatch.setenv("BIS_LANGUAGE", language)
            opened = []
            view = tk.StringVar(root, value="simple")
            switch = ViewSwitch(root, view, lambda: (opened.append(view.get()), switch.paint()))
            simple, expert = switch.buttons["simple"], switch.buttons["expert"]
            root.update_idletasks()
            assert simple.cget("text") == text("launcher.simple", language) and expert.cget("text") == text("launcher.expert", language)
            assert switch.winfo_reqwidth() <= 300, (language, switch.winfo_reqwidth())
            filled = simple.cget("background")
            assert filled != expert.cget("background")
            expert.invoke()
            assert opened == ["expert"] and expert.cget("background") == filled != simple.cget("background")
            switch.destroy()
    finally:
        root.destroy()


def test_simple_view_has_one_button(monkeypatch) -> None:
    monkeypatch.setattr("bis_telemetry.launcher.first_view", lambda _settings: "simple")
    app = LauncherApp()
    try:
        app.update()
        expert_only = (app.status_group, app.install_group, app.server_group, app.relay_group, app.client_group, app.launch_btn, app.footer_label)
        assert app.one_click.winfo_ismapped() and not any(one.winfo_ismapped() for one in expert_only)
        small = app.winfo_width(), app.winfo_height()
        assert small[1] <= app.winfo_reqheight() + 8 and small[1] <= 400 and small[0] < 800
        app._newer_version = "25714832.0.9.123"
        app._offer_new_version()
        app.update()
        assert not app.update_btn.winfo_ismapped() and app.winfo_reqwidth() <= small[0]

        app.view_switch.buttons["expert"].invoke()
        app.update()
        assert all(one.winfo_ismapped() for one in (*expert_only, app.update_btn)) and not app.one_click.winfo_ismapped()
        assert app.winfo_width() >= 980 and app.view_var.get() == "expert"
        app.view_switch.buttons["simple"].invoke()
        app.update()
        assert app.winfo_width() == small[0] and not any(one.winfo_ismapped() for one in (*expert_only, app.update_btn))
        app.view_switch.buttons["expert"].invoke()
        app._save_preferences()
    finally:
        app.destroy()
    assert load_launcher_settings()["view"] == "expert"
    app = LauncherApp()
    try:
        assert app.relay_group.winfo_manager() == "grid", "the choice is remembered"
    finally:
        app.destroy()


@pytest.fixture
def simple(monkeypatch):
    """The simple view over a game that is only made up; ``status`` and ``pid`` are what the test changes."""
    game = SimpleNamespace(pid=None, status={}, started=0, installed=[], opened=[], switched=[], problem=None, launch_problem=None)

    def install(**kwargs):
        kwargs.pop("tell")("download")
        if game.problem:
            raise game.problem
        game.installed.append(kwargs)
        game.status = {"missing_libraries": game.status.get("missing_libraries", ())}
        return _shown_status(**game.status)

    def update(**kwargs):
        game.installed.append(("update", kwargs))
        game.status = {}
        return _shown_status()

    def launch() -> str:
        if game.launch_problem:
            raise game.launch_problem
        game.started += 1
        return "steam"

    def switch(arguments) -> None:
        game.switched.append(arguments)
        if game.problem:
            raise game.problem

    monkeypatch.setattr("bis_telemetry.launcher.first_view", lambda _settings: "simple")
    monkeypatch.setattr("bis_telemetry.launcher.inspect_install", lambda: _shown_status(**{"game_running": game.pid is not None, **game.status}))
    monkeypatch.setattr("bis_telemetry.launcher.find_shipping_pid", lambda: game.pid)
    monkeypatch.setattr("bis_telemetry.launcher.install_ue4ss", install)
    monkeypatch.setattr("bis_telemetry.launcher.update_installed_mods", update)
    monkeypatch.setattr("bis_telemetry.launcher.launch_game", launch)
    monkeypatch.setattr("bis_telemetry.launcher.webbrowser.open", game.opened.append)
    monkeypatch.setattr("bis_telemetry.launcher.messagebox.showerror", lambda *_a, **_k: pytest.fail("a window in the simple view"))
    monkeypatch.setattr("bis_telemetry.launcher.upgrade.switch", switch)
    app = game.app = LauncherApp()
    game.shown = lambda: (app.one_click.button.cget("text"), app.simple_var.get(), str(app.one_click.button.cget("state")))

    def look(**status):
        game.status = status
        app._sync_controls()
        return game.shown()

    game.look = look
    yield game
    if app.winfo_exists():
        app.destroy()


NOTHING = {"ue4ss_installed": False, "telemetry_mod": False, "ghost_mod": False, "telemetry_mod_outdated": None, "ghost_mod_outdated": None}


def test_one_click_installs_and_starts_the_game(simple) -> None:
    assert simple.look(**NOTHING) == ("Nainstalovat a hrát", "Stáhne se UE4SS, zbytek je v balíčku. Pak se spustí hra.", "normal")
    simple.app.one_click.button.invoke()
    assert simple.shown()[::2] == ("Pracuji…", "disabled")
    assert _wait(simple.app, lambda: simple.started == 1)
    assert simple.installed == [{"telemetry": True, "ghost": True}]
    assert simple.shown() == ("Pracuji…", "Spouštím hru…", "disabled")
    simple.pid = 5
    simple.app._sync_controls()
    simple.app._follow_game(True)
    assert simple.shown() == ("Hra běží", "Multiplayer najdeš v hlavním menu hry.", "disabled")
    simple.pid = None
    assert simple.look() == ("Hrát", "Všechno je připravené.", "normal")
    simple.app.one_click.button.invoke()
    assert simple.started == 2 and len(simple.installed) == 1


def test_one_click_tells_the_reason_and_tries_again(simple) -> None:
    simple.look(**NOTHING)
    for problem, said in ((RuntimeError(text("install.no_download")), "UE4SS se nepodařilo stáhnout. Zkontroluj internet."),
                          (PermissionError(13, "Access is denied"), text("launcher.one.write"))):
        simple.problem = problem
        simple.app.one_click.button.invoke()
        assert _wait(simple.app, lambda: not simple.app.busy)
        assert simple.shown() == ("Zkusit znovu", said, "normal") and simple.started == 0
    simple.problem = None
    simple.app.one_click.button.invoke()
    assert _wait(simple.app, lambda: simple.started == 1)
    simple.app._starting_until, simple.launch_problem = 0.0, RuntimeError(text("install.no_program"))
    simple.look()
    simple.app.one_click.button.invoke()
    assert simple.shown() == ("Zkusit znovu", text("install.no_program"), "normal")


def test_what_cannot_be_done_by_one_click_is_said(simple) -> None:
    assert simple.look(game_found=False, **NOTHING) == ("Zkusit znovu", "Hra se nenašla. Nainstaluj ji ve Steamu.", "normal")
    simple.app.one_click.button.invoke()
    assert simple.started == 0 and simple.installed == [] and not simple.app.busy
    # Visual C++ is asked for only after the installation, and the game does not start without it.
    library = {"missing_libraries": ("msvcp140_atomic_wait.dll",)}
    assert simple.look(**NOTHING, **library)[0] == "Nainstalovat a hrát"
    simple.app.one_click.button.invoke()
    assert _wait(simple.app, lambda: bool(simple.installed) and not simple.app.busy)
    assert simple.shown() == ("Stáhnout Visual C++", "Hra ho potřebuje. Nainstaluj ho od Microsoftu a vrať se sem.", "normal")
    simple.app.one_click.button.invoke()
    assert simple.opened == ["https://aka.ms/vc14/vc_redist.x64.exe"] and simple.started == 0
    assert simple.look()[0] == "Hrát"
    # Old scripts in a running game are changed after it, and the game stays closed.
    simple.pid = 5
    assert simple.look(ghost_mod_outdated=True) == ("Hra běží", "Zavři hru, pak se SDK aktualizuje.", "disabled")
    simple.app._follow_game(True)
    simple.pid = None
    simple.app._sync_controls()
    simple.app._follow_game(False)
    assert _wait(simple.app, lambda: not simple.app.busy)
    assert simple.installed[-1] == ("update", {"telemetry": False, "ghost": True}) and simple.started == 0
    assert simple.shown()[0] == "Hrát"


def test_simple_view_takes_nothing_away(simple) -> None:
    simple.app.telemetry_var.set(False)
    simple.look(ghost_mod=False)
    simple.app.one_click.button.invoke()
    assert _wait(simple.app, lambda: simple.started == 1)
    assert simple.installed == [{"telemetry": True, "ghost": True}]


def test_one_click_updates_the_sdk_and_starts_the_game(simple, monkeypatch) -> None:
    app, menu = simple.app, simple.app.sdk_menu
    monkeypatch.setattr(menu, "updatable", True)
    downloads, outcome = [], ["", "download"]

    def download() -> bool:
        downloads.append(True)
        menu._error = outcome.pop()
        menu.ready = None if menu._error else "25714832.9.9.9"
        return True

    monkeypatch.setattr(menu, "download", download)
    app._found_release(Release("25714832.9.9.9", "https://github.com/x", "0" * 64, 5))
    assert simple.look() == ("Aktualizovat a hrát", "Nová verze je připravená ke stažení.", "normal")
    app.one_click.button.invoke()
    app._follow_game(False)
    assert simple.shown() == ("Zkusit znovu", text("launcher.update.download"), "normal")
    closed = []
    destroy = app.destroy
    monkeypatch.setattr(app, "destroy", lambda: closed.append(True))
    app.one_click.button.invoke()
    app._follow_game(False)
    assert _wait(app, lambda: bool(closed))
    assert len(downloads) == 2 and simple.switched == [[]] and simple.started == 1
    monkeypatch.setattr(app, "destroy", destroy)


def test_failed_update_does_not_keep_the_player_from_the_game(simple, monkeypatch) -> None:
    app, menu = simple.app, simple.app.sdk_menu
    monkeypatch.setattr(menu, "updatable", True)
    monkeypatch.setattr(menu, "download", lambda: setattr(menu, "_error", "damaged"))
    app._found_release(Release("25714832.9.9.9", "https://github.com/x", "0" * 64, 5))
    simple.look()
    for _ in range(2):
        app.one_click.button.invoke()
        app._follow_game(False)
    assert simple.shown() == ("Hrát", text("launcher.update.damaged"), "normal")
    app.one_click.button.invoke()
    assert simple.started == 1


def test_launcher_grows_for_a_long_message() -> None:
    app = LauncherApp()
    try:
        app.update()
        before = app.winfo_height()
        app.mod_scripts_var.set("Skripty je potřeba aktualizovat. " * 12)
        app.update()
        app.update()
        assert app.winfo_height() > before
        assert app.winfo_height() >= app.winfo_reqheight()
    finally:
        app.destroy()


def test_refresh_status_keeps_install_status_when_relay_times_out(monkeypatch) -> None:
    app = LauncherApp()
    try:
        install_status = SimpleNamespace(
            game_found=True,
            game_root=r"D:\Hry\Back in Service",
            game_running=False,
            ue4ss_installed=True,
            summary=lambda: "UE4SS je nainstalované.",
        )
        monkeypatch.setattr("bis_telemetry.launcher.inspect_install", lambda: install_status)
        monkeypatch.setattr("bis_telemetry.launcher.find_shipping_pid", lambda: None)
        monkeypatch.setattr("bis_telemetry.launcher.port_open", lambda *_args: False)
        monkeypatch.setattr("bis_telemetry.launcher.read_save_nickname", lambda: None)
        monkeypatch.setattr(app, "after", lambda *_args: None)
        app.runtime.session = SimpleNamespace(
            name="Můj nick",
            refused=None,
            role=lambda: None,
            mp_payload=lambda: {
                "relay_connected": False,
                "notes": ["Relay: timed out"],
            }
        )
        app.mp_var.set(True)

        app.refresh_status()

        assert app.client_var.get() == "Multiplayer klient: čeká na relay — timed out"
        assert app.nick_var.get() == "Přezdívka: Můj nick (vlastní)"
        monkeypatch.setattr("bis_telemetry.launcher.read_save_nickname", lambda: "Ondra")
        app.refresh_status()
        assert app.nick_var.get() == "Přezdívka: Můj nick (vlastní, ve hře Ondra)"
        app.mp_var.set(False)
        app.refresh_status()
        assert app.nick_var.get() == "Přezdívka: Ondra (uložená hra)"
        assert app.status_var.get() == "Připraveno."
    finally:
        app.destroy()


def test_multiplayer_groups_follow_ghost_install_and_busy_state(monkeypatch) -> None:
    app = LauncherApp()
    try:
        app.disable_ai_trains_var.set(True)
        monkeypatch.setattr("bis_telemetry.launcher.find_shipping_pid", lambda: None)
        base_status = {
            "game_found": True,
            "game_running": False,
            "ue4ss_installed": True,
        }

        def walk(widget):
            yield widget
            for child in widget.winfo_children():
                yield from walk(child)

        groups = (app.relay_group, app.client_group)

        def assert_groups_disabled(disabled: bool) -> None:
            for group in groups:
                for widget in walk(group):
                    if widget in (app.wash_btn, app.players_btn):
                        continue  # needs a running relay as well
                    state = widget.state()
                    assert ("disabled" in state) is disabled

        app._sync_controls(SimpleNamespace(**base_status, ghost_mod=False))
        assert_groups_disabled(True)

        app._sync_controls(SimpleNamespace(**base_status, ghost_mod=True))
        assert_groups_disabled(False)

        app.busy = True
        app._sync_controls(SimpleNamespace(**base_status, ghost_mod=True))
        assert_groups_disabled(True)

        app.busy = False
        app._sync_controls(SimpleNamespace(**base_status, ghost_mod=True))
        assert_groups_disabled(False)
    finally:
        app.destroy()


def test_install_button_names_and_updates_only_stale_components(monkeypatch) -> None:
    app = LauncherApp()
    try:
        monkeypatch.setattr("bis_telemetry.launcher.find_shipping_pid", lambda: None)
        status = SimpleNamespace(
            game_found=True,
            game_running=False,
            ue4ss_installed=True,
            telemetry_mod=True,
            ghost_mod=True,
            telemetry_mod_outdated=False,
            ghost_mod_outdated=True,
        )
        monkeypatch.setattr("bis_telemetry.launcher.inspect_install", lambda: status)

        app._sync_controls(status)
        assert app.install_btn.cget("text") == "Aktualizovat: multiplayer"
        assert _button_image_names(app.install_btn) == (str(app._button_icons["refresh"]),)
        assert str(app.install_btn.cget("state")) == "normal"
        assert "Zastaralé skripty: multiplayer." in app.mod_scripts_var.get()

        status.telemetry_mod_outdated = True
        status.ghost_mod_outdated = False
        app._sync_controls(status)
        assert app.install_btn.cget("text") == "Aktualizovat: telemetrie"
        assert _button_image_names(app.install_btn) == (str(app._button_icons["refresh"]),)
        assert "Zastaralé skripty: telemetrie." in app.mod_scripts_var.get()

        status.ghost_mod_outdated = True
        status.telemetry_mod_outdated = True
        app._sync_controls(status)
        assert app.install_btn.cget("text") == "Aktualizovat: telemetrie + multiplayer"
        assert _button_image_names(app.install_btn) == (str(app._button_icons["refresh"]),)
        assert "Zastaralé skripty: telemetrie + multiplayer." in app.mod_scripts_var.get()

        status.telemetry_mod_outdated = False
        calls = {}

        def update_mods(**kwargs):
            calls.update(kwargs)

        def run_bg(work, message):
            calls["message"] = message
            work()

        monkeypatch.setattr("bis_telemetry.launcher.update_installed_mods", update_mods)
        monkeypatch.setattr(app, "_run_bg", run_bg)
        app._install()
        assert calls == {
            "telemetry": False,
            "ghost": True,
            "message": "Aktualizace skriptů hotová.",
        }
    finally:
        app.destroy()


def test_launcher_restores_and_saves_network_preferences(monkeypatch, tmp_path) -> None:
    user_home = tmp_path / "user-data"
    monkeypatch.setenv("BIS_TELEMETRY_HOME", str(user_home))
    save_launcher_settings(
        {
            "source": "ue4ss",
            "player_name": "Ondra",
            "http_port": "27120",
            "relay_bind_host": "192.168.1.10",
            "relay_port": "27110",
            "client_host": "10.0.0.42",
            "client_port": "27200",
        }
    )
    app = LauncherApp()
    try:
        assert app.source_var.get() == "ue4ss"
        assert app.name_var.get() == "Ondra"
        assert app.port_var.get() == "27120"
        assert app.relay_bind_var.get() == "192.168.1.10"
        assert app.relay_port_var.get() == "27110"
        assert app.client_host_var.get() == "10.0.0.42"
        assert app.client_port_var.get() == "27200"

        app.client_host_var.set("192.168.1.25")
        app.client_port_var.set("27300")
        app.relay_bind_var.set("0.0.0.0")
        app.relay_port_var.set("27111")
        assert app._preferences_save_after_id is not None
        app._on_close()
        app = None

        saved = load_launcher_settings()
        assert saved["client_host"] == "192.168.1.25"
        assert saved["client_port"] == "27300"
        assert saved["relay_bind_host"] == "0.0.0.0"
        assert saved["relay_port"] == "27111"
        assert saved["source"] == "ue4ss"
        assert saved["player_name"] == "Ondra"
    finally:
        if app is not None:
            app.destroy()


def test_running_controls_update_their_icons_with_their_labels(monkeypatch) -> None:
    app = LauncherApp()
    try:
        monkeypatch.setattr("bis_telemetry.launcher.find_shipping_pid", lambda: None)
        status = SimpleNamespace(
            game_found=True,
            game_running=False,
            ue4ss_installed=True,
            telemetry_mod=True,
            ghost_mod=True,
            telemetry_mod_outdated=False,
            ghost_mod_outdated=False,
        )

        app.runtime.httpd = None
        app.runtime.relay = None
        app.mp_var.set(False)
        app._sync_controls(status)
        assert _button_image_names(app.server_btn) == (str(app._button_icons["play"]),)
        assert _button_image_names(app.relay_btn) == (str(app._button_icons["network"]),)
        assert _button_image_names(app.client_btn) == (str(app._button_icons["connect"]),)
        assert _button_image_names(app.install_btn) == (str(app._button_icons["check"]),)

        app.runtime.httpd = object()
        app.runtime._stop_status_feed()
        monkeypatch.setattr(app.runtime, "_update_status_feed", lambda: None)  # it would read the fake relay
        app.runtime.relay = object()
        app.mp_var.set(True)
        app._sync_controls(status)
        assert app.server_btn.cget("text") == "Vypnout telemetrický webserver"
        assert _button_image_names(app.server_btn) == (str(app._button_icons["stop"]),)
        assert app.relay_btn.cget("text") == "Vypnout multiplayer relay"
        assert _button_image_names(app.relay_btn) == (str(app._button_icons["stop"]),)
        assert app.client_btn.cget("text") == "Odpojit klienta"
        assert _button_image_names(app.client_btn) == (str(app._button_icons["disconnect"]),)
    finally:
        app.destroy()


def test_running_parts_lock_the_settings_they_read_at_start(monkeypatch) -> None:
    app = LauncherApp()
    try:
        monkeypatch.setattr("bis_telemetry.launcher.find_shipping_pid", lambda: None)
        errors = []
        monkeypatch.setattr("bis_telemetry.launcher.messagebox.showerror", lambda *args, **_kw: errors.append(args))
        status = SimpleNamespace(game_found=True, game_running=False, ue4ss_installed=True, ghost_mod=True)
        server = {app.source_box, app.port_entry, app.demo_check}
        relay = {app.relay_bind_entry, app.relay_port_entry, app.disable_ai_check, app.train_collisions_check,
                 app.room_name_entry, app.room_password_entry, app.room_limit_box}
        client = {app.client_host_entry, app.client_port_entry, app.client_password_entry, app.name_entry, app.reload_name_btn}

        def locked() -> set:
            app._sync_controls(status)
            return {widget for widget in server | relay | client if "disabled" in widget.state()}

        assert locked() == set()
        app.runtime.httpd = object()
        assert locked() == server
        app.runtime._stop_status_feed()
        monkeypatch.setattr(app.runtime, "_update_status_feed", lambda: None)  # it would read the fake relay
        app.runtime.relay = object()
        assert locked() == server | relay
        app.mp_var.set(True)
        assert locked() == server | relay | client
        assert "disabled" not in app.relay_btn.state() and "disabled" not in app.client_btn.state()

        # Work in the background disables everything and gives back the same locks.
        app.busy = True
        app._sync_controls(status)
        app.busy = False
        assert locked() == server | relay | client

        app.runtime.httpd = app.runtime.relay = None
        app.mp_var.set(False)
        assert locked() == set()
        assert str(app.source_box.cget("state")) == "readonly" or "readonly" in app.source_box.state()

        # A wrong address must stay open for a correction.
        app.client_port_var.set("chyba")
        app._connect_client()
        assert errors and app.mp_var.get() is False and locked() == set()
    finally:
        app.destroy()


def test_tunnel_lights_can_be_switched_while_the_relay_runs() -> None:
    app = LauncherApp()
    try:
        # Without the game, as on GitHub, the whole group is switched off.
        status = SimpleNamespace(game_found=True, game_running=True, ue4ss_installed=True, ghost_mod=True)
        app._sync_controls(status)
        switched = []
        app.tunnel_lights_var.set(False)
        app.tunnel_lights_check.invoke()
        assert switched == [] and app.tunnel_lights_var.get() is True

        app.runtime.relay = SimpleNamespace(set_tunnel_lights=switched.append)
        app._sync_controls(status)
        assert "disabled" not in app.tunnel_lights_check.state()
        app.tunnel_lights_check.invoke()
        app.tunnel_lights_check.invoke()
        assert switched == [False, True]

        # So can the limits of the ARS, which are on by default.
        app.runtime.relay = SimpleNamespace(set_ars_limits=switched.append)
        app.ars_limits_var.set(True)
        app.ars_limits_check.invoke()
        app.ars_limits_check.invoke()
        assert switched == [False, True, False, True]

        # The people in the stations can be shared only without AI trains.
        app.runtime.relay = None
        app._sync_controls(status)
        app.disable_ai_trains_var.set(True)
        app.shared_passengers_var.set(True)
        app.disable_ai_check.invoke()
        assert "disabled" in app.shared_passengers_check.state()
        app.disable_ai_check.invoke()
        assert "disabled" not in app.shared_passengers_check.state() and app.shared_passengers_var.get()
        shared = []
        app.runtime.relay = SimpleNamespace(set_shared_passengers=shared.append)
        app.shared_passengers_check.invoke()
        assert shared == [False]

        # And the chat over the radio. What drivers ask for shows at its control.
        app.runtime.relay = SimpleNamespace(set_radio_chat=switched.append, tunnel_lights=False,
                                            radio_requests=lambda: {"tunnel_lights": "Eva", "graffiti": "Karel s velmi dlouhým jménem"})
        app.radio_chat_var.set(True)
        app.radio_chat_check.invoke()
        assert switched[4:] == [False]
        app._show_requests()
        assert app.tunnel_lights_check.cget("text") == "Rozsvítit tunely (prosí Eva)"
        assert app.wash_btn.cget("text") == "Umýt graffiti (prosí Karel s velmi d…)"
        assert app.winfo_reqwidth() <= 980
        assert app.tunnel_lights_var.get() is False, "the relay says how it is"

        # A player switches the tunnels with the hand-held radio.
        app.runtime.relay.tunnel_lights = True
        app._show_requests()
        assert app.tunnel_lights_var.get() is True and switched[4:] == [False]
        given = []
        app.runtime.relay = SimpleNamespace(set_radio_actions=given.append, set_buy_equipment=given.append)
        app.radio_actions_var.set(True)
        app.buy_equipment_var.set(True)
        app.radio_actions_check.invoke()
        app.buy_equipment_check.invoke()
        assert given == [False, False]
        app.runtime.relay = None
        app._show_requests()
        assert app.tunnel_lights_check.cget("text") == "Rozsvítit tunely"
    finally:
        app.destroy()


def test_button_icons_switch_between_light_and_dark_palettes(monkeypatch) -> None:
    theme = {"dark": False}
    monkeypatch.setattr(
        "bis_telemetry.launcher._windows_uses_dark_mode",
        lambda: theme["dark"],
    )
    app = LauncherApp()
    try:
        monkeypatch.setattr(app, "after", lambda *_args: None)
        assert app._icon_mode == "light"
        light_pixel = app._button_icon_variants["light"]["play"].get(4, 3)
        dark_pixel = app._button_icon_variants["dark"]["play"].get(4, 3)
        assert light_pixel != dark_pixel

        theme["dark"] = True
        app._refresh_button_icon_theme()
        assert app._icon_mode == "dark"
        for button, icon_name in app._icon_buttons.items():
            assert _button_image_names(button) == (
                str(app._button_icon_variants["dark"][icon_name]),
            )

        theme["dark"] = False
        app._refresh_button_icon_theme()
        assert app._icon_mode == "light"
        for button, icon_name in app._icon_buttons.items():
            assert _button_image_names(button) == (
                str(app._button_icon_variants["light"][icon_name]),
            )
    finally:
        app.destroy()


def test_firewall_button_follows_the_rules_and_ports(monkeypatch) -> None:
    app = LauncherApp()
    try:
        state = {"now": FirewallState("missing")}
        ports = []

        def inspect(relay_port, client_port):
            ports.append((relay_port, client_port))
            return state["now"]

        monkeypatch.setattr("bis_telemetry.launcher.inspect_firewall", inspect)
        app.relay_port_var.set("27111")
        app.client_port_var.set("27200")
        for rules, text, icon in (
            ("missing", "Povolit ve firewallu", "firewall"),
            ("outdated", "Upravit firewall", "refresh"),
            ("ready", "Odebrat z firewallu", "uninstall"),
        ):
            state["now"] = FirewallState(rules)
            app._sync_controls()
            assert app.firewall_btn.cget("text") == text
            assert _button_image_names(app.firewall_btn) == (str(app._button_icons[icon]),)
            assert str(app.firewall_btn.cget("state")) == "normal"
        assert set(ports) == {(27111, 27200)}

        app.busy = True
        app._sync_controls()
        assert str(app.firewall_btn.cget("state")) == "disabled"
        app.busy = False
        app.relay_port_var.set("")  # being typed
        app._sync_controls()
        assert app.firewall_btn.cget("text") == "Odebrat z firewallu"
    finally:
        app.destroy()


def test_firewall_button_asks_before_every_change(monkeypatch) -> None:
    app = LauncherApp()
    try:
        state = {"now": FirewallState("missing", ("block",))}
        answers = {"ok": False, "unblock": None}
        calls = []
        errors = []
        monkeypatch.setattr("bis_telemetry.launcher.inspect_firewall", lambda *_args: state["now"])
        monkeypatch.setattr("bis_telemetry.launcher.messagebox.askokcancel", lambda *_a, **_k: answers["ok"])
        monkeypatch.setattr("bis_telemetry.launcher.messagebox.askyesnocancel", lambda *_a, **_k: answers["unblock"])
        monkeypatch.setattr("bis_telemetry.launcher.messagebox.showerror", lambda *args, **_k: errors.append(args))
        monkeypatch.setattr(
            "bis_telemetry.launcher.allow_multiplayer",
            lambda relay, client, *, unblock, window: calls.append((relay, client, unblock)),
        )
        monkeypatch.setattr("bis_telemetry.launcher.remove_multiplayer", lambda *, window: calls.append("remove"))
        monkeypatch.setattr(app, "_run_bg", lambda work, _message: work())

        app._toggle_firewall()
        answers["ok"] = True
        app._toggle_firewall()  # cancelled in the second question
        assert calls == []
        answers["unblock"] = False
        app._toggle_firewall()
        answers["unblock"] = True
        app._toggle_firewall()
        state["now"] = FirewallState("ready")
        app._toggle_firewall()
        assert calls == [(27110, 27110, ()), (27110, 27110, ("block",)), "remove"]

        app.relay_port_var.set("chyba")
        app._toggle_firewall()
        assert len(errors) == 1 and len(calls) == 3
    finally:
        app.destroy()


def test_install_buttons_fit_with_the_longest_texts() -> None:
    app = LauncherApp()
    try:
        app.update()
        app.install_btn.configure(text="Aktualizovat: telemetrie + multiplayer")
        app.firewall_btn.configure(text="Upravit firewall")
        app.update_idletasks()
        assert app.winfo_reqwidth() <= 980
    finally:
        app.destroy()


def test_new_version_is_offered_and_opens_the_website(monkeypatch) -> None:
    opened = []
    monkeypatch.setattr("bis_telemetry.launcher.webbrowser.open", opened.append)
    monkeypatch.setattr("bis_telemetry.launcher.find_newer_release", lambda: Release("25714832.0.9.123"))
    app = LauncherApp()
    try:
        app.update()
        size = app.winfo_width(), app.winfo_height()
        deadline = time.monotonic() + 5
        while app._newer_version is None and time.monotonic() < deadline:
            time.sleep(0.01)
        app._offer_new_version()
        app._offer_new_version()
        app.update_idletasks()
        assert app.update_btn.winfo_ismapped()
        assert app.update_btn.cget("text") == "Stáhnout novou verzi"
        assert app.version_var.get().count("vyšla nová verze 25714832.0.9.123") == 1
        assert app.winfo_reqwidth() <= size[0] and app.winfo_reqheight() <= size[1]
        app.update_btn.invoke()
        assert opened == ["https://krtektm.github.io/BackInServiceSDK/"]
    finally:
        app.destroy()


def test_game_is_told_about_a_new_version_and_old_scripts(monkeypatch) -> None:
    status = SimpleNamespace(
        game_running=True, game_found=True, ue4ss_installed=True, ue4ss_current=True, telemetry_mod=True, ghost_mod=True,
        telemetry_mod_outdated=False, ghost_mod_outdated=False, missing_libraries=(),
    )
    monkeypatch.setattr(LauncherApp, "_check_new_version", lambda self: None)
    monkeypatch.setattr("bis_telemetry.launcher.find_shipping_pid", lambda: None)
    monkeypatch.setattr("bis_telemetry.launcher.inspect_install", lambda: status)
    app = LauncherApp()
    try:
        def news() -> dict:
            app._sync_controls(status)
            return game_news()

        assert news() == {}
        app._newer_version = "25714832.0.9.123"
        assert news() == {"version": "25714832.0.9.123"}
        status.ghost_mod_outdated = True
        assert news() == {"version": "25714832.0.9.123", "scripts": "old"}
        status.ghost_mod_outdated = False
        app._newer_version = None
        assert news() == {"scripts": "restart"}
        status.game_running = False
        assert news() == {}
        status.game_running = True
        assert news() == {}, "the game has loaded the new ones"
        status.telemetry_mod_outdated = None
        assert news() == {}, "nobody knows"
    finally:
        app.destroy()
        tell_game(version=None, scripts=None)


def test_nothing_is_offered_without_a_new_version() -> None:
    app = LauncherApp()
    try:
        app._offer_new_version()
        app.update()
        assert not app.update_btn.winfo_ismapped()
        assert app.version_var.get() == f"Hra build {GAME_STEAM_BUILD} · SDK {__version__}"
    finally:
        app.destroy()


def _shown_status(**changes) -> SimpleNamespace:
    return SimpleNamespace(**{
        "game_found": True, "game_root": r"F:\SteamLibrary\steamapps\common\Back in Service", "game_win64": "x",
        "game_running": False, "ue4ss_installed": True, "telemetry_mod": True, "ghost_mod": True,
        "telemetry_mod_outdated": False, "ghost_mod_outdated": False, "ue4ss_current": True, "ue4ss_version": "4.0.0",
        "summary": lambda: "UE4SS je nainstalované, mody: telemetrie + multiplayer, hra běží.", **changes,
    })


def test_window_says_that_the_sdk_did_not_load(monkeypatch) -> None:
    app = LauncherApp()
    try:
        status = _shown_status(game_running=True)
        check = LoadCheck(False, text("loadcheck.not_loaded"), "UE4SS se ve hře vůbec nespustilo.")
        monkeypatch.setattr("bis_telemetry.launcher.inspect_install", lambda: status)
        monkeypatch.setattr("bis_telemetry.launcher.find_shipping_pid", lambda: 1)
        monkeypatch.setattr("bis_telemetry.launcher.check_loaded", lambda _status: check)
        monkeypatch.setattr(app, "after", lambda *_args: None)
        app.refresh_status()
        assert app.game_var.get() == check.headline
        assert app.mod_scripts_var.get() == check.reason
        assert app.game_folder_var.get() == f"Složka hry: {status.game_root}"
        check = LoadCheck(True)
        app.refresh_status()
        assert app.game_var.get() == "Hra: běží, SDK načtené. Zapni webserver nebo multiplayer."
        monkeypatch.setattr(BridgeRuntime, "relay_running", True)
        app.refresh_status()
        assert app.game_var.get() == "Hra: běží, SDK je v ní načtené"
        assert app.mod_scripts_var.get().startswith("Skripty telemetrie i multiplayeru jsou aktuální.")
        assert "zavři hru" in app.mod_scripts_var.get()
    finally:
        app.destroy()


def test_window_knows_about_a_room_chosen_in_the_game(monkeypatch) -> None:
    app = LauncherApp()
    try:
        errors = []
        monkeypatch.setattr("bis_telemetry.launcher.messagebox.showerror", lambda *args, **_kw: errors.append(args[1]))
        monkeypatch.setattr("bis_telemetry.launcher.inspect_install", lambda: _shown_status(game_running=True))
        monkeypatch.setattr("bis_telemetry.launcher.find_shipping_pid", lambda: 1)
        monkeypatch.setattr("bis_telemetry.launcher.check_loaded", lambda _status: LoadCheck(True))
        monkeypatch.setattr(app, "after", lambda *_args: None)
        monkeypatch.setattr(BridgeRuntime, "offers_rooms", True)
        app.refresh_status()
        assert app.game_var.get() == "Hra: běží, SDK načtené. Multiplayer najdeš v jejím hlavním menu."
        monkeypatch.setattr(BridgeRuntime, "in_steam_room", True)
        monkeypatch.setattr(app.runtime, "mp_payload", lambda: {
            "players": [{"player_id": "a"}, {"player_id": "b"}], "room": {"name": "Klidná směna", "max_players": 35}})
        monkeypatch.setattr(app.runtime, "room_role", lambda: "admin")
        app.refresh_status()
        assert app.client_var.get() == "Místnost přes Steam: Klidná směna, hráči 2 z 35"
        assert str(app.players_btn.cget("state")) == "normal"
        # The client would need the place of the room; the running webserver must survive the try.
        monkeypatch.setattr(BridgeRuntime, "running", True)
        monkeypatch.setattr(app.runtime, "stop", lambda: errors.append("stopped"))
        app._connect_client()
        assert errors == [text("runtime.in_room")] and app.mp_var.get() is False
        monkeypatch.undo()
    finally:
        app.destroy()


def test_another_ue4ss_is_replaced_only_after_a_question(monkeypatch) -> None:
    app = LauncherApp()
    try:
        status = _shown_status(ue4ss_current=False, ue4ss_version="3.0.1")
        monkeypatch.setattr("bis_telemetry.launcher.inspect_install", lambda: status)
        monkeypatch.setattr("bis_telemetry.launcher.find_shipping_pid", lambda: None)
        app._sync_controls(status)
        assert app.install_btn.cget("text") == "Přeinstalovat UE4SS"
        assert str(app.install_btn.cget("state")) == "normal"
        assert "UE4SS 3.0.1" in app.mod_scripts_var.get()

        calls = []
        monkeypatch.setattr("bis_telemetry.launcher.install_ue4ss", lambda **kwargs: calls.append(kwargs))
        monkeypatch.setattr(app, "_run_bg", lambda work, _message: work())
        monkeypatch.setattr("bis_telemetry.launcher.messagebox.askokcancel", lambda *_args, **_kwargs: False)
        app._install()
        assert calls == []
        monkeypatch.setattr("bis_telemetry.launcher.messagebox.askokcancel", lambda *_args, **_kwargs: True)
        app._install()
        assert calls == [{"telemetry": True, "ghost": True, "replace_ue4ss": True, "tell": app._tell_step}]
    finally:
        app.destroy()


def test_missing_visual_cpp_is_offered_but_does_not_block_the_installation(monkeypatch) -> None:
    app = LauncherApp()
    try:
        opened = []
        monkeypatch.setattr("bis_telemetry.launcher.webbrowser.open", opened.append)
        monkeypatch.setattr("bis_telemetry.launcher.find_shipping_pid", lambda: None)
        missing = {"missing_libraries": ("msvcp140_atomic_wait.dll",)}
        # The window looks around by itself after a while; it must not see the real game.
        monkeypatch.setattr("bis_telemetry.launcher.inspect_install", lambda: _shown_status(**missing))
        app._load_check = LoadCheck()

        app._sync_controls(_shown_status(**missing, ue4ss_installed=False, telemetry_mod=False, ghost_mod=False))
        assert app.install_btn.cget("text") == "Nainstalovat UE4SS"
        assert "nabídne potom" in app.mod_scripts_var.get()

        app._sync_controls(_shown_status(**missing))
        assert app.install_btn.cget("text") == "Stáhnout Visual C++"
        assert str(app.install_btn.cget("state")) == "normal"
        assert "knihovna z Microsoft Visual C++" in app.mod_scripts_var.get()
        app.update()
        assert app.winfo_reqwidth() <= 980 and app.winfo_height() <= 600
        app._install()
        assert opened == ["https://aka.ms/vc14/vc_redist.x64.exe"]

        app._load_check = LoadCheck(True)  # the running game proves otherwise
        app._sync_controls(_shown_status(**missing, game_running=True))
        assert app.install_btn.cget("text") == "Vybrané skripty jsou aktuální"
    finally:
        app.destroy()


@pytest.fixture
def quiet(monkeypatch):
    """A launcher started by the game, without a window. The game is a number that a test changes."""
    game = SimpleNamespace(pid=5, started=[], switched=[], problem=None)

    def switch(arguments) -> None:
        game.switched.append(arguments)
        if game.problem:
            raise game.problem

    monkeypatch.setattr("bis_telemetry.launcher.find_shipping_pid", lambda: game.pid)
    monkeypatch.setattr("bis_telemetry.launcher.launch_game", lambda: game.started.append(True))
    monkeypatch.setattr("bis_telemetry.launcher.upgrade.switch", switch)
    monkeypatch.setattr("bis_telemetry.launcher.GAME_ENDED_S", 0.0)
    app = LauncherApp(background=True)
    game.app = app
    yield game
    app.destroy()


def _wait(app, condition) -> bool:
    """Runs the real main loop: workers may call after() only while it runs."""
    deadline = time.monotonic() + 5

    def check() -> None:
        if condition() or time.monotonic() > deadline:
            app.quit()
        else:
            app.after(20, check)

    app.after(20, check)
    app.mainloop()
    return condition()


def test_sdk_started_by_the_game_has_no_window_and_ends_with_it(quiet, monkeypatch) -> None:
    app, ended = quiet.app, []
    monkeypatch.setattr(app, "_end", lambda: ended.append(True))
    app.update()
    assert app.state() == "withdrawn" and not app._follow_game(True) and not ended
    app._show_window()
    app.update()
    assert app.state() == "normal"
    app._on_close()
    assert app.state() == "withdrawn" and not ended, "the menu of the running game needs it"
    quiet.pid = None
    assert app._follow_game(False) and ended


def test_sdk_waits_for_a_game_that_is_only_starting(quiet, monkeypatch) -> None:
    monkeypatch.setattr(quiet.app, "_end", lambda: pytest.fail("ended"))
    quiet.pid, quiet.app._game_seen = None, False
    assert not quiet.app._follow_game(False)


def test_downloaded_version_takes_over_after_the_game(quiet, monkeypatch) -> None:
    app = quiet.app
    closed = []
    monkeypatch.setattr(app, "destroy", lambda: closed.append(True))
    app.sdk_menu.ready = "25714832.9.9.9"
    assert not app._follow_game(True) and not quiet.switched
    app.sdk_menu.restart()
    quiet.pid = None
    app._follow_game(False)
    assert _wait(app, lambda: bool(closed))
    assert quiet.switched == [["--background"]] and quiet.started == [True]
    monkeypatch.undo()


def test_failed_version_leaves_this_one_working(quiet) -> None:
    app = quiet.app
    quiet.problem, quiet.pid = UpgradeError("start"), None
    app.sdk_menu.ready = "25714832.9.9.9"
    app._follow_game(False)
    assert _wait(app, lambda: not app.busy and app.sdk_menu.ready is None)
    assert quiet.started == [] and app.runtime._launcher_open
    assert app.sdk_menu.state()["error"] == "start" and "zůstala ta předchozí" in app.status_var.get()


def test_dashboard_is_started_for_the_game_without_a_message_box(quiet, monkeypatch) -> None:
    app, asked = quiet.app, []
    monkeypatch.setattr("bis_telemetry.launcher.messagebox.showerror", lambda *_a, **_k: pytest.fail("a window over the game"))
    monkeypatch.setattr("bis_telemetry.launcher.port_open", lambda *_a: False)
    monkeypatch.setattr(app.runtime, "start", lambda **kwargs: asked.append(kwargs))
    app.sdk_menu.hear({"id": int(time.time() * 1000), "do": "dashboard"})
    assert _wait(app, lambda: bool(asked))
    assert app.sdk_menu.state()["dashboard"].startswith("http://127.0.0.1:")

    def refuse(**_kwargs) -> None:
        raise RuntimeError("Port už používá jiný program.")

    monkeypatch.setattr(app.runtime, "start", refuse)
    app._serve_dashboard()
    assert app.sdk_menu.state()["error"] == "dashboard" and app.sdk_menu.state()["dashboard"] == ""


def test_installation_says_what_it_is_doing(quiet, monkeypatch) -> None:
    app, said = quiet.app, []
    monkeypatch.setattr(app, "after", lambda _delay, call, *_args: call() if _delay == 0 else None)
    app.status_var.trace_add("write", lambda *_args: said.append(app.status_var.get()))
    monkeypatch.setattr("bis_telemetry.launcher.place.is_release", lambda: True)
    monkeypatch.setattr("bis_telemetry.launcher.place.install_self", lambda: None)
    app._placed(lambda: app._tell_step("download"))()
    assert said == ["Ukládám SDK do počítače…", "Instaluji do hry…", "Stahuji UE4SS…"]


def test_failed_work_reaches_the_player() -> None:
    """The window calls back only after the worker has left its ``except``."""
    later, failed, busy = [], [], []
    app = SimpleNamespace(busy=False, set_busy=lambda *state: busy.append(state), _bg_fail=failed.append,
                          after=lambda _delay, call: later.append(call))

    def work() -> None:
        raise RuntimeError("no connection")

    LauncherApp._run_bg(app, work, "done")
    deadline = time.monotonic() + 5
    while not later and time.monotonic() < deadline:
        time.sleep(0.01)
    time.sleep(0.05)
    later[0]()
    assert busy and [str(problem) for problem in failed] == ["no connection"]
