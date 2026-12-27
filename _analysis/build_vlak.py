"""Turns the original data of the game Vlak into the files of the SDK.

    python _analysis/build_vlak.py <folder with tiles.bmp and levels.cpp>

Both files are by Miroslav Nemecek, from PicoPad/GAME/TRAIN (img and src) in
https://github.com/Panda381/PicoLibSDK, commit 3fdc771a7d0a. The author lets
anybody use the graphics, sounds and sources of the game for any purpose:
http://www.breatharian.eu/sw/vlak/.
"""
import math
import random
import re
import struct
import sys
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ITEMS = "CRY CRO TRE APL COW CHE POL GIR ICE CAK COM CAR BAL CLO ELE GLA MON AIR LEM".split()
LETTERS = {"EMP": ".", "WAL": "#", "LOC": "@", "GAT": "G", **{name: chr(ord("a") + index) for index, name in enumerate(ITEMS)}}


# Below the original pictures: letters for the bottom line of the screen, 8 x 16
# points each, in the order of FONT in ghost_tv.lua. They are not by the author.
FONT = {
    "0": "01110 10001 10011 10101 11001 10001 01110", "1": "00100 01100 00100 00100 00100 00100 01110",
    "2": "01110 10001 00001 00110 01000 10000 11111", "3": "01110 10001 00001 00110 00001 10001 01110",
    "4": "00010 00110 01010 10010 11111 00010 00010", "5": "11111 10000 11110 00001 00001 10001 01110",
    "6": "01110 10000 11110 10001 10001 10001 01110", "7": "11111 00001 00010 00100 01000 01000 01000",
    "8": "01110 10001 10001 01110 10001 10001 01110", "9": "01110 10001 10001 01111 00001 00001 01110",
    "Ú": "10001 10001 10001 10001 10001 10001 01110", "R": "11110 10001 10001 11110 10100 10010 10001",
    "O": "01110 10001 10001 10001 10001 10001 01110", "V": "10001 10001 10001 10001 10001 01010 00100",
    "E": "11111 10000 10000 11110 10000 10000 11111", "Ň": "10001 11001 10101 10101 10011 10001 10001",
    "Z": "11111 00001 00010 00100 01000 10000 11111", "B": "11110 10001 10001 11110 10001 10001 11110",
    "Ý": "10001 10001 01010 00100 00100 00100 00100", "Á": "01110 10001 10001 11111 10001 10001 10001",
}
ACUTE, CARON = ("00010", "00100"), ("01010", "00100")
MARKS = {"Ú": ACUTE, "Ý": ACUTE, "Á": ACUTE, "Ň": CARON}


def letters(width: int) -> list[bytes]:
    lines = [bytearray(3 * width) for _ in range(16)]
    for index, (letter, drawing) in enumerate(FONT.items()):
        shape = [(3 + y, line) for y, line in enumerate(MARKS.get(letter, ()), -2)]
        shape += [(5 + y, line) for y, line in enumerate(drawing.split())]
        for y, line in shape:
            for x, point in enumerate(line):
                if point == "1":
                    start = 3 * (index * 8 + 1 + x)
                    lines[y][start:start + 3] = b"\xff\xff\xff"
    return [bytes(line) for line in lines]


def gray(blue: int, green: int, red: int) -> int:
    """The television is black and white. The darkest colors are lifted, or the blue engine would be lost."""
    light = 0.299 * red + 0.587 * green + 0.114 * blue
    return round(40 + light * 215 / 255) if light else 0


