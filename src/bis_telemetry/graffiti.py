"""Graffiti of a nickname: the same picture on every computer, another one for every name.

Everything is drawn here, without a graphics library, because the SDK has no
dependencies. The pictures travel nowhere: each computer draws them itself, so a change here has to reach all players at once.
"""

from __future__ import annotations

import colorsys
import hashlib
import math
import random
import struct
import unicodedata
import zlib
from bisect import bisect_right
from functools import lru_cache
from pathlib import Path
from typing import Iterable, Iterator

FONT_DIR = Path(__file__).with_name("fonts")
# Another picture for the same name needs another version, or old files stay.
STYLE_VERSION = 1
FONTS = ("SedgwickAveDisplay", "RubikWetPaint", "Knewave")
# Thickness of the outline and space between letters fitting each font.
FONT_LOOK = {"SedgwickAveDisplay": (0.075, 0.99), "RubikWetPaint": (0.05, 0.93), "Knewave": (0.06, 0.93)}
HEIGHT = 256
MIN_WIDTH, MAX_WIDTH = 256, 1024
MAX_LETTERS = 24
# How many pictures show the painting as it grows; the last one is complete.
STAGES = 16
SUBROWS = 4

Point = tuple[float, float]
Contour = list[Point]
Color = tuple[int, int, int]


