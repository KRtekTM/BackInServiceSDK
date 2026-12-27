"""Draws the boxes with fireworks and mixes the sounds of the show (static/fireworks).

    python _analysis/build_fireworks.py [pictures] [sound1] [sound2] [sound3]

Needs Pillow for the pictures and nothing for the sound. The models are in
ghost_fireworks_set.lua, the show in ghost_fireworks_show.lua.
"""
import array
import math
import random
import re
import sys
import wave
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TARGET = ROOT / "src/bis_telemetry/static/fireworks"
SHOW = ROOT / "ue4ss/BisGhost/Scripts/ghost_fireworks_show.lua"
FONTS = Path("C:/Windows/Fonts")
SIZE = 2048

# ---------------------------------------------------------------- sound

RATE = 24000
COUNTDOWN_S = 3.0      # beeps of the firing device before the first shot
LENGTH_S = 20.5        # the game finds the sounds by their length, each course has 0.1 s more
SOUND_M_S = 343.0


def show_lines(course):
    text = SHOW.read_text(encoding="utf-8").split("    -- Course ")[course]
    for line in re.findall(r"^\s*\{(kind = .*)\},$", text, re.M):
        shot = {}
        for name, text, number in re.findall(r'(\w+) = (?:"(\w+)"|(-?[\d.]+))', line):
            shot[name] = text or float(number)
        yield shot


def rise_s(high):
    """The same is in ghost_fireworks.lua."""
    return 0.55 + high / 110


class Mix:
    def __init__(self, course):
        self.samples = [0.0] * round((LENGTH_S + 0.1 * (course - 1)) * RATE)
        self.rng = random.Random(1974)

    def add(self, at, sound, loud):
        first = int(at * RATE)
        for i, value in enumerate(sound[:max(0, len(self.samples) - first)]):
            self.samples[first + i] += value * loud

    def noise(self, seconds, cut, fall, attack=0.001):
        """Noise without anything above ``cut`` Hz that dies away in ``fall`` s."""
        part, a, b, out = 1 - math.exp(-2 * math.pi * cut / RATE), 0.0, 0.0, []
        for i in range(int(seconds * RATE)):
            a += part * (self.rng.uniform(-1, 1) - a)
            b += part * (a - b)
            t = i / RATE
            out.append(b * min(1, t / attack) * math.exp(-t / fall))
        top = max(map(abs, out)) or 1
        return [value / top for value in out]

    def boom(self, low, fall, seconds):
        out, phase = [], 0.0
        for i in range(int(seconds * RATE)):
            t = i / RATE
            phase += 2 * math.pi * low * (1 + 1.6 * math.exp(-t / 0.03)) / RATE
            out.append(math.sin(phase) * min(1, t / 0.002) * math.exp(-t / fall))
        return out

    def bang(self, at, loud, size):
        """A burst with its echoes from the hall and from the trees."""
        crack = self.noise(0.25, 7000, 0.022 + 0.012 * size)
        body = self.noise(1.6, 420 - 160 * size, 0.16 + 0.20 * size, 0.003)
        deep = self.boom(62 - 24 * size, 0.18 + 0.16 * size, 1.2)
        self.add(at, crack, loud * 0.75)
        self.add(at, body, loud)
        self.add(at, deep, loud * 0.9)
        for late, part in ((0.21, 0.30), (0.47, 0.22), (0.83, 0.15), (1.31, 0.09)):
            late *= self.rng.uniform(0.9, 1.1)
            self.add(at + late, self.noise(1.2, 300, 0.30, 0.02), loud * part)

    def shot(self, at, loud):
        self.add(at, self.boom(85, 0.07, 0.4), loud)
        self.add(at, self.noise(0.4, 900, 0.06), loud * 0.8)

    def rising(self, at, seconds, loud, whistle):
        hiss = self.noise(seconds, 2600, 10, 0.05)
        phase, out = 0.0, []
        for i, value in enumerate(hiss):
            part = i / len(hiss)
            phase += 2 * math.pi * (2500 - 1100 * part + 40 * math.sin(i / RATE * 55)) / RATE
            out.append((value * 0.35 + (0.5 * math.sin(phase) if whistle else 0)) * (1 - part) ** 0.8 * min(1, part * 12))
        self.add(at, out, loud)

    def crackle(self, at, seconds, count, loud):
        for _ in range(count):
            late = seconds * self.rng.random() ** 0.8
            self.add(at + late, self.noise(0.03, 9000, 0.004), loud * self.rng.uniform(0.3, 1))

    def beep(self, at, tone, seconds, loud):
        count = int(seconds * RATE)
        self.add(at, [math.sin(2 * math.pi * tone * i / RATE) * min(1, i / 200, (count - i) / 200) for i in range(count)], loud)


