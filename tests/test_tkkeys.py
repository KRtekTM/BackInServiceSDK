import sys

import pytest

from bis_telemetry.launcher import LauncherApp
from bis_telemetry.tkkeys import _TAG, keyboard_charset

pytestmark = pytest.mark.skipif(sys.platform != "win32", reason="Windows keyboard layouts")


class _Keyboard:
    def __init__(self, name: str) -> None:
        self.name = name

    def GetKeyboardLayoutNameW(self, buffer) -> int:
        buffer.value = self.name
        return 1


@pytest.mark.parametrize(
    ("layout", "charset"),
    [
        ("00000405", 238),  # Czech
        ("00010405", 238),  # Czech QWERTY, whatever language it is listed under
        ("00000409", 0),  # US
        ("00000419", 204),  # Russian
        ("nonsense", None),
    ],
)
def test_charset_follows_the_layout_not_the_language(layout, charset) -> None:
    assert keyboard_charset(_Keyboard(layout)) == charset


def test_czech_bytes_in_a_wrong_code_page_are_the_reported_text() -> None:
    assert "ěščřžýáíéúů".encode("cp1250").decode("cp1252") == "ìšèøžýáíéúù"


def test_every_launcher_entry_announces_the_charset_first(monkeypatch, tmp_path) -> None:
    monkeypatch.setenv("BIS_TELEMETRY_HOME", str(tmp_path / "launcher-home"))
    app = LauncherApp()
    try:
        for entry in (
            app.name_entry,
            app.client_host_entry,
            app.client_port_entry,
            app.relay_bind_entry,
            app.relay_port_entry,
            app.port_entry,
        ):
            assert entry.bindtags()[0] == _TAG
        assert str(app.tk.call("bind", _TAG, "<FocusIn>")).endswith("%W")
        # Work on every key would break dead keys (caron, acute).
        assert not str(app.tk.call("bind", _TAG, "<KeyPress>"))
    finally:
        app.destroy()