class Font:
    """Outlines of a TrueType font with quadratic curves."""

    def __init__(self, path: Path) -> None:
        data = self._data = path.read_bytes()
        self._tables = {}
        for index in range(struct.unpack_from(">H", data, 4)[0]):
            tag, _, offset, _ = struct.unpack_from(">4sIII", data, 12 + index * 16)
            self._tables[tag.decode("ascii")] = offset
        head = self._tables["head"]
        self.units = struct.unpack_from(">H", data, head + 18)[0]
        self._long_loca = struct.unpack_from(">h", data, head + 50)[0] == 1
        self._metrics = struct.unpack_from(">H", data, self._tables["hhea"] + 34)[0]
        self._segments = self._read_cmap()

    def _read_cmap(self) -> list[tuple[int, int, int, int]]:
        data, base = self._data, self._tables["cmap"]
        for index in range(struct.unpack_from(">H", data, base + 2)[0]):
            platform, encoding, offset = struct.unpack_from(">HHI", data, base + 4 + index * 8)
            table = base + offset
            if (platform, encoding) in ((3, 1), (0, 3)) and struct.unpack_from(">H", data, table)[0] == 4:
                size = struct.unpack_from(">H", data, table + 6)[0]
                ends = table + 14
                starts, deltas, ranges = ends + size + 2, ends + 2 * size + 2, ends + 3 * size + 2
                segments = []
                for at in range(0, size, 2):
                    end, = struct.unpack_from(">H", data, ends + at)
                    start, = struct.unpack_from(">H", data, starts + at)
                    delta, = struct.unpack_from(">H", data, deltas + at)
                    shift, = struct.unpack_from(">H", data, ranges + at)
                    segments.append((end, start, delta, ranges + at + shift if shift else 0))
                return segments
        raise ValueError("font without a Unicode table")

    def glyph(self, char: str) -> int:
        code = ord(char)
        for end, start, delta, ids in self._segments:
            if code <= end:
                if code < start or code == 0xFFFF:
                    return 0
                if not ids:
                    return (code + delta) & 0xFFFF
                found, = struct.unpack_from(">H", self._data, ids + 2 * (code - start))
                return (found + delta) & 0xFFFF if found else 0
        return 0

    def advance(self, glyph: int) -> int:
        return struct.unpack_from(">H", self._data, self._tables["hmtx"] + 4 * min(glyph, self._metrics - 1))[0]

    def outline(self, glyph: int, depth: int = 0) -> list[Contour]:
        """Closed contours as points, curves already divided into lines."""
        loca, data = self._tables["loca"], self._data
        if self._long_loca:
            start, end = struct.unpack_from(">II", data, loca + 4 * glyph)
        else:
            start, end = (2 * value for value in struct.unpack_from(">HH", data, loca + 2 * glyph))
        if start == end or depth > 5:
            return []
        at = self._tables["glyf"] + start
        count, = struct.unpack_from(">h", data, at)
        return self._compound(at + 10, depth) if count < 0 else self._simple(at + 10, count)

    def _simple(self, at: int, count: int) -> list[Contour]:
        data = self._data
        ends = struct.unpack_from(f">{count}H", data, at)
        at += 2 * count
        at += 2 + struct.unpack_from(">H", data, at)[0]
        total = ends[-1] + 1 if ends else 0
        flags: list[int] = []
        while len(flags) < total:
            flag, at = data[at], at + 1
            flags.append(flag)
            if flag & 8:
                flags += [flag] * data[at]
                at += 1
        axes = []
        for short, same in ((2, 16), (4, 32)):
            value, values = 0, []
            for flag in flags:
                if flag & short:
                    value, at = value + (data[at] if flag & same else -data[at]), at + 1
                elif not flag & same:
                    value, at = value + struct.unpack_from(">h", data, at)[0], at + 2
                values.append(value)
            axes.append(values)
        contours, first = [], 0
        for end in ends:
            points = [(axes[0][i], axes[1][i], flags[i] & 1) for i in range(first, end + 1)]
            first = end + 1
            if len(points) > 2:
                contours.append(self._flatten(points))
        return contours

    @staticmethod
    def _flatten(points: list[tuple[int, int, int]]) -> Contour:
        full: list[tuple[float, float, int]] = []
        for index, point in enumerate(points):
            before = points[index - 1]
            if not point[2] and not before[2]:
                full.append(((before[0] + point[0]) / 2, (before[1] + point[1]) / 2, 1))
            full.append(point)
        start = next(index for index, point in enumerate(full) if point[2])
        full = full[start:] + full[:start + 1]
        out: Contour = [full[0][:2]]
        index = 1
        while index < len(full):
            if full[index][2]:
                out.append(full[index][:2])
                index += 1
                continue
            (ax, ay), (bx, by), (cx, cy) = out[-1], full[index][:2], full[index + 1][:2]
            for step in range(1, 5):
                t = step / 4
                u = 1 - t
                out.append((u * u * ax + 2 * u * t * bx + t * t * cx, u * u * ay + 2 * u * t * by + t * t * cy))
            index += 2
        return out[:-1] if out[-1] == out[0] else out

    def _compound(self, at: int, depth: int) -> list[Contour]:
        data, contours, more = self._data, [], True
        while more:
            flags, glyph = struct.unpack_from(">HH", data, at)
            at += 4
            dx, dy = struct.unpack_from(">hh" if flags & 1 else ">bb", data, at)
            at += 4 if flags & 1 else 2
            if not flags & 2:
                dx = dy = 0  # aligned by points, which these fonts do not use
            a, b, c, d = 1.0, 0.0, 0.0, 1.0
            size = 1 if flags & 8 else 2 if flags & 0x40 else 4 if flags & 0x80 else 0
            if size:
                values = [value / 16384 for value in struct.unpack_from(f">{size}h", data, at)]
                at += 2 * size
                a, b, c, d = ((values[0], 0.0, 0.0, values[0]) if size == 1 else
                              (values[0], 0.0, 0.0, values[1]) if size == 2 else tuple(values))
            for contour in self.outline(glyph, depth + 1):
                contours.append([(a * x + c * y + dx, b * x + d * y + dy) for x, y in contour])
            more = bool(flags & 0x20)
        return contours


@lru_cache(maxsize=None)
def load_font(name: str) -> Font:
    return Font(FONT_DIR / f"{name}-Regular.ttf")


