local ue = require("ghost_unreal")
local can = {}

-- The game has no spray can, so this one is turned here like on a lathe and
-- dressed in the pictures of static/spray (made by _analysis/build_spray_can.py).
-- It stands on z = 0, sprays along +X and measures 6.5 x 19 cm like a real one.
local MATERIAL = "/Game/60sLivingRoom/Materials/M_Master.M_Master"
local SPARE_MATERIAL = "/Game/Electrical_Boxes_PBR/Materials/BaseMaterial.BaseMaterial"
local NAMES = {[MATERIAL] = {"base_color", "Normal", "OccRoughMetal"},
    [SPARE_MATERIAL] = {"Base Color", "Normal", "OcclusionRoughnessMetallic"}}
local SEGMENTS = 40
can.HEIGHT = 18.9
can.NOZZLE = {x = 1.05, y = 0, z = 18.45}

-- Radius, height and the row of the picture (0 to 1). A repeated point is a
-- sharp edge; the others are shaded smoothly.
local LABEL_TOP, LABEL_BOTTOM = 0.0469, 0.9609
local METAL = {
    -- the hollow bottom and its rolled rim
    {0.01, 0.95, 0.97}, {1.2, 0.85, 0.975}, {2.2, 0.5, 0.98}, {2.75, 0.02, 0.985}, {2.75, 0.02, 0.985},
    {2.95, 0.0, 0.985}, {3.15, 0.08, 0.98}, {3.24, 0.25, 0.975}, {3.2, 0.42, 0.97}, {3.08, 0.52, 0.965}, {3.08, 0.52, 0.965},
    -- the printed cylinder
    {3.15, 0.66, LABEL_BOTTOM}, {3.16, 0.8, 0.952}, {3.16, 5.0, 0.68}, {3.16, 9.6, 0.38}, {3.16, 14.3, 0.056}, {3.14, 14.45, LABEL_TOP},
    -- drawn in at the shoulder, then the upper seam
    {3.05, 14.75, 0.04}, {2.9, 14.98, 0.036}, {2.86, 15.1, 0.034}, {2.86, 15.1, 0.034},
    {3.02, 15.13, 0.032}, {3.12, 15.28, 0.03}, {3.1, 15.46, 0.028}, {2.96, 15.56, 0.026}, {2.8, 15.5, 0.024}, {2.76, 15.36, 0.022}, {2.76, 15.36, 0.022},
    -- the dome with the cup of the valve
    {2.6, 15.62, 0.02}, {2.3, 16.0, 0.017}, {1.95, 16.33, 0.014}, {1.6, 16.56, 0.012}, {1.42, 16.63, 0.011}, {1.42, 16.63, 0.011},
    {1.5, 16.74, 0.01}, {1.52, 16.9, 0.009}, {1.42, 17.03, 0.008}, {1.26, 17.04, 0.007}, {1.16, 16.92, 0.006}, {1.1, 16.72, 0.005},
    {0.85, 16.66, 0.004}, {0.6, 16.72, 0.004}, {0.5, 16.9, 0.003}, {0.46, 17.3, 0.002}, {0.01, 17.32, 0.001},
}
-- A ring of the paint's color under the seam, so the can is told from others.
local RING = {{3.165, 13.55, 0.5}, {3.2, 13.6, 0.5}, {3.2, 14.2, 0.5}, {3.165, 14.25, 0.5}}
local CAP = {
    {0.72, 17.2, 0.5}, {0.98, 17.2, 0.5}, {0.98, 17.2, 0.5}, {1.02, 17.26, 0.5}, {1.02, 17.62, 0.5}, {0.98, 17.68, 0.5}, {0.98, 17.68, 0.5},
    {0.86, 17.72, 0.5}, {0.86, 17.72, 0.5}, {0.88, 18.6, 0.5}, {0.84, 18.78, 0.5}, {0.72, 18.88, 0.5}, {0.6, 18.86, 0.5}, {0.35, 18.74, 0.5}, {0.01, 18.7, 0.5},
}

