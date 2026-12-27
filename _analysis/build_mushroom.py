"""Draws the textures of the mushroom and of the pack basket (static/mushroom).

    python _analysis/build_mushroom.py

Their shapes are in ghost_mushroom.lua. Each has a color, a normal map and a
picture of occlusion, roughness and metalness. Across is the way around the
model, the rows are bands: cap, pores and stem, or weave, rim and strap.
"""
import math
import multiprocessing
import random
import struct
import zlib
from pathlib import Path

TARGET = Path(__file__).resolve().parents[1] / "src/bis_telemetry/static/mushroom"
SIZE = 1024
# The same numbers are in ghost_mushroom.lua.
CAP, PORES, STEM = (0, 470), (490, 640), (660, 1024)
WEAVE, RIM, STRAP = (0, 800), (816, 900), (916, 1024)


def srgb(value):
    value = min(1.0, max(0.0, value))
    return round(255 * (12.92 * value if value <= 0.0031308 else 1.055 * value ** (1 / 2.4) - 0.055))


ENCODED = [srgb(i / 1023) for i in range(1024)]


def encoded(value):
    """The game reads every picture as sRGB, so plain numbers are encoded for it."""
    return ENCODED[min(1023, max(0, int(value * 1023 + 0.5)))]


def png(pixels):
    wide, tall = len(pixels[0]) // 3, len(pixels)
    raw = b"".join(b"\0" + bytes(row) for row in pixels)

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", wide, tall, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))


def noise(seed, across, down):
    """Smooth noise from 0 to 1 that continues over the left and right edge."""
    rng = random.Random(seed)
    grid = [[rng.random() for _ in range(across)] for _ in range(down + 2)]
    columns = []
    for x in range(SIZE):
        place = x * across / SIZE
        left = int(place)
        part = place - left
        columns.append((left, (left + 1) % across, part * part * (3 - 2 * part)))
    rows = []
    for y in range(SIZE):
        place = y * down / SIZE
        top = int(place)
        part = place - top
        part = part * part * (3 - 2 * part)
        upper = [a + (b - a) * part for a, b in zip(grid[top], grid[top + 1])]
        rows.append([upper[a] + (upper[b] - upper[a]) * f for a, b, f in columns])
    return rows


def mix(a, b, amount):
    amount = min(1.0, max(0.0, amount))
    return tuple(p + (q - p) * amount for p, q in zip(a, b))