def sound(course):
    mix = Mix(course)
    for second in range(3):
        mix.beep(second, 1900, 0.12, 0.05)
    mix.beep(COUNTDOWN_S - 0.02, 2500, 0.4, 0.05)
    for index, shot in enumerate(show_lines(course)):
        kind, high = shot["kind"], shot["high"]
        away = math.hypot(high, shot["aside"], shot["ahead"])
        burst = COUNTDOWN_S + shot["at"]
        heard = burst + away / SOUND_M_S
        loud = 0.9 / (1 + away / 90)
        if kind == "bangers":
            for number in range(14):   # the same times are in ghost_fireworks.lua
                mix.bang(burst + number * 0.085 + 0.02 * math.sin(number * 7), 0.42, 0.0)
            continue
        if high > 0:
            leaves = burst - rise_s(high)
            mix.shot(leaves, 0.34)
            mix.rising(leaves + 0.03, rise_s(high) * 0.9, 0.10, index % 3 == 0)
        else:
            mix.shot(burst, 0.7)
            mix.crackle(burst + 0.1, 0.8, 50, 0.10)
            continue
        size = {"salute": 0.35, "willow": 1.0, "palm": 0.85, "chrysanthemum": 0.8}.get(kind, min(1, shot["size"] / 26))
        mix.bang(heard, loud * (1.25 if kind == "salute" else 0.75 + 0.35 * size), size)
        if kind == "crackle":
            mix.crackle(heard + 0.9, 1.4, 190, 0.26)
        elif kind == "willow":
            mix.crackle(heard + 1.1, 2.2, 260, 0.10)
        elif kind == "palm":
            mix.crackle(heard + 0.7, 1.0, 70, 0.10)
    ends = len(mix.samples)
    fade = RATE // 2
    values = array.array("h", (int(29000 * math.tanh(1.25 * value) * min(1, (ends - i) / fade)) for i, value in enumerate(mix.samples)))
    with wave.open(str(TARGET / f"show{course}.wav"), "wb") as out:
        out.setnchannels(1)
        out.setsampwidth(2)
        out.setframerate(RATE)
        out.writeframes(values.tobytes())
    print("course", course, max(map(abs, mix.samples)))


# ---------------------------------------------------------------- pictures