-- The marker is turned the same way: it stands on its end, the nib is on top.
-- The row of its picture is the height itself.
can.MARKER_HEIGHT = 13
local MARKER = {
    {0.01, 0}, {0.6, 0.02}, {0.74, 0.12}, {0.78, 0.3}, {0.78, 0.55}, {0.78, 0.55}, {0.92, 0.6}, {0.96, 0.7},
    {0.96, 8.9}, {0.93, 9.0}, {0.86, 9.02}, {0.86, 9.02}, {0.82, 9.1}, {0.8, 9.7}, {0.8, 10.3}, {0.74, 10.42}, {0.74, 10.42},
    {0.56, 10.6}, {0.5, 11.2}, {0.48, 11.7}, {0.42, 11.8}, {0.42, 11.8},
    {0.31, 11.82}, {0.31, 11.82}, {0.31, 12.4}, {0.29, 12.65}, {0.22, 12.86}, {0.12, 12.97}, {0.01, 13},
}
for _, point in ipairs(MARKER) do point[3] = 1 - point[2] / can.MARKER_HEIGHT end

local function builder()
    return {vertices = {}, normals = {}, uvs = {}, tangents = {}, triangles = {}}
end

local function vertex(mesh, x, y, z, nx, ny, nz, u, v)
    local index = #mesh.vertices
    mesh.vertices[index + 1] = {X = x, Y = y, Z = z}
    mesh.normals[index + 1] = {X = nx, Y = ny, Z = nz}
    mesh.uvs[index + 1] = {X = u, Y = v}
    local flat = math.sqrt(nx * nx + ny * ny)
    mesh.tangents[index + 1] = {TangentX = flat > 1e-6 and {X = ny / flat, Y = -nx / flat, Z = 0} or {X = 1, Y = 0, Z = 0}, bFlipTangentY = false}
    return index
end

