local ue = require("ghost_unreal")
local can = require("ghost_can")
local sky = require("ghost_fireworks_sky")
local shape = {}
local SHINING = "/Engine/EngineMaterials/Widget3DPassThrough.Widget3DPassThrough"
local THROUGH = "/Engine/EngineMaterials/Widget3DPassThrough_Translucent.Widget3DPassThrough_Translucent"
-- How bright the parts are, from the display on.
local LIGHT = {0.55, 2, 2, 0.3}

-- The hand-held radio. The game has none, so it is put together here and dressed
-- in the pictures of static/handset (made by _analysis/build_handset.py, which
-- has the same measures). It stands on z = 0, its front with the display looks
-- along +X. All sizes are in centimetres.
local WIDE, DEEP, TALL, CORNER = 5.6, 3.4, 12.0, 0.9
local PRINTED = 960 / 1024                 -- the rows of the picture with the body
shape.TALL, shape.WIDE, shape.DEEP, shape.CORNER = TALL, WIDE, DEEP, CORNER
-- The plain patches under the body, and the lamps beside the display.
local function patch(number) return {(number * 128 + 64) / 1024, 0.98} end
local RUBBER, PLASTIC, ORANGE, METAL, WHITE = patch(0), patch(1), patch(2), patch(3), patch(4)
local GREEN, RED = {0.85, 0.14}, {0.95, 0.14}

-- How far the body is drawn in at a height.
local BODY = {
    {0.55, 0}, {0.3, 0.03}, {0.1, 0.16}, {0, 0.45}, {0, 0.45}, {0, 0.88}, {0, 0.88}, {0.07, 0.92}, {0.07, 1.0}, {0, 1.04}, {0, 1.04},
    {0, 9.62}, {0, 11.3}, {0.05, 11.6}, {0.2, 11.85}, {0.42, 11.98}, {0.55, 12},
}
local ANTENNA = {
    {0.72, 0}, {0.72, 0.5}, {0.72, 0.5}, {0.62, 0.62}, {0.62, 0.62}, {0.62, 0.8}, {0.62, 0.8}, {0.5, 0.95}, {0.58, 1.1}, {0.48, 1.3}, {0.56, 1.5}, {0.46, 1.7},
    {0.54, 1.9}, {0.45, 2.1}, {0.45, 2.1}, {0.42, 5}, {0.38, 7.6}, {0.38, 7.6}, {0.44, 7.75}, {0.46, 8.2}, {0.4, 8.5}, {0.22, 8.68}, {0.01, 8.72},
}
local function knob(radius, height)
    return {{radius + 0.06, 0}, {radius + 0.06, 0.12}, {radius + 0.06, 0.12}, {radius, 0.16}, {radius, 0.16}, {radius - 0.05, height - 0.12},
        {radius - 0.16, height}, {radius - 0.16, height}, {0.01, height}}
end

local function cross(a, b)
    return {a[2] * b[3] - a[3] * b[2], a[3] * b[1] - a[1] * b[3], a[1] * b[2] - a[2] * b[1]}
end

-- Adds a triangle so that it is seen from the side its normals point to.
local function face(mesh, a, b, c)
    local p, q, r, n = mesh.vertices[a + 1], mesh.vertices[b + 1], mesh.vertices[c + 1], mesh.normals[a + 1]
    local way = cross({q.X - p.X, q.Y - p.Y, q.Z - p.Z}, {r.X - p.X, r.Y - p.Y, r.Z - p.Z})
    if way[1] * n.X + way[2] * n.Y + way[3] * n.Z > 0 then b, c = c, b end
    can.triangle(mesh, a, b, c)
end

local function quad(mesh, a, b, c, d)
    face(mesh, a, b, c)
    face(mesh, a, c, d)
end

