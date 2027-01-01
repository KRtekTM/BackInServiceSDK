import hashlib
import re
import struct
from pathlib import Path

from bis_telemetry import brno, graphics
from bis_telemetry.sounds import recording

ROOT = Path(__file__).resolve().parents[1]


def test_square_is_whole(monkeypatch) -> None:
    monkeypatch.delenv("BIS_BRNO", raising=False)
    square = brno.square()
    assert square and square["always"] is False
    assert set(square["sounds"]) == set(brno.SOUNDS)
    assert {"krtek1", "krtek2", "pitko1", "pitko2", "pitko3", "pitko4"} <= set(square["lines"])
    assert {f"policajt{number}" for number in range(1, 8)} <= set(square["lines"])
    assert {f"hlidac{guard}{number}" for guard in "abcd" for number in range(1, 5)} | {f"pyrotechnik{number}" for number in range(1, 4)} <= set(square["lines"])
    # The game tells recordings apart by their length.
    lengths = sorted(line["seconds"] for line in square["lines"].values())
    assert all(after - before > 0.005 for before, after in zip(lengths, lengths[1:]))
    folder = Path(square["folder"])
    pieces = re.findall(r'"(\w+)"', (folder / "dily.lua").read_text(encoding="utf-8"))
    assert pieces[0] == "kolize" and len(pieces) > 40
    for piece in pieces:
        assert (folder / (piece + (".lua" if piece == "kolize" else ".bin"))).is_file(), piece
    # Every picture the materials ask for is there.
    looks = (folder / "materialy.lua").read_text(encoding="utf-8")
    for look in re.findall(r'\{"([^"]+)","([^"]+)","([^"]+)","(\w+)"', looks):
        for name in look[:3] if look[3] == "pevny" else look[:1]:
            assert (folder / "pictures" / (name if "." in name else name + ".png")).is_file(), name


def test_billboard_has_its_glass() -> None:
    """The glass is in the piece of the house, a little before the diodes."""
    folder = Path(brno.square()["folder"])
    assert '["sklo_panel"]={day={"sklo_panel","n_ploche","o_004_000","sklo",' in (folder / "materialy.lua").read_text(encoding="utf-8")
    data = (folder / "billboard.lua").read_text(encoding="utf-8")
    assert len(list((folder / "pictures").glob("bb_*.png"))) == int(re.search(r"count = (\d+)", data)[1])
    normal, middle = ([float(v) for v in re.search(name + r" = \{([^}]+)\}", data)[1].split(",")] for name in ("normal", "middle"))
    raw, at, glass = (folder / "d031.bin").read_bytes(), 0, None
    while at < len(raw):
        name = raw[at + 1:at + 1 + raw[at]].decode()
        at += 1 + raw[at]
        corners, indices = struct.unpack_from("<II", raw, at)
        at += 24
        if name == "sklo_panel":
            glass = [[int.from_bytes(raw[at + n * 16 + k:at + n * 16 + k + 3], "little", signed=True) / 10 for k in (0, 3, 6)] for n in range(corners)]
        at += corners * 16 + indices * 2
    assert glass
    for x, y, z in glass:
        assert 15 < (x - middle[0]) * normal[0] + (y - middle[1]) * normal[1] < 25
        assert 150 < abs(z - middle[2]) < 220


def test_postcard_for_the_menu(monkeypatch, tmp_path) -> None:
    card = brno.postcard()
    assert set(card) == {"picture", "normal", "orm"} and all(Path(path).is_file() and "\\" not in path for path in card.values())
    monkeypatch.setitem(brno.POSTCARD, "picture", tmp_path / "nothing.jpg")
    assert brno.postcard() is None


def test_both_snores_are_there() -> None:
    assert brno.square()["sounds"]["snore"]["file"].endswith("/chrapani-a.ogg")
    assert all((brno.SQUARE_DIR / "sounds" / f"chrapani-{kind}.ogg").is_file() for kind in "ab")


def test_forced_only_for_trials(monkeypatch) -> None:
    monkeypatch.setenv("BIS_BRNO", "1")
    assert brno.square()["always"] is True


def test_without_files_there_is_no_brno(monkeypatch, tmp_path) -> None:
    monkeypatch.setattr(brno, "SQUARE_DIR", tmp_path)
    assert brno.square() is None