class Mask:
    """An area as horizontal spans; every row of the picture has several of them."""

    def __init__(self, width: int, height: int) -> None:
        self.width, self.height = width, height
        self.rows: list[list[tuple[float, float]]] = [[] for _ in range(height * SUBROWS)]

    def polygon(self, contours: Iterable[Contour]) -> "Mask":
        """Adds the area inside the contours together, by the winding rule."""
        crossings: dict[int, list[tuple[float, int]]] = {}
        last_row = len(self.rows) - 1
        for contour in contours:
            for (ax, ay), (bx, by) in zip(contour, contour[1:] + contour[:1]):
                if ay == by:
                    continue
                way = 1 if ay < by else -1
                if way < 0:
                    ax, ay, bx, by = bx, by, ax, ay
                first = max(0, math.ceil(ay * SUBROWS - 0.5))
                last = min(last_row, math.ceil(by * SUBROWS - 0.5) - 1)
                slope = (bx - ax) / (by - ay)
                for row in range(first, last + 1):
                    crossings.setdefault(row, []).append((ax + ((row + 0.5) / SUBROWS - ay) * slope, way))
        for row, items in crossings.items():
            items.sort()
            depth, start = 0, 0.0
            for x, way in items:
                if depth == 0:
                    start = x
                depth += way
                if depth == 0 and x > start:
                    self.rows[row].append((start, x))
        return self

    def circle(self, x: float, y: float, radius: float) -> "Mask":
        for row in range(max(0, math.ceil((y - radius) * SUBROWS - 0.5)),
                         min(len(self.rows), math.ceil((y + radius) * SUBROWS - 0.5))):
            half = math.sqrt(max(0.0, radius * radius - ((row + 0.5) / SUBROWS - y) ** 2))
            if half:
                self.rows[row].append((x - half, x + half))
        return self

    def line(self, points: Contour, radius: float, closed: bool = False) -> "Mask":
        """A round pen drawn through the points."""
        for ax, ay in points:
            self.circle(ax, ay, radius)
        for (ax, ay), (bx, by) in zip(points, points[1:] + (points[:1] if closed else [])):
            length = math.hypot(bx - ax, by - ay)
            if length > 0.5:
                nx, ny = (ay - by) / length * radius, (bx - ax) / length * radius
                self.polygon([[(ax + nx, ay + ny), (bx + nx, by + ny), (bx - nx, by - ny), (ax - nx, ay - ny)]])
        return self

    def add(self, other: "Mask", dx: float = 0.0, dy: float = 0.0) -> "Mask":
        shift = round(dy * SUBROWS)
        for index, row in enumerate(other.rows):
            if row and 0 <= index + shift < len(self.rows):
                self.rows[index + shift] += [(start + dx, end + dx) for start, end in row] if dx else row
        return self

    def merge(self) -> "Mask":
        for index, row in enumerate(self.rows):
            if len(row) < 2:
                continue
            row.sort()
            merged = [row[0]]
            for start, end in row[1:]:
                if start <= merged[-1][1]:
                    if end > merged[-1][1]:
                        merged[-1] = (merged[-1][0], end)
                else:
                    merged.append((start, end))
            self.rows[index] = merged
        return self

    def minus(self, other: "Mask", dx: float, dy: float) -> "Mask":
        """What stays of this merged area without the other one, moved."""
        result, shift = Mask(self.width, self.height), round(dy * SUBROWS)
        for index, row in enumerate(self.rows):
            holes = other.rows[index - shift] if 0 <= index - shift < len(other.rows) else []
            for start, end in row:
                for left, right in holes:
                    left, right = left + dx, right + dx
                    if right <= start or left >= end:
                        continue
                    if left > start:
                        result.rows[index].append((start, left))
                    start = right
                    if start >= end:
                        break
                if start < end:
                    result.rows[index].append((start, end))
        return result

    def coverage(self) -> Iterator[tuple[int, int, list[float]]]:
        """Rows of the picture: y, the first x and how much of each pixel is covered."""
        part = 1 / SUBROWS
        for y in range(self.height):
            spans = [span for row in self.rows[y * SUBROWS:(y + 1) * SUBROWS] for span in row]
            if not spans:
                continue
            first = max(0, int(min(start for start, _ in spans)))
            last = min(self.width, int(max(end for _, end in spans)) + 1)
            if last <= first:
                continue
            steps = [0.0] * (last - first + 2)  # differences: whole spans cost the same as short ones
            for start, end in spans:
                start, end = max(start - first, 0.0), min(end - first, float(last - first))
                if end <= start:
                    continue
                for x, sign in ((start, part), (end, -part)):
                    cell = int(x)
                    share = x - cell
                    steps[cell] += sign * (1 - share)
                    steps[cell + 1] += sign * share
            total, values = 0.0, []
            for step in steps[:last - first]:
                total += step
                values.append(total)
            yield y, first, values


