"""Draws the textures of the hand-held radio (static/handset); its shape is in ghost_handset_shape.lua.

    python _analysis/build_handset.py

handset.png is the color, handset_orm.png holds occlusion, roughness and
metalness, handset_normal.png the relief. Across is the way around the body from
the middle of its back over the left side (as seen from the front), the front and
the right side. The rows above BODY are its height, below them are plain
patches for the parts that are not printed. screen.png shines: the display, the
two colors of the lamp, and below them the light behind the signs of the keys;
screen_brno.png is the same for the channel of Brno.
"""
import math
import random
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "src"))
from bis_telemetry import graffiti as g  # noqa: E402

SIZE = 1024
WIDE, DEEP, TALL, CORNER = 5.6, 3.4, 12.0, 0.9
AROUND = 2 * (WIDE + DEEP) - 8 * CORNER + 2 * math.pi * CORNER
BODY = 960  # rows of the body
ACROSS, DOWN = SIZE / AROUND, BODY / TALL
FONT = Path("C:/Windows/Fonts/arialbd.ttf")
rng = random.Random(446)


class Sheet:
    """Color, material and relief painted together, in centimetres on the body."""

    def __init__(self):
        self.color, self.orm, self.relief = (g.Canvas(SIZE, SIZE) for _ in range(3))

    def paint(self, contours, paint=None, rough=None, metal=0.0, height=None, alpha=1.0):
        mask = lambda: g.Mask(SIZE, SIZE).polygon(contours).merge()  # noqa: E731
        if paint:
            self.color.paint(mask(), paint, alpha)
        if rough is not None:
            self.orm.paint(mask(), (255, srgb(rough), srgb(metal)), alpha)
        if height is not None:
            self.relief.paint(mask(), (height, height, height), alpha)


def srgb(value):
    return round(255 * (12.92 * value if value <= 0.0031308 else 1.055 * value ** (1 / 2.4) - 0.055))


def at(x, z):
    """``x`` to the right from the middle of the front, ``z`` up from the bottom."""
    return SIZE / 2 + x * ACROSS, (TALL - z) * DOWN


def panel(x, z, w, h, r=0.0, grow=0.0):
    """A box with round corners around its middle."""
    w, h, r = w / 2 + grow, h / 2 + grow, max(0.001, r + grow)
    r = min(r, w, h)
    points = []
    for cx, cz, start in ((w - r, h - r, 0), (-w + r, h - r, 90), (-w + r, -h + r, 180), (w - r, -h + r, 270)):
        for step in range(7):
            angle = math.radians(start + 15 * step)
            points.append(at(x + cx + r * math.cos(angle), z + cz + r * math.sin(angle)))
    return [points]


def dot(x, z, r):
    return panel(x, z, 2 * r, 2 * r, r)


FACE = g.Font(FONT)


def text(value, x, z, height, squeeze=1.0, to=at):
    """A line of text around ``x``; ``height`` of capital letters."""
    size, pen, contours = height / 0.716, 0.0, []
    for char in value:
        glyph = FACE.glyph(char)
        for contour in FACE.outline(glyph):
            contours.append([(pen + px / FACE.units * size, py / FACE.units * size) for px, py in contour])
        pen += FACE.advance(glyph) / FACE.units * size
    return [[to(x + (px - pen / 2) * squeeze, z + py) for px, py in contour] for contour in contours]


