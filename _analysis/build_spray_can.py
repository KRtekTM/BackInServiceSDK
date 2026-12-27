"""Draws the textures of the spray can (static/spray); its shape is in ghost_can.lua.

    python _analysis/build_spray_can.py

can.png is the color and can_orm.png holds occlusion, roughness and metalness.
Across is the way around the can. The rows from LABEL_TOP to LABEL_BOTTOM are
the printed cylinder, the rest is bare metal and one dark patch for the hole.
"""
import math
import random
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "src"))
from bis_telemetry import graffiti as g  # noqa: E402

SIZE = 1024
LABEL_TOP, LABEL_BOTTOM = 48, 984
SQUEEZE = 0.75  # the cylinder is wider around than the picture, relative to its height
rng = random.Random(400)


def area():
    return g.Mask(SIZE, SIZE)


def text(value, font_name, x, y, height, center=True, spacing=1.0):
    """Outlines of a line of text; ``height`` of capital letters in pixels."""
    font = g.load_font(font_name)
    size = height / 0.7
    pen, contours = 0.0, []
    for char in value:
        glyph = font.glyph(char)
        for contour in font.outline(glyph):
            contours.append([(pen + px / font.units * size, -py / font.units * size) for px, py in contour])
        pen += font.advance(glyph) / font.units * size * spacing
    left = x - pen * SQUEEZE / 2 if center else x
    return [[(left + px * SQUEEZE, y + py) for px, py in contour] for contour in contours]


def box(x, y, w, h):
    return [[(x, y), (x + w, y), (x + w, y + h), (x, y + h)]]


def srgb(value):
    return round(255 * (12.92 * value if value <= 0.0031308 else 1.055 * value ** (1 / 2.4) - 0.055))


color, orm = g.Canvas(SIZE, SIZE), g.Canvas(SIZE, SIZE)


def both(mask, paint, rough, metal, alpha=1.0):
    color.paint(mask, paint, alpha)
    # The game reads every picture as sRGB, so the numbers are encoded for it.
    orm.paint(mask, (255, srgb(rough), srgb(metal)), alpha)


both(area().polygon(box(0, 0, SIZE, SIZE)), (196, 198, 202), 0.3, 1.0)
for _ in range(420):  # brushed metal
    y = rng.choice((rng.uniform(0, LABEL_TOP), rng.uniform(LABEL_BOTTOM, SIZE)))
    both(area().polygon(box(rng.uniform(-200, SIZE), y, rng.uniform(60, 420), 0.7)), rng.choice(((225, 227, 230), (150, 152, 158))), 0.42, 1.0, 0.35)

top, height = LABEL_TOP + 8, LABEL_BOTTOM - LABEL_TOP - 16
both(area().polygon(box(0, top, SIZE, height)), (24, 26, 31), 0.36, 0.0)
for index in range(int(SIZE / 32)):  # a faint tile pattern of a station wall
    for row in range(int(height / 44)):
        shade = rng.randint(30, 40)
        both(area().polygon(box(index * 32 + 1.5, top + 6 + row * 44, 29, 41)), (shade, shade + 2, shade + 7), 0.33, 0.0, 0.8)

# The three lines of the Prague metro around the whole can.
for index, line in enumerate(((0, 150, 72), (255, 205, 0), (226, 35, 42))):
    y = 660 + index * 34
    points = [(k * 16 - 16, y + 46 * math.sin(k * math.pi / 32 + 0.4)) for k in range(67)]
    both(area().line(points, 14).merge(), line, 0.3, 0.0)
    for k in range(4):
        x, station = 128 + 256 * k, None
        station = y + 46 * math.sin((x + 16) / 16 * math.pi / 32 + 0.4)
        both(area().circle(x, station, 8.5), (250, 250, 250), 0.3, 0.0)
        both(area().circle(x, station, 4.5), (24, 26, 31), 0.3, 0.0)