class Canvas:
    def __init__(self, width: int, height: int) -> None:
        self.width, self.height = width, height
        self.pixels = [[(0.0, 0.0, 0.0, 0.0)] * width for _ in range(height)]  # color times alpha, alpha

    def paint(self, mask: Mask, color: Color | list[Color], alpha: float = 1.0) -> None:
        """``color`` is one color or a list with one for every row."""
        for y, first, values in mask.coverage():
            red, green, blue = color[y] if isinstance(color, list) else color
            row = self.pixels[y]
            for x, covered in enumerate(values, first):
                if covered > 0.004:
                    a = min(1.0, covered) * alpha
                    if a >= 0.996:
                        row[x] = (red, green, blue, 1.0)
                    else:
                        old, rest = row[x], 1 - a
                        row[x] = (red * a + old[0] * rest, green * a + old[1] * rest, blue * a + old[2] * rest, a + old[3] * rest)

    def png(self) -> bytes:
        return self._encode(self._raw())

    def stages(self, soft: float = 90.0) -> list[bytes]:
        """The picture being painted from the left to the right, up to the complete one.

        ``soft`` is the width of the unfinished edge.
        """
        raw = self._raw()
        rng, line = random.Random(self.width), 4 * self.width + 1
        result = []
        for stage in range(1, STAGES):
            part = bytearray(raw)
            for y in range(self.height):
                # Strokes up and down with a grainy edge.
                front = (self.width + soft) * stage / STAGES + 16 * math.sin(y * 0.05 + stage) + rng.uniform(-2, 2)
                begin = max(0, min(self.width, int(front - soft)))
                end = max(begin, min(self.width, int(front) + 1))
                row = y * line + 1
                for x in range(begin, end):
                    at = row + 4 * x + 3
                    if part[at]:
                        part[at] = int(part[at] * max(0.0, min(1.0, (front - x) / soft + 0.5 * rng.random() - 0.25)))
                if end < self.width:
                    part[row + 4 * end + 3 : row + 4 * self.width : 4] = bytes(self.width - end)
            result.append(self._encode(part))
        return [*result, self._encode(raw)]

    def _raw(self) -> bytearray:
        # The picture is enlarged on the wall: a transparent pixel needs the
        # color of its neighbours, or a dark edge would show around the paint.
        raw, blank = bytearray(), self._edge_color()
        for row in self.pixels:
            raw.append(0)
            for red, green, blue, a in row:
                if a > 0.004:
                    raw += bytes((min(255, round(red / a)), min(255, round(green / a)), min(255, round(blue / a)), round(a * 255)))
                else:
                    raw += blank
        return raw

    def _encode(self, raw: bytearray) -> bytes:
        def chunk(kind: bytes, data: bytes) -> bytes:
            return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

        header = struct.pack(">IIBBBBB", self.width, self.height, 8, 6, 0, 0, 0)
        return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", zlib.compress(bytes(raw), 6)) + chunk(b"IEND", b""))

    edge: Color = (0, 0, 0)

    def _edge_color(self) -> bytes:
        return bytes((*self.edge, 0))


def drawable(name: str) -> tuple[str, str]:
    """The text to draw and the font for it: everybody gets the letters of their own language."""
    text = unicodedata.normalize("NFC", " ".join(name.split()))[:MAX_LETTERS] or "?"
    order = list(FONTS)
    _random(name).shuffle(order)
    for font in order:
        if all(char == " " or load_font(font).glyph(char) for char in text):
            return text, font
    font = load_font(order[0])
    plain = []
    for char in text:
        base = unicodedata.normalize("NFD", char)[0]
        plain.append(char if char == " " or font.glyph(char) else base if font.glyph(base) else "")
    return "".join(plain).strip() or "?", order[0]


def _random(name: str) -> random.Random:
    digest = hashlib.sha256(f"{STYLE_VERSION}:{unicodedata.normalize('NFC', name)}".encode("utf-8")).digest()
    return random.Random(int.from_bytes(digest, "big"))


