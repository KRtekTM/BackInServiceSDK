"""The sausages of the butcher: only in his windows, and seen in their own colours by night."""
import re
import struct
from pathlib import Path

import pytest

from bis_telemetry import brno

np = pytest.importorskip("numpy")
# The door of Štatl Mobil, and where the three windows of the butcher begin and end, in metres of the scene.
DOOR = (-8.79, 62.95)
WINDOWS = ((64.4, 66), (66.7, 68.2), (69, 70.4))


def sections(folder: str):
    square = Path(brno.square()["folder"])
    for piece in re.findall(r'"([^"]+)"', (square / folder / "dily.lua").read_text(encoding="utf-8")):
        if piece == "kolize":
            continue
        data, at = (square / folder / f"{piece}.bin").read_bytes(), 0
        while at < len(data):
            start = at + 1 + data[at]
            name = data[at + 1:start].decode()
            count, corners = struct.unpack_from("<II", data, start)
            raw = np.frombuffer(data, np.uint8, count * 16, start + 24).reshape(-1, 16)
            parts = raw[:, :9].reshape(-1, 3, 3).astype(np.int32)
            whole = parts[..., 0] | parts[..., 1] << 8 | parts[..., 2] << 16
            at = start + 24 + count * 16
            yield name, np.where(whole >= 1 << 23, whole - (1 << 24), whole) / 1000, raw[:, 9:12].view(np.int8), np.frombuffer(data, "<u2", corners, at).reshape(-1, 3)
            at += corners * 2


@pytest.mark.parametrize("folder, wanted", [("", [612, 612, 596]), ("lehce/", [602, 601, 586])])
def test_sausages_hang_only_at_the_butcher(folder, wanted) -> None:
    middles = np.concatenate([p[t].mean(axis=1) for name, p, _, t in sections(folder) if name == "maso"])
    assert np.hypot(middles[:, 0] - DOOR[0], middles[:, 1] - DOOR[1]).min() > 1
    assert [int(((middles[:, 1] > a) & (middles[:, 1] < b)).sum()) for a, b in WINDOWS] == wanted
    assert len(middles) == sum(wanted)


@pytest.mark.parametrize("folder", ["", "lehce/"])
def test_nothing_that_shines_is_inside_out(folder) -> None:
    """The shining material is black from behind, so the sausages were black by night."""
    looks = (Path(brno.square()["folder"]) / "materialy.lua").read_text(encoding="utf-8")
    shining = {name for name, rest in re.findall(r'\["([^"]+)"\]=(\{.*)', looks) if '"sviti",{' in rest}
    assert "maso" in shining
    whole, wrong = dict.fromkeys(shining, 0.0), dict.fromkeys(shining, 0.0)
    for name, p, normals, t in sections(folder):
        if name in shining:
            corners = p[t]
            across = np.cross(corners[:, 1] - corners[:, 0], corners[:, 2] - corners[:, 0])
            areas = np.linalg.norm(across, axis=1)
            back = np.einsum("ij,ij->i", across, normals[t].astype(float).mean(axis=1)) > 0
            whole[name] += areas.sum()
            wrong[name] += areas[back].sum()
    assert not [name for name in shining if wrong[name] > 0.02 * whole[name]]
