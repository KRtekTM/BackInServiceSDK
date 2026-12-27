local set = {}

-- Boxes with fireworks on a pallet, tubes for the big shots, a crate of
-- firecrackers and the device that fires them, dressed in the pictures of
-- static/fireworks (made by _analysis/build_fireworks.py). In cm; X runs from the
-- pallet to the device and the grass is z = 0.
local DEVICE_X, DESK_Z = 525, 62
set.DEVICE_X = DEVICE_X

-- Places in the picture, in its pixels.
local function area(left, top, right, bottom) return {(left + 3) / 2048, (top + 3) / 2048, (right - 3) / 2048, (bottom - 3) / 2048} end
local TUBES, WOOD = area(0, 1024, 512, 1536), area(512, 1024, 1024, 1536)
local PANEL, LID = area(1024, 1024, 1792, 1536), area(1024, 1536, 1792, 2048)
local BLACK, METAL, RED, PIPE = area(0, 1536, 256, 1792), area(256, 1536, 512, 1792), area(0, 1792, 256, 2048), area(256, 1792, 512, 2048)
local CABLE, FUSE, BRASS = area(768, 1536, 856, 1792), area(856, 1536, 940, 1792), area(940, 1536, 1024, 1792)
local STICK, CRATE = area(512, 1536, 768, 1792), area(512, 1792, 1024, 2048)

-- Where the shots leave: four boxes, the tubes and the crate.
set.BOXES = {
    {x = 6, y = -108, z = 52, wide = 48, deep = 44, high = 38, yaw = 4, paper = {0, 0}},
    {x = 8, y = -54, z = 48, wide = 44, deep = 44, high = 34, yaw = -3, paper = {1024, 0}},
    {x = 5, y = 0, z = 56, wide = 44, deep = 44, high = 42, yaw = 5, paper = {0, 512}},
    {x = 8, y = 54, z = 46, wide = 48, deep = 46, high = 32, yaw = -4, paper = {1024, 512}},
    {x = -44, y = -10, z = 84},
    {x = 8, y = 109, z = 42},
}
local PALLET_Z = 14

local function builder() return {vertices = {}, normals = {}, uvs = {}, tangents = {}, triangles = {}} end
local function minus(a, b) return {a[1] - b[1], a[2] - b[2], a[3] - b[3]} end
local function cross(a, b) return {a[2] * b[3] - a[3] * b[2], a[3] * b[1] - a[1] * b[3], a[1] * b[2] - a[2] * b[1]} end
local function dot(a, b) return a[1] * b[1] + a[2] * b[2] + a[3] * b[3] end
local function unit(a)
    local length = math.sqrt(dot(a, a))
    return length > 1e-9 and {a[1] / length, a[2] / length, a[3] / length} or {0, 0, 1}
end

local function vertex(mesh, point, normal, u, v, right, down)
    local index = #mesh.vertices + 1
    mesh.vertices[index] = {X = point[1], Y = point[2], Z = point[3]}
    mesh.normals[index] = {X = normal[1], Y = normal[2], Z = normal[3]}
    mesh.uvs[index] = {X = u, Y = v}
    mesh.tangents[index] = {TangentX = {X = right[1], Y = right[2], Z = right[3]}, bFlipTangentY = dot(cross(normal, right), down) < 0}
    return index - 1
end