def puffs(Image, rng):
    """Four torn clouds of smoke: noise in noise that gets thinner to the edge."""
    size, cells = 256, 64
    grid = [[rng.random() for _ in range(cells)] for _ in range(cells)]

    def noise(x, y):
        i, j = math.floor(x), math.floor(y)
        u, v = x - i, y - j
        u, v = u * u * (3 - 2 * u), v * v * (3 - 2 * v)
        top, low = grid[j % cells], grid[(j + 1) % cells]
        i, k = i % cells, (i + 1) % cells
        return (top[i] * (1 - u) + top[k] * u) * (1 - v) + (low[i] * (1 - u) + low[k] * u) * v

    def cloudy(x, y, octaves):
        value, part, total = 0.0, 1.0, 0.0
        for _ in range(octaves):
            value, total = value + part * noise(x, y), total + part
            x, y, part = x * 2.03 + 5.2, y * 2.03 + 1.3, part * 0.52
        return value / total

    out = Image.new("RGBA", (size * 2, size * 2))
    dots = out.load()
    for number in range(4):
        shift = number * 13.7
        for py in range(size):
            for px in range(size):
                x, y = px / size * 2 - 1, py / size * 2 - 1
                r = math.hypot(x, y)
                if r >= 1:
                    dots[number % 2 * size + px, number // 2 * size + py] = (225, 225, 225, 0)
                    continue
                bend = cloudy(x * 1.7 + shift, y * 1.7 + 3, 3) - 0.5
                thick = cloudy(x * 2.2 + shift + 2.4 * bend, y * 2.2 + 9 + 2.4 * bend, 5)
                much = max(0.0, min(1.0, (thick - 0.19 - 0.42 * r ** 1.6) * 2.1))
                much = much * much * (3 - 2 * much) * (1 - r ** 3)
                tone = int(max(150, min(255, 205 + 150 * (thick - 0.5) - 26 * y)))
                dots[number % 2 * size + px, number // 2 * size + py] = (tone, tone, tone, int(235 * much))
    out.save(TARGET / "smoke.png", optimize=True)


def sparks(Image, ImageDraw, ImageFilter, ImageChops, rng):
    """Pieces of a trail full of burning grains, a star, a crack and a soft glow."""
    alpha = Image.new("L", (1024, 512), 0)
    for row in range(8):
        # Four times larger and smoothed: the grains are small.
        piece = Image.new("L", (1024, 256), 0)
        draw = ImageDraw.Draw(piece)
        for _ in range(120):
            x, y = rng.uniform(0, 1024), 128 + max(-104, min(104, rng.gauss(0, 30)))
            r = rng.uniform(3, 7.5) * (1 - abs(y - 128) / 190)
            long = r * rng.uniform(1, 2.6)
            draw.ellipse((x - long, y - r, x + long, y + r), fill=rng.randint(110, 255))
        halo = piece.filter(ImageFilter.GaussianBlur(20)).point(lambda v: min(255, v * 2 // 2))
        line = Image.new("L", (1024, 256), 0)
        ImageDraw.Draw(line).rectangle((0, 116, 1024, 140), fill=200)
        piece = ImageChops.lighter(ImageChops.lighter(piece.filter(ImageFilter.GaussianBlur(2.5)), halo), line.filter(ImageFilter.GaussianBlur(11)))
        alpha.paste(piece.resize((512, 64), Image.LANCZOS), (0, row * 64))
    dots = alpha.load()
    for y in range(256):
        for x in range(256):
            r = math.hypot(x - 127.5, y - 127.5) / 127.5
            if r < 1:
                star = math.exp(-(r / 0.20) ** 2) + 0.24 * math.exp(-r / 0.24) * (1 - r)
                dots[512 + x, y] = int(255 * min(1, star))
                dots[512 + x, 256 + y] = int(255 * (0.62 * math.exp(-(r / 0.13) ** 2) + 0.38 * (1 - r) ** 3) * (1 - r ** 4))
    crack = Image.new("L", (1024, 1024), 0)
    draw = ImageDraw.Draw(crack)
    for _ in range(26):
        angle, reach = rng.uniform(0, 2 * math.pi), rng.uniform(160, 490)
        for step in range(40):
            p = step / 39
            x, y, r = 512 + math.cos(angle) * reach * p, 512 + math.sin(angle) * reach * p, 9 * (1 - p) + 2
            draw.ellipse((x - r, y - r, x + r, y + r), fill=int(255 * (1 - 0.6 * p)))
        draw.ellipse((x - 9, y - 9, x + 9, y + 9), fill=220)
    draw.ellipse((452, 452, 572, 572), fill=255)
    crack = ImageChops.lighter(crack.filter(ImageFilter.GaussianBlur(4)), crack.filter(ImageFilter.GaussianBlur(26)))
    alpha.paste(crack.resize((256, 256), Image.LANCZOS), (768, 0))
    white = Image.new("L", alpha.size, 255)
    Image.merge("RGBA", (white, white, white, alpha)).save(TARGET / "sparks.png", optimize=True)


def pictures():
    from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont
    rng = random.Random(7)

    def font(name, size):
        return ImageFont.truetype(str(FONTS / name), size)

    color = Image.new("RGB", (SIZE, SIZE), (90, 80, 70))
    high = Image.new("L", (SIZE, SIZE), 128)          # heights for the normal map
    orm = Image.new("RGB", (SIZE, SIZE), (255, 190, 0))  # occlusion, roughness, metal

    def part(box, picture, heights=None, rough=190, metal=0, occlusion=None):
        color.paste(picture, box[:2])
        wide, tall = box[2] - box[0], box[3] - box[1]
        if heights:
            high.paste(heights, box[:2])
        orm.paste(Image.merge("RGB", (occlusion or Image.new("L", (wide, tall), 255), Image.new("L", (wide, tall), rough),
                                      Image.new("L", (wide, tall), metal))), box[:2])

    def speckle(wide, tall, much, blur=0.6):
        grain = Image.effect_noise((wide, tall), much * 2.2)
        return grain.filter(ImageFilter.GaussianBlur(blur))

    def dirt(picture, much=0.10):
        """Uneven light and wear, so that nothing looks like a plain color."""
        wide, tall = picture.size
        big = Image.effect_noise((max(2, wide // 48), max(2, tall // 48)), 90).resize((wide, tall), Image.BICUBIC)
        fine = speckle(wide, tall, 14)
        shade = Image.blend(big, fine, 0.45).point(lambda v: int(255 - (255 - v) * 2 * much))
        return ImageChops.multiply(picture, Image.merge("RGB", (shade,) * 3))

    def gradient(wide, tall, top, bottom):
        line = Image.new("RGB", (1, tall))
        for y in range(tall):
            p = y / (tall - 1)
            line.putpixel((0, y), tuple(int(a + (b - a) * p) for a, b in zip(top, bottom)))
        return line.resize((wide, tall))

    def star_burst(draw, x, y, radius, ink, count=26):
        for index in range(count):
            angle = 2 * math.pi * index / count + rng.uniform(-0.05, 0.05)
            reach = radius * rng.uniform(0.75, 1)
            for step in range(9):
                p = 0.25 + 0.75 * step / 8
                r = 1 + 3.4 * p * radius / 150
                px, py = x + math.cos(angle) * reach * p, y + math.sin(angle) * reach * p + 14 * p * p * radius / 150
                draw.ellipse((px - r, py - r, px + r, py + r), fill=tuple(int(c * (0.45 + 0.55 * p)) for c in ink))

    def centered(draw, x, y, text, face, ink, edge=None, width=0):
        draw.text((x, y), text, font=face, fill=ink, anchor="mm", stroke_width=width, stroke_fill=edge)

    def wrap(box, name, line, top, bottom, ink, bursts):
        """The printed paper around a box: two big and two narrow sides."""
        wide, tall = box[2] - box[0], box[3] - box[1]
        picture = gradient(wide, tall, top, bottom)
        draw = ImageDraw.Draw(picture)
        side = wide // 4
        for face in range(4):
            x = side * face + side // 2
            for burst in range(3):
                star_burst(draw, x + rng.randint(-90, 90), rng.randint(60, tall - 170), rng.randint(60, 120), bursts[(face + burst) % len(bursts)])
            if face % 2 == 0:
                words = name.split("|")
                for row, word in enumerate(words):
                    size = 78
                    while draw.textlength(word, font=font("impact.ttf", size)) > side - 26:
                        size -= 2
                    centered(draw, x, tall * 0.33 + (row - (len(words) - 1) / 2) * 82, word, font("impact.ttf", size), ink, (20, 10, 10), 5)
                size = 21
                while draw.textlength(line, font=font("arialbd.ttf", size)) > side - 30:
                    size -= 1
                centered(draw, x, tall * 0.62, line, font("arialbd.ttf", size), (255, 255, 255), (0, 0, 0), 2)
                draw.rectangle((side * face, tall - 92, side * (face + 1), tall), fill=(18, 18, 20))
                centered(draw, x, tall - 60, "KATEGORIE F2", font("arialbd.ttf", 22), (255, 205, 0))
                centered(draw, x, tall - 30, "ODPALUJTE Z DÁLKY", font("arialbd.ttf", 17), (240, 240, 240))
            else:
                draw.rectangle((side * face + 22, tall * 0.42, side * (face + 1) - 22, tall - 26), fill=(238, 234, 222))
                draw.polygon([(x, tall * 0.46), (x - 46, tall * 0.62), (x + 46, tall * 0.62)], fill=(255, 205, 0), outline=(20, 20, 20), width=5)
                centered(draw, x, tall * 0.575, "!", font("arialbd.ttf", 54), (20, 20, 20))
                for row in range(7):
                    y = tall * 0.66 + row * 15
                    for start in range(side * face + 34, side * (face + 1) - 40, 40):
                        draw.line((start, y, start + rng.randint(18, 36), y), fill=(70, 70, 72), width=4)
                for bar in range(26):
                    if rng.random() < 0.62:
                        draw.rectangle((side * face + 40 + bar * 6, tall - 66, side * face + 40 + bar * 6 + rng.randint(1, 4), tall - 36), fill=(20, 20, 20))
        heights = Image.new("L", (wide, tall), 128)
        edges = ImageDraw.Draw(heights)
        for face in range(5):
            edges.line((side * face, 0, side * face, tall), fill=90, width=5)
        heights = ImageChops.add(heights, speckle(wide, tall, 5, 1.4), 1, -128)
        part(box, dirt(picture, 0.13), heights, rough=118)

    wrap((0, 0, 1024, 512), "ZLATÁ|VÝHYBKA", "25 RAN · 30 mm · vějíř", (120, 8, 14), (235, 98, 18), (255, 214, 64), [(255, 220, 90), (255, 120, 60), (255, 245, 210)])
    wrap((1024, 0, 2048, 512), "NOČNÍ|TAH", "36 RAN · 25 mm · praskavé", (8, 12, 52), (58, 22, 120), (150, 230, 255), [(120, 210, 255), (230, 120, 255), (255, 240, 160)])
    wrap((0, 512, 1024, 1024), "ZELENÁ|VOLNO", "16 RAN · 50 mm · prstence", (4, 44, 26), (20, 130, 60), (240, 255, 170), [(150, 255, 120), (255, 240, 120), (190, 255, 230)])
    wrap((1024, 512, 2048, 1024), "POSLEDNÍ|VLAK", "49 RAN · 20 mm · finále", (24, 24, 28), (150, 14, 20), (255, 255, 255), [(255, 90, 70), (255, 220, 140), (255, 255, 255)])

    # Tubes from above, closed with paper: 5 by 5.
    top = Image.new("RGB", (512, 512), (120, 92, 62))
    heights, shade = Image.new("L", (512, 512), 70), Image.new("L", (512, 512), 120)
    draw, tube, dark = ImageDraw.Draw(top), ImageDraw.Draw(heights), ImageDraw.Draw(shade)
    for row in range(5):
        for column in range(5):
            x, y = 51 + column * 102.5, 51 + row * 102.5
            draw.ellipse((x - 49, y - 49, x + 49, y + 49), fill=(164, 130, 92))
            draw.ellipse((x - 41, y - 41, x + 41, y + 41), fill=(188, 36, 30) if (row + column) % 2 else (214, 170, 40))
            draw.ellipse((x - 41, y - 41, x + 41, y + 41), outline=(70, 46, 30), width=4)
            draw.line((x - 30, y, x + 30, y + 3), fill=(120, 24, 20) if (row + column) % 2 else (150, 112, 24), width=3)
            tube.ellipse((x - 49, y - 49, x + 49, y + 49), fill=190)
            tube.ellipse((x - 41, y - 41, x + 41, y + 41), fill=140)
            dark.ellipse((x - 49, y - 49, x + 49, y + 49), fill=255)
            dark.ellipse((x - 41, y - 41, x + 41, y + 41), fill=215)
    part((0, 1024, 512, 1536), dirt(top, 0.16), heights.filter(ImageFilter.GaussianBlur(1.5)), 205, 0, shade.filter(ImageFilter.GaussianBlur(5)))

    # Boards along the picture.
    wood, grain = Image.new("RGB", (512, 512)), Image.new("L", (512, 512), 128)
    draw, bumps = ImageDraw.Draw(wood), ImageDraw.Draw(grain)
    for y in range(512):
        board = y // 128
        tone = 1 + 0.10 * math.sin(board * 2.3) + 0.09 * math.sin(y * 0.33 + 2 * math.sin(y * 0.043)) + rng.uniform(-0.05, 0.05)
        draw.line((0, y, 512, y), fill=tuple(min(255, int(c * tone)) for c in (176, 136, 88)))
        bumps.line((0, y, 512, y), fill=int(128 + 40 * (tone - 1) * 5) if y % 128 > 3 else 20)
        if y % 128 < 4:
            draw.line((0, y, 512, y), fill=(52, 38, 24))
    for _ in range(9):
        x, y, r = rng.randint(20, 490), rng.randint(20, 490), rng.randint(5, 11)
        draw.ellipse((x - 2 * r, y - r, x + 2 * r, y + r), fill=(112, 76, 44))
    for board in range(4):
        for x in (22, 490):
            for y in (board * 128 + 34, board * 128 + 98):
                draw.ellipse((x - 5, y - 5, x + 5, y + 5), fill=(74, 74, 78))
                bumps.ellipse((x - 5, y - 5, x + 5, y + 5), fill=60)
    wood = wood.transform((512, 512), Image.MESH, [((0, y, 512, y + 32), (0, y + rng.randint(-2, 2), 0, y + 32, 512, y + 32 + rng.randint(-2, 2), 512, y)) for y in range(0, 512, 32)])
    part((512, 1024, 1024, 1536), dirt(wood, 0.16), grain.filter(ImageFilter.GaussianBlur(0.8)), 215)

    # The panel of the firing device.
    wide, tall = 768, 512
    panel, relief = Image.new("RGB", (wide, tall), (46, 48, 52)), Image.new("L", (wide, tall), 128)
    draw, bumps = ImageDraw.Draw(panel), ImageDraw.Draw(relief)
    draw.rounded_rectangle((8, 8, wide - 8, tall - 8), 14, outline=(150, 152, 156), width=3)
    for x in (24, wide - 24):
        for y in (24, tall - 24):
            draw.ellipse((x - 9, y - 9, x + 9, y + 9), fill=(170, 172, 176), outline=(60, 60, 60))
            draw.line((x - 6, y - 5, x + 6, y + 5), fill=(50, 50, 52), width=3)
    centered(draw, 210, 40, "PYROCONTROL 12", font("bahnschrift.ttf", 34), (238, 238, 238))
    centered(draw, 208, 72, "časovaný odpal · 12 okruhů", font("bahnschrift.ttf", 19), (255, 196, 0))
    for index in range(12):
        x, y = 62 + index % 6 * 62, 128 + index // 6 * 104
        centered(draw, x, y - 26, str(index + 1), font("bahnschrift.ttf", 18), (230, 230, 230))
        draw.ellipse((x - 9, y - 9, x + 9, y + 9), fill=(18, 60, 26), outline=(170, 170, 172), width=2)
        draw.rounded_rectangle((x - 13, y + 16, x + 13, y + 54), 5, fill=(16, 16, 18), outline=(120, 120, 124), width=2)
        draw.rounded_rectangle((x - 8, y + 20, x + 8, y + 36), 4, fill=(196, 196, 200))
        bumps.rounded_rectangle((x - 13, y + 16, x + 13, y + 54), 5, fill=90)
        bumps.rounded_rectangle((x - 8, y + 20, x + 8, y + 36), 4, fill=230)
    draw.rounded_rectangle((430, 60, 734, 214), 8, fill=(6, 7, 8), outline=(140, 142, 146), width=4)
    bumps.rounded_rectangle((430, 60, 734, 214), 8, fill=70)
    centered(draw, 582, 40, "ČAS", font("bahnschrift.ttf", 22), (238, 238, 238))
    centered(draw, 590, 250, "ODPAL", font("impact.ttf", 40), (255, 60, 40))
    for step in range(24):   # yellow and black around the button
        draw.pieslice((482, 278, 698, 494), step * 15, step * 15 + 15, fill=(255, 200, 0) if step % 2 else (18, 18, 18))
    draw.ellipse((506, 302, 674, 470), fill=(60, 62, 66))
    centered(draw, 86, 346, "KLÍČ", font("bahnschrift.ttf", 20), (238, 238, 238))
    draw.ellipse((44, 362, 128, 446), fill=(150, 152, 156), outline=(40, 40, 42), width=3)
    centered(draw, 40, 470, "0", font("bahnschrift.ttf", 20), (238, 238, 238))
    centered(draw, 132, 470, "I", font("bahnschrift.ttf", 20), (238, 238, 238))
    for index, word in enumerate(("NAPÁJENÍ", "OKRUHY", "PŘIPRAVENO")):
        y = 356 + index * 44
        draw.ellipse((196, y - 10, 216, y + 10), fill=(20, 50, 26), outline=(170, 170, 172), width=2)
        draw.text((230, y), word, font=font("bahnschrift.ttf", 20), fill=(230, 230, 230), anchor="lm")
    part((1024, 1024, 1792, 1536), dirt(panel, 0.08), relief.filter(ImageFilter.GaussianBlur(1)), 130)

    # Inside of the lid.
    lid = Image.new("RGB", (768, 512), (30, 31, 33))
    draw = ImageDraw.Draw(lid)
    draw.rectangle((64, 50, 704, 462), fill=(244, 240, 226))
    draw.rectangle((64, 50, 704, 122), fill=(200, 24, 24))
    centered(draw, 384, 87, "POZOR – OHŇOSTROJ", font("arialbd.ttf", 44), (255, 255, 255))
    for row, text in enumerate(("1.  Odstup nejméně 5 metrů od kompaktů.", "2.  Zkontrolujte okruhy a volný prostor nahoře.",
                                "3.  Zmáčkněte ODPAL, odpočet trvá 3 vteřiny.", "4.  Kompakty nikdy nenakládejte za provozu.",
                                "5.  Po dohoření počkejte na zelenou.")):
        draw.text((92, 160 + row * 44), text, font=font("arialbd.ttf", 25), fill=(24, 24, 26), anchor="lm")
    centered(draw, 384, 420, "Pyrotechnický kroužek depa Hostivař", font("bahnschrift.ttf", 28), (120, 20, 20))
    part((1024, 1536, 1792, 2048), dirt(lid, 0.12), None, 150)

    def plain(box, ink, rough, metal=0, much=0.12, grain=6):
        wide, tall = box[2] - box[0], box[3] - box[1]
        part(box, dirt(Image.new("RGB", (wide, tall), ink), much), ImageChops.add(Image.new("L", (wide, tall), 128), speckle(wide, tall, grain, 1), 1, -128), rough, metal)

    plain((0, 1536, 256, 1792), (26, 27, 29), 150, 0, 0.12, 12)           # black plastic
    plain((256, 1536, 512, 1792), (188, 190, 194), 95, 235, 0.14, 4)      # aluminium
    plain((0, 1792, 256, 2048), (196, 14, 12), 70, 0, 0.05, 2)            # red button
    plain((256, 1792, 512, 2048), (34, 36, 40), 120, 0, 0.18, 5)          # mortar tubes
    plain((768, 1536, 856, 1792), (20, 20, 22), 130)                      # cable
    plain((856, 1536, 940, 1792), (46, 140, 50), 190)                     # green fuse
    plain((940, 1536, 1024, 1792), (214, 168, 70), 80, 225)               # brass
    # Firecrackers: red paper with a printed band.
    stick = Image.new("RGB", (256, 256), (186, 24, 22))
    draw = ImageDraw.Draw(stick)
    draw.rectangle((0, 84, 256, 172), fill=(238, 196, 60))
    centered(draw, 128, 128, "DĚLBUCH", font("impact.ttf", 50), (150, 14, 14))
    draw.rectangle((0, 0, 256, 12), fill=(150, 118, 84))
    draw.rectangle((0, 244, 256, 256), fill=(150, 118, 84))
    part((512, 1536, 768, 1792), dirt(stick, 0.14), None, 170)
    # The side of the wooden crate.
    crate = wood.crop((0, 0, 512, 256)).copy()
    draw = ImageDraw.Draw(crate)
    centered(draw, 256, 92, "PYROTECHNIKA", font("impact.ttf", 66), (40, 26, 18))
    centered(draw, 256, 172, "DEPO HOSTIVAŘ · NEKOUŘIT", font("arialbd.ttf", 30), (150, 22, 18))
    part((512, 1792, 1024, 2048), dirt(crate, 0.18), grain.crop((0, 0, 512, 256)), 215)

    def encoded(picture):
        """The game reads every picture as sRGB, so plain numbers are encoded for it."""
        def srgb(value):
            value /= 255
            return round(255 * (12.92 * value if value <= 0.0031308 else 1.055 * value ** (1 / 2.4) - 0.055))
        return picture.point([srgb(v) for v in range(256)] * len(picture.getbands()))

    small = high.resize((1024, 1024), Image.LANCZOS)
    level, normal = small.load(), Image.new("RGB", (1024, 1024))
    out = normal.load()
    for y in range(1024):
        for x in range(1024):
            dx = (level[max(0, x - 1), y] - level[min(1023, x + 1), y]) / 60
            dy = (level[x, max(0, y - 1)] - level[x, min(1023, y + 1)]) / 60
            length = math.sqrt(dx * dx + dy * dy + 1)
            out[x, y] = tuple(int(127.5 + 127.5 * v / length) for v in (dx, dy, 1))
    color.save(TARGET / "boxes.jpg", quality=92)
    encoded(normal).save(TARGET / "boxes_normal.png", optimize=True)
    encoded(orm.resize((1024, 1024), Image.LANCZOS)).save(TARGET / "boxes_orm.png", optimize=True)

    sparks(Image, ImageDraw, ImageFilter, ImageChops, rng)

    # The panel: on the right the light of a lamp, below the digits of the display.
    light = Image.new("RGBA", (512, 256), (255, 255, 255, 0))
    dots = light.load()
    for y in range(128):
        for x in range(256):
            r = math.hypot(x - 127.5, (y - 63.5) * 2) / 127.5
            dots[256 + x, y] = (255, 255, 255, int(255 * max(0, 1 - r) ** 1.6))
    segments = {"a": (10, 8, 32, 14), "b": (30, 12, 36, 60), "c": (30, 66, 36, 114), "d": (10, 112, 32, 118), "e": (6, 66, 12, 114), "f": (6, 12, 12, 60), "g": (10, 60, 32, 66)}
    draw = ImageDraw.Draw(light)
    for index, on in enumerate(("abcdef", "bc", "abged", "abgcd", "fgbc", "afgcd", "afgedc", "abc", "abcdefg", "abcdfg", "g")):
        for name in on:
            a, b, c, d = segments[name]
            draw.rounded_rectangle((index * 42 + a, 132 + b, index * 42 + c, 132 + d), 3, fill=(255, 255, 255, 255))
    draw.rectangle((470, 140, 508, 250), fill=(255, 255, 255, 255))
    light.save(TARGET / "light.png", optimize=True)

    puffs(Image, rng)
    print("pictures", sorted((p.name, p.stat().st_size) for p in TARGET.iterdir()))


if __name__ == "__main__":
    TARGET.mkdir(parents=True, exist_ok=True)
    wanted = sys.argv[1:] or ["pictures", "sound1", "sound2", "sound3"]
    if "pictures" in wanted:
        pictures()
    for course in range(1, 4):
        if f"sound{course}" in wanted:
            sound(course)
