"""Models the dispatcher's hall and packs it for the game (static/dispatch).

    python _analysis/build_dispatch_hall.py [folder with cam1.png to cam8.png]

Needs the Python package bpy (Blender 5.3) and Pillow. The hall is our own model in the style of
the 1990s and 2000s; photographs were only looked at. In metres, +Y is where the desk of line A
faces; the game gets centimetres with Y turned round.

hall.bin holds sections: name, counts and range of the UV, then 16 bytes for a point (place in
hundredths of a cm, normal, UV) and two bytes for a corner of a triangle; ``solid`` is what one
bumps into, and what throws no shadow has ``_small`` after its name. ghost_dispatch_plan.lua has what is made in the game: monitors, clocks and lamps.
"""
from __future__ import annotations

import math
import random
import re
import struct
import sys
from pathlib import Path

import bpy
import numpy as np
from mathutils import Matrix as M
from mathutils import Vector as V
from mathutils.bvhtree import BVHTree
from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parents[1]
STATIC = ROOT / "src" / "bis_telemetry" / "static" / "dispatch"
PLAN = ROOT / "ue4ss" / "BisGhost" / "Scripts" / "ghost_dispatch_plan.lua"
RADIUS, HIGH = 6.6, 2.95
TERRACE, RISE = 345, .19      # where the door to the terrace is and how high its four steps are
rng = random.Random(4)

# Plain colours, all in one picture: linear colour, roughness, metal.
PALETTE = {
    "beige": ((.62, .58, .49), .45, 0), "dark": ((.02, .02, .022), .5, 0), "desk": ((.52, .52, .5), .4, 0), "lcd": ((.5, .47, .41), .4, 0),
    "chair": ((.012, .012, .014), .8, 0), "steel": ((.5, .5, .5), .3, 1), "red": ((.35, .02, .03), .5, 0), "off": ((.008, .009, .011), .12, 0),
    "grid": ((.3, .3, .29), .6, 0), "black": ((.01, .01, .01), .6, 0), "green": ((.05, .5, .12), .4, 0), "key_red": ((.65, .03, .03), .4, 0),
    "key_orange": ((.85, .35, .03), .4, 0), "key_green": ((.03, .35, .2), .4, 0), "paper": ((.75, .73, .66), .95, 0), "pad": ((.03, .05, .14), .9, 0),
    "cup": ((.75, .72, .62), .3, 0), "leaf": ((.03, .09, .025), .7, 0), "door": ((.2, .11, .05), .5, 0), "cabinet": ((.38, .4, .36), .45, 0), "wood": ((.36, .2, .1), .6, 0), "pin": ((.2, .13, .07), .95, 0),
    "line_a": ((.004, .33, .115), .55, 0), "line_b": ((.8, .4, .012), .55, 0), "line_c": ((.5, .006, .03), .55, 0),
    "silver": ((.47, .48, .47), .38, .15), "bottle": ((.42, .58, .7), .1, 0), "water": ((.13, .33, .52), .08, 0), "rib": ((.24, .45, .62), .12, 0), "tap_blue": ((.02, .08, .5), .35, 0),
    "umber": ((.04, .022, .019), .38, 0), "sand": ((.6, .43, .27), .45, 0), "frame_red": ((.27, .035, .02), .5, 0),
    # the house the hall is in, see build_dispatch_house.py
    "frame_green": ((.018, .075, .05), .45, 0), "leaf_green": ((.022, .09, .06), .45, 0), "glass": ((.006, .009, .02), .07, 0), "kick": ((.36, .37, .37), .42, 1),
    "mail": ((.12, .11, .1), .5, 0), "porter": ((.42, .46, .46), .45, 0), "porter_light": ((.6, .62, .62), .45, 0), "porter_dark": ((.07, .075, .08), .5, 0),
    "white": ((.78, .78, .76), .4, 0), "oil": ((.42, .47, .36), .3, 0), "roof": ((.33, .35, .38), .8, 0), "inside_dark": ((.012, .012, .013), .7, 0),
}
CELLS = 8                     # in a row of the palette
# Pictures of their own laid on every face: which one a name takes and how many metres of it there are.
SURFACES = {"wood": ("wood", 1.4), "door": ("wood", 1.4), "cabinet": ("wood", 1.4), "beige": ("plastic", .5), "lcd": ("plastic", .5),
            "dark": ("black_plastic", .5), "black": ("black_plastic", .5), "chair": ("fabric", .16),
            "plaster": ("wall", 1.4), "terrazzo": ("terrazzo", 1.0), "concrete": ("concrete", 1.6), "paving": ("paving", 1.0), "tiles": ("tiles", .8)}
SIGNS = 1 / 7                 # of the height of their picture; below them is the front of the coffee machine
TOPS = (2.5, 1.6)             # metres of all three tops of a desk together, one picture with what stands on them
GLOWS = {"glow_down", "glow_tray", "glow_desk", "glow_green", "televisions", "plan", "signs", "entrance"}
tops: list[tuple] = []
monitors: list[dict] = []
lights: list[dict] = []
radio: list[dict] = []
watched: list[dict] = []     # the middles of the televisions that show something
solids: list[tuple[M, tuple[float, float, float]]] = []
bumpers: list[list[tuple[float, float, float]]] = []       # flat outlines one bumps into from both sides

bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
I = M.Identity(4)


def material(name: str) -> bpy.types.Material:
    return bpy.data.materials.get(name) or bpy.data.materials.new(name)


def add(mesh, name: str, place: M, bevel: float = 0.0):
    thing = bpy.data.objects.new("o", mesh)
    scene.collection.objects.link(thing)
    thing.data.materials.append(material(name))
    thing.matrix_world = place
    if bevel:
        edge = thing.modifiers.new("b", "BEVEL")
        edge.width, edge.segments, edge.harden_normals = bevel, 2 if bevel >= .01 else 1, True
        for face in mesh.polygons:
            face.use_smooth = True
    return thing


def turned(place: M, x: float, y: float, z: float, rx: float = 0.0, rz: float = 0.0) -> M:
    return place @ M.Translation((x, y, z)) @ M.Rotation(rz, 4, "Z") @ M.Rotation(rx, 4, "X")


def box(place: M, x, y, z, sx, sy, sz, name, bevel=.004, rx=0.0, rz=0.0, solid=False):
    mesh = bpy.data.meshes.new("b")
    points = [(i * sx / 2, j * sy / 2, k * sz / 2) for i in (-1, 1) for j in (-1, 1) for k in (-1, 1)]
    mesh.from_pydata(points, [], [(0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6), (0, 2, 6, 4), (1, 5, 7, 3)])
    where = turned(place, x, y, z, rx, rz)
    if solid:
        solids.append((where, (sx, sy, sz)))
    # Edges of what is smaller than a hand are not seen.
    return add(mesh, name, where, bevel if min(sx, sy, sz) > .035 else 0.0)


def plane(place: M, x, y, z, w, h, name, rx=0.0, rz=0.0, uv=(0, 0, 1, 1)):
    """Faces -Y."""
    mesh = bpy.data.meshes.new("p")
    mesh.from_pydata([(-w / 2, 0, -h / 2), (w / 2, 0, -h / 2), (w / 2, 0, h / 2), (-w / 2, 0, h / 2)], [], [(0, 1, 2, 3)])
    layer = mesh.uv_layers.new()
    for index, (u, v) in enumerate(((uv[0], uv[3]), (uv[2], uv[3]), (uv[2], uv[1]), (uv[0], uv[1]))):
        layer.data[index].uv = (u, v)
    return add(mesh, name, turned(place, x, y, z, rx, rz))


def tube(place: M, points, r, name):
    curve = bpy.data.curves.new("c", "CURVE")
    curve.dimensions, curve.bevel_depth, curve.bevel_resolution, curve.resolution_u = "3D", r, 1, 5
    line = curve.splines.new("NURBS")
    line.points.add(len(points) - 1)
    line.use_endpoint_u, line.order_u = True, min(3, len(points))
    for p, q in zip(line.points, points):
        p.co = (*q, 1)
    return add(curve, name, place)


def cylinder(place: M, x, y, z, r, h, name, n=16, rx=0.0):
    points = [(r * math.cos(a * 2 * math.pi / n), r * math.sin(a * 2 * math.pi / n), k) for k in (-h / 2, h / 2) for a in range(n)]
    faces = [(i, (i + 1) % n, n + (i + 1) % n, n + i) for i in range(n)] + [tuple(range(n))[::-1], tuple(range(n, 2 * n))]
    mesh = bpy.data.meshes.new("c")
    mesh.from_pydata(points, [], faces)
    for face in mesh.polygons:
        face.use_smooth = len(face.vertices) == 4
    return add(mesh, name, turned(place, x, y, z, rx))


def turned_round(place: M, x, y, z, outline, name, n=20):
    """What a lathe makes: ``outline`` is radius and height, from below."""
    points = [(r * math.cos(a * 2 * math.pi / n), r * math.sin(a * 2 * math.pi / n), h) for r, h in outline for a in range(n)]
    faces = [(k * n + i, k * n + (i + 1) % n, (k + 1) * n + (i + 1) % n, (k + 1) * n + i) for k in range(len(outline) - 1) for i in range(n)]
    mesh = bpy.data.meshes.new("l")
    mesh.from_pydata(points, [], faces)
    for face in mesh.polygons:
        face.use_smooth = True
    return add(mesh, name, turned(place, x, y, z))