def test_the_screen_on_the_way_there_is_told_only_when_it_exists(monkeypatch, tmp_path) -> None:
    (tmp_path / "dily.lua").write_text("return {}", encoding="utf-8")
    monkeypatch.setattr(brno, "SQUARE_DIR", tmp_path)
    brno._files.cache_clear()
    assert "screen" not in brno.square()
    (tmp_path / brno.SCREEN).write_bytes(b"jpg")
    brno._files.cache_clear()
    assert brno.square()["screen"].endswith("/" + brno.SCREEN)
    brno._files.cache_clear()


def test_length_of_ogg() -> None:
    show = recording(brno.SQUARE_DIR / "sounds" / "ohnostroj.ogg")
    assert show and abs(show["seconds"] - 226.7) < 0.001


def test_every_look_that_is_used_exists() -> None:
    """One missing look stops the whole part that uses it, in the game only."""
    import re
    import struct

    looks = (brno.SQUARE_DIR / "materialy.lua").read_text(encoding="utf-8")
    used: set[str] = set()
    for file in brno.SQUARE_DIR.glob("*.bin"):
        data, at = file.read_bytes(), 0
        while at < len(data):
            start = at + 1 + data[at]
            used.add(data[at + 1:start].decode())
            points, corners = struct.unpack_from("<II", data, start)
            at = start + 24 + points * 16 + corners * 2
    for file in brno.SQUARE_DIR.glob("*.lua"):
        used.update(re.findall(r'\bm="(\w+)"', file.read_text(encoding="utf-8")))
    assert not [name for name in used - {"kolize"} if f'"{name}"]' not in looks]


def test_painted_clothes_have_all_three_pictures():
    scripts = ROOT / "ue4ss" / "BisGhost" / "Scripts"
    shapes = re.search(r"police\.shapes = \{(.*?)\}", (scripts / "brno_police.lua").read_text(encoding="utf-8"), re.S).group(1)
    names = re.findall(r'/([\w-]+)"', shapes) + re.findall(r'shape = "[^"]*/([\w-]+)"', (scripts / "brno_act.lua").read_text(encoding="utf-8"))
    assert len(names) == 6
    clothes = ROOT / "src" / "bis_telemetry" / "static" / "brno" / "obleceni"
    for name in names:
        for kind in ("barva", "krytka", "telo"):
            picture = (clothes / f"{name}-{kind}.png").read_bytes()
            assert struct.unpack(">2I", picture[16:24]) == (2048, 2048)


def sections(folder=None):
    """Every section of the square: piece, order in it, look, range of the UV, points and corners."""
    for file in sorted((folder or brno.SQUARE_DIR).glob("*.bin")):
        data, at, index = file.read_bytes(), 0, 0
        while at < len(data):
            start, index = at + 1 + data[at], index + 1
            name = data[at + 1:start].decode()
            points, corners, *area = struct.unpack_from("<IIffff", data, start)
            middle, at = start + 24 + points * 16, start + 24 + points * 16 + corners * 2
            yield file.stem, index, name, area, data[start + 24:middle], data[middle:at]


def test_omega_shines_from_below() -> None:
    """By night every pane shows the whole picture, bright below; the game needs it in colours."""
    looks = (brno.SQUARE_DIR / "materialy.lua").read_text(encoding="utf-8")
    assert re.search(r'\["omega_sviti"\]=\{day=\{"c031",[^\n]*night=\{"omega_prechod","n_ploche","o_012_000","sviti"', looks)
    picture = (brno.SQUARE_DIR / "pictures" / "omega_prechod.png").read_bytes()
    assert struct.unpack(">2I", picture[16:24]) == (64, 256) and picture[25] == 2, "not grey, the game would show it red"
    found = [(piece, area, points) for piece, _, name, area, points, _ in sections() if name == "omega_sviti"]
    assert {piece for piece, _, _ in found} == {"d032"}
    for _, (u0, du, v0, dv), points in found:
        spots = [(int.from_bytes(points[at + 6:at + 9], "little", signed=True), *struct.unpack_from("<2H", points, at + 12)) for at in range(0, len(points), 16)]
        high = [(z, u0 + du * u / 65535, v0 + dv * v / 65535) for z, u, v in spots]
        assert {round(u, 2) for _, u, _ in high} == {0.01, 0.99} and {round(v, 2) for _, _, v in high} == {0.01, 0.99}
        assert max(z for z, _, v in high if v > 0.5) < max(z for z, _, v in high if v < 0.5)
        assert min(z for z, _, v in high if v > 0.5) < min(z for z, _, v in high if v < 0.5)


