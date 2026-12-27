import time
from types import SimpleNamespace

import pytest

from bis_telemetry import GAME_STEAM_BUILD, PROJECT_NAME, __version__
from bis_telemetry.firewall import FirewallState
from bis_telemetry.install import inspect_install
from bis_telemetry.launcher import LauncherApp, parse_http_port
from bis_telemetry.loadcheck import NOT_LOADED, LoadCheck
from bis_telemetry.notices import NOTICE_KINDS
from bis_telemetry.runtime import BridgeRuntime
from bis_telemetry.preferences import load_launcher_settings, save_launcher_settings


@pytest.fixture(autouse=True)
def _own_settings(monkeypatch, tmp_path) -> None:
    """Neither read nor change the settings of the person running the tests."""
    monkeypatch.setenv("BIS_TELEMETRY_HOME", str(tmp_path / "launcher-home"))


@pytest.fixture(autouse=True)
def _no_firewall_change(monkeypatch) -> None:
    """The tests must never ask Windows for a change."""

    def refuse(*_args) -> None:
        raise AssertionError("firewall change in a test")

    monkeypatch.setattr("bis_telemetry.firewall._run_as_admin", refuse)
    monkeypatch.setattr("bis_telemetry.firewall.read_rules", dict)


@pytest.fixture(autouse=True)
def _no_version_check(monkeypatch) -> None:
    """The tests must not depend on the internet and the latest release."""
    monkeypatch.setattr("bis_telemetry.launcher.find_newer_version", lambda: None)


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
                    if widget is app.wash_btn:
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
        relay = {app.relay_bind_entry, app.relay_port_entry, app.disable_ai_check, app.train_collisions_check}
        client = {app.client_host_entry, app.client_port_entry, app.name_entry, app.reload_name_btn}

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
    monkeypatch.setattr("bis_telemetry.launcher.find_newer_version", lambda: "25714832.0.9.123")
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
        check = LoadCheck(False, NOT_LOADED, "UE4SS se ve hře vůbec nespustilo.")
        monkeypatch.setattr("bis_telemetry.launcher.inspect_install", lambda: status)
        monkeypatch.setattr("bis_telemetry.launcher.find_shipping_pid", lambda: 1)
        monkeypatch.setattr("bis_telemetry.launcher.check_loaded", lambda _status: check)
        monkeypatch.setattr(app, "after", lambda *_args: None)
        app.refresh_status()
        assert app.game_var.get() == NOT_LOADED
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
        assert calls == [{"telemetry": True, "ghost": True, "replace_ue4ss": True}]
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