for middle in (256, 768):  # the front, twice around, so it is seen from both sides
    name = text("TUNEL", "RubikWetPaint", middle, 410, 104, spacing=0.96)
    shadow = [[(x + 7, y + 9) for x, y in contour] for contour in name]
    outline = area().polygon(name).polygon(shadow)
    for contour in name:
        outline.line(contour, 7, closed=True)
    both(outline.merge(), (226, 35, 42), 0.3, 0.0)
    both(area().polygon(name).merge(), (250, 248, 240), 0.28, 0.0)
    both(area().polygon(text("ULTRA KRYCÍ", "Knewave", middle, 262, 32)).merge(), (255, 205, 0), 0.3, 0.0)
    both(area().polygon(text("BARVA NA BETON I SOUPRAVY", "SedgwickAveDisplay", middle, 548, 21)).merge(), (232, 232, 236), 0.35, 0.0)
    both(area().polygon(box(middle - 74, 842, 148, 56)), (250, 248, 240), 0.35, 0.0)
    both(area().polygon(text("400 ml", "Knewave", middle, 884, 32)).merge(), (24, 26, 31), 0.35, 0.0)

for middle in (0, 512, 1024):  # the back: warning, instructions, bar code
    both(area().polygon([[(middle, 178), (middle + 47, 240), (middle, 302), (middle - 47, 240)]]), (226, 35, 42), 0.35, 0.0)
    both(area().polygon([[(middle, 192), (middle + 36, 240), (middle, 288), (middle - 36, 240)]]), (250, 250, 250), 0.35, 0.0)
    flame = [(0, -30), (9, -12), (15, -18), (19, 4), (12, 22), (0, 27), (-12, 22), (-19, 6), (-12, -8), (-6, -2)]
    both(area().polygon([[(middle + x * 0.95, 240 + y) for x, y in flame]]), (20, 20, 22), 0.35, 0.0)
    for row, line in enumerate(("PŘED POUŽITÍM", "PROTŘEPAT", "20 SEKUND")):
        both(area().polygon(text(line, "SedgwickAveDisplay", middle, 368 + row * 34, 17)).merge(), (232, 232, 236), 0.35, 0.0)
    both(area().polygon(box(middle - 62, 506, 124, 82)), (250, 250, 250), 0.35, 0.0)
    x = middle - 54.0
    bars = random.Random(81)
    while x < middle + 50:
        w = bars.choice((1.5, 1.5, 3, 4.5))
        both(area().polygon(box(x, 514, w, 66)), (15, 15, 17), 0.35, 0.0)
        x += w + bars.choice((1.8, 2.6, 4))

# Edges of the print, then wear: scratches down to the metal, dust, paint of others.
for y in (top, top + height - 5):
    both(area().polygon(box(0, y, SIZE, 5)), (250, 248, 240), 0.35, 0.0)
for _ in range(150):
    x, y, long, turn = rng.uniform(0, SIZE), rng.uniform(top, top + height), rng.uniform(4, 34), rng.uniform(-0.9, 0.9)
    points = [(x, y), (x + long * math.cos(turn), y + long * math.sin(turn))]
    both(area().line(points, rng.uniform(0.4, 1.0)).merge(), (188, 190, 194), 0.38, 1.0, rng.uniform(0.35, 0.9))
for y in (top + 2, top + height - 2):
    for _ in range(70):
        both(area().circle(rng.uniform(0, SIZE), y + rng.uniform(-4, 4), rng.uniform(1, 5)), (184, 186, 190), 0.4, 1.0, 0.9)
for _ in range(260):
    both(area().circle(rng.uniform(0, SIZE), rng.uniform(0, SIZE), rng.uniform(0.6, 2.2)), (120, 112, 98), 0.8, 0.0, rng.uniform(0.1, 0.4))
for tint in ((255, 60, 170), (40, 220, 255), (150, 255, 60)):
    x = rng.uniform(60, SIZE - 60)
    both(area().line([(x, top), (x, top + rng.uniform(40, 130))], 4).merge(), tint, 0.3, 0.0)
    for _ in range(26):
        both(area().circle(x + rng.gauss(0, 46), top + abs(rng.gauss(0, 50)), 0.8 + 3 * rng.random() ** 2), tint, 0.3, 0.0)
both(area().polygon(box(0, 1008, 48, 16)), (6, 6, 7), 0.8, 0.0)

target = ROOT / "src/bis_telemetry/static/spray"
(target / "can.png").write_bytes(color.png())
(target / "can_orm.png").write_bytes(orm.png())


def plain(pixel):
    canvas = g.Canvas(8, 8)
    canvas.paint(g.Mask(8, 8).polygon([[(-1, -1), (9, -1), (9, 9), (-1, 9)]]), pixel)
    return canvas.png()


(target / "plastic_orm.png").write_bytes(plain((255, srgb(0.38), srgb(0.0))))
(target / "flat_normal.png").write_bytes(plain((srgb(0.5), srgb(0.5), 255)))