def save(name, color, height, rough, occlusion, strength):
    """``height`` is in pixels, so its slope is the slope of the surface."""
    colors, normals, orm = [], [], []
    for y in range(SIZE):
        above, here, below = height[max(0, y - 1)], height[y], height[min(SIZE - 1, y + 1)]
        color_row, normal_row, orm_row = [], [], []
        for x in range(SIZE):
            color_row += [min(255, max(0, round(value))) for value in color[y][x]]
            dx = (here[(x + 1) % SIZE] - here[x - 1]) * strength / 2
            dy = (below[x] - above[x]) * strength / 2
            length = math.sqrt(dx * dx + dy * dy + 1)
            normal_row += (encoded(0.5 - dx / length / 2), encoded(0.5 - dy / length / 2), encoded(0.5 + 0.5 / length))
            orm_row += (encoded(occlusion[y][x]), encoded(rough[y][x]), 0)
        colors.append(color_row)
        normals.append(normal_row)
        orm.append(orm_row)
    # Roughness is smooth enough for half the size.
    orm = [[(a[i] + a[i + 3] + b[i] + b[i + 3]) // 4 for x in range(0, SIZE, 2) for i in range(3 * x, 3 * x + 3)]
           for a, b in zip(orm[::2], orm[1::2])]
    for suffix, pixels in (("", colors), ("_normal", normals), ("_orm", orm)):
        (TARGET / f"{name}{suffix}.png").write_bytes(png(pixels))


def layers():
    return ([[None] * SIZE for _ in range(SIZE)], *([[0.0] * SIZE for _ in range(SIZE)] for _ in range(3)))


def cells(seed, count, top, bottom):
    """Distance to the nearest of many random points: the mouths of the tubes."""
    rng = random.Random(seed)
    across = int(math.sqrt(count * SIZE / (bottom - top)))
    side = SIZE / across
    down = int((bottom - top) / side) + 1
    points = {(i, j): ((i + rng.uniform(0.15, 0.85)) * side, top + (j + rng.uniform(0.15, 0.85)) * side)
              for i in range(across) for j in range(-1, down + 2)}

    def distance(x, y):
        i, j = int(x / side), int((y - top) / side)
        best = 1e9
        for di in (-1, 0, 1):
            for dj in (-1, 0, 1):
                point = points.get(((i + di) % across, j + dj))
                if point:
                    dx = abs(point[0] - x)
                    dx = min(dx, SIZE - dx)
                    best = min(best, dx * dx + (point[1] - y) ** 2)
        return math.sqrt(best) / side
    return distance


def mushroom():
    color, height, rough, occlusion = layers()
    large, middle, fine = noise(1, 7, 9), noise(2, 24, 26), noise(3, 150, 150)
    streaks, threads = noise(4, 190, 14), noise(5, 90, 10)
    scale = cells(6, 900, STEM[0] - 20, STEM[1] + 20)
    pore = cells(7, 5200, PORES[0] - 20, PORES[1] + 20)
    for y in range(SIZE):
        for x in range(SIZE):
            a, b, c = large[y][x], middle[y][x], fine[y][x]
            if y < (CAP[1] + PORES[0]) / 2:  # the skin of the cap, from its top to its edge
                down = y / CAP[1]
                paint = mix((188, 24, 16), (140, 11, 10), a * 0.9 + b * 0.35)
                paint = mix(paint, (206, 52, 24), max(0, (down - 0.72) / 0.28) * 0.65)
                paint = mix(paint, (96, 8, 8), max(0, streaks[y][x] - 0.55) * 0.55 * min(1, down * 3))
                color[y][x] = mix(paint, (40, 4, 4), (0.5 - c) * 0.16)
                height[y][x] = b * 5 + c * 0.55 + streaks[y][x] * 0.7 * min(1, down * 3)
                rough[y][x], occlusion[y][x] = 0.27 + 0.16 * b + 0.08 * c, 1.0
            elif y < (PORES[1] + STEM[0]) / 2:  # pores: tiny holes in a cream sponge
                hole = min(1.0, pore(x, y) / 0.62)
                paint = mix((126, 104, 52), (238, 226, 178), hole * 1.15)
                color[y][x] = mix(paint, (214, 188, 112), a * 0.45)
                height[y][x] = hole * 3.2
                rough[y][x], occlusion[y][x] = 0.82, 0.62 + 0.38 * hole
            else:  # the stem: white, with fibers along it and soil at the foot
                down = (y - STEM[0]) / (STEM[1] - STEM[0])
                fiber = threads[y][x] * 0.6 + streaks[y][x] * 0.4
                paint = mix((246, 243, 234), (214, 205, 186), fiber * 0.7 + (b - 0.5) * 0.4)
                fleck = max(0.0, 1 - scale(x, y) / (0.1 + 0.22 * a)) * min(1, 3 * b)
                paint = mix(paint, (170, 146, 112), fleck * 0.75)
                soil = max(0.0, (down - 0.8) / 0.2) * (0.45 + 0.8 * b)
                color[y][x] = mix(paint, (92, 70, 48), soil * (0.55 + 0.6 * c))
                height[y][x] = fiber * 2.6 + fleck * 2.5 + c * 0.4
                rough[y][x], occlusion[y][x] = 0.66 + 0.2 * fiber, 1.0 - 0.25 * soil
    save("mushroom", color, height, rough, occlusion, 0.8)


def basket():
    color, height, rough, occlusion = layers()
    fine, long, spots = noise(11, 160, 220), noise(12, 40, 340), noise(13, 9, 12)
    upright = noise(14, 340, 20)
    stakes, rows = 16, 32
    rng = random.Random(15)
    withes = [rng.random() for _ in range(rows + 1)]
    stake_shades = [rng.random() for _ in range(stakes)]
    wide, tall = SIZE / stakes, (WEAVE[1] - WEAVE[0]) / rows
    for y in range(SIZE):
        for x in range(SIZE):
            c = fine[y][x]
            if y < (WEAVE[1] + RIM[0]) / 2:
                row, cell = min(rows, int(y / tall)), int(x / wide)
                # A withe goes over one stake and under the next one.
                wave = math.cos(math.pi * (x / wide - 0.5)) * (1 if row % 2 else -1)
                across = (y / tall - row - 0.5) * 2
                bulge = math.sqrt(max(0.0, 1 - across * across * 0.97))
                withe = 5.5 * wave + 9 * bulge
                aside = (x / wide - cell - 0.5) / 0.19
                stake = 7.5 * math.sqrt(1 - aside * aside) if abs(aside) < 1 else -20
                if stake > withe:
                    shade = stake_shades[cell] * 0.5 + upright[y][x] * 0.5
                    paint, level, depth = mix((150, 104, 54), (104, 68, 34), shade), stake, 1 - 0.35 * abs(aside)
                else:
                    shade = withes[row] * 0.55 + long[y][x] * 0.45
                    paint = mix((206, 162, 96), (146, 98, 48), shade)
                    level, depth = withe, min(1.0, 0.35 + 0.65 * bulge) * (0.8 + 0.2 * wave)
                paint = mix(paint, (96, 66, 38), max(0, spots[y][x] - 0.6) * 0.7)
                color[y][x] = mix((44, 27, 14), paint, 0.25 + 0.75 * depth)
                height[y][x] = level + c * 0.6
                rough[y][x], occlusion[y][x] = 0.58 + 0.2 * c, 0.35 + 0.65 * depth
            elif y < (RIM[1] + STRAP[0]) / 2:  # a braid along the edge
                place = ((x / SIZE * 48 + (y - RIM[0]) / (RIM[1] - RIM[0]) * 2.2) % 1 - 0.5) * 2
                bulge = math.sqrt(max(0.0, 1 - place * place * 0.96))
                paint = mix((198, 150, 84), (134, 88, 42), long[y][x] * 0.5 + spots[y][x] * 0.5)
                color[y][x] = mix((52, 32, 16), paint, bulge * 1.1)
                height[y][x] = bulge * 8 + c * 0.6
                rough[y][x], occlusion[y][x] = 0.55 + 0.15 * c, 0.45 + 0.55 * bulge
            else:  # leather, sewn along both edges
                down = (y - STRAP[0]) / (STRAP[1] - STRAP[0])
                edge = min(down, 1 - down)
                paint = mix((104, 60, 32), (70, 38, 20), spots[y][x] * 0.6 + c * 0.5)
                level = 3 * min(1, edge / 0.08) + c * 1.4
                if 0.12 < edge < 0.17 and x % 16 < 11:
                    paint, level = (206, 188, 150), level + 2
                color[y][x] = paint
                height[y][x], rough[y][x], occlusion[y][x] = level, 0.5 + 0.25 * c, 1.0
    save("basket", color, height, rough, occlusion, 0.55)


if __name__ == "__main__":
    TARGET.mkdir(parents=True, exist_ok=True)
    workers = [multiprocessing.Process(target=draw) for draw in (mushroom, basket)]
    for worker in workers:
        worker.start()
    for worker in workers:
        worker.join()