-- The outline from the middle of the back over the +Y side and the front.
local function outline()
    local points, x, y = {{-DEEP / 2 + CORNER, 0, -1, 0, 0}}, DEEP / 2 - CORNER, WIDE / 2 - CORNER
    local around = 0
    local function add(cx, cy, angle)
        local last = points[#points]
        local nx, ny = math.cos(math.rad(angle)), math.sin(math.rad(angle))
        local dx, dy = cx + nx * CORNER - last[1] - last[3] * CORNER, cy + ny * CORNER - last[2] - last[4] * CORNER
        around = around + math.sqrt(dx * dx + dy * dy)
        points[#points + 1] = {cx, cy, nx, ny, around}
    end
    for _, corner in ipairs({{-x, y, 180}, {x, y, 90}, {x, -y, 0}, {-x, -y, -90}}) do
        for step = 0, 6 do add(corner[1], corner[2], corner[3] - 15 * step) end
    end
    add(-x, 0, 180)
    for _, point in ipairs(points) do point[5] = point[5] / around end
    return points
end

local function body(mesh)
    local ring = outline()
    local before
    for index, row in ipairs(BODY) do
        local last, following = BODY[index - 1], BODY[index + 1]
        local out, up = 0, 0
        for _, pair in ipairs({{last or false, row}, {row, following or false}}) do
            if pair[1] and pair[2] then
                local dr, dz = pair[1][1] - pair[2][1], pair[2][2] - pair[1][2]
                local length = math.sqrt(dr * dr + dz * dz)
                if length > 1e-6 then out, up = out + dz / length, up - dr / length end
            end
        end
        local length = math.sqrt(out * out + up * up)
        out, up = out / length, up / length
        local first = #mesh.vertices
        for _, p in ipairs(ring) do
            local r = CORNER - row[1]
            can.vertex(mesh, p[1] + p[3] * r, p[2] + p[4] * r, row[2], p[3] * out, p[4] * out, up, p[5], math.max(0.004, (1 - row[2] / TALL) * PRINTED))
        end
        if before and row[2] - last[2] + math.abs(row[1] - last[1]) > 1e-6 then
            for step = 0, #ring - 2 do quad(mesh, before + step, before + step + 1, first + step + 1, first + step) end
        end
        before = first
    end
    for _, cap in ipairs({{0, -1, BODY[1][1]}, {TALL, 1, BODY[#BODY][1]}}) do
        local middle = can.vertex(mesh, 0, 0, cap[1], 0, 0, cap[2], table.unpack(PLASTIC))
        for _, p in ipairs(ring) do
            can.vertex(mesh, p[1] + p[3] * (CORNER - cap[3]), p[2] + p[4] * (CORNER - cap[3]), cap[1], 0, 0, cap[2], table.unpack(PLASTIC))
        end
        for step = 1, #ring - 1 do face(mesh, middle, middle + step, middle + step + 1) end
    end
end

-- Something turned, standing on top of the body.
local function turned(mesh, profile, x, y, z, segments, color)
    local rows = {}
    for index, row in ipairs(profile) do rows[index] = {row[1], row[2], 0} end
    local part, first = can.lathe(can.builder(), rows, segments), #mesh.vertices
    for index, v in ipairs(part.vertices) do
        local n = part.normals[index]
        can.vertex(mesh, v.X + x, v.Y + y, v.Z + z, n.X, n.Y, n.Z, color[1], color[2])
    end
    for _, index in ipairs(part.triangles) do mesh.triangles[#mesh.triangles + 1] = first + index end
end

-- A box with cut edges around its middle; ``half`` are halves of its sizes.
local function block(mesh, middle, half, cut, color)
    local at = {}
    for axis = 1, 3 do
        for corner = 0, 7 do
            local p, n = {}, {0, 0, 0}
            for other = 1, 3 do
                local sign = (corner >> (other - 1)) & 1 == 1 and 1 or -1
                p[other] = middle[other] + sign * (half[other] - (other == axis and 0 or cut))
                if other == axis then n[other] = sign end
            end
            at[axis * 8 + corner] = can.vertex(mesh, p[1], p[2], p[3], n[1], n[2], n[3], color[1], color[2])
        end
    end
    for axis = 1, 3 do
        local b, c = 1 << (axis % 3), 1 << ((axis + 1) % 3)
        local a = 1 << (axis - 1)
        for _, side in ipairs({0, a}) do
            quad(mesh, at[axis * 8 + side], at[axis * 8 + side + b], at[axis * 8 + side + b + c], at[axis * 8 + side + c])
        end
        -- The cut edges along this axis join the two other sides.
        local one, two = axis % 3 + 1, (axis + 1) % 3 + 1
        for _, corner in ipairs({0, b, c, b + c}) do
            quad(mesh, at[one * 8 + corner], at[one * 8 + corner + a], at[two * 8 + corner + a], at[two * 8 + corner])
        end
    end
    for corner = 0, 7 do face(mesh, at[8 + corner], at[16 + corner], at[24 + corner]) end
end

-- A flat picture just above the front.
local function sheet(mesh, half, bottom, top, right, first_row, last_row)
    local x, corners = DEEP / 2 + 0.012, {}
    for index, c in ipairs({{half, top, 0, first_row}, {-half, top, right, first_row}, {-half, bottom, right, last_row}, {half, bottom, 0, last_row}}) do
        corners[index] = can.vertex(mesh, x, c[1], c[2], 1, 0, 0, c[3], c[4])
    end
    quad(mesh, table.unpack(corners))
end

-- The radio itself, its display, the lamp waiting and speaking, and the light
-- behind the signs of the keys.
function shape.build()
    local solid, display, waiting, speaking, signs = can.builder(), can.builder(), can.builder(), can.builder(), can.builder()
    body(solid)
    turned(solid, ANTENNA, -0.35, 1.75, TALL - 0.02, 20, RUBBER)
    turned(solid, knob(0.72, 1.25), -0.1, -1.7, TALL - 0.02, 24, PLASTIC)
    turned(solid, knob(0.55, 0.95), -0.1, 0.05, TALL - 0.02, 24, PLASTIC)
    block(solid, {0.42, -1.7, TALL + 0.72}, {0.11, 0.05, 0.36}, 0.03, WHITE)
    block(solid, {0.3, 0.05, TALL + 0.55}, {0.11, 0.05, 0.25}, 0.03, WHITE)
    block(solid, {0, WIDE / 2 + 0.05, 8.1}, {0.62, 0.17, 1.2}, 0.08, ORANGE)
    block(solid, {0, WIDE / 2 + 0.03, 6.35}, {0.4, 0.12, 0.28}, 0.06, PLASTIC)
    -- The clip for the belt.
    block(solid, {-DEEP / 2 - 0.2, 0, 10.4}, {0.3, 0.9, 0.5}, 0.08, PLASTIC)
    block(solid, {-DEEP / 2 - 0.5, 0, 8.1}, {0.09, 0.85, 2.9}, 0.05, METAL)
    sheet(display, 1.72, 5.1, 6.7, 0.8, 0, 120 / 416)
    sheet(signs, 2.25, 0.8, 4.8, 1, 128 / 416, 1)
    for mesh, color in pairs({[waiting] = GREEN, [speaking] = RED}) do block(mesh, {DEEP / 2, -1.75, 11.1}, {0.07, 0.17, 0.1}, 0.04, color) end
    return {solid, display, waiting, speaking, signs}
end

local meshes, retry

local function materials(now)
    local solid, through = ue.object(SHINING), ue.object(THROUGH)
    if solid and through then return solid, through end
    if now < (retry or 0) then return nil end
    retry = now + 5000
    for _, path in ipairs({SHINING, THROUGH}) do
        if LoadAsset then pcall(LoadAsset, (path:match("^[^.]+"))) end
    end
end

function shape.reset() retry = nil end

-- The clock in the top row of the display. Its digits are those of the keys, which are in
-- the picture already, only dark and smaller; where they are in it follows from KEYS in
-- build_handset.py. Places on the display are in its own points, 256 x 120.
local CLOCK, INK = 5, 0.005
local MIDDLE, BASE = 128, 26                -- of the text on the display
local SMALLER = 16 / 21.6                   -- 16 points high, the digits of the keys have 21.6
local PITCH, COLON = 15.9 * SMALLER, 7
local DIGIT = {left = -9, right = 9, top = -23.2, bottom = 1.4}
local FULL = {59.5, 225}                    -- inside the stem of 1, where the color is full

local function digit_at(digit)
    local index = digit == 0 and 10 or digit - 1
    return 160 + (index % 3 - 1) * 100.98, 232.4 + (index // 3) * 55.44
end

function shape.time(text)
    local mesh, x = can.builder(), DEEP / 2 + 0.022
    local function box(left, top, right, bottom, u1, v1, u2, v2)
        local corners = {}
        for index, c in ipairs({{left, top, u1, v1}, {right, top, u2, v1}, {right, bottom, u2, v2}, {left, bottom, u1, v2}}) do
            corners[index] = can.vertex(mesh, x, 1.72 - c[1] * 3.44 / 256, 6.7 - c[2] * 1.6 / 120, 1, 0, 0, c[3] / 320, c[4] / 416)
        end
        quad(mesh, table.unpack(corners))
    end
    local wide = 0
    for letter in text:gmatch(".") do wide = wide + (letter == ":" and COLON or PITCH) end
    local at = MIDDLE - wide / 2
    for letter in text:gmatch(".") do
        local digit = tonumber(letter)
        if digit then
            local u, v = digit_at(digit)
            local middle = at + PITCH / 2
            box(middle + DIGIT.left * SMALLER, BASE + DIGIT.top * SMALLER, middle + DIGIT.right * SMALLER, BASE + DIGIT.bottom * SMALLER,
                u + DIGIT.left, v + DIGIT.top, u + DIGIT.right, v + DIGIT.bottom)
            at = at + PITCH
        else
            for _, bottom in ipairs({BASE, BASE - 8.5}) do
                box(at + COLON / 2 - 1.5, bottom - 3, at + COLON / 2 + 1.5, bottom, FULL[1], FULL[2], FULL[1], FULL[2])
            end
            at = at + COLON
        end
    end
    return mesh
end

-- ``text`` like 7:05, empty hides the clock. True when it is there.
function shape.show_time(component, text)
    if text == "" then
        ue.call(component, "SetMeshSectionVisible", CLOCK, false)
        return true
    end
    if not can.add_section(component, CLOCK, shape.time(text)) then return false end
    ue.call(component, "SetMeshSectionVisible", CLOCK, true)
    return true
end

-- ``look`` has the paths of the pictures: base, normal, orm and screen.
function shape.create(world, look, pose, now)
    local parent, names = can.material(now)
    local kind = ue.object("/Script/ProceduralMeshComponent.ProceduralMeshComponent")
    local shining, through = materials(now)
    if not parent or not kind or not shining or type(look) ~= "table" then return nil end
    local pictures = {can.picture(world, look.base), can.picture(world, look.normal), can.picture(world, look.orm)}
    local screen = can.picture(world, look.screen)
    if not pictures[1] or not pictures[2] or not pictures[3] or not screen then return nil end
    local actor = ue.spawn(world, "StaticMeshActor", pose)
    if not actor then return nil end
    local component = ue.result(actor, "AddComponentByClass", kind, false, ue.IDENTITY, false)
    if not ue.valid(component) then
        ue.destroy(actor)
        return nil
    end
    meshes = meshes or shape.build()
    ue.call(component, "SetCollisionEnabled", 0)
    ue.call(component, "SetReceivesDecals", false)
    for index, mesh in ipairs(meshes) do
        if not can.add_section(component, index - 1, mesh) then
            ue.destroy(actor)
            return nil
        end
        if index == 1 then
            local material = ue.result(component, "CreateDynamicMaterialInstance", 0, parent, FName("None"))
            for slot, name in ipairs(names) do ue.call(material, "SetTextureParameterValue", FName(name), pictures[slot]) end
        else
            local material = sky.shine(component, index - 1, index == 5 and through or shining, screen)
            local light = LIGHT[index - 1]
            if material then sky.color(material, light, light, light, 1) end
        end
    end
    -- The clock has nothing to show yet, but its color stays.
    local ink = sky.shine(component, CLOCK, through, screen)
    if ink then sky.color(ink, INK, INK * 2, INK, 1) end
    shape.speak(component, false)
    return actor, component
end

-- The lamp is green, and red while somebody speaks into it.
function shape.speak(component, on)
    ue.call(component, "SetMeshSectionVisible", 2, not on)
    ue.call(component, "SetMeshSectionVisible", 3, on)
end

return shape