def _hsv(hue: float, saturation: float, value: float) -> Color:
    red, green, blue = colorsys.hsv_to_rgb(hue % 1.0, saturation, value)
    return round(red * 255), round(green * 255), round(blue * 255)


def _blend(a: Color, b: Color, amount: float) -> Color:
    return tuple(round(x + (y - x) * amount) for x, y in zip(a, b))  # type: ignore[return-value]


def _thin_out(contour: Contour, distance: float) -> Contour:
    out = [contour[0]]
    for point in contour[1:]:
        if math.dist(point, out[-1]) >= distance:
            out.append(point)
    return out if len(out) > 2 else contour


def _letters(text: str, font_name: str, rng: random.Random) -> list[list[Contour]]:
    """Every letter turned, enlarged and pushed to its neighbour in its own way."""
    font, spacing = load_font(font_name), FONT_LOOK[font_name][1]
    letters, pen, count = [], 0.0, len(text)
    lean, arch = rng.uniform(-0.05, 0.2), rng.uniform(-0.12, 0.16)
    for index, char in enumerate(text):
        size, turn = rng.uniform(0.92, 1.12), math.radians(rng.uniform(-7, 7))
        lift = rng.uniform(-0.05, 0.05) + arch * math.sin(math.pi * (index + 0.5) / count)
        if index == 0:
            size *= 1.12
        if char == " ":
            pen += 0.3
            continue
        glyph = font.glyph(char) or font.glyph("?")
        width = font.advance(glyph) / font.units
        cos, sin = math.cos(turn) * size, math.sin(turn) * size
        contours = []
        for contour in font.outline(glyph):
            moved = []
            for x, y in contour:
                x, y = x / font.units - width / 2, y / font.units - 0.35
                x, y = x * cos - y * sin, x * sin + y * cos
                moved.append((pen + width * size / 2 + x + lean * y, -(y + lift)))
            contours.append(moved)
        if contours:
            letters.append(contours)
        pen += width * size * spacing
    return letters


STAR = [(math.cos(math.radians(-90 + 36 * k)) * (1 if k % 2 == 0 else 0.42),
         math.sin(math.radians(-90 + 36 * k)) * (1 if k % 2 == 0 else 0.42)) for k in range(10)]
CROWN = [(-1.0, 0.6), (-1.15, -0.45), (-0.5, 0.05), (0.0, -0.8), (0.5, 0.05), (1.15, -0.45), (1.0, 0.6)]
BOLT = [(0.25, -1.0), (-0.6, 0.15), (-0.05, 0.15), (-0.3, 1.0), (0.6, -0.2), (0.05, -0.2)]


def plain(color: Color) -> bytes:
    """A small picture of one color."""
    canvas = Canvas(8, 8)
    canvas.paint(Mask(8, 8).polygon([[(-1, -1), (9, -1), (9, 9), (-1, 9)]]), color)
    return canvas.png()


def draw(name: str) -> bytes:
    """The graffiti as a PNG picture with a transparent background."""
    return draw_stages(name)[0][-1]