def test_microphones_keep_their_picture() -> None:
    """The label on the stage needs its own look and UV, not one square of the palette."""
    found = [(piece, area) for piece, _, name, area, _, _ in sections() if name == "mikrofon"]
    assert {piece for piece, _ in found} == {"v023"} and all(du > 0.9 and v > 0.85 and dv > 0.1 for _, (_, du, v, dv) in found)
    for name in ("mikrofon", "n_mikrofon"):
        for folder, size in (("pictures", 1024), ("pictures-lehce", 512)):
            picture = (brno.SQUARE_DIR / folder / f"{name}.png").read_bytes()
            assert struct.unpack(">2I", picture[16:24]) == (size, size) and picture[25] == 2


def test_plain_colours_lie_in_the_middle_of_the_palette() -> None:
    """Every colour is a square of 4 x 4 pixels: anywhere else it would mix with its neighbour."""
    seen: set[str] = set()
    for piece, index, name, area, points, _ in sections():
        if name not in ("plna", "plna_rub"):
            continue
        seen.add(name)
        assert area == [0, 1, 0, 1]
        for u, v in set(struct.iter_unpack("<12x2H", points)):
            for value in (u, v):
                assert abs(value / 65535 * 32 % 1 - 0.5) < 0.01, f"{piece}/{index}"
    assert seen == {"plna", "plna_rub"}
    for name in ("plna", "o_plna"):
        picture = (brno.SQUARE_DIR / "pictures" / f"{name}.png").read_bytes()
        assert struct.unpack(">2I", picture[16:24]) == (128, 128)


