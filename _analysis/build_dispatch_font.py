"""Draws the letters for the screens of the dispatcher's hall.

    python _analysis/build_dispatch_font.py LiberationMono-Bold.ttf

A canvas of the game has no Czech letters of its own, so they are cut out of two pictures:
static/dispatch/letters-small.png and letters-large.png. Where each one is goes to
ue4ss/BisGhost/Scripts/ghost_dispatch_font.lua. Liberation Mono is under the SIL Open Font
License 1.1, see static/dispatch/Liberation-OFL.txt.
"""
from __future__ import annotations

import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parents[1]
PICTURES = ROOT / "src" / "bis_telemetry" / "static" / "dispatch"
TARGET = ROOT / "ue4ss" / "BisGhost" / "Scripts" / "ghost_dispatch_font.lua"
LETTERS = "".join(map(chr, range(33, 127))) + "áčďéěíňóřšťúůýžÁČĎÉĚÍŇÓŘŠŤÚŮÝŽäöüßÄÖÜ…–°"
COLUMNS, GAP = 16, 2
WIDE, HIGH, ABOVE = 0.6, 1.3, 0.15        # parts of the size of the letters


def sheet(font: str, size: int, name: str) -> str:
    wide, high = round(size * WIDE), round(size * HIGH)
    rows = -(-len(LETTERS) // COLUMNS)
    width, height = COLUMNS * (wide + 2 * GAP), rows * (high + 2 * GAP)
    # Four times larger and then reduced: smoother than the letters of Pillow.
    big = Image.new("L", (width * 4, height * 4))
    pen, face = ImageDraw.Draw(big), ImageFont.truetype(font, size * 4)
    places = []
    for index, letter in enumerate(LETTERS):
        x, y = index % COLUMNS * (wide + 2 * GAP) + GAP, index // COLUMNS * (high + 2 * GAP) + GAP
        pen.text((x * 4, (y + ABOVE * size - 0.08 * size) * 4), letter, font=face, fill=255)
        places.append(f"[{ord(letter)}] = {{X = {x / width:.5f}, Y = {y / height:.5f}}}")
    alpha = big.resize((width, height), Image.LANCZOS)
    white = Image.new("L", alpha.size, 255)
    PICTURES.mkdir(parents=True, exist_ok=True)
    Image.merge("RGBA", (white, white, white, alpha)).save(PICTURES / name, optimize=True)
    return f'{{name = "{name}", size = {{X = {wide / width:.5f}, Y = {high / height:.5f}}}, at = {{{", ".join(places)}}}}}'


if __name__ == "__main__":
    small, large = sheet(sys.argv[1], 20, "letters-small.png"), sheet(sys.argv[1], 30, "letters-large.png")
    TARGET.write_text("-- Made by _analysis/build_dispatch_font.py, do not edit.\nreturn {\n"
                      f"WIDE = {WIDE}, HIGH = {HIGH}, ABOVE = {ABOVE}, LARGE_FROM = 23,\nsmall = {small},\nlarge = {large},\n}}\n",
                      encoding="utf-8", newline="\n")