def draw_stages(name: str) -> tuple[list[bytes], Color]:
    """The graffiti as it grows, and the color of the can it was sprayed with."""
    text, font_name = drawable(name)
    rng = _random(name)
    rng.random()
    letters = _letters(text, font_name, rng)
    points = [point for letter in letters for contour in letter for point in contour]
    left, right = min(x for x, _ in points), max(x for x, _ in points)
    top, bottom = min(y for _, y in points), max(y for _, y in points)

    # Leave room for the outline, the shadow, the drips and the ornament.
    side, above, below = 30, 34, 50
    scale = min((HEIGHT - above - below) / (bottom - top), (MAX_WIDTH - 2 * side) / (right - left))
    width = max(MIN_WIDTH, math.ceil(((right - left) * scale + 2 * side) / 4) * 4)
    dx = (width - (right - left) * scale) / 2 - left * scale
    dy = above + (HEIGHT - above - below - (bottom - top) * scale) / 2 - top * scale
    letters = [[_thin_out([(x * scale + dx, y * scale + dy) for x, y in contour], 1.2) for contour in letter] for letter in letters]
    top, bottom = top * scale + dy, bottom * scale + dy

    # Strong paint: walls in the metro are dark and grey.
    hue = rng.random()
    second = hue + rng.choice((0.08, 0.13, -0.1, 0.33, 0.5, -0.17))
    upper = _hsv(hue, rng.uniform(0.75, 1.0), 1.0)
    lower = _hsv(second, rng.uniform(0.7, 1.0), rng.uniform(0.85, 1.0))
    can = upper
    if rng.random() < 0.15:  # chrome, a classic of its own
        upper, lower = (240, 244, 248), _hsv(hue, 0.35, 0.75)
    dark = _hsv(hue + 0.5, rng.uniform(0.5, 0.9), rng.uniform(0.06, 0.2))
    block = _hsv(second + rng.choice((0.33, 0.5, 0.6)), rng.uniform(0.8, 1.0), rng.uniform(0.45, 0.8))
    glow = rng.choice(((255, 255, 255), _hsv(hue + 0.5, 0.35, 1.0), _hsv(second + 0.5, 0.8, 1.0)))
    pen = max(2.5, FONT_LOOK[font_name][0] * scale * 0.5)

    canvas = Canvas(width, HEIGHT)
    canvas.edge = glow

    def area() -> Mask:
        return Mask(width, HEIGHT)

    fills = [area().polygon(letter).merge() for letter in letters]
    outlines = []
    for letter, fill in zip(letters, fills):
        outline = area().add(fill)
        for contour in letter:
            outline.line(contour, pen, closed=True)
        outlines.append(outline.merge())
    whole = area()
    for outline in outlines:
        whole.add(outline)
    whole.merge()

    # Letters standing in space: their outline pulled aside.
    depth, side_way = rng.randint(6, 13), rng.choice((-1, 1)) * rng.uniform(0.5, 1.0)
    body = area()
    for step in range(depth + 1):
        body.add(whole, side_way * step, step * 0.8)
    body.merge()
    halo = area().add(body)
    for angle in range(12):
        halo.add(body, 4.5 * math.cos(angle * math.pi / 6), 4.5 * math.sin(angle * math.pi / 6))
    halo.merge()

    # Paint that ran down the wall, and what the can spat around.
    drips = area()
    for _ in range(rng.randint(2, 4 + len(text) // 3)):
        x = rng.uniform(side + 6, width - side - 6)
        rows = [index for index, row in enumerate(body.rows) if any(start < x < end for start, end in row)]
        if rows:
            start, radius = rows[-1] / SUBROWS - 3, rng.uniform(1.6, 3.2)
            end = min(HEIGHT - 6, start + rng.uniform(12, 46))
            drips.line([(x, start), (x, end)], radius).circle(x, end, radius * 1.45)
    spray = area()
    for _ in range(rng.randint(26, 46)):
        x, y = rng.uniform(5, width - 5), rng.uniform(5, HEIGHT - 5)
        spray.circle(x, y, 0.7 + 2.3 * rng.random() ** 3)
    for reach in (13, 10, 7):  # a soft edge of sprayed paint
        cloud = area()
        for angle in range(8):
            cloud.add(body, reach * math.cos(angle * math.pi / 4), reach * math.sin(angle * math.pi / 4))
        canvas.paint(cloud.merge(), glow, 0.09)
    canvas.paint(spray.merge(), upper, 0.85)
    canvas.paint(drips.merge(), block)
    canvas.paint(halo, glow)
    canvas.paint(body, block)

    shades = [_blend(upper, lower, min(1.0, max(0.0, (y - top) / max(1.0, bottom - top)))) for y in range(HEIGHT)]
    pattern = _pattern(rng, width, area())
    light = [_blend(color, (255, 255, 255), 0.38) for color in shades]
    for fill, outline in zip(fills, outlines):
        canvas.paint(outline, dark)
        canvas.paint(fill, shades)
        if pattern:
            canvas.paint(_common(fill, pattern), light, 0.8)
        # A shine along the edges turned to the light.
        canvas.paint(fill.minus(fill, -side_way * 2.6, 2.6), (255, 255, 255), 0.75)

    _ornament(canvas, area, rng, width, top, body, upper, dark, glow)
    return canvas.stages(), can


INK: Color = (17, 17, 21)


def draw_tag_stages(name: str) -> list[bytes]:
    """The nickname written with a black marker: letters of one line and a flourish."""
    text, spare = drawable(name)
    rng = _random("marker:" + name)
    # Letters with drips belong to a can.
    fonts = [font for font in FONTS if font != "RubikWetPaint" and all(char == " " or load_font(font).glyph(char) for char in text)]
    font_name = rng.choice(fonts or [spare])
    letters = _letters(text, font_name, rng)
    slant, stretch = rng.uniform(0.0, 0.38), rng.uniform(0.95, 1.3)
    letters = [[[(x - slant * y, y * stretch) for x, y in contour] for contour in letter] for letter in letters]
    points = [point for letter in letters for contour in letter for point in contour]
    left, right = min(x for x, _ in points), max(x for x, _ in points)
    top, bottom = min(y for _, y in points), max(y for _, y in points)
    side, above, below = 56, 46, 58
    scale = min((HEIGHT - above - below) / (bottom - top), (MAX_WIDTH - 2 * side) / (right - left))
    width = max(MIN_WIDTH, math.ceil(((right - left) * scale + 2 * side) / 4) * 4)
    dx = (width - (right - left) * scale) / 2 - left * scale
    dy = above + (HEIGHT - above - below - (bottom - top) * scale) / 2 - top * scale
    ink = Mask(width, HEIGHT)
    for letter in letters:
        ink.polygon([_thin_out([(x * scale + dx, y * scale + dy) for x, y in contour], 1.2) for contour in letter])
    x0, x1, y0, y1 = left * scale + dx, right * scale + dx, top * scale + dy, bottom * scale + dy
    pen = rng.uniform(3.4, 5.0)

    def stroke(points: Contour, closed: bool = False) -> None:
        ink.line(points, pen, closed)

    under = rng.choice(("line", "double", "arrow", "wave", "loop", "none"))
    y, tilt = min(HEIGHT - 20, y1 + 20), rng.uniform(-8, 6)
    line = [(x0 + (x1 - x0) * k / 16, y + tilt * (k / 8 - 1) + 4 * math.sin(k * 0.45)) for k in range(17)]
    if under in ("line", "double", "arrow"):
        stroke(line)
    if under == "double":
        stroke([(x + 14, y + 13) for x, y in line[3:14]])
    if under == "arrow":
        x, y = line[-1]
        stroke([(x - 20, y - 14), (x + 6, y), (x - 18, y + 14)])
    if under == "wave":
        stroke([(x0 + (x1 - x0) * k / 60, y + 7 * math.sin(k * 0.7)) for k in range(61)])
    if under == "loop":
        stroke([(x0 + (x1 - x0) * k / 60 - 12 * math.sin(k * 0.42), y - 2 + 8 * math.cos(k * 0.42)) for k in range(61)])
    over = rng.choice(("crown", "halo", "quotes", "dots", "star", "cross", "none"))
    x, y, size = rng.choice((0.15, 0.5, 0.85)) * (x1 - x0) + x0, max(20.0, y0 - 14), 15.0
    if over in ("crown", "star"):
        stroke([(x + size * px, y + size * py * 0.85) for px, py in (CROWN if over == "crown" else STAR)], True)
    elif over == "halo":
        stroke([(x + 26 * math.cos(k * math.pi / 12), y + 7 * math.sin(k * math.pi / 12)) for k in range(24)], True)
    elif over == "quotes":
        for at, way in ((x0 - 22, 1), (x1 + 22, -1)):
            for step in (0, 11 * way):
                stroke([(at + step, y0 - 4), (at + step - 4 * way, y0 + 15)])
    elif over == "dots":
        for step in range(3):
            stroke([(x1 + 16, y1 - 6 - 18 * step), (x1 + 17, y1 - 6 - 18 * step)])
    elif over == "cross":
        stroke([(x1 + 14, y0 + 2), (x1 + 34, y0 + 22)])
        stroke([(x1 + 34, y0 + 2), (x1 + 14, y0 + 22)])
    canvas = Canvas(width, HEIGHT)
    canvas.edge = INK
    canvas.paint(ink.merge(), INK)
    return canvas.stages(18.0)


def _common(a: Mask, b: Mask) -> Mask:
    """The part that two merged areas share."""
    result = Mask(a.width, a.height)
    for index, (row, other) in enumerate(zip(a.rows, b.rows)):
        starts = [start for start, _ in other]
        for start, end in row:
            for left, right in other[max(0, bisect_right(starts, start) - 1):]:
                if left >= end:
                    break
                if right > start:
                    result.rows[index].append((max(start, left), min(end, right)))
    return result


def _pattern(rng: random.Random, width: int, mask: Mask) -> Mask | None:
    kind = rng.choice(("none", "bubbles", "stripes", "fade", "blocks"))
    if kind == "bubbles":
        for _ in range(width // 9):
            mask.circle(rng.uniform(0, width), rng.uniform(40, HEIGHT - 40), rng.uniform(2, 9))
    elif kind == "stripes":
        step, thick = rng.uniform(15, 24), rng.uniform(4, 7)
        x = -float(HEIGHT)
        while x < width:
            mask.polygon([[(x, HEIGHT), (x + thick, HEIGHT), (x + thick + HEIGHT * 0.6, 0), (x + HEIGHT * 0.6, 0)]])
            x += step
    elif kind == "fade":
        for row in range(9):
            y = 50 + row * 13
            for column in range(width // 13 + 1):
                mask.circle(column * 13 + (row % 2) * 6.5, y, max(0.5, 5.2 - row * 0.55))
    elif kind == "blocks":
        for _ in range(width // 26):
            x, y, size = rng.uniform(0, width), rng.uniform(40, HEIGHT - 60), rng.uniform(10, 30)
            mask.polygon([[(x, y), (x + size, y - 5), (x + size, y + size * 0.6), (x, y + size * 0.6 + 5)]])
    else:
        return None
    return mask.merge()


def _ornament(canvas: Canvas, area, rng: random.Random, width: int, top: float, body: Mask,
              color: Color, dark: Color, glow: Color) -> None:
    kind = rng.choice(("crown", "star", "bolt", "line", "stars", "none"))
    if kind == "line":  # a stroke of the hand under the name
        y, tilt = HEIGHT - rng.uniform(20, 30), rng.uniform(-9, 9)
        points = [(24 + (width - 48) * k / 12, y + tilt * (k / 6 - 1) + 5 * math.sin(k * 0.8)) for k in range(13)]
        canvas.paint(area().line(points, 6.5).merge(), dark)
        canvas.paint(area().line(points, 4).merge(), color)
        return
    shape = {"crown": CROWN, "star": STAR, "stars": STAR, "bolt": BOLT}.get(kind)
    if shape is None:
        return
    for index in range(3 if kind == "stars" else 1):
        size = rng.uniform(8, 12) if kind == "stars" else rng.uniform(14, 18)
        x = rng.uniform(size + 12, width - size - 12) if kind == "stars" else rng.choice((0.12, 0.88)) * width
        # Just above the paint below it.
        rows = [i for i, row in enumerate(body.rows) if any(start - size < x < end + size for start, end in row)]
        y = max(size + 6, (rows[0] / SUBROWS if rows else top) - size * 0.55)
        turn = rng.uniform(-0.3, 0.3)
        points = [(x + size * (px * math.cos(turn) - py * math.sin(turn)), y + size * (px * math.sin(turn) + py * math.cos(turn)))
                  for px, py in shape]
        canvas.paint(area().polygon([points]).line(points, 5, closed=True).merge(), glow)
        canvas.paint(area().polygon([points]).line(points, 2.6, closed=True).merge(), dark)
        canvas.paint(area().polygon([points]).merge(), color)


def picture_size(png: bytes) -> tuple[int, int]:
    return struct.unpack_from(">II", png, 16)


def file_name(name: str) -> str:
    digest = hashlib.sha256(unicodedata.normalize("NFC", name).encode("utf-8")).hexdigest()
    return f"{STYLE_VERSION}-{digest[:24]}.png"
