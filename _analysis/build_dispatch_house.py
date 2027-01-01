"""Models the ways to the dispatcher's hall in the black house by gate 11 of the depot Hostivař.

    python _analysis/build_dispatch_house.py

entrance.bin is what is seen from outside: the steps, the door, its roof and lamp, and the terrace
on the flat roof. stairs.bin is what is behind the door. Both are packed like hall.bin, see
build_dispatch_hall.py, which has to run first. In metres from the corner of the house in the
game: x into the house, y to the right of who comes to it, z over the ground.
"""
from __future__ import annotations

import math

import build_dispatch_hall as hall
from build_dispatch_hall import STATIC, I, M, V, box, cylinder, leaf, plane, text, tube, turned
from PIL import Image, ImageDraw, ImageFont

PLAN = hall.PLAN.with_name("ghost_dispatch_house_plan.lua")
DOOR, SILL, ROOF = 8.77, .54, 7.16      # the middle of the door, its height, the floor of the terrace
RISER = (6.4 - SILL) / 34               # 34 steps up to the floor of the hall
HALL = (4.9, 3.1, 6.4)
HIGH = 2.7
LETTERS = "/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf"


def block(name, x0, x1, y0, y1, z0, z1, bevel=0.0, solid=False):
    return box(I, (x0 + x1) / 2, -(y0 + y1) / 2, (z0 + z1) / 2, x1 - x0, y1 - y0, z1 - z0, name, bevel, solid=solid)


def bump(x0, x1, y0, y1, z0, z1) -> None:
    """Only to bump into, nobody sees it."""
    hall.solids.append((M.Translation(((x0 + x1) / 2, -(y0 + y1) / 2, (z0 + z1) / 2)), (x1 - x0, y1 - y0, z1 - z0)))


def pipe(points, r, name="steel"):
    return tube(I, [(x, -y, z) for x, y, z in points], r, name)


def railing(points, z, high, rails) -> None:
    for (x0, y0), (x1, y1) in zip(points, points[1:]):
        long = abs(x1 - x0) + abs(y1 - y0)
        for h, r in ((high, .025), *((high * part, .011) for part in rails)):
            place = M.Translation(((x0 + x1) / 2, -(y0 + y1) / 2, z + h))
            box(place, 0, 0, 0, max(abs(x1 - x0), 0) + 2 * r, max(abs(y1 - y0), 0) + 2 * r, 2 * r, "steel", 0)
        n = max(1, round(long / 1.3))
        for k in range(n + 1):
            x, y = x0 + (x1 - x0) * k / n, y0 + (y1 - y0) * k / n
            block("steel", x - .02, x + .02, y - .02, y + .02, z, z + high - .02)
            block("steel", x - .05, x + .05, y - .05, y + .05, z, z + .012)


def pictures() -> None:
    """The sign over the door like those of the stations, the faces of the door speaker and the name."""
    def font(size):
        return ImageFont.truetype(LETTERS, size)
    sign = Image.new("RGB", (800, 200), (38, 36, 33))
    pen = ImageDraw.Draw(sign)
    for k, (letter, color) in enumerate((("A", (11, 203, 123)), ("B", (246, 223, 30)), ("C", (230, 33, 31)))):
        pen.rectangle((k * 267, 0, k * 267 + 267, 41), fill=color)
        pen.text((63 + k * 70, 122), letter, font=font(87), fill=color, anchor="mm")
    pen.rectangle((0, 41, 800, 45), fill=(250, 250, 248))
    pen.text((280, 122), "Dispečink", font=font(93), fill=(250, 250, 248), anchor="lm")
    sign.save(STATIC / "entrance.jpg", quality=92)
    small = Image.new("RGB", (512, 512), (150, 156, 156))
    pen = ImageDraw.Draw(small)
    for middle, r in ((120, 85), (404, 50)):            # the openings of the speaker and the microphone
        pen.ellipse((157 - r, middle - r, 157 + r, middle + r), fill=(14, 15, 16))
    pen.rectangle((314, 0, 512, 60), fill=(84, 88, 90))
    pen.text((413, 29), "TESLA", font=font(48), fill=(150, 154, 156), anchor="mm")
    pen.rectangle((314, 64, 512, 151), fill=(240, 234, 212))
    pen.text((413, 107), "DISPEČINK", font=font(31), fill=(24, 24, 30), anchor="mm")
    small.save(STATIC / "house.jpg", quality=92)
    hall.Image.new("RGB", (4, 4), (255, hall.srgb(.5), 0)).save(STATIC / "house_orm.png")