def test_sections_are_small_enough() -> None:
    """The game takes one over in a single frame."""
    assert max(len(points) // 16 for _, _, _, _, points, _ in sections()) <= 30000


def test_the_first_part_of_the_twigs_stands_alone() -> None:
    text = (brno.SQUARE_DIR / "lehce.lua").read_text(encoding="utf-8")
    kept = {(piece, int(index)): (int(points), int(corners))
            for piece, index, points, corners in re.findall(r'\["(\w+)/(\d+)"\] = \{(\d+), (\d+)\}', text)}
    assert len(kept) > 10
    for piece, index, name, _, points, corners in sections():
        if (piece, index) not in kept:
            continue
        count, first = kept.pop((piece, index))
        order = struct.unpack(f"<{len(corners) // 2}H", corners)
        assert name == "vetvicky" and first % 3 == 0 and 0 < first < len(order) and count < len(points) // 16
        assert max(order[:first]) < count <= min(order[first:]), "the other half has points of its own"
    assert not kept


def test_light_variant_has_pieces_of_its_own() -> None:
    """Made anew from the full square: whatever the scripts look for has to be there again."""
    folder = brno.SQUARE_DIR / "lehce"
    names = re.findall(r'"(\w+)"', (folder / "dily.lua").read_text(encoding="utf-8"))
    assert len(names) == len(set(names)) and "kolize" not in names
    twigs = folder / "dily_vetve.lua"
    trees = re.findall(r'"(vet_\w+)"', twigs.read_text(encoding="utf-8")) if twigs.is_file() else []
    assert set(names) | set(trees) == {file.stem for file in folder.glob("*.bin")} and not set(names) & set(trees)
    looks = (brno.SQUARE_DIR / "materialy.lua").read_text(encoding="utf-8")
    full, light = {name for _, _, name, *_ in sections()}, set()
    corners = {"full": sum(len(ends) // 2 for *_, ends in sections()), "light": 0}
    for piece, index, name, area, points, ends in sections(folder):
        light.add(name)
        # The twigs of a tree are drawn only by who stands under it, never all of them.
        corners["light"] += len(ends) // 2 if piece not in trees else 0
        assert f'["{name}"]=' in looks, name
        assert 0 < len(points) // 16 <= 30000 and ends and len(ends) % 6 == 0
        assert max(ends_ for ends_, in struct.iter_unpack("<H", ends)) < len(points) // 16, f"{piece}/{index}"
        if name in ("plna", "plna_rub"):
            assert area == [0, 1, 0, 1]
            assert all(abs(value / 65535 * 32 % 1 - 0.5) < 0.01 for uv in set(struct.iter_unpack("<12x2H", points)) for value in uv), f"{piece}/{index}"
        if name == "mikrofon":
            assert area[1] > 0.9 and area[2] > 0.85 and area[3] > 0.1
        if name == "omega_sviti":
            assert [round(value, 2) for value in area] == [0.01, 0.98, 0.01, 0.98]
    assert corners["light"] < corners["full"] * 0.75
    # Only plain colours may go to the palette, nothing that changes by night or gets wet.
    for name in full - light:
        assert f'["{name}"]={{day=' in looks and "night=" not in next(line for line in looks.splitlines() if f'["{name}"]=' in line), name
    assert {"dlazba", "kostka", "zula", "zulas", "sklo_panel", "zast_sklo", "vuz_sklo", "pismena_sviti"} <= light
    casting = re.findall(r'"([^"]+)"', (folder / "stiny.lua").read_text(encoding="utf-8"))
    assert all(part in light | set(names) for text in casting for part in text.split("/"))
    for name in ("plna", "o_plna"):
        ours, common = ((where / f"{name}.png").read_bytes() for where in (folder, brno.SQUARE_DIR / "pictures"))
        assert ours[16:26] == common[16:26]


def test_paper_posters_do_not_shine() -> None:
    """The wooden A boards, the poster column and the cloths beside the stage are only lit, the city lights shine."""
    looks = (brno.SQUARE_DIR / "materialy.lua").read_text(encoding="utf-8").splitlines()
    for name in ("program_papir", "plakaty_valec"):
        look, = (line for line in looks if f'["{name}"]=' in line)
        assert "night=" not in look and '"sviti"' not in look and '"o_080_000"' in look, name
    cloth, = (line for line in looks if '["podium_banner"]=' in line)
    assert "night=" not in cloth and '"sviti"' not in cloth
    assert (brno.SQUARE_DIR / "paprsky.lua").read_text(encoding="utf-8").count('kind="plachta"') == 2
    for folder in (brno.SQUARE_DIR, brno.SQUARE_DIR / "lehce"):
        boards = {"program": 0, "program_papir": 0}
        for piece, index, name, _, points, _ in sections(folder):
            if name in boards:
                boards[name] += len(points) // 16
                # The A boards lean, the posters in the shelters stand upright.
                leans = {struct.unpack_from("b", points, at + 11)[0] > 5 for at in range(0, len(points), 16)}
                assert leans == {name == "program_papir"}, f"{piece}/{index}"
        assert boards == {"program": 16, "program_papir": 24}, folder.name
        (area, points), = ((area, points) for _, _, name, area, points, _ in sections(folder) if name == "podium_banner")
        corners = [points[at + 12:at + 16] for at in range(0, len(points), 16)]
        assert area == [0, 1, 0, 1] and len(set(corners)) == 4 and len(corners) == 8, "the whole picture on both cloths"


def test_light_variant_by_the_card(monkeypatch) -> None:
    gb = 1024 ** 3
    for names, expected in ((("NVIDIA GeForce GTX 1080 Ti", 11), False), (("AMD Radeon(TM) Graphics", 0.5), True), (("AMD Radeon(TM) Graphics", 8), True),
                            (("Intel(R) UHD Graphics 770", 0.1), True), (("Intel(R) Iris(R) Xe Graphics", 0.1), True), (("AMD Radeon 780M Graphics", 8), True),
                            (("AMD Radeon RX 6600", 8), False), (("Radeon RX Vega", 8), False), (("Intel(R) Arc(TM) A750 Graphics", 8), False),
                            (("NVIDIA GeForce GTX 1060 6GB", 5.95), False), (("NVIDIA GeForce GTX 1650", 4), True)):
        assert graphics.weak(((names[0], int(names[1] * gb)),)) is expected, names
    assert graphics.weak((("AMD Radeon(TM) Graphics", 4 * gb), ("NVIDIA GeForce RTX 3060 Laptop GPU", 6 * gb))) is False, "the game takes the strong one"
    assert graphics.weak(()) is None
    assert all(name and memory >= 0 for name, memory in graphics.cards())
    monkeypatch.delenv("BIS_BRNO_LEHCE", raising=False)
    monkeypatch.setattr(brno, "weak", lambda: True)
    assert brno.square()["weak"] is True and "easy" not in brno.square()
    monkeypatch.setattr(brno, "weak", lambda: None)
    assert brno.square()["weak"] is False


def test_light_variant_can_be_forced(monkeypatch) -> None:
    for value, expected in (("1", True), ("0", False), ("", None)):
        monkeypatch.setenv("BIS_BRNO_LEHCE", value)
        assert brno.square().get("easy") is expected
    small = list((brno.SQUARE_DIR / "pictures-lehce").iterdir())
    assert small and all((brno.SQUARE_DIR / "pictures" / file.name).is_file() for file in small)


def test_lamps_that_light_nothing_seen() -> None:
    """Made by videt.py from the same lamps: a lamp that has moved would go out where it is seen."""
    text = (brno.SQUARE_DIR / "videt.lua").read_text(encoding="utf-8")
    known = re.findall(r'"(-?[\d.]+ -?[\d.]+)"', text.split("cells = {")[0])
    lamps = re.findall(r'x=(-?[\d.]+),y=(-?[\d.]+)[^\n]*k="(\w+)"', (brno.SQUARE_DIR / "svetla.lua").read_text(encoding="utf-8"))
    assert known == [f"{x} {y}" for x, y, kind in lamps if kind != "pismena"]
    cells = re.findall(r'\["-?\d+ -?\d+"\]="([01]+)"', text)
    assert len(cells) > 300 and all(len(cell) == len(known) for cell in cells)


def test_no_tram_stands_on_the_square() -> None:
    """The tram is gone whole: shapes, shadow, pictures, looks, and nothing hangs over the rails where it stood."""
    left = [file.name for file in brno.SQUARE_DIR.rglob("*") if "tramvaj" in file.name or file.name.startswith("t3_")]
    assert not left
    for name in ("materialy.lua", "dily.lua", "lehce/dily.lua"):
        assert not re.search("salina|tramvaj|t3_", (brno.SQUARE_DIR / name).read_text(encoding="utf-8")), name
    for folder in (brno.SQUARE_DIR, brno.SQUARE_DIR / "lehce"):
        for piece, index, name, _, points, _ in sections(folder):
            assert not name.startswith("sal"), f"{piece}/{index}"
            for at in range(0, len(points), 16):
                x, y, z = (int.from_bytes(points[at + part:at + part + 3], "little", signed=True) for part in (0, 3, 6))
                assert not (-35700 < x < -33300 and -214000 < y < -208500 and 5000 < z < 9000), f"{piece}/{index}"


PAVINGS = ("dlazba", "dlazba_s", "kostka", "pas")


def paving_picture(name: str) -> str:
    looks = (brno.SQUARE_DIR / "materialy.lua").read_text(encoding="utf-8")
    return re.search(rf'\["{name}"\]=\{{day=\{{"([^"]+)"', looks)[1]


def test_pavings_have_stones_of_one_size() -> None:
    """Each picture covers 3 m in both variants and is equally large; dlazba once had stones four times smaller."""
    for folder in (brno.SQUARE_DIR, brno.SQUARE_DIR / "lehce"):
        widths: dict[str, list[float]] = {name: [] for name in PAVINGS}
        for _, _, name, (_, du, _, dv), points, ends in sections(folder):
            if name not in widths:
                continue
            order = struct.unpack(f"<{len(ends) // 2}H", ends)
            for at in range(0, len(order), 3):
                place, uv = [], []
                for n in order[at:at + 3]:
                    point = points[n * 16:n * 16 + 16]
                    place.append([int.from_bytes(point[k:k + 3], "little", signed=True) / 10 for k in (0, 3)])
                    u, v = struct.unpack("<2H", point[12:])
                    uv.append([u / 65535 * du, v / 65535 * dv])
                ground, picture = (abs((b[0] - a[0]) * (c[1] - a[1]) - (c[0] - a[0]) * (b[1] - a[1])) for a, b, c in (place, uv))
                if ground > 5000 and picture:
                    widths[name].append((ground / picture) ** 0.5)
        for name, found in widths.items():
            assert found and abs(sorted(found)[len(found) // 2] - 300) < 2, f"{folder.name}/{name}"
    for folder, size in (("pictures", 2048), ("pictures-lehce", 1024)):
        for name in PAVINGS:
            data = (brno.SQUARE_DIR / folder / paving_picture(name)).read_bytes()
            head = re.search(rb"\xff[\xc0\xc2]\x00\x11\x08(....)\x03", data, re.DOTALL)
            assert struct.unpack(">2H", head[1]) == (size, size), f"{folder}/{name}"


# The pictures in which 18 rows of stones were counted. Whoever changes one has to count its rows again
# (the strongest wave of the brightness from top to bottom) and only then write the new sum here.
EIGHTEEN_ROWS = {
    ("pictures", "dlazba"): "771aa3a1fc6aa9ff2eb9da54560bbc9450614eac98c7acb8b02139bb0b13fec2",
    ("pictures", "dlazba_s"): "206982b0d23502e9f7444bf00eb70d3d60d65bc1018a1fc85063b7381409d884",
    ("pictures", "kostka"): "cb0f87302a1390bf3ea6653a293c38d1eb2a1e0c395724323b481bf4194fbc93",
    ("pictures", "pas"): "a3cd2caa1b4ccc8dd380495ff0139b4929167d52b80f5f7c629156fdaf94e827",
    ("pictures-lehce", "dlazba"): "077b0c007d94c3b30667f379ae73aad7d39cf3789f6969fccd3c50ba1f0ce712",
    ("pictures-lehce", "dlazba_s"): "10a335933efdc8bdf518589b86822a205982ab4e6e83d70051bf7e653213efd4",
    ("pictures-lehce", "kostka"): "222035edd71fdab170ac8b4ea39aaaf8b0c8093f32cde03a0c87657f6944bbdc",
    ("pictures-lehce", "pas"): "1d4d054abaf35b15887c3a6832beed9802f303ce04aa67f8ab0a801ed4261d84",
}


def test_pavings_have_as_many_rows() -> None:
    """The standard library cannot read a JPEG, so the pictures are known by their sums."""
    for (folder, name), known in EIGHTEEN_ROWS.items():
        data = (brno.SQUARE_DIR / folder / paving_picture(name)).read_bytes()
        assert hashlib.sha256(data).hexdigest() == known, f"{folder}/{name}: count the rows of stones again"


def test_panel_glass_and_the_blue_sign_stay() -> None:
    """Their look is approved: new pieces of the houses must bring both back as they were."""
    kept = {
        ("brno", "sklo_panel"): "893bc0c305b8b3d89019f908bc30834e584dc392395f4f3cca7b41e91c3f7835",
        ("brno", "omega_sviti"): "b4dd795970d2cebb8923e54ed558b7c4d31952f4c2c1cb9726dc4b81a72b83b1",
        ("lehce", "sklo_panel"): "3f4c5fa0826a28c09ca9035c8e2f013af5885a38e5e5cba532cddc0a5f887f42",
        ("lehce", "omega_sviti"): "a385a17a2c8cf5cfafae5efdb483c4753ecab50b50bb10f8a6c275dab04e9ff0",
    }
    for folder in (brno.SQUARE_DIR, brno.SQUARE_DIR / "lehce"):
        for name in ("sklo_panel", "omega_sviti"):
            found = [digest(name, *rest) for _, _, own, *rest in sections(folder) if own == name]
            assert hashlib.sha256("".join(found).encode()).hexdigest() == kept[(folder.name, name)], f"{folder.name}/{name}"


def digest(name: str, area: list[float], points: bytes, corners: bytes) -> str:
    head = bytes([len(name)]) + name.encode() + struct.pack("<2I4f", len(points) // 16, len(corners) // 2, *area)
    return hashlib.sha256(head + points + corners).hexdigest()


def triangles(folder: Path, name: str, look: bytes | None = None):
    """The triangles of one look as corners [x, y, z]; ``look`` picks one colour of the palette by its UV."""
    for _, _, own, _, points, ends in sections(folder):
        if own != name:
            continue
        order = struct.unpack(f"<{len(ends) // 2}H", ends)
        for at in range(0, len(order), 3):
            corners = [points[n * 16:n * 16 + 16] for n in order[at:at + 3]]
            if look is None or corners[0][12:] == look:
                yield [[int.from_bytes(corner[k:k + 3], "little", signed=True) / 10 for k in (0, 3, 6)] for corner in corners]


def test_white_shop_window_keeps_its_poster() -> None:
    """The empty window beside the café has no goods, the poster on it stays."""
    for folder in (brno.SQUARE_DIR, brno.SQUARE_DIR / "lehce"):
        near = [one for one in triangles(folder, "plakaty_vyloha")
                if all(abs(sum(corner[k] for corner in one) / 3 - middle) < 40 for k, middle in enumerate((3549, 10419, 409)))]
        assert len(near) == 2, folder.name


def test_outline_of_the_church_leaves_out_the_tracks() -> None:
    """The brass in the paving lies on both sides of the strip with the tracks, never in it."""
    brass = bytes.fromhex("ffe30024")   # its square of the palette
    for folder in (brno.SQUARE_DIR, brno.SQUARE_DIR / "lehce"):
        outline = [one for one in triangles(folder, "plna", brass)
                   if all(-700 < x < 2100 and 1200 < y < 2950 and z < 130 for x, y, z in one)]
        strip = [one for one in triangles(folder, "pas")
                 if max(c[0] for c in one) > -700 and min(c[0] for c in one) < 2100 and max(c[1] for c in one) > 1200 and min(c[1] for c in one) < 2950]
        assert len(outline) > 300 and strip, folder.name
        assert min(x for one in outline for x, _, _ in one) < -600 and max(x for one in outline for x, _, _ in one) > 2000, folder.name
        for one in outline:
            for a, b in ((0, 1), (1, 2), (2, 0)):
                for part in range(8):
                    x, y = (one[a][k] + (one[b][k] - one[a][k]) * part / 8 for k in (0, 1))
                    for p, q, r in strip:
                        sides = [(d[0] - c[0]) * (y - c[1]) - (d[1] - c[1]) * (x - c[0]) for c, d in ((p, q), (q, r), (r, p))]
                        assert not (min(sides) > 20 or max(sides) < -20), f"{folder.name}: brass in the strip at {x:.0f}, {y:.0f}"


def test_plaque_of_the_church_can_be_read() -> None:
    """One plate inside the outline, its top to the east; seen from above the letters are not mirrored."""
    brass = bytes.fromhex("ffe30024")   # its square of the palette
    for folder in (brno.SQUARE_DIR, brno.SQUARE_DIR / "lehce"):
        (area, points, ends), = (rest for _, _, name, *rest in sections(folder) if name == "plaketa")
        assert area == [0, 1, 0, 1] and len(points) // 16 == 4 and len(ends) // 2 == 6, folder.name
        spots = {}
        for at in range(0, 64, 16):
            x, y = (int.from_bytes(points[at + k:at + k + 3], "little", signed=True) / 10 for k in (0, 3))
            spots[tuple(value // 65535 for value in struct.unpack_from("<2H", points, at + 12))] = x, y
        assert len(spots) == 4
        (left, top), (right, bottom) = (spots[0, 0][1], spots[0, 0][0]), (spots[1, 1][1], spots[1, 1][0])
        assert spots[1, 0] == (top, right) and spots[0, 1] == (bottom, left), "a plain rectangle"
        assert abs(right - left - 134) < 1 and abs(top - bottom - 66) < 1, f"{folder.name}: mirrored or another size"
        assert abs((left + right) / 2 - 2156) < 2 and abs((top + bottom) / 2 - 1567) < 2
        outline = [one for one in triangles(folder, "plna", brass) if all(1000 < x < 2100 and 1200 < y < 2950 and z < 130 for x, y, z in one)]
        for x, y in spots.values():
            # To the east of a place inside there is the line once, or an odd number of times.
            hits = []
            for one in outline:
                cuts = [a[0] + (b[0] - a[0]) * (y - a[1]) / (b[1] - a[1]) for a, b in zip(one, one[1:] + one[:1]) if (a[1] > y) != (b[1] > y)]
                hits += [cut for cut in cuts if cut > x]
            hits.sort()
            lines = sum(1 for n, cut in enumerate(hits) if n == 0 or cut - hits[n - 1] > 10)
            assert lines % 2 == 1, f"{folder.name}: {x:.0f}, {y:.0f} is outside the church"