def text(place: M, value, x, y, z, size, name):
    curve = bpy.data.curves.new("t", "FONT")
    curve.body, curve.size, curve.align_x, curve.align_y, curve.resolution_u = value, size, "CENTER", "CENTER", 2
    return add(curve, name, turned(place, x, y, z, math.pi / 2))


def at(degrees: float, r: float) -> M:
    """The local +Y points away from the middle of the room."""
    a = math.radians(degrees)
    return M.Translation((r * math.cos(a), r * math.sin(a), 0)) @ M.Rotation(a - math.pi / 2, 4, "Z")


def place_of(matrix: M) -> dict:
    """For the game: centimetres, Y turned round; the way it looks and the way up."""
    def point(p):
        return round(p[0] * 100, 2), round(-p[1] * 100, 2), round(p[2] * 100, 2)

    def way(v):
        w = (matrix.to_3x3() @ V(v)).normalized()
        return round(w[0], 5), round(-w[1], 5), round(w[2], 5)
    return {"at": point(matrix.translation), "right": way((1, 0, 0)), "up": way((0, 0, 1)), "out": way((0, -1, 0))}


def monitor(name: str, matrix: M, w: float, h: float) -> None:
    monitors.append({"name": name, "wide": round(w * 100, 2), "high": round(h * 100, 2), **place_of(matrix)})


def sign(place: M, z, w, h, row) -> None:
    """A lit box of the metro, its face is a row of the picture of them all."""
    box(place, 0, 0, z, w + .03, .07, h + .03, "black", .012)
    plane(place, 0, -.0365, z, w, h, "signs", uv=(0, row * SIGNS, 1, (row + 1) * SIGNS))


def light(kind: str, x, y, z, **more) -> None:
    lights.append({"kind": kind, "x": round(x * 100, 1), "y": round(-y * 100, 1), "z": round(z * 100, 1), **more})


# ---- the room: a whole circle, the desks along its front half, the door behind the back
def room() -> None:
    n = 72
    points, faces = [], []
    for i in range(n):
        a = 2 * math.pi * i / n
        points += [(RADIUS * math.cos(a), RADIUS * math.sin(a), 0), (RADIUS * math.cos(a), RADIUS * math.sin(a), HIGH)]
    for i in range(n):
        j = (i + 1) % n
        faces.append((2 * j, 2 * i, 2 * i + 1, 2 * j + 1)[::-1])
    mesh = bpy.data.meshes.new("wall")
    mesh.from_pydata(points, [], [face[::-1] for face in faces])
    layer = mesh.uv_layers.new()
    for face in mesh.polygons:
        face.use_smooth = True
        for corner in face.loop_indices:
            vertex = mesh.loops[corner].vertex_index
            i = vertex // 2
            if i == 0 and face.index == n - 1:
                i = n
            layer.data[corner].uv = (i / n * 2 * math.pi * RADIUS / 2, (HIGH if vertex % 2 == 0 else 0) / 2)
    add(mesh, "wall", I)
    for z, name, order in ((0, "carpet", 1), (HIGH, "ceiling", -1)):
        ring = [(RADIUS * 1.01 * math.cos(2 * math.pi * i / n), RADIUS * 1.01 * math.sin(2 * math.pi * i / n), z) for i in range(n)]
        mesh = bpy.data.meshes.new(name)
        mesh.from_pydata([(0, 0, z), *ring], [], [(0, 1 + i, 1 + (i + 1) % n)[::order] for i in range(n)])
        layer = mesh.uv_layers.new()
        for corner, loop in enumerate(mesh.loops):
            p = mesh.vertices[loop.vertex_index].co
            layer.data[corner].uv = (p.x / (1.2 if name == "ceiling" else .5), p.y / (1.2 if name == "ceiling" else .5))
        add(mesh, name, I)
    for i in range(24):         # a skirting board, not across the doors
        if i in (18, 23):
            continue
        box(at(15 * i, RADIUS * math.cos(math.pi / 24) - .012), 0, 0, .04, 2 * RADIUS * math.sin(math.pi / 24) + .01, .02, .08, "dark", 0)
    for x, y in [(-3.9, 3.3), (-2.1, 4.5), (-.3, 5.1), (1.5, 4.5), (3.3, 3.3), (-2.7, 2.1), (-.9, 3.3), (.9, 3.3), (2.7, 2.1), (-2.4, -2.4), (2.4, -2.4), (0, -4.2)]:
        cylinder(I, x, y, HIGH - .004, .1, .02, "steel", 20)
        cylinder(I, x, y, HIGH - .014, .07, .012, "glow_down", 20)
        light("down", x, y, HIGH - .05, front=y > 0)
    for x, y in [(-1.5, 2.1), (1.5, 2.1), (0, -1.5)]:
        box(I, x, y, HIGH - .01, 1.1, .52, .02, "glow_tray", 0)
        for k in range(9):
            box(I, x - .5 + k * .125, y, HIGH - .03, .012, .52, .035, "steel", 0)
        for k in range(5):
            box(I, x, y - .22 + k * .11, HIGH - .03, 1.1, .012, .035, "steel", 0)
        # The one behind the desks throws no shadow: nobody sees the difference, and it costs a lot.
        light("tray", x, y, HIGH - .08, **({"bare": True} if y < 0 else {}))
    # From far below, so that the ceiling and the upper walls are not black.
    light("up", 0, 0, -6)
    # The door and what stands along the back wall: one leaves by it.
    d = at(270, RADIUS - .03)
    box(d, 0, 0, 1.03, 1.0, .05, 2.06, "door", .006)
    for x in (-.54, .54):
        box(d, x, -.01, 1.05, .08, .09, 2.1, "beige", .006)
    box(d, 0, -.01, 2.12, 1.16, .09, .08, "beige", .006)
    tube(d, [(.38, -.03, 1.02), (.38, -.08, 1.02), (.27, -.08, 1.02)], .01, "steel")
    box(d, 0, -.028, .14, .9, .004, .22, "steel", 0)
    box(d, .38, -.03, 1.02, .05, .008, .2, "steel", 0)
    box(d, -.02, -.03, 1.56, .3, .008, .1, "beige", 0)
    text(d, "EXIT", -.02, -.036, 1.56, .075, "black")
    sign(turned(d, 0, -.03, 0), 2.33, .8, .2, 3)
    w = at(262.9, RADIUS)
    box(w, 0, -.012, 1.15, .085, .024, .085, "beige", 0)
    box(w, 0, -.026, 1.15, .06, .01, .06, "lcd", 0)
    door_telephone(turned(at(276.2, RADIUS), 0, 0, 1.5))
    terrace_door(at(TERRACE, RADIUS))
    # A board with notices, keys, a rail for coats, an extinguisher and a drawn line of track plans.
    water_cooler(at(279.6, RADIUS - .23))
    coffee_machine(at(259.6, RADIUS - .31))
    b = at(250.6, RADIUS - .03)
    box(b, 0, -.01, 1.5, 1.25, .03, .85, "wood", .006)
    box(b, 0, -.022, 1.5, 1.17, .02, .77, "pin", 0)
    for x, z, w, h, k in ((-.36, 1.6, .3, .21, 0), (.02, 1.63, .21, .3, 1), (.34, 1.55, .3, .21, 0), (-.38, 1.29, .21, .29, 1), (-.02, 1.29, .3, .21, 0), (.4, 1.27, .21, .29, 1)):
        plane(b, x, -.034, z, w, h, "print", uv=((0, 0, .6, .5), (.6, 0, 1, .6))[k])
        box(b, x, -.037, z + h / 2 - .015, .012, .01, .012, "key_red", 0)
    k = at(287, RADIUS - .06)
    box(k, 0, 0, 1.55, .5, .1, .62, "grid", .006)
    box(k, 0, -.052, 1.55, .46, .006, .58, "beige", 0)
    text(k, "KLÍČE", 0, -.057, 1.77, .05, "black")
    box(k, .2, -.06, 1.55, .02, .02, .06, "steel", 0)
    r = at(296, RADIUS - .04)
    box(r, 0, 0, 1.72, .8, .03, .09, "wood", .004)
    for x in (-.3, -.1, .1, .3):
        tube(r, [(x, -.02, 1.73), (x, -.09, 1.71), (x, -.1, 1.76)], .007, "steel")
    e = at(263.9, RADIUS - .13)
    cylinder(e, 0, 0, .52, .075, .5, "key_red", 20)
    cylinder(e, 0, 0, .8, .03, .08, "black", 12)
    tube(e, [(.02, -.02, .82), (.12, -.05, .7), (.1, -.06, .45)], .012, "black")
    for degrees in (226, 236, 304, 314):
        c = at(degrees, RADIUS - .32)
        box(c, 0, 0, .68, 1.0, .42, 1.36, "cabinet", .006, solid=True)
        box(c, 0, -.213, .68, .006, .006, 1.3, "dark", 0)
        for x in (-.06, .06):
            box(c, x, -.225, .72, .015, .02, .13, "steel", 0)
        for k in range(rng.randint(5, 9)):
            box(c, -.42 + k * .085, .02, 1.52, .07, .28, .31, rng.choice(("pad", "red", "black", "cup", "cabinet")), 0)