local function triangles(mesh, ...)
    local list = mesh.triangles
    for _, index in ipairs({...}) do list[#list + 1] = index end
end

-- A flat piece by its corners as it is looked at: left and right at the top, right
-- and left at the bottom.
local function quad(mesh, a, b, c, d, picture)
    local right, down = unit(minus(b, a)), unit(minus(d, a))
    local normal = unit(cross(right, down))
    local i = vertex(mesh, a, normal, picture[1], picture[2], right, down)
    vertex(mesh, b, normal, picture[3], picture[2], right, down)
    vertex(mesh, c, normal, picture[3], picture[4], right, down)
    vertex(mesh, d, normal, picture[1], picture[4], right, down)
    triangles(mesh, i, i + 3, i + 2, i, i + 2, i + 1)
end

-- ``pictures`` are for the front (+X), the left side (+Y), the back, the right side
-- and the top; ``tilt`` in degrees leans the top of the box backwards.
local function box(mesh, x, y, z, deep, wide, high, yaw, pictures, tilt)
    local c, s = math.cos(math.rad(yaw)), math.sin(math.rad(yaw))
    local ct, st = math.cos(math.rad(tilt or 0)), math.sin(math.rad(tilt or 0))
    local function at(px, py, pz)
        px, py = px * deep / 2, py * wide / 2
        pz = pz * high
        px, pz = px * ct - pz * st, pz * ct + px * st
        return {x + px * c - py * s, y + px * s + py * c, z + pz}
    end
    local function picture(index) return pictures[index] or pictures[1] end
    quad(mesh, at(1, 1, 1), at(1, -1, 1), at(1, -1, 0), at(1, 1, 0), picture(1))
    quad(mesh, at(-1, 1, 1), at(1, 1, 1), at(1, 1, 0), at(-1, 1, 0), picture(2))
    quad(mesh, at(-1, -1, 1), at(-1, 1, 1), at(-1, 1, 0), at(-1, -1, 0), picture(3))
    quad(mesh, at(1, -1, 1), at(-1, -1, 1), at(-1, -1, 0), at(1, -1, 0), picture(4))
    quad(mesh, at(-1, 1, 1), at(-1, -1, 1), at(1, -1, 1), at(1, 1, 1), picture(5))
    quad(mesh, at(1, 1, 0), at(1, -1, 0), at(-1, -1, 0), at(-1, 1, 0), picture(3))
end

-- A turned thing standing at a place: radius and height of its outline from the
-- bottom on the outside.
local function turned(mesh, x, y, z, line, sides, picture)
    for row = 1, #line - 1 do
        local a, b = line[row], line[row + 1]
        local first = #mesh.vertices
        local slope = unit({b[2] - a[2], 0, a[1] - b[1]})
        local v1 = picture[4] + (picture[2] - picture[4]) * (row - 1) / (#line - 1)
        local v2 = picture[4] + (picture[2] - picture[4]) * row / (#line - 1)
        for side = 0, sides do
            local angle = 2 * math.pi * side / sides
            local cs, sn = math.cos(angle), math.sin(angle)
            local normal, right = {slope[1] * cs, slope[1] * sn, slope[3]}, {sn, -cs, 0}
            local down = {(a[1] - b[1]) * cs, (a[1] - b[1]) * sn, a[2] - b[2]}
            local u = picture[1] + (picture[3] - picture[1]) * (1 - side / sides)
            vertex(mesh, {x + a[1] * cs, y + a[1] * sn, z + a[2]}, normal, u, v1, right, down)
            vertex(mesh, {x + b[1] * cs, y + b[1] * sn, z + b[2]}, normal, u, v2, right, down)
        end
        for side = 0, sides - 1 do
            local i = first + side * 2
            triangles(mesh, i, i + 1, i + 2, i + 1, i + 3, i + 2)
        end
    end
end

-- A cable or a rod through points, joined smoothly when there are more of them.
local function rod(mesh, points, radius, sides, picture, steps)
    local places, count = {}, #points
    for index = 1, count - 1 do
        local a, b, c, d = points[index - 1] or points[index], points[index], points[index + 1], points[index + 2] or points[index + 1]
        for step = 0, steps - 1 do
            local t, p = step / steps, {}
            for axis = 1, 3 do
                p[axis] = 0.5 * (2 * b[axis] + (c[axis] - a[axis]) * t + (2 * a[axis] - 5 * b[axis] + 4 * c[axis] - d[axis]) * t * t
                    + (3 * b[axis] - a[axis] - 3 * c[axis] + d[axis]) * t * t * t)
            end
            places[#places + 1] = p
        end
    end
    places[#places + 1] = points[count]
    local first = #mesh.vertices
    for index, place in ipairs(places) do
        local along = unit(minus(places[math.min(#places, index + 1)], places[math.max(1, index - 1)]))
        local aside = unit(cross(math.abs(along[3]) > 0.9 and {1, 0, 0} or {0, 0, 1}, along))
        local above = cross(along, aside)
        for side = 0, sides do
            local angle = 2 * math.pi * side / sides
            local cs, sn = math.cos(angle), math.sin(angle)
            local normal = {aside[1] * cs + above[1] * sn, aside[2] * cs + above[2] * sn, aside[3] * cs + above[3] * sn}
            vertex(mesh, {place[1] + normal[1] * radius, place[2] + normal[2] * radius, place[3] + normal[3] * radius}, normal,
                picture[1] + (picture[3] - picture[1]) * side / sides, picture[2] + (picture[4] - picture[2]) * (index % 2), along, cross(along, normal))
        end
    end
    for index = 0, #places - 2 do
        for side = 0, sides - 1 do
            local a = first + index * (sides + 1) + side
            local b = a + sides + 1
            triangles(mesh, a, b, a + 1, a + 1, b, b + 1)
        end
    end
end

local function same(picture) return {picture, picture, picture, picture, picture} end

local function boxes_shape()
    local mesh = builder()
    for _, y in ipairs({-122, 0, 122}) do box(mesh, 0, y, 0, 136, 10, 11, 0, same(WOOD)) end
    for index = 0, 6 do
        box(mesh, -58 + index * 19.4, 0, 11, 16.5, 276, 3, (index * 7 % 3 - 1) * 0.25, same(WOOD))
    end
    for index = 1, 4 do
        local b = set.BOXES[index]
        local faces = {}
        for face = 0, 3 do faces[face + 1] = area(b.paper[1] + 256 * face, b.paper[2], b.paper[1] + 256 * (face + 1), b.paper[2] + 512) end
        faces[5] = TUBES
        box(mesh, b.x, b.y, PALLET_Z, b.deep, b.wide, b.high, b.yaw, faces)
        -- The fuse along the front edge and over to the next box.
        local high, following = PALLET_Z + b.high, set.BOXES[index + 1]
        rod(mesh, {{b.x + 23, b.y - 16, high - 6}, {b.x + 20, b.y - 8, high + 2.5}, {b.x + 17, b.y + 8, high + 1.5},
            {b.x + 21, b.y + 22, high + 3}, {b.x + 24, b.y + 27, high - 3},
            {following.x + 22, b.y + 32, PALLET_Z + (following.high or 26) + 2}}, 0.45, 5, FUSE, 5)
    end
    return mesh
end

local function tubes_shape()
    local mesh = builder()
    local rack = set.BOXES[5]
    for side = -1, 1, 2 do
        box(mesh, rack.x + side * 9, rack.y, PALLET_Z + 6, 2.4, 118, 9, 0, same(WOOD))
        box(mesh, rack.x + side * 9, rack.y, PALLET_Z + 42, 2.4, 118, 9, 0, same(WOOD))
        box(mesh, rack.x, rack.y + side * 60, PALLET_Z, 24, 2.6, 54, 0, same(WOOD))
    end
    for index = -2, 2 do
        local y = rack.y + index * 22
        turned(mesh, rack.x, y, PALLET_Z, {{7.2, 0}, {7.2, 68}, {7.5, 70}, {6.4, 70}, {6.2, 66}, {6.2, 30}, {0.1, 30}}, 18, PIPE)
        turned(mesh, rack.x, y, PALLET_Z + 60, {{7.35, 0}, {7.35, 4}}, 18, index % 2 == 0 and RED or METAL)
        rod(mesh, {{rack.x + 5.5, y + 2, PALLET_Z + 52}, {rack.x + 6.6, y + 2, PALLET_Z + 71}, {rack.x + 11, y + 5, PALLET_Z + 66}, {rack.x + 13, y + 9, PALLET_Z + 48}}, 0.4, 5, FUSE, 4)
    end
    -- The open crate with firecrackers.
    local crate = set.BOXES[6]
    for side = -1, 1, 2 do
        box(mesh, crate.x + side * 19, crate.y, PALLET_Z, 2, 46, 24, 0, {CRATE, WOOD, CRATE, WOOD, WOOD})
        box(mesh, crate.x, crate.y + side * 22, PALLET_Z, 36, 2, 24, 0, same(WOOD))
    end
    box(mesh, crate.x, crate.y, PALLET_Z, 36, 42, 3, 0, same(WOOD))
    for index = 0, 19 do
        local x, y = crate.x - 13.5 + index % 4 * 9, crate.y - 16.5 + index // 4 * 8.2
        local lean = (index * 5 % 7 - 3) * 0.35
        turned(mesh, x + lean, y, PALLET_Z + 3, {{3.4, 0}, {3.4, 22 + index * 3 % 5}, {0.1, 22 + index * 3 % 5}}, 12, STICK)
        local high = PALLET_Z + 25 + index * 3 % 5
        rod(mesh, {{x + lean, y, high}, {x + lean + 1, y + 0.6, high + 3}, {x + lean + 3, y + 1.6, high + 4.5}}, 0.3, 5, FUSE, 3)
    end
    return mesh
end

local PANEL_X, PANEL_Y, PANEL_Z = 19, 28.5, DESK_Z + 13.2
-- A place on the panel by the pixels of its picture.
local function on_panel(px, py, above)
    return DEVICE_X - PANEL_X + 2 * PANEL_X * py / 512, PANEL_Y - 2 * PANEL_Y * px / 768, PANEL_Z + (above or 0)
end

local function device_shape()
    local mesh = builder()
    -- Folding legs.
    for side = -1, 1, 2 do
        local y = side * 26
        rod(mesh, {{DEVICE_X - 21, y, 0}, {DEVICE_X + 17, y, DESK_Z - 1}}, 1.3, 8, METAL, 1)
        rod(mesh, {{DEVICE_X + 21, y - side * 3, 0}, {DEVICE_X - 17, y - side * 3, DESK_Z - 1}}, 1.3, 8, METAL, 1)
        rod(mesh, {{DEVICE_X + side * 17, -30, DESK_Z - 1.2}, {DEVICE_X + side * 17, 30, DESK_Z - 1.2}}, 1.3, 8, METAL, 1)
        rod(mesh, {{DEVICE_X + side * 20, -27, 2}, {DEVICE_X + side * 20, 27, 2}}, 1.3, 8, METAL, 1)
    end
    -- The case and its open lid.
    box(mesh, DEVICE_X, 0, DESK_Z, 44, 63, 12.5, 0, same(BLACK))
    for side = -1, 1, 2 do
        box(mesh, DEVICE_X + side * 21.2, 0, DESK_Z + 10.8, 2.6, 64.4, 3.2, 0, same(METAL))
        box(mesh, DEVICE_X, side * 31.2, DESK_Z + 10.8, 42, 2.4, 3.2, 0, same(METAL))
        box(mesh, DEVICE_X + 22.4, side * 20, DESK_Z + 5, 1.2, 5, 7, 0, same(METAL))
        turned(mesh, DEVICE_X - 22, side * 20, DESK_Z + 11, {{1.4, 0}, {1.4, 5}, {0.1, 5}}, 10, METAL)
    end
    quad(mesh, {on_panel(0, 0)}, {on_panel(768, 0)}, {on_panel(768, 512)}, {on_panel(0, 512)}, PANEL)
    local tilt = 14
    box(mesh, DEVICE_X - 25, 0, DESK_Z + 14, 5, 63, 41, 0, {LID, BLACK, BLACK, BLACK, BLACK}, tilt)
    -- The big button, the key and the aerial.
    local x, y, z = on_panel(590, 386)
    turned(mesh, x, y, z, {{6.1, 0}, {6.1, 1.2}, {5.2, 1.6}}, 24, METAL)
    turned(mesh, x, y, z + 1.2, {{4.9, 0}, {4.9, 1.7}, {4.4, 2.5}, {3, 3.1}, {0.1, 3.3}}, 24, RED)
    x, y, z = on_panel(86, 404)
    turned(mesh, x, y, z, {{2.6, 0}, {2.6, 0.8}, {1.5, 1.1}, {1.5, 1.9}, {0.1, 1.9}}, 16, METAL)
    box(mesh, x, y, z + 1.7, 0.5, 2.6, 3.6, 25, same(BRASS))
    rod(mesh, {{DEVICE_X - 14, -32.5, DESK_Z + 6}, {DEVICE_X - 14, -34.5, DESK_Z + 14}, {DEVICE_X - 15, -35, DESK_Z + 66}}, 0.45, 6, BLACK, 3)
    turned(mesh, DEVICE_X - 15, -35, DESK_Z + 65, {{0.1, 0}, {0.9, 0.6}, {0.9, 2}, {0.1, 2.6}}, 8, RED)
    -- A cable to every place that shoots, lying in the grass.
    for index, b in ipairs(set.BOXES) do
        local out = (index - 3.5) * 7
        local function wave(n) return 11 * math.sin(index * 2.1 + n * 1.9) end
        local from = index == 5 and {b.x + 11, b.y - 50, 40} or {b.x + 25, b.y, PALLET_Z + 12}
        rod(mesh, {from, {from[1] + 20, from[2] + 2, 27}, {b.x + 62, b.y + wave(1), 11}, {170, b.y * 0.72 + wave(2), 13 + 3 * math.sin(index)},
            {280, b.y * 0.42 + wave(3), 10}, {390, b.y * 0.2 + wave(4), 14}, {470, out + wave(5) * 0.4, 12},
            {DEVICE_X - 33, out * 0.8, 24}, {DEVICE_X - 29, out * 0.7, DESK_Z - 2}, {DEVICE_X - 22, out * 0.7, DESK_Z + 6}}, 0.75, 6, CABLE, 6)
    end
    return mesh
end

-- Simple boxes that nobody walks through.
local function wall_shape()
    local mesh = builder()
    box(mesh, 0, 0, 0, 136, 276, 52, 0, same(BLACK))
    box(mesh, DEVICE_X, 0, 0, 46, 66, DESK_Z + 34, 0, same(BLACK))
    return mesh
end

-- What shines on the panel, see ghost_fireworks.lua for its colors.
local function lamps_shape()
    local mesh = builder()
    local star = {256 / 512, 0, 1, 0.5}
    local function lamp(px, py, size)
        local x, y, z = on_panel(px, py, 0.25)
        quad(mesh, {x - size, y + size, z}, {x - size, y - size, z}, {x + size, y - size, z}, {x + size, y + size, z}, star)
    end
    for index = 0, 11 do lamp(62 + index % 6 * 62, 128 + index // 6 * 104, 1.1) end
    for index = 0, 2 do lamp(206, 356 + index * 44, 1.2) end
    return mesh
end

-- Two digits of the display; nil is a dash.
function set.digits(number)
    local mesh = builder()
    for place = 0, 1 do
        local digit = number and math.floor(number / (place == 0 and 10 or 1)) % 10 or 10
        local left, right = 492 + place * 96, 566 + place * 96
        local picture = {digit * 42 / 512, 132 / 256, (digit * 42 + 42) / 512, 254 / 256}
        local ax, ay, az = on_panel(left, 72, 0.25)
        local bx, by = on_panel(right, 202)
        quad(mesh, {ax, ay, az}, {ax, by, az}, {bx, by, az}, {bx, ay, az}, picture)
    end
    return mesh
end

set.SHAPES = {boxes = boxes_shape, tubes = tubes_shape, device = device_shape, wall = wall_shape, lamps = lamps_shape}
return set