local function triangle(mesh, a, b, c)
    local list = mesh.triangles
    list[#list + 1], list[#list + 2], list[#list + 3] = a, b, c
end

local function slope(a, b)
    local dr, dz = b[1] - a[1], b[2] - a[2]
    local length = math.sqrt(dr * dr + dz * dz)
    if length < 1e-6 then return nil end
    return dz / length, -dr / length
end

-- Rings of points around the axis; ``segments`` of them make a full turn.
function can.lathe(mesh, profile, segments)
    local before
    for index, point in ipairs(profile) do
        local last, following = profile[index - 1], profile[index + 1]
        local r1, z1, r2, z2
        if last then r1, z1 = slope(last, point) end
        if following then r2, z2 = slope(point, following) end
        local nr, nz = (r1 or 0) + (r2 or 0), (z1 or 0) + (z2 or 0)
        local length = math.sqrt(nr * nr + nz * nz)
        nr, nz = nr / length, nz / length
        local first = #mesh.vertices
        for step = 0, segments do
            local angle = 2 * math.pi * step / segments
            local c, s = math.cos(angle), math.sin(angle)
            vertex(mesh, point[1] * c, point[1] * s, point[2], nr * c, nr * s, nz, 0.25 - step / segments, point[3])
        end
        if before and r1 then
            for step = 0, segments - 1 do
                local a, b, c, d = before + step, before + step + 1, first + step, first + step + 1
                triangle(mesh, a, c, b)
                triangle(mesh, b, c, d)
            end
        end
        before = first
    end
    return mesh
end

-- The hole the paint comes from: a short tube in the cap and its dark bottom.
local function tube(mesh, radius, from, to, z, v, segments)
    local rows = {}
    for row, x in ipairs({from, to}) do
        rows[row] = #mesh.vertices
        for step = 0, segments do
            local angle = 2 * math.pi * step / segments
            local c, s = math.cos(angle), math.sin(angle)
            vertex(mesh, x, radius * c, z + radius * s, 0, c, s, 0.5, v)
        end
    end
    for step = 0, segments - 1 do
        triangle(mesh, rows[1] + step, rows[2] + step, rows[1] + step + 1)
        triangle(mesh, rows[1] + step + 1, rows[2] + step, rows[2] + step + 1)
    end
end

local function disc(mesh, radius, x, z, u, v, segments)
    local middle = vertex(mesh, x, 0, z, 1, 0, 0, u, v)
    for step = 0, segments do
        local angle = 2 * math.pi * step / segments
        vertex(mesh, x, radius * math.cos(angle), z + radius * math.sin(angle), 1, 0, 0, u, v)
    end
    for step = 1, segments do triangle(mesh, middle, middle + step + 1, middle + step) end
end

-- Two materials: the printed metal and the colored plastic.
function can.shape()
    local metal, plastic = can.lathe(builder(), METAL, SEGMENTS), can.lathe(builder(), CAP, 28)
    can.lathe(plastic, RING, SEGMENTS)
    tube(plastic, 0.26, 0.7, 0.97, can.NOZZLE.z, 0.5, 14)
    disc(plastic, 0.26, 0.97, can.NOZZLE.z, 0.5, 0.5, 14)
    disc(metal, 0.13, 0.975, can.NOZZLE.z, 0.02, 0.992, 12)
    return {metal, plastic}
end

can.builder, can.vertex, can.triangle = builder, vertex, triangle

local shapes = {}
function can.add_section(component, index, mesh)
    return ue.call(component, "CreateMeshSection_LinearColor", index, mesh.vertices, mesh.triangles, mesh.normals, mesh.uvs, {}, {}, {}, {},
        mesh.tangents, false, false)
end

-- A picture written by the SDK. It lives as long as a material uses it.
function can.picture(world, path)
    local library = ue.object("/Script/Engine.Default__KismetRenderingLibrary")
    if not library or type(path) ~= "string" or path == "" then return nil end
    local texture = ue.result(library, "ImportFileAsTexture2D", world, path)
    return ue.valid(texture) and texture or nil
end

function can.material(now)
    for _, path in ipairs({MATERIAL, SPARE_MATERIAL}) do
        local found = ue.object(path)
        if found then return found, NAMES[path] end
    end
    if now >= (can.retry or 0) then
        can.retry = now + 5000
        if LoadAsset then pcall(LoadAsset, (MATERIAL:match("^[^.]+"))) end
    end
end

function can.reset()
    can.retry = nil
end

-- The pictures for one thing from the paths of all of them.
function can.look(all, marker, paint)
    if type(all) ~= "table" then return nil end
    if marker then return {marker = all.marker, marker_orm = all.marker_orm, normal = all.normal} end
    return {base = all.base, orm = all.orm, normal = all.normal, plastic = all.plastic, paint = paint or all.paint}
end

-- ``look`` has the paths of the pictures: base, orm, normal, plastic, paint, or
-- ``marker`` and marker_orm when it is the marker that should be made.
function can.create(world, look, pose, now)
    local parent, names = can.material(now)
    local kind = ue.object("/Script/ProceduralMeshComponent.ProceduralMeshComponent")
    if not parent or not kind or type(look) ~= "table" then return nil end
    local normal = can.picture(world, look.normal)
    local pictures = look.marker and {{can.picture(world, look.marker), normal, can.picture(world, look.marker_orm)}}
        or {{can.picture(world, look.base), normal, can.picture(world, look.orm)},
        {can.picture(world, look.paint), normal, can.picture(world, look.plastic)}}
    for _, list in ipairs(pictures) do
        for index = 1, 3 do if not list[index] then return nil end end
    end
    local actor = ue.spawn(world, "StaticMeshActor", pose)
    if not actor then return nil end
    local component = ue.result(actor, "AddComponentByClass", kind, false, ue.IDENTITY, false)
    if not ue.valid(component) then
        ue.destroy(actor)
        return nil
    end
    local kind_of = look.marker and "marker" or "can"
    shapes[kind_of] = shapes[kind_of] or (look.marker and {can.lathe(builder(), MARKER, 28)} or can.shape())
    ue.call(component, "SetCollisionEnabled", 0)
    ue.call(component, "SetReceivesDecals", false)
    for index, mesh in ipairs(shapes[kind_of]) do
        if not can.add_section(component, index - 1, mesh) then
            ue.destroy(actor)
            return nil
        end
        local material = ue.result(component, "CreateDynamicMaterialInstance", index - 1, parent, FName("None"))
        for slot, name in ipairs(names) do
            ue.call(material, "SetTextureParameterValue", FName(name), pictures[index][slot])
        end
    end
    return actor, component
end

return can