LABEL, COOLER, MACHINE = (.602, .615, .998, .81), (.602, .818, .998, .902), (.602, .911, .998, .997)          # where they are in the picture of the prints
def label(p, x, y, z, r, h, over: bool, wide=2.3, n=14) -> None:
    """A label round a bottle, facing -Y. It is upright in the cooler, so on the floor it is upside down."""
    mesh = bpy.data.meshes.new("l")
    turns = [-math.pi / 2 + (k / n - .5) * wide for k in range(n + 1)]
    mesh.from_pydata([(r * math.cos(a), r * math.sin(a), q) for q in (0, h) for a in turns], [], [(k, k + 1, n + k + 2, n + k + 1) for k in range(n)])
    layer = mesh.uv_layers.new()
    for loop in mesh.loops:
        k, up = loop.vertex_index % (n + 1), loop.vertex_index > n
        part = k / n if over else 1 - k / n
        layer.data[loop.index].uv = (LABEL[0] + (LABEL[2] - LABEL[0]) * part, LABEL[1] if up == over else LABEL[3])
    for face in mesh.polygons:
        face.use_smooth = True
    add(mesh, "print", turned(p, x, y, z))


def bottle(p, x, y, z, over: bool) -> None:
    """Nineteen litres, with its neck up on the floor or down in the cooler. The water ends in it."""
    full = [(.0, 0), (.1, 0), (.128, .012), (.135, .04), (.135, .1), (.128, .108), (.128, .118), (.135, .126), (.135, .2), (.128, .208), (.128, .218), (.135, .226), (.135, .29)]
    end = [(.132, .31), (.11, .345), (.07, .368), (.032, .378), (.03, .43), (.0, .43)]
    if over:
        # What was below is above: the water stands in the lower half.
        whole = [(r, .43 - h) for r, h in reversed(full + end)]
        parts = [("water", [q for q in whole if q[1] <= .31]), ("bottle", [q for q in whole if q[1] >= .30])]
    else:
        parts = [("water", full), ("bottle", [full[-1], *end])]
    for name, outline in parts:
        turned_round(p, x, y, z, outline, name)
    for h in (.113, .213):
        cylinder(p, x, y, z + (.43 - h if over else h), .1315, .008, "rib", 20)
    label(p, x, y, z + (.222 if over else .121), .1362, .088, over)
    if not over:
        cylinder(p, x, y, z + .425, .034, .03, "tap_blue", 14)


def water_cooler(p) -> None:
    solids.append((turned(p, 0, 0, .7), (.36, .38, 1.4)))
    box(p, 0, 0, .3, .32, .34, .56, "silver", .012)
    box(p, 0, 0, .02, .3, .32, .04, "dark", 0)
    box(p, 0, .1, .74, .32, .14, .34, "silver", .006)
    for s in (-1, 1):
        box(p, s * .145, -.06, .74, .03, .22, .34, "silver", .006)
    box(p, 0, 0, .95, .32, .34, .12, "silver", .014)
    box(p, 0, -.07, .588, .25, .2, .016, "dark", .003)
    for k in range(7):
        box(p, -.09 + k * .03, -.08, .598, .008, .15, .006, "steel", 0)
    for x, name in ((-.06, "key_red"), (.06, "tap_blue")):
        cylinder(p, x, -.01, .83, .014, .09, "beige", 12, rx=math.pi / 2)
        cylinder(p, x, -.055, .81, .012, .06, "beige", 12)
        box(p, x, -.06, .85, .022, .05, .012, name, 0)
    plane(p, 0, -.1715, .955, .2, .036, "print", uv=COOLER)
    box(p, 0, -.172, .46, .28, .003, .004, "dark", 0)
    for k in range(6):
        box(p, 0, -.172, .08 + k * .014, .2, .004, .006, "dark", 0)
    cylinder(p, 0, 0, 1.02, .09, .03, "silver", 20)
    bottle(p, 0, 0, 1.0, True)
    # Paper cups in a tube on its side, and two full bottles.
    cylinder(p, -.19, -.08, .82, .038, .32, "bottle", 14)
    for k in range(4):
        cylinder(p, -.19, -.08, .645 - k * .012, .034 - k * .001, .01, "paper", 14)
    for x, y in ((-.42, .02), (-.71, .05)):
        bottle(p, x, y, 0, False)
        solids.append((turned(p, x, y, .22), (.27, .27, .44)))


def coffee_machine(p) -> None:
    solids.append((turned(p, 0, 0, .87), (.5, .52, 1.74)))
    # The stand with its door, then the machine with the place for a cup.
    box(p, 0, 0, .39, .46, .46, .76, "silver", .006)
    box(p, 0, .01, .02, .44, .42, .04, "dark", 0)
    box(p, 0, -.232, .73, .45, .004, .004, "dark", 0)
    cylinder(p, -.19, -.234, .5, .01, .01, "steel", 12, rx=math.pi / 2)
    for i in range(8):
        for j in range(6):
            cylinder(p, -.175 + i * .05, -.231, .12 + j * .045, .006, .006, "steel", 6, rx=math.pi / 2)
    box(p, 0, .14, .94, .48, .2, .28, "silver", .004)
    for s in (-1, 1):
        box(p, s * .23, -.1, .94, .02, .29, .28, "silver", .004)
    box(p, 0, -.02, 1.34, .48, .46, .54, "silver", .008)
    box(p, 0, -.05, .81, .48, .46, .04, "dark", .008)
    cylinder(p, 0, -.14, .833, .055, .006, "steel", 20)
    for x in (-.03, .03):
        cylinder(p, x, -.13, 1.055, .008, .05, "dark", 10)
    box(p, 0, -.13, 1.075, .12, .1, .03, "dark", .005)
    turned_round(p, 0, -.14, .836, [(0, .002), (.026, 0), (.036, .085), (.033, .085), (.03, .07), (0, .07)], "cup", 16)
    box(p, 0, 0, 1.655, .46, .42, .09, "dark", .03)
    plane(p, 0, -.2115, 1.655, .24, .044, "print", uv=MACHINE)
    # Its glass, with the lower left corner cut off.
    w, h, z = .42, .5, 1.345
    outline = [(0, 0), (1, 0), (1, 1), (.52, 1), (0, .6)]
    mesh = bpy.data.meshes.new("g")
    mesh.from_pydata([((u - .5) * w, 0, (.5 - v) * h) for u, v in outline], [], [(4, 3, 2, 1, 0)])
    layer = mesh.uv_layers.new()
    for loop in mesh.loops:
        u, v = outline[loop.vertex_index]
        layer.data[loop.index].uv = (u * 700 / 1200, (1200 + v * 900) / 2100)
    add(mesh, "signs", turned(p, 0, -.2525, z))
    cylinder(p, -.18, -.252, 1.14, .012, .008, "steel", 14, rx=math.pi / 2)


