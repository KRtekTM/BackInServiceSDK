from pathlib import Path
import sys

import pytest

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "src"
if str(SRC) not in sys.path:
    sys.path.insert(0, str(SRC))


@pytest.fixture(autouse=True)
def isolated_ghost_feed(monkeypatch, tmp_path: Path) -> None:
    """Keep tests away from the feed a running game reads."""
    monkeypatch.setenv("BIS_MP_REMOTE_FILE", str(tmp_path / "ghost_feed.json"))
