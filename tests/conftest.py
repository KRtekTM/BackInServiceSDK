import gc
from pathlib import Path
import sys
import time
import tkinter
import uuid

import pytest

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "src"
if str(SRC) not in sys.path:
    sys.path.insert(0, str(SRC))


@pytest.fixture(autouse=True)
def isolated_ghost_feed(monkeypatch, tmp_path: Path) -> None:
    """Keep tests away from the feed a running game reads."""
    monkeypatch.setenv("BIS_MP_REMOTE_FILE", str(tmp_path / "ghost_feed.json"))
    monkeypatch.setenv("BIS_TELEMETRY_PIPE", rf"\\.\pipe\BackInServiceSDK.test-{uuid.uuid4().hex}")


@pytest.fixture(autouse=True)
def czech_player(monkeypatch) -> None:
    """The language must not depend on the game installed on this computer."""
    monkeypatch.setenv("BIS_LANGUAGE", "cs")


@pytest.fixture(autouse=True)
def retry_tk_startup(monkeypatch):
    """Python 3.11 (Tcl 8.6.12) on GitHub's Windows runners now and then fails to load Tk's own scripts.

    The message differs every time: an unreadable library file or a command that file defines.
    Only creating the bare root window is retried, which runs before any launcher code,
    and a Tk that never starts still fails the test.

    A window left behind is thrown away here and now: when Python frees it later in another
    thread, Tcl stops the whole process ("async handler deleted by the wrong thread").
    """
    create, made = tkinter.Tk.__init__, []

    def create_with_retry(self, *args, **kwargs) -> None:
        made.append(self)
        for _ in range(4):
            try:
                return create(self, *args, **kwargs)
            except tkinter.TclError as error:
                print(f"Tk did not start, trying again: {str(error).splitlines()[0]}")
                time.sleep(0.25)
        return create(self, *args, **kwargs)

    monkeypatch.setattr(tkinter.Tk, "__init__", create_with_retry)
    yield
    if made:
        for window in made:
            try:
                window.destroy()
            except tkinter.TclError:
                pass  # the test closed it
        window = None
        made.clear()
        gc.collect()


@pytest.fixture(autouse=True)
def no_radio_from_the_internet(monkeypatch) -> None:
    """Tests never ask the server of Šalina FM for anything."""
    def fetch(self, path: str, most: int, etag: str | None = None):
        raise OSError("tests stay offline")

    monkeypatch.setattr("bis_telemetry.brno_radio._Line.fetch", fetch)