# ---- along the front wall: televisions, clocks, plants
def televisions() -> None:
    for degrees in (74, 90, 106):
        p = at(degrees, RADIUS - .55) @ V((0, 0, 1.15))
        light("wall", p.x, p.y, p.z, yaw=round(-degrees, 1))
    # Every desk has its row, its sign and a band of its colour on the wall. Left to right C, A, B;
    # only the televisions of line A are on.
    number = 27
    for letter, middle, count in (("B", 30, 6), ("A", 90.5, 8), ("C", 150, 6)):
        color = f"line_{letter.lower()}"
        for k in range(count):
            degrees = middle + (k - (count - 1) / 2) * 7
            p = at(degrees, RADIUS - .33)
            t = turned(p, 0, 0, 2.36, math.radians(14))
            box(t, 0, 0, 0, .62, .32, .5, "dark", .02)
            box(t, 0, .2, 0, .45, .2, .38, "dark", .03)
            if letter == "A":
                q = t @ V((0, -.163, .012))
                watched.append({"x": round(q.x * 100, 1), "y": round(-q.y * 100, 1), "z": round(q.z * 100, 1)})
                plane(t, 0, -.163, .012, .53, .4, "televisions", uv=(k % 4 / 4, k // 4 / 2, (k % 4 + 1) / 4, (k // 4 + 1) / 2))
            else:
                plane(t, 0, -.163, .012, .53, .4, "off")
            tube(p, [(0, .33, 2.55), (0, .1, 2.6)], .02, "dark")
            q = at(degrees, RADIUS - .02)
            box(q, 0, 0, 1.93, .13, .012, .13, "black", 0)
            box(q, 0, -.006, 1.93, .112, .012, .112, "beige", 0)
            text(q, str(number), 0, -.0135, 1.93, .08, "black")
            number -= 1
        steps = round(count * 7 / 3.5)
        for k in range(steps):
            box(at(middle + (k - (steps - 1) / 2) * 3.5, RADIUS - .012), 0, 0, 1.76, 2 * RADIUS * math.tan(math.radians(1.75)) + .004, .016, .07, color, 0)
        # The sign hangs from the ceiling before the televisions.
        q = at(middle, RADIUS - .42)
        for x in (-.42, .42):
            box(q, x, .01, 2.93, .03, .02, .05, "black", 0)
        sign(q, 2.775, 1.04, .26, "ABC".index(letter))
    for degrees in (58, 124):
        q = at(degrees, RADIUS - .04)
        box(q, 0, 0, 2.2, .42, .05, .15, "black", .006)
        monitor("clock", turned(q, 0, -.027, 2.2), .38, .114)
        box(q, 0, 0, 2.42, .36, .05, .12, "grid", .006)
        box(at(degrees, RADIUS - .13), 0, 0, 2.56, .4, .2, .025, "beige")
        cylinder(at(degrees, RADIUS - .13), 0, 0, 2.63, .07, .12, "red")
        for _ in range(26):
            a, r, h = rng.random() * 6.28, rng.uniform(.05, .2), rng.uniform(0, .2)
            tube(at(degrees, RADIUS - .13), [(0, 0, 2.68), (r * .5 * math.cos(a), r * .5 * math.sin(a), 2.74 + h * .7), (r * math.cos(a), min(.1, r * math.sin(a)), 2.7 + h * .5)], .006, "leaf")


def slab(place: M, outline, near: float, far: float, name, bevel=.004):
    """What stands out of a wall between ``near`` and ``far``: its outline to the right and up, turning left."""
    n = len(outline)
    points = [(x, -d, z) for d in (near, far) for x, z in outline]
    mesh = bpy.data.meshes.new("s")
    mesh.from_pydata(points, [], [tuple(range(n))[::-1], tuple(range(n, 2 * n)), *((i, (i + 1) % n, n + (i + 1) % n, n + i) for i in range(n))])
    return add(mesh, name, place, bevel)


def rounded(x, z, w, h, r, n=4):
    """The outline of a rectangle with round corners."""
    return [(x + a * (w / 2 - r) + r * math.cos(t), z + b * (h / 2 - r) + r * math.sin(t))
            for a, b, start in ((1, -1, -90), (1, 1, 0), (-1, 1, 90), (-1, -1, 180)) for t in (math.radians(start + 90 * k / n) for k in range(n + 1))]


def door_telephone(p) -> None:
    """The telephone to the door downstairs, brown on beige, from the seventies: only for the look."""
    slab(p, rounded(0, 0, .087, .22, .014), 0, .026, "sand", .004)
    for z in (.042, -.046):
        box(p, 0, -.0262, z, .086, .0008, .0012, "cup", 0)
    x = -.0115
    ends = [(x + .0265 * math.cos(t), .079 + .0265 * math.sin(t)) for t in (math.radians(a) for a in range(0, 181, 20))]
    low = [(2 * x - a, -b - .003) for a, b in ends]
    slab(p, [*ends, (x - .0265, .056), (x - .0225, .044), (x - .0225, -.044), (x - .0265, -.056), *low, (x + .0265, -.056), (x + .0225, -.044), (x + .0225, .044), (x + .0265, .056)],
         .026, .044, "umber", .007)
    for z, h in ((.077, .054), (-.08, .056)):         # both ends are thicker
        slab(p, rounded(x, z, .044, h, .02, 5), .04, .05, "umber", .006)
    ring = [(x + .0135 * math.cos(t), .034 + .0135 * math.sin(t)) for t in (math.radians(a) for a in range(0, 360, 24))]
    slab(p, ring, .04, .0446, "sand", 0)
    for k in range(7):
        a = -.009 + k * .003
        box(p, x + a, -.0448, .034, .0012, .0006, 2 * math.sqrt(.0122 ** 2 - a * a), "black", 0)
    slab(p, rounded(.0295, .026, .0165, .034, .003, 2), .026, .0268, "cup", 0)
    slab(p, rounded(.0295, .0335, .0125, .0125, .0025, 2), .026, .0295, "key_red", 0)
    slab(p, rounded(.0295, .0182, .0125, .0125, .0025, 2), .026, .0295, "umber", 0)
    box(p, .0295, -.0297, .032, .0012, .0006, .006, "paper", 0)
    slab(p, rounded(.0295, .0365, .004, .0036, .0015, 2), .0295, .0299, "paper", 0)
    # The curled cord hangs down in a loop.
    middle = [(x + .002, -.112), (-.03, -.122), (-.042, -.14), (-.03, -.16), (0, -.166), (.03, -.158), (.038, -.143), (.026, -.13), (0, -.126), (-.012, -.112)]
    coil, turns = [], 34
    for k in range(turns * 2 + 1):
        t = k / (turns * 2) * (len(middle) - 1)
        i = min(int(t), len(middle) - 2)
        (ax, az), (bx, bz) = middle[i], middle[i + 1]
        coil.append((ax + (bx - ax) * (t - i), -.012, az + (bz - az) * (t - i)))
    curve = tube(p, coil, .0052, "umber")
    line = curve.data.splines[0]
    curve.data.bevel_resolution, curve.data.resolution_u, line.resolution_u, line.order_u = 0, 1, 1, 2
    for k, point in enumerate(line.points):
        point.radius = 1 if k % 2 else .62


def leaf(up, name: str) -> None:
    """A door with a small window and what is behind it; ``up`` is the middle of its sill."""
    box(up, 0, 0, 1.0, .96, .05, 2.0, "door", .006)
    for x in (-.52, .52):
        box(up, x, -.01, 1.02, .08, .09, 2.04, "frame_red", .006)
    box(up, 0, -.01, 2.04, 1.12, .09, .07, "frame_red", .006)
    box(up, 0, -.027, 1.42, .6, .006, .8, "frame_red", 0)
    box(up, 0, -.03, 1.42, .54, .006, .74, "off", 0)
    tube(up, [(-.38, -.03, 1.02), (-.38, -.08, 1.02), (-.27, -.08, 1.02)], .01, "steel")
    box(up, -.38, -.03, 1.02, .05, .008, .2, "steel", 0)
    box(up, 0, -.028, .14, .86, .004, .22, "steel", 0)
    box(up, 0, -.03, .86, .4 if len(name) < 8 else .56, .008, .1, "beige", 0)
    text(up, name, 0, -.036, .86, .075, "black")


def terrace_door(p) -> None:
    """The way out to the terrace: its floor is higher, so steps lead to the door. ``p`` is on the wall."""
    for k in range(4):
        deep = .36 + .28 * (3 - k)
        box(p, 0, -deep / 2 + .02, RISE * (k + .5), 1.3, deep, RISE, "desk", .006, solid=True)
        box(p, 0, -deep + .035, RISE * (k + 1) + .001, 1.28, .03, .004, "dark", 0)
    leaf(turned(p, 0, -.03, 4 * RISE), "TERASA")
    for x in (-.62, .62):
        tube(p, [(x, -1.1, .3), (x, -1.1, RISE + .9), (x, -.3, 4 * RISE + .92), (x, -.02, 4 * RISE + .92)], .018, "steel")
        for y, z in ((-.65, 2.6 * RISE), (-.24, 4 * RISE)):
            tube(p, [(x, y, z), (x, y, z + .92 - (.1 if y < -.5 else 0))], .012, "steel")


# ---- the desks; only the one of line A is alive
def flat_monitor(p, x, y, rz, name, w=.53, h=.4, z=.78):
    base = turned(p, x, y, z, 0, rz)
    box(base, 0, .05, .01, .24, .2, .02, "lcd")
    box(base, 0, .07, .14, .07, .04, .26, "lcd")
    t = turned(base, 0, 0, .16 + h / 2, math.radians(-6))
    box(t, 0, .015, 0, w + .035, .05, h + .035, "lcd", .006)
    if name:
        monitor(name, turned(t, 0, -.0115, 0), w, h)
    else:
        plane(t, 0, -.0115, 0, w, h, "off")


def tube_monitor(p, x, y, rz, z=.78):
    base = turned(p, x, y, z, 0, rz)
    box(base, 0, .05, .02, .3, .3, .04, "beige", .01)
    box(base, 0, 0, .25, .47, .12, .42, "beige", .02)
    box(base, 0, .22, .25, .38, .34, .34, "beige", .05)
    plane(base, 0, -.0615, .265, .38, .3, "off")


def phone(p, x, y, rz, big, live):
    base = turned(p, x, y, .785, 0, rz) @ M.Rotation(math.radians(9), 4, "X")
    box(base, 0, 0, .03, .34 * big, .24, .05, "beige", .01)
    box(base, -.12 * big, 0, .075, .055, .23, .04, "beige", .018)
    box(base, .05, .085, .058, .2 * big, .04, .012, "glow_green" if live else "off")
    for i in range(6):
        for j in range(4):
            box(base, -.03 + i * .03, -.08 + j * .033, .059, .021, .016, .01, "lcd" if (i + j) % 5 else "red")


def keyboard(p, x, y, rz):
    base = turned(p, x, y, .79, 0, rz) @ M.Rotation(math.radians(5), 4, "X")
    box(base, 0, 0, .01, .46, .17, .024, "beige", 0)
    for i in range(20):
        for j in range(5):
            box(base, -.205 + i * .0215, -.06 + j * .03, .026, .018, .024, .012, "beige" if (i * j) % 7 else "lcd")


def desk_lamp(p, x, y, z, tx, ty, live):
    a, b, c = (x, y, z), (x - .12, y + .02, z + .5), (tx, ty, z + .72)
    for d in (-.012, .012):
        tube(p, [(a[0] + d, a[1], a[2]), (b[0] + d, b[1], b[2])], .006, "beige")
        tube(p, [(b[0], b[1], b[2] + d), (c[0], c[1], c[2] + d)], .006, "beige")
    cylinder(p, x, y, z + .015, .05, .03, "beige")
    head = p @ M.Translation(c) @ M.Rotation(math.radians(8), 4, "Y")
    box(head, .12, 0, 0, .5, .13, .05, "beige", .02)
    if live:
        box(head, .12, 0, -.03, .42, .08, .008, "glow_desk", 0)
        q = head @ V((.12, 0, -.05))
        light("desk", q.x, q.y, q.z)


def chair(p, x, y, rz):
    base = turned(p, x, y, 0, 0, rz)
    for i in range(5):
        a = i * 2 * math.pi / 5
        tube(base, [(0, 0, .09), (.3 * math.cos(a), .3 * math.sin(a), .05)], .02, "dark")
        cylinder(base, .3 * math.cos(a), .3 * math.sin(a), .03, .03, .05, "dark", 10)
    cylinder(base, 0, 0, .27, .03, .36, "dark", 10)
    box(base, 0, 0, .48, .5, .5, .09, "chair", .035)
    box(base, 0, -.25, .85, .47, .07, .58, "chair", .03, rx=math.radians(8))
    box(base, 0, -.31, 1.24, .32, .07, .17, "chair", .03, rx=math.radians(8))
    for s in (-1, 1):
        box(base, s * .29, .0, .69, .06, .3, .03, "dark", .01)
        box(base, s * .29, .05, .58, .03, .04, .2, "dark", .005)


def desk(degrees: float, live: bool, color: str) -> None:
    p = at(degrees, 4.75)
    for x, y, w, d, rz, spot in ((0, .1, 2.5, .8, 0, (0, 0)), (-1.45, -.35, 1.25, .75, math.radians(52), (0, .8)), (1.45, -.35, 1.25, .75, math.radians(-52), (1.25, .8))):
        t = turned(p, x, y, 0, 0, rz)
        box(t, 0, 0, .76, w, d, .04, "wood", .006)
        u, v = spot[0] / TOPS[0], spot[1] / TOPS[1]
        top = plane(t, 0, 0, .7804, w - .014, d - .014, "desktop", rx=-math.pi / 2,
                    uv=(u + .007 / TOPS[0], v + .007 / TOPS[1], u + (w - .007) / TOPS[0], v + (d - .007) / TOPS[1]))
        if live:
            tops.append((top, spot, w, d))
        solids.append((turned(t, 0, 0, .6), (w, d, 1.2)))
        box(t, 0, -d / 2 - .002, .76, w, .006, .042, color, 0)
        box(t, 0, .3, .4, w - .1, .03, .68, "wood", 0)
        box(t, 0, .28, .4, w - .3, .02, .46, color, .003)
        for s in (-1, 1):
            box(t, s * (w / 2 - .08), 0, .38, .05, .6, .72, "wood", .004)
    names = ("trains", "main", "station", "dejvicka") if live else (None,) * 4
    for (x, rz), name in zip(((-.84, .22), (-.28, .07), (.28, -.07), (.84, -.22)), names):
        flat_monitor(p, x, .24 - .1 * (abs(x) > .5), rz, name)
    box(p, 0, .31, 1.42, 2.0, .012, .17, "beige", 0, rx=math.radians(-8))
    if live:
        plane(p, 0, .29, 1.42, 1.98, .16, "plan", rx=math.radians(-8))
    flat_monitor(p, -1.46, -.12, .75, "graph" if live else None)
    tube_monitor(p, 1.52, -.18, -.85)
    desk_lamp(p, -1.12, .12, .78, -.76, .12, live)
    y = -.08
    box(p, -.42, y, .815, .26, .17, .06, "beige", .01, rx=.2)
    for i in range(3):
        box(p, -.49 + i * .07, y - .03, .852, .025, .025, .012, "green")
    box(p, -.13, y, .81, .24, .17, .05, "dark", .006)
    box(p, .16, y, .82, .24, .18, .06, "beige", .008, rx=.15)
    for i in range(6):
        for j in range(4):
            box(p, .07 + i * .036, y - .055 + j * .036, .862 + (j - 1.5) * .0055, .024, .024, .02, ("key_red", "key_orange", "key_green")[(i * 3 + j * 5) % 7 % 3])
    box(p, .55, y - .02, .815, .4, .2, .05, "dark", .01, rx=.12)
    box(p, .46, y, .846, .14, .11, .004, "glow_green" if live else "off", rx=.12)
    cylinder(p, .67, y - .02, .87, .035, .05, "dark")
    cylinder(p, .67, y - .02, .92, .022, .08, "dark")
    r = turned(p, -.86, -.2, 0, 0, .35)
    box(r, 0, 0, .82, .32, .26, .07, "beige", .012, rx=.2)
    box(r, 0, .1, .885, .24, .1, .05, "beige", .01, rx=.9)
    box(r, 0, .07, .905, .17, .05, .004, "glow_green" if live else "off", rx=.9)
    for i in range(4):
        for j in range(3):
            box(r, -.03 + i * .034, -.08 + j * .034, .852 + j * .007, .024, .024, .014, "dark", rx=.2)
    box(r, -.115, -.01, .885, .05, .23, .04, "beige", .018, rx=.2)
    tube(r, [(.13, .08, .87), (.14, .1, 1.05), (.17, .02, 1.17), (.2, -.08, 1.17)], .005, "dark")
    cylinder(r, .205, -.1, 1.168, .022, .06, "dark", rx=1.3)
    if live:
        # The radio he speaks into: its box and its microphone, as balls to look at.
        for spot, size in (((0, 0, .86), 19), ((.205, -.1, 1.168), 7)):
            q = r @ V(spot)
            radio.append({"x": round(q.x * 100, 1), "y": round(-q.y * 100, 1), "z": round(q.z * 100, 1), "r": size})
    phone(p, -1.62, -.52, .9, 1, live)
    phone(p, 1.28, -.42, -.75, .9, live)
    keyboard(p, -1.22, -.5, .75)
    keyboard(p, .05, -.27, 0)
    for x, yy, z, sx, sy, sz, name, rz in ((.75, -.22, .783, .3, .21, .004, "paper", .2), (1.62, -.62, .783, .21, .3, .006, "paper", -.7), (-.98, -.3, .783, .21, .3, .004, "paper", .5),
                                           (1.02, -.25, .787, .24, .19, .008, "pad", -.3), (1.02, -.25, .803, .06, .1, .03, "beige", -.2)):
        box(p, x, yy, z, sx, sy, sz, name, 0, rz=rz)
    cylinder(p, -.63, -.24, .825, .037, .09, "cup")
    # Sheets with print, a mouse with its cable and pens: a desk somebody works at.
    for x, yy, w, h, rz, k in ((.75, -.22, .3, .21, .2, 0), (1.62, -.62, .21, .3, -.7, 1), (-.98, -.3, .21, .3, .5, 1), (-1.02, -.33, .3, .21, .15, 0)):
        plane(turned(p, x, yy, .7862 + .0006 * k, 0, rz), 0, 0, 0, w, h, "print", rx=-math.pi / 2, uv=((0, 0, .6, .5), (.6, 0, 1, .6))[k])
    box(p, .4, -.29, .7825, .2, .17, .004, "dark", 0, rz=-.06)
    box(p, .41, -.28, .8, .06, .105, .032, "beige", .014, rz=-.1)
    tube(p, [(.42, -.23, .8), (.44, -.12, .786), (.38, .02, .785), (.42, .2, .785)], .0022, "dark")
    for x, yy, a in ((.93, -.31, .7), (-.76, -.36, -.3)):
        cylinder(turned(p, x, yy, .794, 0, a) @ M.Rotation(math.pi / 2, 4, "Y"), 0, 0, 0, .004, .14, "pad" if a > 0 else "red", 8)
    # On the chair of the live desk one can sit, it stands at the seat of the plan.
    chair(p, 0, -1.1 if live else -.95, 0 if live else .3)


# ---- pictures
def srgb(value: float) -> int:
    return round(255 * (12.92 * value if value <= .0031308 else 1.055 * value ** (1 / 2.4) - .055))


def pictures(cameras: Path) -> None:
    STATIC.mkdir(parents=True, exist_ok=True)
    cell = 16
    color, orm = (Image.new("RGB", (CELLS * cell, CELLS * cell)) for _ in range(2))
    for index, (paint, rough, metal) in enumerate(PALETTE.values()):
        x, y = index % CELLS * cell, index // CELLS * cell
        color.paste(tuple(map(srgb, paint)), (x, y, x + cell, y + cell))
        orm.paste((255, srgb(rough), srgb(metal)), (x, y, x + cell, y + cell))
    color.save(STATIC / "palette.png")
    orm.save(STATIC / "palette_orm.png")
    # The game reads every picture as sRGB, so also a flat relief.
    Image.new("RGB", (4, 4), (srgb(.5), srgb(.5), 255)).save(STATIC / "flat.png")
    surfaces()
    signs()
    # Eight still pictures for the televisions, from our own model.
    wall = Image.new("RGB", (4 * 320, 2 * 240), (12, 14, 16))
    for k in range(8):
        path = cameras / f"cam{k + 1}.png"
        if path.is_file():
            wall.paste(Image.open(path).convert("RGB").resize((320, 240), Image.LANCZOS), (k % 4 * 320, k // 4 * 240))
    wall.save(STATIC / "televisions.jpg", quality=88)
    Image.new("RGB", (4, 4), (255, 255, 255)).save(STATIC / "white.png")


def curve(value):
    return np.where(value <= .0031308, 12.92 * value, 1.055 * np.maximum(value, 1e-9) ** (1 / 2.4) - .055)


def noise(size: int, seed: int, across: float, along: float | None = None, power: float = 1.0):
    """Noise that goes round, from -1 to 1: how many waves up and along the picture there are at the most."""
    white = np.fft.fft2(np.random.default_rng(seed).standard_normal((size, size)))
    y, x = np.meshgrid(np.fft.fftfreq(size) * size, np.fft.fftfreq(size) * size, indexing="ij")
    far = np.sqrt((y / across) ** 2 + (x / (along or across)) ** 2)
    field = np.real(np.fft.ifft2(white * np.exp(-far ** 2 / 2) * np.maximum(far, .05) ** (power - 1)))
    field -= field.mean()
    return field / (3 * field.std())


def keep(name: str, color, height, deep: float, rough, metal: float = 0, part: int = 1) -> None:
    """Colour in linear light, height in steps of a point; the game reads all of them as sRGB. It makes
    no smaller copies of a picture for what is far away, so a large one is slow and flickers: ``part``."""
    def less(a):
        a = np.asarray(a, float)
        return a.reshape(a.shape[0] // part, part, a.shape[1] // part, part, *a.shape[2:]).mean((1, 3))
    color, height, deep = less(np.clip(color, 0, 1)), less(height), deep / part
    rough = less(rough) if np.ndim(rough) else rough
    Image.fromarray((curve(np.clip(color, 0, 1)) * 255).astype("uint8")).save(STATIC / f"{name}.jpg", quality=90)
    x, y = (np.roll(height, 1, 1) - np.roll(height, -1, 1)) * deep, (np.roll(height, 1, 0) - np.roll(height, -1, 0)) * deep
    long = np.sqrt(x * x + y * y + 1)
    relief = np.stack([.5 + x / long / 2, .5 + y / long / 2, .5 + 1 / long / 2], -1)
    Image.fromarray((curve(relief) * 255).astype("uint8")).save(STATIC / f"{name}_normal.jpg", quality=92, subsampling=0)
    rough = np.broadcast_to(np.asarray(rough, float), height.shape)
    orm = np.stack([np.ones_like(rough), np.clip(rough, 0, 1), np.full_like(rough, metal)], -1)
    small = Image.fromarray((curve(orm) * 255).astype("uint8"))
    small.resize((min(256, small.width), min(256, small.height)), Image.LANCZOS).save(STATIC / f"{name}_orm.png", optimize=True)


def paint(tone, spread):
    return np.asarray(tone)[None, None] * (1 + spread[..., None])


def veneer(size: int = 1024):
    """Oak veneer, the grain runs along the picture: colour, height and roughness."""
    y = np.linspace(0, 1, size, endpoint=False)[:, None]
    bend = noise(size, 1, 3, 1.2)
    rings = 46 * y + 3.4 * bend + .12 * noise(size, 2, 60, 3)
    part = rings - np.floor(rings)
    late = np.clip((part - .45) / .5, 0, 1) ** 2 * np.clip((1 - part) / .05, 0, 1)       # the dark edge of a year
    pores = np.clip(noise(size, 3, 330, 14) - .22, 0, 1) * (.5 + late)
    fibre, stain = noise(size, 4, 200, 5), noise(size, 5, 4, 2)
    tone = np.asarray((.27, .158, .083))[None, None] * (1 - .2 * late - .8 * pores + .15 * fibre + .2 * stain)[..., None]
    tone[..., 2] *= 1 - .1 * late
    return tone, -.9 * pores - .15 * late + .1 * fibre, .6 + .12 * late + .15 * stain


def shade(size=(500, 320), rays: int = 48):
    """How much of the light of the room comes to the tops past what stands on them."""
    graph = bpy.context.evaluated_depsgraph_get()
    vertices, faces = [], []
    for thing in scene.objects:
        name = thing.data.materials[0].name
        middle = thing.matrix_world.translation
        if name in {"wall", "carpet", "ceiling", "desktop", "chair"} or middle.y < 3 or abs(middle.x) > 3.2:
            continue
        ready = thing.evaluated_get(graph)
        mesh = ready.to_mesh()
        mesh.calc_loop_triangles()
        first = len(vertices)
        vertices += [thing.matrix_world @ v.co for v in mesh.vertices]
        faces += [[first + i for i in t.vertices] for t in mesh.loop_triangles]
        ready.to_mesh_clear()
    tree = BVHTree.FromPolygons(vertices, faces, all_triangles=True)
    luck = random.Random(3)
    picture = np.ones((size[1], size[0]))
    for thing, (left, upper), w, d in tops:
        place = thing.matrix_world @ M.Rotation(math.pi / 2, 4, "X")
        for row in range(round(upper / TOPS[1] * size[1]), round((upper + d) / TOPS[1] * size[1])):
            for column in range(round(left / TOPS[0] * size[0]), round((left + w) / TOPS[0] * size[0])):
                x, y = (column + .5) / size[0] * TOPS[0] - left - w / 2, d / 2 - ((row + .5) / size[1] * TOPS[1] - upper)
                start, free = place @ V((x, y, .0004)), 0
                for _ in range(rays):
                    a, q = luck.random() * 2 * math.pi, luck.random()
                    way = V((math.sqrt(q) * math.cos(a), math.sqrt(q) * math.sin(a), math.sqrt(1 - q)))
                    free += tree.ray_cast(start, way, .5)[0] is None
                picture[row, column] = free / rays
    for _ in range(2):
        picture = (picture * 4 + np.roll(picture, 1, 0) + np.roll(picture, -1, 0) + np.roll(picture, 1, 1) + np.roll(picture, -1, 1)) / 8
    return picture


def surfaces() -> None:
    wood, high, rough = veneer()
    keep("wood", wood, high, 1.1, rough, part=2)
    # The tops: the same wood once over, darker where little light comes, with traces of hands.
    wide, tall = 2048, 1310
    scale = 1024 / 1.4
    row = (np.arange(tall) / tall * TOPS[1] * scale).astype(int) % 1024
    column = (np.arange(wide) / wide * TOPS[0] * scale).astype(int) % 1024
    dim = np.asarray(Image.fromarray((shade() * 255).astype("uint8")).resize((wide, tall), Image.BICUBIC), float) / 255
    dim = .3 + .7 * dim
    keep("desktop", wood[row][:, column] * dim[..., None], high[row][:, column], .8, rough[row][:, column])
    # Plaster laid on by hand, slightly stained by the years.
    lumps = .9 * noise(1024, 11, 34, power=1.3) + .16 * noise(1024, 12, 200)
    keep("wall", paint((.6, .53, .43), .07 * noise(1024, 13, 5) + .05 * lumps), lumps, 1.7, .9, part=2)
    # Loops of a carpet of two threads.
    y, x = np.meshgrid(np.arange(512), np.arange(512), indexing="ij")
    loops = np.abs(np.sin(x * math.pi / 8 + (y // 8 % 2) * math.pi / 2)) * np.abs(np.sin(y * math.pi / 8))
    threads = noise(512, 21, 200)
    keep("carpet", paint((.036, .042, .056), .5 * (loops - .5) + .6 * threads + .22 * noise(512, 22, 4)), loops + .5 * threads, 1.1, 1.0)
    # Mineral tiles of 60 cm with their holes, in a grid of white rails.
    size = 1024
    holes = np.clip(noise(size, 31, 150) - .42, 0, 1) * 3 + np.clip(noise(size, 32, 300) - .45, 0, 1) * 2
    tone = paint((.6, .595, .56), -.8 * holes + .05 * noise(size, 33, 5))
    edge = np.minimum(np.arange(size) % (size // 2), size // 2 - np.arange(size) % (size // 2))
    near = np.minimum(edge[:, None], edge[None, :])
    height = -2.0 * holes
    height[near < 14] = -3
    height[near < 10] = 0
    tone[near < 14] *= .45
    tone[near < 10] = (.66, .66, .64)
    keep("ceiling", tone, height, .5, .95, part=2)
    # Moulded plastic, yellowed by the years, and the seat of a chair.
    grain = noise(512, 41, 170)
    old = noise(512, 42, 3)
    keep("plastic", paint((.47, .425, .335), .09 * old + .03 * grain), grain, .35, .58 + .12 * old)
    keep("black_plastic", paint((.02, .02, .021), .25 * old + .1 * grain), grain, .45, .6 + .12 * old)
    y, x = np.meshgrid(np.arange(256), np.arange(256), indexing="ij")
    weave = np.where((x // 8 + y // 8) % 2 == 0, np.abs(np.sin(x * math.pi / 8)), np.abs(np.sin(y * math.pi / 8)))
    keep("fabric", paint((.018, .02, .028), .7 * (weave - .5) + .5 * noise(256, 51, 90)), weave, 1.5, .95)
    # What is on the sheets: a table and a form, nobody's.
    sheet = Image.new("RGB", (1000, 800), (226, 221, 205))
    pen = ImageDraw.Draw(sheet)
    face, small = (ImageFont.truetype("/usr/share/fonts/truetype/liberation/LiberationMono-Bold.ttf", z) for z in (17, 12))
    luck = random.Random(9)
    ink = (52, 52, 60)
    pen.text((30, 22), "TRAŤ A   PŘEHLED VLAKŮ", font=face, fill=ink)
    for k in range(15):
        pen.line((30, 60 + k * 22, 570, 60 + k * 22), fill=ink)
        if k < 14:
            for c in range(9):
                pen.text((36 + c * 60, 64 + k * 22), f"{luck.randint(4, 23):02}:{luck.randint(0, 59):02}", font=small, fill=ink)
    for c in range(10):
        pen.line((30 + c * 60, 60, 30 + c * 60, 368), fill=ink)
    pen.text((630, 24), "HLÁŠENÍ DISPEČERA", font=face, fill=ink)
    for k in range(16):
        pen.line((630, 78 + k * 24, 970, 78 + k * 24), fill=(120, 120, 125))
        if k < 9:
            x = 636.0
            while x < 640 + 300 * luck.uniform(.5, 1):
                pen.line([(x + q * 4, 72 + k * 24 - luck.uniform(0, 9)) for q in range(5)], fill=(40, 56, 130), width=2)
                x += luck.uniform(22, 34)
    # Water and machines of firms that do not exist.
    def letters(size):
        return ImageFont.truetype("/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf", size)
    pen.rectangle((600, 490, 1000, 650), fill=(18, 62, 128))
    pen.rectangle((600, 494, 1000, 500), fill=(120, 190, 226))
    pen.text((800, 552), "Vltavonni", font=letters(64), fill=(244, 248, 250), anchor="mm")
    for k, color in enumerate(((120, 190, 226), (70, 140, 200))):
        pen.line([(600 + q * 5, 612 + k * 13 + 7 * math.sin(q * .24 + k)) for q in range(81)], fill=color, width=8)
    pen.rectangle((600, 652, 1000, 724), fill=(206, 210, 208))
    pen.text((800, 688), "Dejvodoo", font=letters(62), fill=(74, 30, 104), anchor="mm")
    pen.rectangle((600, 726, 1000, 800), fill=(12, 12, 13))
    pen.text((800, 763), "KAVOVAR", font=letters(66), fill=(226, 222, 212), anchor="mm")
    sheet.save(STATIC / "print.jpg", quality=92)
    Image.new("RGB", (4, 4), (255, srgb(.92), 0)).save(STATIC / "print_orm.png")


def coffee_front() -> Image.Image:
    """The glass of the coffee machine, of a firm that does not exist: our own picture of a cup, the drinks and a small display."""
    def face(size):
        return ImageFont.truetype("/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf", size)
    big = Image.new("RGB", (700, 900), (9, 9, 10))
    # A cup on its way to the Moon.
    y, x = np.meshgrid(np.linspace(0, 1, 840), np.linspace(0, 1, 420), indexing="ij")
    ground = np.array((10, 14, 40)) * (1 - y[..., None]) + np.array((92, 34, 60)) * y[..., None]
    ground = ground + np.exp(-((x - .74) ** 2 / .05 + (y - .33) ** 2 / .014))[..., None] * np.array((70, 66, 60))
    poster = Image.fromarray(np.clip(ground, 0, 255).astype("uint8"))
    pen = ImageDraw.Draw(poster)
    luck = random.Random(12)
    for _ in range(110):
        a, b, z = luck.uniform(0, 420), luck.uniform(0, 640), luck.choice((1, 1, 2))
        pen.ellipse((a, b, a + z, b + z), fill=(230, 226, 214))
    pen.ellipse((236, 190, 406, 360), fill=(232, 224, 200))
    for a, b, z in ((272, 232, 17), (332, 216, 11), (354, 282, 24), (290, 306, 13), (316, 262, 8)):
        pen.ellipse((a - z, b - z, a + z, b + z), fill=(200, 190, 164))
        pen.ellipse((a - z + 3, b - z + 3, a + z, b + z), fill=(212, 203, 178))
    cup = Image.new("RGBA", (300, 460), (0, 0, 0, 0))
    pen = ImageDraw.Draw(cup)
    for wide, long, color in ((52, 455, (232, 92, 24, 255)), (36, 400, (250, 166, 40, 255)), (19, 340, (255, 240, 190, 255))):
        pen.polygon((140 - wide, 225, 140 + wide, 225, 140 + wide * .7, 290, 140, long, 140 - wide * .7, 290), fill=color)
    pen.ellipse((208, 90, 288, 172), outline=(226, 212, 190, 255), width=16)
    pen.polygon((44, 66, 236, 66, 222, 152, 192, 228, 88, 228, 58, 152), fill=(246, 236, 218, 255))
    pen.polygon((44, 66, 84, 66, 104, 228, 88, 228, 58, 152), fill=(214, 196, 170, 255))
    pen.ellipse((44, 40, 236, 92), fill=(252, 244, 230, 255))
    pen.ellipse((56, 47, 224, 85), fill=(88, 44, 18, 255))
    pen.ellipse((84, 53, 196, 79), fill=(190, 126, 70, 255))
    pen.ellipse((106, 116, 186, 196), fill=(60, 72, 96, 255), outline=(150, 150, 152, 255), width=9)
    pen.arc((120, 130, 172, 182), 190, 260, fill=(220, 232, 244, 255), width=6)
    cup = cup.rotate(-24, Image.BICUBIC, expand=True)
    poster.paste(cup, (-8, 300), cup)
    poster = poster.filter(ImageFilter.GaussianBlur(.8))
    pen = ImageDraw.Draw(poster)
    pen.text((210, 64), "Čibonaut", font=face(84), fill=(255, 238, 206), anchor="mm")
    pen.text((210, 128), "Káva, co tě pošle", font=face(33), fill=(255, 204, 130), anchor="mm")
    pen.text((210, 166), "až na Měsíc", font=face(33), fill=(255, 204, 130), anchor="mm")
    big.paste(poster, (18, 18))
    pen = ImageDraw.Draw(big)
    pen.line((452, 0, 452, 900), fill=(96, 98, 98), width=5)
    pen.rectangle((480, 34, 676, 92), fill=(122, 150, 92))
    pen.text((578, 63), "ZVOL NÁPOJ", font=face(28), fill=(24, 36, 18), anchor="mm")
    for k, drink in enumerate(("Espresso", "Dvojité espresso", "Káva s mlékem", "Cappuccino", "Latte", "Bílá káva", "Kakao", "Čokoláda", "Čaj s citronem", "Horká voda")):
        top = 236 + k * 63
        pen.rounded_rectangle((472, top, 632, top + 40), 19, fill=(226, 224, 216))
        pen.text((552, top + 20), drink, font=face(18), fill=(50, 30, 20), anchor="mm")
        pen.ellipse((646, top + 2, 682, top + 38), fill=(150, 152, 152), outline=(60, 60, 62), width=3)
    pen.text((578, 160), "ZDARMA", font=face(30), fill=(226, 224, 216), anchor="mm")
    return big


def signs() -> None:
    """The signs as the metro has them: a black lit box in two rows, the upper one in the colour of
    the line, a white line between them, white letters of a plain face; the way out is white. The
    colours are those of the signs in the stations of the game."""
    sheet = Image.new("RGB", (1200, 2100), (38, 36, 33))
    pen = ImageDraw.Draw(sheet)

    def face(size):
        return ImageFont.truetype("/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf", size)
    for row, (letter, color, ends) in enumerate((("A", (11, 203, 123), "Skalka – Dejvická"), ("B", (246, 223, 30), "Zličín – Černý Most"), ("C", (230, 33, 31), "Háje – Ládví"))):
        top = row * 300
        pen.rectangle((0, top, 1200, top + 92), fill=color)
        pen.rectangle((0, top + 92, 1200, top + 98), fill=(250, 250, 248))
        ink = (20, 20, 20) if letter == "B" else (250, 250, 248)
        pen.text((290, top + 47), "Vlakový dispečer", font=face(62), fill=ink, anchor="lm")
        pen.rectangle((0, top, 250, top + 300), fill=(8, 8, 8))
        pen.text((125, top + 152), letter, font=face(250), fill=color, anchor="mm")
        pen.text((290, top + 200), ends, font=face(92), fill=(250, 250, 248), anchor="lm")
    pen.rectangle((0, 900, 1200, 1200), fill=(236, 236, 230))
    pen.text((330, 1050), "Východ", font=face(170), fill=(24, 24, 24), anchor="lm")
    pen.line((150, 1160, 150, 950), fill=(24, 24, 24), width=26)
    pen.line((70, 1030, 150, 945, 230, 1030), fill=(24, 24, 24), width=26, joint="curve")
    sheet.paste(coffee_front(), (0, 1200))
    sheet.save(STATIC / "signs.jpg", quality=92)


def plan_strip() -> None:
    """The plan of the tracks on paper above the monitors, the same tracks as on the screens."""
    scripts = PLAN.parent
    data, scheme = ((scripts / f"ghost_dispatch_{name}.lua").read_text(encoding="utf-8") for name in ("data", "scheme"))
    drawn = data.split("lines = {")[1].split("\n},")[0]
    lines = [[float(v) for v in row.split(",")] for row in re.findall(r"^\{([^}]+)\},$", drawn, re.M)]
    stations = [(code, float(s)) for code, s in re.findall(r'code = "(\w+)".* s = ([\d.]+)', data)]
    room = [(float(a), float(b)) for a, b in re.findall(r"\{(-?\d+), ([\d.]+)\}", scheme.split("local ROOM = {")[1].split("\nfunction")[0])]

    def whole(s):
        for (a, x), (b, y) in zip(room, room[1:]):
            if s <= b:
                return x + (y - x) * max(0.0, s - a) / (b - a)
        return 1.0
    image = Image.new("RGB", (1980, 160), (233, 227, 208))
    pen = ImageDraw.Draw(image)
    face = ImageFont.truetype("/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf", 20)
    wide, high = image.size

    def spot(s, lane):
        lane = .5 + (lane - .5) * (.4 if s < -500 else 1) if -.01 > lane or lane > 1.01 or s < -500 else lane
        return 20 + (wide - 40) * whole(s), high * (.3 + .4 * max(-.4, min(1.4, lane)))
    for points in lines:
        bends = list(zip(points[::2], points[1::2]))
        pen.line([spot(s, lane) for s, lane in bends], fill=(40, 40, 40), width=3)
    for code, s in stations:
        x = spot(s, .5)[0]
        pen.rectangle((x - 15, high * .5 - 12, x + 15, high * .5 + 12), fill=(233, 227, 208))
        pen.text((x, high * .5), code, font=face, fill=(40, 40, 40), anchor="mm")
    image.save(STATIC / "plan.png", optimize=True)


# ---- into the file of the game
def export(file_name: str, around: bool) -> dict[str, int]:
    """``around``: with the round wall, the floor and the ceiling to bump into."""
    graph = bpy.context.evaluated_depsgraph_get()
    parts: dict[str, tuple[list, list, dict]] = {}
    names = list(PALETTE)
    for thing in scene.objects:
        name = thing.data.materials[0].name
        section = SURFACES[name][0] if name in SURFACES else "palette" if name in PALETTE else name
        far = sorted(c[1] - c[0] for c in ((min(v[i] for v in thing.bound_box) * thing.matrix_world.to_scale()[i], max(v[i] for v in thing.bound_box) * thing.matrix_world.to_scale()[i]) for i in range(3)))
        # Every light with shadows draws again what throws them; of what is thin or small none is seen.
        if section not in GLOWS and section not in {"wall", "ceiling", "carpet", "desktop", "house"} and (far[1] < .13 or far[0] < .008):
            section += "_small"
        points, corners, known = parts.setdefault(section, ([], [], {}))
        ready = thing.evaluated_get(graph)
        mesh = ready.to_mesh()
        mesh.calc_loop_triangles()
        normals = mesh.corner_normals
        turn = thing.matrix_world.to_3x3().inverted_safe().transposed()
        layer = mesh.uv_layers.active.data if len(mesh.uv_layers) else None
        spot = names.index(name) if name in PALETTE else 0
        box_of = [V(c) for c in thing.bound_box]
        size = [max(c[i] for c in box_of) - min(c[i] for c in box_of) for i in range(3)]
        shift = (len(points) * .37 % 1, len(points) * .61 % 1)          # no two things have the same piece of it
        for triangle in mesh.loop_triangles:
            if name in SURFACES:
                # Laid on from the side the face looks to, the grain along its longer edge.
                side = max(range(3), key=lambda i: abs(triangle.normal[i]))
                one, two = sorted((i for i in range(3) if i != side), key=lambda i: -size[i])
            for loop in triangle.loops:
                p = thing.matrix_world @ mesh.vertices[mesh.loops[loop].vertex_index].co
                n = (turn @ normals[loop].vector).normalized()
                if name in SURFACES:
                    q, metres = mesh.vertices[mesh.loops[loop].vertex_index].co, SURFACES[name][1]
                    uv = (q[one] / metres + shift[0], q[two] / metres + shift[1])
                elif name in PALETTE:
                    uv = ((spot % CELLS + .5) / CELLS, (spot // CELLS + .5) / CELLS)
                else:
                    uv = tuple(layer[loop].uv) if layer else (.5, .5)
                key = (round(p.x * 1e4), round(-p.y * 1e4), round(p.z * 1e4), round(n.x * 127), round(-n.y * 127), round(n.z * 127), round(uv[0], 4), round(uv[1], 4))
                if key not in known:
                    known[key] = len(points)
                    points.append(key)
                corners.append(known[key])
            if len(set(corners[-3:])) < 3:          # the tip of what a lathe made
                del corners[-3:]
        ready.to_mesh_clear()
    points, corners = [], []
    ring = 24                       # what one bumps into: the wall, the floor and the furniture
    def solid(corner):
        points.append((round(corner[0] * 1e4), round(-corner[1] * 1e4), round(corner[2] * 1e4), 0, 0, 127, 0, 0))
        return len(points) - 1
    for i in range(ring if around else 0):
        a, b = (2 * math.pi * k / ring for k in (i, i + 1))
        r = RADIUS - .1
        q = [solid((r * math.cos(t), r * math.sin(t), z)) for t, z in ((a, -.05), (b, -.05), (b, HIGH), (a, HIGH))]
        corners += [q[0], q[2], q[1], q[0], q[3], q[2], q[0], q[1], q[2], q[0], q[2], q[3]]
    for z in (0, HIGH) if around else ():
        q = [solid((x * 8, y * 8, z)) for x, y in ((-1, -1), (1, -1), (1, 1), (-1, 1))]
        corners += [q[0], q[1], q[2], q[0], q[2], q[3], q[0], q[2], q[1], q[0], q[3], q[2]]
    for matrix, (sx, sy, sz) in solids:
        q = [solid(matrix @ V((i * sx / 2, j * sy / 2, k * sz / 2))) for i in (-1, 1) for j in (-1, 1) for k in (-1, 1)]
        for a, b, c, d in ((0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6), (0, 2, 6, 4), (1, 5, 7, 3)):
            corners += [q[a], q[b], q[c], q[a], q[c], q[d]]
    for outline in bumpers:
        q = [solid(corner) for corner in outline]
        for k in range(1, len(q) - 1):
            corners += [q[0], q[k], q[k + 1], q[0], q[k + 1], q[k]]
    parts["solid"] = (points, corners, {})
    counts = {}
    with open(STATIC / file_name, "wb") as file:
        for section, (points, corners, _) in sorted(parts.items()):
            # A corner has two bytes, so a large section is cut.
            start = 0
            while start < len(corners):
                own: dict[int, int] = {}
                part = []
                while start < len(corners) and len(own) < 65000:
                    for index in corners[start:start + 3]:
                        part.append(own.setdefault(index, len(own)))
                    start += 3
                kept = [points[index] for index in own]
                us, vs = [p[6] for p in kept], [p[7] for p in kept]
                u0, v0, du, dv = min(us), min(vs), max(us) - min(us) or 1, max(vs) - min(vs) or 1
                label = section.encode()
                file.write(bytes([len(label)]) + label + struct.pack("<IIffff", len(kept), len(part), u0, du, v0, dv))
                for p in kept:
                    for value in p[:3]:
                        file.write(value.to_bytes(3, "little", signed=True))
                    file.write(struct.pack("<bbbHH", *p[3:6], round((p[6] - u0) / du * 65535), round((p[7] - v0) / dv * 65535)))
                file.write(struct.pack(f"<{len(part)}H", *part))
                counts[section] = counts.get(section, 0) + len(part) // 3
    return counts


def lua(value) -> str:
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, dict):
        return "{" + ", ".join(f"{key} = {lua(item)}" for key, item in value.items()) + "}"
    if isinstance(value, (tuple, list)):
        return "{" + ", ".join(map(lua, value)) + "}"
    return f'"{value}"' if isinstance(value, str) else f"{value:g}"


if __name__ == "__main__":
    room()
    televisions()
    desk(90, True, "line_a")
    desk(150, False, "line_c")
    desk(30, False, "line_b")
    bpy.context.view_layer.update()
    pictures(Path(sys.argv[1]) if len(sys.argv) > 1 else Path("."))
    plan_strip()
    counts = export("hall.bin", True)
    out = ["-- Made by _analysis/build_dispatch_hall.py, do not edit. Centimetres from the middle of the hall.", "return {",
           f"radius = {RADIUS * 100:g}, high = {HIGH * 100:g},", "-- where the dispatcher of line A works, and where one comes in", 
           "seat = {x = 0, y = -365, z = 0}, door = {x = 0, y = 540, z = 0},",
           f"radio = {lua(radio)},", f"televisions = {lua(watched)},",
           f"terrace = {{turn = {TERRACE}, high = {RISE * 400:g}}},", "monitors = {"]
    out += [lua(item) + "," for item in monitors] + ["},", "lights = {"] + [lua(item) + "," for item in lights] + ["},", "}"]
    PLAN.write_text("\n".join(out) + "\n", encoding="utf-8", newline="\n")
    print(counts, sum(counts.values()), (STATIC / "hall.bin").stat().st_size)
