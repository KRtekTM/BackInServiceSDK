"""The release has every file the package reads, not only the source has it."""
import re
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).parents[1]
PACKAGE = "src/bis_telemetry/"
IN_THE_PACK = "static/brno/"     # goes into extra.pack


def test_release_takes_every_folder_of_the_package() -> None:
    script = (ROOT / "publish-release.ps1").read_text(encoding="utf-8-sig")
    taken = tuple(re.findall(r'\$relative\.StartsWith\("([^"]+)"', script))
    assert "static/menu/" in taken
    listed = subprocess.run(["git", "ls-files", "-z", PACKAGE], cwd=ROOT, capture_output=True)
    if listed.returncode:
        pytest.skip("not a git checkout")
    files = [name.removeprefix(PACKAGE) for name in listed.stdout.decode("utf-8").split("\0") if name]
    assert len(files) > 100
    missing = [name for name in files if "/" in name and not name.startswith((IN_THE_PACK, *taken))]
    assert not missing, missing[:10]