KEYS = [(-1.42, 4.35, 1.05, 0.5, "OK", 0.22, (34, 110, 64)), (0, 4.35, 1.3, 0.5, "MENU", 0.22), (1.42, 4.35, 1.05, 0.5, "C", 0.22, (150, 40, 35)),
        *(((index % 3 - 1) * 1.42, 3.5 - (index // 3) * 0.77, 1.12, 0.52, label) for index, label in enumerate("123456789*0#"))]


def body(sheet):
    everywhere = [[(0, 0), (SIZE, 0), (SIZE, SIZE), (0, SIZE)]]
    sheet.paint(everywhere, (62, 65, 70), 0.55, height=128)
    for _ in range(9000):  # the grain of the plastic
        x, y, r = rng.uniform(0, SIZE), rng.uniform(0, BODY), rng.uniform(0.6, 1.3)
        sheet.paint([[(x - r, y), (x, y - r), (x + r, y), (x, y + r)]], height=rng.choice((116, 140)), alpha=0.5)

    # The front: a smoother plate with everything the hand can press.
    sheet.paint(panel(0, 6.1, 4.7, 10.9, 0.7, 0.05), height=100)
    sheet.paint(panel(0, 6.1, 4.7, 10.9, 0.7), (44, 46, 51), 0.42, height=132)
    for row in range(9):  # the slots of the loudspeaker
        z = 10.75 - row * 0.36
        half = 1.85 * math.sqrt(max(0.12, 1 - ((row - 4) / 5.2) ** 2))
        sheet.paint(panel(0, z, 2 * half, 0.17, 0.085, 0.035), (66, 69, 75), 0.45, height=150)
        sheet.paint(panel(0, z, 2 * half, 0.17, 0.085), (4, 4, 5), 0.9, height=20)
    sheet.paint(text("BACK IN SERVICE", 0, 7.12, 0.19), (196, 199, 204), 0.4)
    sheet.paint(panel(0, 5.9, 4.0, 1.95, 0.22, 0.09), (12, 12, 13), 0.25, height=112)
    sheet.paint(panel(0, 5.9, 4.0, 1.95, 0.22), (5, 6, 7), 0.12, height=96)

    def key(x, z, w, h, label, size=0.3, paint=(84, 88, 95)):
        sheet.paint(panel(x, z, w, h, 0.14, 0.05), (8, 8, 9), 0.8, height=60)
        sheet.paint(panel(x, z, w, h, 0.14), paint, 0.6, height=170)
        sheet.paint(panel(x, z, w, h, 0.14, -0.06), paint, 0.6, height=190)
        sheet.paint(text(label, x, z - size / 2, size), (236, 238, 240), 0.5)

    for item in KEYS:
        key(*item)

    # Both sides: ribs under the fingers. The key to talk is a part of its own.
    side = (WIDE + DEEP) / 2 - 2 * CORNER + math.pi * CORNER / 2
    for way in (-1, 1):
        for row in range(11):
            z = 1.6 + row * 0.42 if way < 0 else 1.6 + row * 0.78
            sheet.paint(panel(way * side, z, 1.35, 0.14, 0.07), (46, 48, 52), 0.75, height=176)
    # The battery on the back, at both edges of the picture.
    for middle in (-AROUND / 2, AROUND / 2):
        sheet.paint(panel(middle, 5.0, 5.0, 8.7, 0.3, 0.05), (6, 6, 7), 0.8, height=40)
        sheet.paint(panel(middle, 5.0, 5.0, 8.7, 0.3), (55, 57, 62), 0.62, height=138)
        sheet.paint(panel(middle, 2.6, 3.3, 2.3, 0.1), (206, 206, 200), 0.5, height=142)
        for row, line in enumerate(("Li-Ion 7,4 V  2600 mAh", "RADIOSTANICE č. 81-71", "PROVOZ METRO PRAHA")):
            sheet.paint(text(line, middle, 3.15 - row * 0.48, 0.17), (22, 22, 24), 0.5)
        sheet.paint(panel(middle, 1.72, 2.8, 0.16), (196, 28, 34), 0.5)

    # Wear: polished edges, scratches and the dust of a tunnel.
    for _ in range(170):
        x, z, long, turn = rng.uniform(-AROUND / 2, AROUND / 2), rng.uniform(0.2, 11.8), rng.uniform(0.05, 0.6), rng.uniform(0, math.pi)
        (ax, ay), (bx, by) = at(x, z), at(x + long * math.cos(turn), z + long * math.sin(turn))
        sheet.color.paint(g.Mask(SIZE, SIZE).line([(ax, ay), (bx, by)], rng.uniform(0.5, 1.2)).merge(), (132, 135, 140), rng.uniform(0.15, 0.5))
    for _ in range(320):
        sheet.paint(dot(rng.uniform(-AROUND / 2, AROUND / 2), rng.triangular(0, 12, 0), rng.uniform(0.01, 0.05)), (116, 106, 90), 0.85, alpha=rng.uniform(0.1, 0.45))

    # Plain patches: rubber, plastic, orange, metal, white; see PATCH in the shape.
    for index, (paint, rough, metal) in enumerate((((34, 35, 37), 0.8, 0.0), ((74, 77, 83), 0.5, 0.0), ((236, 122, 34), 0.5, 0.0),
                                                   ((168, 170, 174), 0.35, 1.0), ((228, 228, 224), 0.5, 0.0))):
        x = index * 128
        sheet.paint([[(x, BODY + 8), (x + 128, BODY + 8), (x + 128, SIZE), (x, SIZE)]], paint, rough, metal, 128)


def normals(relief, strength=0.020):
    """The slopes of the relief; the game reads the picture as sRGB."""
    rows = [[pixel[0] for pixel in row] for row in relief.pixels]
    result = g.Canvas(SIZE, SIZE)
    code = [srgb(value / 1000) for value in range(1001)]
    for y in range(SIZE):
        above, row, below = rows[max(0, y - 1)], rows[y], rows[min(SIZE - 1, y + 1)]
        out = result.pixels[y]
        for x in range(SIZE):
            dx = (row[x - 1] - row[(x + 1) % SIZE]) * strength
            dy = (above[x] - below[x]) * strength
            size = math.sqrt(dx * dx + dy * dy + 1)
            out[x] = (code[round((dx / size + 1) * 500)], code[round((dy / size + 1) * 500)], code[round((1 / size + 1) * 500)], 1.0)
    return result


def screen(channel="KANÁL A", whom="VŠEM NA TRATI"):
    """Rows 0 to 120: 256 columns of the display, then a green and a red patch.
    From row 128: the front from -2.25 to 2.25 and from 4.8 down to 0.8 cm."""
    wide, tall = 320, 416
    canvas = g.Canvas(wide, tall)

    def paint(contours, color):
        canvas.paint(g.Mask(wide, tall).polygon(contours).merge(), color)

    def box(x, y, w, h):
        return [[(x, y), (x + w, y), (x + w, y + h), (x, y + h)]]

    def write(value, x, y, height):
        return text(value, x, 0, height, 0.95, lambda px, pz: (px, y - pz))

    back, ink = (150, 205, 96), (14, 26, 10)
    paint(box(0, 0, 256, 120), back)
    for bar in range(5):  # the signal and the battery
        paint(box(10 + bar * 8, 24 - bar * 4, 5, 4 + bar * 4), ink)
    paint(box(212, 8, 32, 18), ink)
    paint(box(244, 13, 4, 8), ink)
    paint(box(215, 11, 26, 12), back)
    paint(box(216, 12, 19, 10), ink)
    paint(write(channel, 128, 66, 28), ink)
    paint(write(whom, 128, 102, 16), ink)
    paint(box(256, 0, 32, 120), (60, 255, 90))
    paint(box(288, 0, 32, 120), (255, 40, 24))
    for x, z, _, _, label, *rest in KEYS:
        size = rest[0] if rest else 0.3
        paint(text(label, x, z - size / 2, size, to=lambda px, pz: ((px + 2.25) / 4.5 * wide, 128 + (4.8 - pz) * 72)), (225, 240, 255))
    return canvas


if __name__ == "__main__":
    sheet = Sheet()
    body(sheet)
    target = ROOT / "src/bis_telemetry/static/handset"
    (target / "handset.png").write_bytes(sheet.color.png())
    (target / "handset_orm.png").write_bytes(sheet.orm.png())
    (target / "handset_normal.png").write_bytes(normals(sheet.relief).png())
    (target / "screen.png").write_bytes(screen().png())
    (target / "screen_brno.png").write_bytes(screen("KANÁL B", "VŠEM VE ŠTATLU").png())