def picture(data: bytes) -> bytes:
    """A PNG from the BMP with 16 colors, with the letters added at the bottom."""
    offset, _, width, height, _, bits, packed = struct.unpack_from("<IIiiHHI", data, 10)
    assert (bits, packed) == (4, 0) and height < 0, "another kind of BMP"
    palette = [bytes((gray(*data[54 + 4 * index:57 + 4 * index]),)) * 3 for index in range(16)]
    stride = (width * 4 + 31) // 32 * 4
    rows = b""
    for y in range(-height):
        line = data[offset + y * stride:offset + (y + 1) * stride]
        points = [palette[line[x // 2] >> (0 if x % 2 else 4) & 15] for x in range(width)]
        if y // 16 == 7:
            # Without its blue the engine has to be told from the wagons by its light.
            points[:192] = [bytes(min(255, tone and tone * 3 // 2 + 60) for tone in point) for point in points[:192]]
        rows += b"\0" + b"".join(points)
    rows += b"".join(b"\0" + line for line in letters(width))

    return png(width, 16 - height, 2, rows)


def png(width: int, height: int, kind: int, rows: bytes) -> bytes:
    def chunk(name: bytes, body: bytes) -> bytes:
        return struct.pack(">I", len(body)) + name + body + struct.pack(">I", zlib.crc32(name + body))

    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, kind, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(rows, 9)) + chunk(b"IEND", b""))


# The glass over the picture: 3 points for each of the board and a margin, as
# SCREEN_W and MARGIN in ghost_tv.lua. BARREL is the same as there.
GLASS_W, GLASS_H, MARGIN_X, MARGIN_Y = 1104, 720, 72, 48
BARREL = (0.955, 0.11)


def smooth(low: float, high: float, value: float) -> float:
    part = min(1.0, max(0.0, (value - low) / (high - low)))
    return part * part * (3 - 2 * part)


def snow() -> bytes:
    """The grain of a weak signal, a third of the size of the glass: short light and dark dashes along the lines."""
    chance, width, height = random.Random(1), GLASS_W // 3, GLASS_H // 3
    rows = bytearray()
    for _ in range(height):
        rows.append(0)
        x = 0
        while x < width:
            length = min(width - x, chance.choice((1, 1, 1, 2, 2, 3, 5)))
            kind = chance.random()
            tone, strength = (255, 0.13) if kind < 0.3 else (0, 0.4) if kind < 0.6 else (0, 0)
            rows += bytes((tone, tone, tone, round(255 * strength * chance.random()))) * length
            x += length
    return png(width, height, 6, bytes(rows))


def glass() -> bytes:
    """Lines of the raster, dark rounded edges and the light of a window on the bulged glass."""
    base, bend = BARREL
    rows = bytearray()
    for y in range(GLASS_H):
        rows.append(0)
        line = (0.0, 0.14, 0.42)[y % 3]
        for x in range(GLASS_W):
            across, down = (x + 0.5 - GLASS_W / 2) / (GLASS_W / 2 - MARGIN_X), (y + 0.5 - GLASS_H / 2) / (GLASS_H / 2 - MARGIN_Y)
            far = math.hypot(across, down)
            radius = far
            for _ in range(5):
                radius -= (radius * (base + bend * radius * radius) - far) / (base + 3 * bend * radius * radius)
            scale = radius / far if far else 1 / base
            u, v = across * scale, down * scale
            edge = (abs(u) ** 4.6 + abs(v) ** 4.6) ** (1 / 4.6)
            dark = 1 - (1 - line) * (1 - 0.6 * smooth(0.86, 1.03, edge)) * (1 - 0.12 * min(1, radius) ** 2)
            # The panes follow the bulge, so their sides are not straight.
            a, b = u + 0.10 * v * v + 0.12 * v, v + 0.12 * u * u
            pane = smooth(-0.80, -0.76, a) * (1 - smooth(-0.42, -0.38, a)) * smooth(-0.68, -0.64, b) * (1 - smooth(-0.20, -0.14, b))
            pane *= 1 - 0.8 * (1 - smooth(0.008, 0.022, abs(a + 0.59)))
            light = 0.10 * pane * (0.5 + 0.5 * smooth(-0.1, -0.7, v) if v < 0 else 0.5)
            light += 0.05 * math.exp(-((u + 0.45) ** 2 + (v + 0.5) ** 2) / 0.35)
            light += 0.03 * smooth(0.86, 0.95, edge) * (1 - smooth(0.95, 1.0, edge)) * smooth(-0.2, 0.9, v)
            light = 0.6 * (light + 0.008)
            alpha = dark + light - dark * light
            # The engine blends in linear light, the file holds sRGB.
            tone = round(255 * (light / alpha) ** (1 / 2.2))
            rows += bytes((round(tone * 0.9), tone, round(tone * 0.96), round(255 * alpha)))
    return png(GLASS_W, GLASS_H, 6, bytes(rows))


def main(folder: Path) -> None:
    static = ROOT / "src/bis_telemetry/static/vlak"
    static.mkdir(parents=True, exist_ok=True)
    (static / "snow.png").write_bytes(snow())
    (static / "glass.png").write_bytes(glass())
    (static / "tiles.png").write_bytes(picture((folder / "tiles.bmp").read_bytes()))

    source = (folder / "levels.cpp").read_text(encoding="latin-1")
    body = source.split("Levels[(LEVNUM+1)*MAPSIZE] = {", 1)[1].split("};", 1)[0]
    tiles = "".join(LETTERS[name] for name in re.findall(r"\b[A-Z]{3}\b", re.sub(r"//.*", "", body)))
    maps = [tiles[start:start + 240] for start in range(0, len(tiles), 240)]
    assert len(maps) == 51 and len(maps[-1]) == 240
    # The first scene is the title of the original.
    lines = ["-- The 50 levels of Vlak by Miroslav Nemecek, made by _analysis/build_vlak.py.",
             "-- The letters are explained in ghost_vlak.lua.", "return {"]
    for number, level in enumerate(maps[1:], 1):
        rows = [f'"{level[start:start + 20]}"' for start in range(0, 240, 20)]
        lines += [f"    -- {number}", "    " + "\n        .. ".join(rows) + ","]
    (ROOT / "ue4ss/BisGhost/Scripts/ghost_vlak_levels.lua").write_text("\n".join(lines) + "\n}\n", encoding="ascii", newline="\n")

    # The solutions of the author check the rules and the levels in the tests.
    listed = re.sub(r"//.*", "", re.split(r"Solution\[LEVNUM\+1\]\s*=\s*\{", source, maxsplit=1)[1].split("};", 1)[0])
    solutions = ["".join(re.findall(r'"([A-Z]*)"', item)) for item in listed.split(",") if '"' in item]
    assert len(solutions) == 51 and all(re.fullmatch("[RULD]+", item) for item in solutions[1:])
    text = "\n".join(["-- The author's solutions of the levels, made by _analysis/build_vlak.py.", "return {",
                      *(f'    "{item}",' for item in solutions[1:]), "}"])
    (ROOT / "tests/lua/vlak_solutions.lua").write_text(text + "\n", encoding="ascii", newline="\n")


if __name__ == "__main__":
    main(Path(sys.argv[1]))
