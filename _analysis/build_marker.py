"""Draws the textures of the marker (static/spray/marker*.png); its shape is in ghost_can.lua.

    python _analysis/build_marker.py

Across is the way around the marker, down is its length: the nib is on top and
one centimetre has PER_CM rows. The print runs along the barrel.
"""
import random
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "src"))
from bis_telemetry import graffiti as g  # noqa: E402

W, H = 512, 1024
PER_CM = H / 13
AROUND = W / 6.03  # pixels of a centimetre around the barrel
rng = random.Random(8)


def area():
    return g.Mask(W, H)


def srgb(value):
    return round(255 * (12.92 * value if value <= 0.0031308 else 1.055 * value ** (1 / 2.4) - 0.055))


def box(x, y, w, h):
    return [[(x, y), (x + w, y), (x + w, y + h), (x, y + h)]]


def rows(low, high):
    """The band between two heights in centimetres."""
    return area().polygon(box(-1, H - high * PER_CM, W + 2, (high - low) * PER_CM))


def text(value, font_name, x, z, height, spacing=1.0):
    """A line along the barrel, read from its end to the nib; sizes in centimetres."""
    font, size = g.load_font(font_name), height / 0.7
    pen, contours = 0.0, []
    for char in value:
        glyph = font.glyph(char)
        for contour in font.outline(glyph):
            contours.append([(pen + px / font.units * size, py / font.units * size) for px, py in contour])
        pen += font.advance(glyph) / font.units * size * spacing
    return [[(x - (up - height / 2) * AROUND, H - (z + along) * PER_CM) for along, up in contour] for contour in contours], pen


color, orm = g.Canvas(W, H), g.Canvas(W, H)


def both(mask, paint, rough, metal=0.0, alpha=1.0):
    color.paint(mask.merge(), paint, alpha)
    orm.paint(mask, (255, srgb(rough), srgb(metal)), alpha)


both(rows(0, 13), (22, 22, 25), 0.42)
both(rows(0.62, 8.95), (232, 232, 228), 0.33)          # white sleeve of the print
both(rows(1.0, 8.55), (24, 24, 28), 0.36)
for low in (0.78, 8.68):
    both(rows(low, low + 0.1), (226, 35, 42), 0.33)
both(rows(9.02, 10.45), (30, 30, 34), 0.5)             # where the cap sits
for index in range(5):
    both(rows(9.3 + index * 0.2, 9.36 + index * 0.2), (14, 14, 16), 0.6)
both(rows(10.45, 11.81), (176, 178, 182), 0.4)
both(rows(11.81, 13), (9, 9, 11), 0.95)                # the felt nib, soaked with ink

for middle in (0, W / 2, W):
    word, _ = text("TUNEL", "RubikWetPaint", middle, 1.4, 0.78, 0.95)
    both(area().polygon(word), (250, 248, 240), 0.3)
    word, _ = text("PERMANENTNÍ", "Knewave", middle - 0.22 * AROUND, 5.2, 0.32)
    both(area().polygon(word), (255, 205, 0), 0.3)
    word, _ = text("NESMYJE HO NIKDO", "SedgwickAveDisplay", middle + 0.24 * AROUND, 5.2, 0.24)
    both(area().polygon(word), (232, 232, 236), 0.35)
for middle in (W / 4, 3 * W / 4):
    word, _ = text("8 mm", "Knewave", middle, 1.4, 0.5)
    both(area().polygon(word), (250, 248, 240), 0.3)
    for index, line in enumerate(((0, 150, 72), (255, 205, 0), (226, 35, 42))):  # lines of the Prague metro
        x = middle + (index - 1) * 0.24 * AROUND
        both(area().line([(x, H - 3.6 * PER_CM), (x, H - 8.3 * PER_CM)], 0.07 * AROUND), line, 0.33)
        for stop in range(4):
            both(area().circle(x, H - (4.0 + stop * 1.3) * PER_CM, 0.045 * AROUND), (250, 250, 250), 0.33)

for _ in range(90):  # wear, dust and old ink
    x, y = rng.uniform(0, W), rng.uniform(H - 9 * PER_CM, H)
    both(area().line([(x, y), (x + rng.uniform(-6, 6), y + rng.uniform(-26, 26))], rng.uniform(0.4, 0.9)), (150, 150, 152), 0.55, 0.0, rng.uniform(0.2, 0.6))
for _ in range(60):
    both(area().circle(rng.uniform(0, W), H - rng.gauss(11.2, 0.5) * PER_CM, 0.8 + 5 * rng.random() ** 3), (12, 12, 14), 0.5)

target = ROOT / "src/bis_telemetry/static/spray"
(target / "marker.png").write_bytes(color.png())
(target / "marker_orm.png").write_bytes(orm.png())