def surfaces() -> None:
    np, noise, keep, paint = hall.np, hall.noise, hall.keep, hall.paint
    # Terrazzo: chips of stone in a ground of cement.
    chips = noise(512, 61, 60)
    stone, dark = np.clip((chips - .16) * 9, 0, 1), np.clip((-chips - .22) * 9, 0, 1)
    tone = paint((.33, .31, .27), .06 * noise(512, 62, 4))
    tone += stone[..., None] * np.asarray((.16, .15, .13)) - dark[..., None] * np.asarray((.17, .165, .15))
    keep("terrazzo", tone, .2 * noise(512, 63, 120), .3, .42 + .1 * noise(512, 64, 6))
    # Concrete with the marks of rain and of the boards it was poured in.
    pores = np.clip(noise(1024, 65, 200) - .4, 0, 1)
    y = np.arange(1024)[:, None] * np.ones(1024)
    seams = np.where(y % 128 < 3, 1.0, 0)
    keep("concrete", paint((.36, .37, .38), .12 * noise(1024, 66, 5) + .09 * noise(1024, 67, 3, 60) - .7 * pores - .15 * seams), noise(1024, 68, 160) - 3 * pores - 2 * seams, .6, .9, part=2)
    # Slabs of 50 cm on the terrace.
    y, x = np.meshgrid(np.arange(512), np.arange(512), indexing="ij")
    edge = np.minimum(np.minimum(x % 256, 255 - x % 256), np.minimum(y % 256, 255 - y % 256))
    each = np.asarray(((.0, .1), (.07, -.06)))[y // 256, x // 256]
    grains = noise(512, 69, 190)
    keep("paving", paint((.4, .38, .35), each + .18 * grains + .08 * noise(512, 70, 4) - .6 * (edge < 3)), .7 * grains - 4 * (edge < 3), .7, .92)
    # White glazed tiles of 20 x 10 cm.
    row = y // 64
    edge = np.minimum(np.minimum((x + row % 2 * 64) % 128, 127 - (x + row % 2 * 64) % 128), np.minimum(y % 64, 63 - y % 64))
    joint = edge < 2
    keep("tiles", np.where(joint[..., None], .3, paint((.7, .7, .67), .05 * noise(512, 71, 6))), np.clip(edge, 0, 6) * .6, .7, np.where(joint, .9, .16))


def street_door() -> None:
    """Green narrow profiles with dark glass between them, white tiles beside the door."""
    top, wall = SILL + 2.72, -3.5
    y0, y1, y2, y3 = DOOR - 1.38, DOOR - .55, DOOR + .55, DOOR + 1.52
    block("inside_dark", wall - .02, wall, y0, y3, SILL, top)
    for y in (y0, y1, y2, y3):
        block("frame_green", wall - .1, wall, y - .035, y + .035, SILL, top + .005, .004)
    for z in (SILL + .04, SILL + 2.17, top - .03):
        block("frame_green", wall - .098, wall, y0, y3, z - .035, z + .035)
    block("frame_green", wall - .098, wall, y0, y1, SILL + 1.42, SILL + 1.48)
    block("glass", wall - .05, wall, y0, y1, SILL, top)
    block("glass", wall - .05, wall, y1, y3, SILL + 2.17, top)
    block("frame_green", wall - .098, wall, DOOR + .98, DOOR + 1.02, SILL + 2.17, top)
    for y in (y1 + .075, y2 - .075):
        block("leaf_green", wall - .13, wall, y - .04, y + .04, SILL + .08, SILL + 2.13, .004)
    for z in (SILL + .12, SILL + 2.09):
        block("leaf_green", wall - .128, wall, y1 + .04, y2 - .04, z - .04, z + .04)
    block("glass", wall - .08, wall, y1 + .1, y2 - .1, SILL + .3, SILL + 2.06)
    block("kick", wall - .115, wall, y1 + .1, y2 - .1, SILL + .15, SILL + .42)
    pipe([(wall - .13, y1 + .075, SILL + .85), (wall - .19, y1 + .075, SILL + .87), (wall - .19, y1 + .075, SILL + 1.33), (wall - .13, y1 + .075, SILL + 1.35)], .013)
    block("tiles", wall - .08, wall, y2 + .035, y3 - .035, SILL + .07, SILL + 2.14)
    speaker(DOOR + .79, SILL + 1.36, wall - .08)
    # One letter box.
    a, b, z = DOOR + 1.02, DOOR + 1.38, SILL + 1.22
    block("mail", wall - .18, wall, a, b, z - .13, z + .13, .006)
    block("mail", wall - .19, wall - .17, a - .005, b + .005, z + .1, z + .135, .004)
    block("off", wall - .183, wall - .17, a + .04, b - .04, z + .055, z + .075)
    cylinder(turned(I, wall - .182, -(b - .04), z, 0, math.pi / 2), 0, 0, 0, .009, .006, "steel", 12, math.pi / 2)
    face(wall - .1812, (a + b) / 2, z - .05, .14, .05, (314, 64, 512, 151))


def face(x, y, z, w, h, part) -> None:
    """A piece of house.jpg (512 points), looking out of the house."""
    plane(I, x, -y, z, w, h, "house", rz=-math.pi / 2, uv=tuple(value / 512 for value in part))


def speaker(y, z, wall) -> None:
    """The door speaker Tesla 4FP 111 05 of the seventies and a bell button with a name: only for the look."""
    w, h, out = .125, .18, wall - .03
    block("porter", out, wall, y - w / 2, y + w / 2, z - h / 2, z + h / 2, .004)
    for a, b, c, d in ((-w / 2, -w / 2 + .011, -h / 2, h / 2), (w / 2 - .011, w / 2, -h / 2, h / 2), (-w / 2, w / 2, -h / 2, -h / 2 + .011), (-w / 2, w / 2, h / 2 - .011, h / 2)):
        block("porter", out - .006, out, y + a, y + b, z + c, z + d)
    face(out - .0005, y, z, w - .022, h - .022, (0, 0, 314, 485))
    n, tall = 30, h - .03
    for k in range(n):
        at = -tall / 2 + tall * k / (n - 1)
        if not -.034 < at < -.006:
            block("porter", out - .0035, out - .0008, y - .047, y + .047, z + at - .0016, z + at + .0016)
    block("porter_dark", out - .0045, out, y - .0475, y + .0475, z - .033, z - .007)
    block("porter", out - .0035, out, y - .002, y + .002, z, z + .07)
    face(out - .0056, y + .0328, z - .0717, .0285, .0068, (318, 4, 508, 56))
    low = z - .17
    block("white", wall - .025, wall, y - .05, y + .05, low - .02, low + .02, .003)
    block("porter_light", wall - .031, wall - .02, y - .045, y - .022, low - .0145, low + .0145)
    face(wall - .0265, y + .0125, low, .062, .027, (314, 64, 512, 151))


def outside() -> None:
    wall = -3.5
    left, right = DOOR - 1.48, DOOR + 1.62
    # Three steps from the ground.
    block("concrete", -4.75, wall, left, right, 0, SILL, .008, solid=True)
    for k in range(2):
        block("concrete", -4.75 - .33 * (2 - k), -4.7, left, right, 0, SILL / 3 * (k + 1), .008, solid=True)
    for k in range(3):
        block("umber", -4.75 - .33 * (2 - k) + .02, -4.75 - .33 * (2 - k) + .05, left + .02, right - .02, SILL / 3 * (k + 1), SILL / 3 * (k + 1) + .003)
    street_door()
    for y in (left + .05, right - .05):
        railing([(-4.7, y), (-3.62, y)], SILL, .95, (.5,))
        bump(-4.75, wall, y - .03, y + .03, SILL, SILL + 1.0)
    block("concrete", -5.35, wall, left - .15, right + .15, 3.36, 3.56, .01, solid=True)
    block("roof", -5.4, wall, left - .2, right + .2, 3.56, 3.61)
    # The lamp over the steps and the sign.
    cylinder(I, -4.45, -DOOR, 3.33, .18, .06, "steel", 24)
    cylinder(I, -4.45, -DOOR, 3.29, .15, .03, "glow_down", 24)
    hall.light("porch", -4.45, -DOOR, 3.2)
    block("black", -5.45, -5.3, DOOR - 1.22, DOOR + 1.22, 3.43, 4.07, .008)
    plane(I, -5.4525, -DOOR, 3.75, 2.4, .6, "entrance", rz=-math.pi / 2)
    # The terrace: slabs on the roof, a railing on its rim, steps over the rim to the door.
    block("paving", -6.0, 8.0, -9.42, -4.24, 7.0, ROOF)
    bump(-6.0, 8.0, -9.42, -3.7, 6.9, ROOF)
    railing([(8.0, -4.3), (8.0, -9.67)], ROOF, 1.1, (.25, .5, .75))
    railing([(8.0, -9.67), (-6.25, -9.67), (-6.25, -3.8)], 7.42, .84, (.33, .67))
    for x0, x1, y0, y1 in ((8.0, 8.1, -9.8, -3.6), (-6.4, 8.1, -9.8, -9.55), (-6.4, -6.15, -9.8, -3.6), (-6.4, 8.1, -3.76, -3.6)):
        bump(x0, x1, y0, y1, 6.9, 9.6)          # nobody jumps over the railing nor into the house
    bump(-6.4, 8.1, -4.24, -3.7, 6.9, 7.42)
    sill, middle = 7.45, HALL[0]
    block("concrete", middle - .75, middle + .75, -4.62, -3.72, 7.0, sill, .008, solid=True)
    block("concrete", middle - .75, middle + .75, -4.95, -4.6, 7.0, ROOF + .145, .008, solid=True)
    leaf(turned(I, middle, 3.78, sill, 0, math.pi), "DISPEČINK")
    block("steel", middle - .16, middle + .16, -3.94, -3.74, sill + 2.2, sill + 2.28, .004)
    block("glow_down", middle - .13, middle + .13, -3.92, -3.76, sill + 2.19, sill + 2.2)
    hall.light("terrace", middle, 3.98, sill + 2.12)


def sheet(name, points, seen_from) -> None:
    """A flat piece of a wall, only its side to ``seen_from`` is there."""
    points = [V((x, -y, z)) for x, y, z in points]
    normal = sum(((a - points[0]).cross(b - points[0]) for a, b in zip(points[1:], points[2:])), V((0, 0, 0)))
    if normal.dot(V((seen_from[0], -seen_from[1], seen_from[2])) - points[0]) < 0:
        points = points[::-1]
    mesh = hall.bpy.data.meshes.new("w")
    mesh.from_pydata(points, [], [tuple(range(len(points)))])
    hall.add(mesh, name, I)


def solid(points) -> None:
    hall.bumpers.append([(x, -y, z) for x, y, z in points])


def wall_along(points, floors, ways) -> None:
    """A wall over pieces of the floor: a skirting, green oil paint up to the shoulder, plaster above.
    ``points`` are its places from above, ``floors`` the heights there, ``ways`` where one stands."""
    for (a, b), (fa, fb) in zip(zip(points, points[1:]), zip(floors, floors[1:])):
        eye = (ways[0], ways[1], (fa + fb) / 2 + 1)
        for name, low, high in (("terrazzo", 0, .1), ("oil", .1, 1.4), ("umber", 1.4, 1.42), ("plaster", 1.42, HIGH)):
            sheet(name, [(*a, fa + low), (*b, fb + low), (*b, fb + high), (*a, fa + high)], eye)
        solid([(*a, fa - .1), (*b, fb - .1), (*b, fb + HIGH), (*a, fa + HIGH)])


def flat(points, z, far) -> None:
    sheet("terrazzo", [(x, y, z) for x, y in points], (0, 0, z + 1e3))
    sheet("plaster", [(x, y, z + HIGH) for x, y in points], (0, 0, -1e3))
    solid([(x, y, z) for x, y in points])
    solid([(x, y, z + HIGH) for x, y in points])


def fitting(x, y, z, along=0.0, tilt=0.0) -> None:
    """A lamp on the ceiling; ``z`` is the height there."""
    place = M.Translation((x, -y, z)) @ M.Rotation(-tilt, 4, "Y") @ M.Rotation(along, 4, "Z")
    box(place, 0, 0, -.03, 1.24, .2, .06, "white", .004)
    box(place, 0, 0, -.064, 1.18, .15, .012, "glow_tray", 0)
    hall.light("stairs", x, -y, z - .1)


def inside() -> None:
    up = 6.4
    first, half, second = -.4, -.4 + 17 * .28, -.4 + 17 * .28 + 1.2
    end, middle = second + 17 * .28, SILL + 17 * RISER
    near, far, back = 9.3, 10.5, 13.0           # the walls beside the stairs, the wall at their end
    # The floors: the lobby, the landing, the corridor.
    flat([(-3.0, 7.0), (first, 7.0), (first, far), (-3.0, far)], SILL, None)
    flat([(half, near), (second, near), (second, far), (half, far)], middle, None)
    flat([(end, near), (back, near), (back, far), (end, far)], up, None)
    flat([(11.6, -.4), (back, -.4), (back, near), (11.6, near)], up, None)
    for x, z in ((first, SILL), (second, middle)):
        for k in range(17):
            a, low = x + .28 * k, z + RISER * k
            sheet("terrazzo", [(a, near, low), (a, far, low), (a, far, low + RISER), (a, near, low + RISER)], (a - 5, near, low))
            sheet("terrazzo", [(a, near, low + RISER), (a + .28, near, low + RISER), (a + .28, far, low + RISER), (a, far, low + RISER)], (a, near, low + 9))
            sheet("umber", [(a + .01, near, low + RISER + .002), (a + .05, near, low + RISER + .002), (a + .05, far, low + RISER + .002), (a + .01, far, low + RISER + .002)], (a, near, low + 9))
        top, low = x + 17 * .28, z + 17 * RISER
        # One walks up a slope over the edges of the steps.
        solid([(x - .28, near, z), (top - .28, near, low), (top - .28, far, low), (x - .28, far, z)])
        solid([(top - .3, near, low), (top, near, low), (top, far, low), (top - .3, far, low)])
        sheet("plaster", [(x, near, z + HIGH), (top, near, low + HIGH), (top, far, low + HIGH), (x, far, z + HIGH)], (x, near, z))
        for y in (near, far):
            side = .07 if y == near else -.07
            pipe([(x - .3, y + side, z + .92), (x - .05, y + side, z + .95), (top - .2, y + side, low + .93), (top + .2, y + side, low + .95)], .021, "wood")
            for k in range(4):
                a = .3 + k * 1.35
                pipe([(x + a, y, z + a / .28 * RISER + .86), (x + a, y + side, z + a / .28 * RISER + .86), (x + a, y + side, z + a / .28 * RISER + .95)], .008)
    line = [(-3.0, SILL), (first, SILL), (half, middle), (second, middle), (end, up), (back, up)]
    wall_along([(x, far) for x, _ in line], [z for _, z in line], (0, near))
    wall_along([(x, near) for x, _ in line[1:5]], [z for _, z in line[1:5]], (0, far))
    wall_along([(first, 7.0), (first, near)], [SILL] * 2, (-2, 8))
    wall_along([(-3.0, 7.0), (first, 7.0)], [SILL] * 2, (-2, 8))
    wall_along([(-3.0, 7.0), (-3.0, far)], [SILL] * 2, (-2, 8))
    wall_along([(end, near), (11.6, near)], [up] * 2, (11, 10))
    wall_along([(11.6, near), (11.6, -.4)], [up] * 2, (12, 5))
    wall_along([(back, -.4), (back, far)], [up] * 2, (12, 5))
    wall_along([(11.6, -.4), (back, -.4)], [up] * 2, (12, 5))
    # Back out: the same green door from inside.
    p = turned(I, -3.0, -DOOR, SILL, 0, math.pi / 2)
    for x in (-.55, .55):
        box(p, x, -.03, 1.08, .07, .06, 2.16, "frame_green", .004)
        box(p, x * .87, -.05, 1.06, .08, .05, 2.0, "leaf_green", .004)
    for z, h, name in ((2.14, .07, "frame_green"), (2.05, .08, "leaf_green"), (.1, .1, "leaf_green")):
        box(p, 0, -.04, z, 1.1, .07, h, name, 0)
    box(p, 0, -.02, 1.08, .96, .02, 1.95, "glass", 0)
    box(p, 0, -.035, .28, .9, .02, .26, "kick", 0)
    tube(p, [(-.42, -.07, .85), (-.42, -.13, .87), (-.42, -.13, 1.33), (-.42, -.07, 1.35)], .013, "steel")
    box(p, 0, -.02, 2.36, .56, .04, .2, "beige", .004)
    text(p, "VÝCHOD", 0, -.043, 2.36, .11, "black")
    box(I, -2.3, -DOOR, SILL + .008, 1.0, 1.3, .016, "chair", 0)           # a mat
    leaf(turned(I, 11.6, -1.4, up, 0, math.pi / 2), "DISPEČINK")
    # A board with the floors, a fire extinguisher, a radiator in the lobby.
    q = turned(I, first, -8.1, SILL, 0, -math.pi / 2)
    box(q, 0, -.015, 1.65, .8, .03, .5, "frame_green", .004)
    text(q, "Dispečink", 0, -.032, 1.74, .11, "white")
    text(q, "po schodech nahoru", 0, -.032, 1.56, .06, "white")
    r = turned(I, -1.7, -7.0, SILL, 0, math.pi)
    for k in range(14):
        box(r, -.52 + k * .08, -.09, .48, .05, .1, .6, "white", .006)
    box(r, 0, -.09, .22, 1.1, .05, .05, "white", 0)
    bump(-2.3, -1.1, 7.0, 7.16, SILL, SILL + .8)
    for x, y, z in ((12.86, 8.4, up),):
        cylinder(I, x, -y, z + .6, .075, .5, "key_red", 20)
        cylinder(I, x, -y, z + .88, .03, .08, "black", 12)
    # Light: in the lobby, over both stairs and the landing, along the corridor.
    slope = math.atan2(RISER, .28)
    fitting(-1.7, 8.77, SILL + HIGH, math.pi / 2)
    fitting(first + 2.4, 9.9, SILL + HIGH + 2.4 / .28 * RISER, 0, slope)
    fitting(second + 2.4, 9.9, middle + HIGH + 2.4 / .28 * RISER, 0, slope)
    fitting(12.3, 7.0, up + HIGH, math.pi / 2)
    fitting(12.3, 2.2, up + HIGH, math.pi / 2)
    hall.light("under", 2.0, -9.0, -7.0)
    hall.light("under", 11.5, -6.0, -2.0)
    for yaw, x, y in ((0, -1, 0), (90, 0, -1), (180, 1, 0), (270, 0, 1)):      # each lights the walls that look at it
        hall.light("fill", 5.5 + 60 * x, -(5.5 + 60 * y), 5.0, yaw=yaw)


def new_scene() -> None:
    for thing in list(hall.scene.objects):
        hall.bpy.data.objects.remove(thing)
    hall.solids.clear()
    hall.bumpers.clear()
    hall.lights.clear()


if __name__ == "__main__":
    pictures()
    surfaces()
    out = ["-- Made by _analysis/build_dispatch_house.py, do not edit. Centimetres from the corner of the house.", "return {"]
    for name, build in (("entrance", outside), ("stairs", inside)):
        new_scene()
        build()
        hall.bpy.context.view_layer.update()
        counts = hall.export(f"{name}.bin", False)
        print(name, counts, sum(counts.values()), (STATIC / f"{name}.bin").stat().st_size)
        out += [f"{name} = {{"] + [hall.lua(item) + "," for item in hall.lights] + ["},"]
    PLAN.write_text("\n".join([*out, "}"]) + "\n", encoding="utf-8", newline="\n")
