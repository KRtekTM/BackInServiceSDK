from pathlib import Path
import sys
import time
import tkinter

import pytest

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "src"
if str(SRC) not in sys.path:
    sys.path.insert(0, str(SRC))


@pytest.fixture(autouse=True)
def isolated_ghost_feed(monkeypatch, tmp_path: Path) -> None:
    """Keep tests away from the feed a running game reads."""
    monkeypatch.setenv("BIS_MP_REMOTE_FILE", str(tmp_path / "ghost_feed.json"))


@pytest.fixture(autouse=True)
def retry_unreadable_tcl_files(monkeypatch) -> None:
    """GitHub's Windows runners now and then fail to open a Tcl/Tk library file that exists.

    Only that error is retried; anything else, or a file that stays unreadable, still fails.
    """
    create = tkinter.Tk.__init__

    def create_with_retry(self, *args, **kwargs) -> None:
        for _ in range(4):
            try:
                return create(self, *args, **kwargs)
            except tkinter.TclError as error:
                if "couldn't read file" not in str(error):
                    raise
                time.sleep(0.25)
        return create(self, *args, **kwargs)

    monkeypatch.setattr(tkinter.Tk, "__init__", create_with_retry)
