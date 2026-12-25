import pytest

from bis_telemetry.install import inspect_install
from bis_telemetry.launcher import LauncherApp, parse_http_port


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
        assert app.title() == "Back in Service SDK"
        assert app.install_btn.cget("text") == "Nainstalovat UE4SS"
        assert app.uninstall_btn.cget("text") == "Odinstalovat"
        assert app.server_btn.cget("text") == "Spustit telemetrický webserver"
        assert app.reload_btn.cget("text") == "Znovu načíst"
        assert app.open_btn.cget("text") == "Otevřít dashboard"
        assert app.launch_btn.cget("text") == "Spustit hru"
        assert app.relay_btn.cget("text") == "Spustit multiplayer relay"
        assert app.client_btn.cget("text") == "Připojit klienta"
        app._sync_controls()
        assert str(app.reload_btn.cget("state")) == "disabled"
        status = inspect_install()
        game_ready = status.game_found and not status.game_running
        installed = status.ue4ss_installed
        assert str(app.install_btn.cget("state")) == ("normal" if game_ready and not installed else "disabled")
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
        assert app.winfo_height() <= 620
    finally:
        app.destroy()
