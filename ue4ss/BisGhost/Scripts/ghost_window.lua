local ue = require("ghost_unreal")
local can = require("ghost_can")
local window = {}

-- The engine paints no decals on glass, one would see right through the
-- letters. So a painting on a car also has a thin sheet with the same picture:
-- just behind the skin of the car, where only the glass of the windows shows
-- it, from inside mirrored and behind the glass. A leaf of a door lies deeper
-- and moves, so it carries a sheet of its own on its surface.
local MATERIALS = {
    {"/Game/SovietMosaicPack/Materials/M_PBR_Material.M_PBR_Material", "BaseColor", "Normal", "ORM(AO,Rohghness,Metallic)"},
    {"/Game/Subway_Tunnel/Materials/Instances/MI_Trash_Papers_02a.MI_Trash_Papers_02a", "Albedo ", "Normal", "RMA"},
}
local COLUMN_CM = 5
local BODY_CM, LEAF_CM = 2.4, -0.3    -- into the wall
local LAYER_CM, LAYERS = 0.05, 40     -- a newer painting lies over an older one
local BEFORE_CM, BEHIND_CM = 10, 14
local none = {R = 0, G = 0, B = 0, A = 0}

local function material(now)
    for _, item in ipairs(MATERIALS) do
        local found = ue.object(item[1])
        if found then return found, item end
    end
    if now >= (window.retry or 0) then
        window.retry = now + 5000
        if LoadAsset then pcall(LoadAsset, (MATERIALS[2][1]:match("^[^.]+"))) end
    end
end

function window.reset() window.retry = nil end

-- What lies behind every column of the picture: runs of columns that belong to
-- the body or to one leaf. The second value says that something is missing, as
-- in the opening of a door.
function window.runs(world, pose, half, body)
    local system = ue.object("/Script/Engine.Default__KismetSystemLibrary")
    local turn, home = ue.quaternion(pose.rotation), ue.key(ue.result(body, "GetOwner"))
    local count = math.max(1, math.ceil(2 * half / COLUMN_CM))
    local runs, gap = {}, false
    for index = 1, count do
        local side = -half + (index - 0.5) * 2 * half / count
        local a, b = ue.rotate(turn, {x = -BEFORE_CM, y = 0, z = side}), ue.rotate(turn, {x = BEHIND_CM, y = 0, z = side})
        local p, hit = pose.point, {}
        local ok = ue.result(system, "LineTraceSingle", world, {X = p.x + a.x, Y = p.y + a.y, Z = p.z + a.z},
            {X = p.x + b.x, Y = p.y + b.y, Z = p.z + b.z}, 0, true, {}, 0, hit, true, none, none, 0)
        local component = ok == true and ue.result(hit.Component, "Get")
        local owner = ue.valid(component) and ue.result(component, "GetOwner")
        if ue.valid(owner) then
            local on_body = ue.key(owner) == home
            local parent = on_body and body or component
            local depth = (tonumber(hit.Distance) or BEFORE_CM) - BEFORE_CM
            local last = runs[#runs]
            if last and last.to == index - 1 and last.key == ue.key(parent) then
                last.to = index
                -- A plate on the wall is nearer than the wall.
                if on_body then last.depth = math.max(last.depth, depth) end
            else
                runs[#runs + 1] = {from = index, to = index, key = ue.key(parent), parent = parent, body = on_body, depth = depth}
            end
        else
            gap = true
        end
    end
    for _, run in ipairs(runs) do run.first, run.last = (run.from - 1) / count, run.to / count end
    return runs, gap
end

-- Both faces of a part of the picture, in the axes of a decal: X into the wall,
-- Y down and Z to the right.
-- Each face has the normal of its own side: the light
-- inside the car must not show outside.
local function sheet(half, height, first, last)
    local vertices, normals, uvs = {}, {}, {}
    for _, normal in ipairs({-1, 1}) do
        for _, corner in ipairs({{first, 0}, {last, 0}, {last, 1}, {first, 1}}) do
            vertices[#vertices + 1] = {X = 0, Y = (corner[2] - 0.5) * height, Z = (2 * corner[1] - 1) * half}
            normals[#normals + 1] = {X = normal, Y = 0, Z = 0}
            uvs[#uvs + 1] = {X = corner[1], Y = corner[2]}
        end
    end
    return vertices, {0, 2, 1, 0, 3, 2, 4, 5, 6, 4, 6, 7}, normals, uvs
end

-- An actor with the mesh in the axes of the decal, or nil; ``fix`` puts it where it belongs and
-- says whether it holds there.
local function made(world, look, texture, pose, into, mesh, now, fix)
    local parent, names = material(now)
    local kind = ue.object("/Script/ProceduralMeshComponent.ProceduralMeshComponent")
    local normal, orm = can.picture(world, look.normal), can.picture(world, look.plastic)
    if not parent or not kind or not normal or not orm then return nil end
    into = ue.rotate(ue.quaternion(pose.rotation), {x = into, y = 0, z = 0})
    local p = pose.point
    local actor = ue.spawn(world, "StaticMeshActor", {point = {x = p.x + into.x, y = p.y + into.y, z = p.z + into.z}, rotation = pose.rotation})
    if not actor then return nil end
    ue.call(ue.get(actor, "RootComponent"), "SetMobility", 2)
    ue.straighten(actor, pose)
    local component = ue.result(actor, "AddComponentByClass", kind, false, ue.IDENTITY, false)
    if not ue.valid(component)
        or not ue.call(component, "CreateMeshSection_LinearColor", 0, mesh.vertices, mesh.triangles, mesh.normals, mesh.uvs, {}, {}, {}, {}, {}, false, false)
        or not fix(actor, component) then
        ue.destroy(actor)
        return nil
    end
    ue.call(component, "SetCollisionEnabled", 0)
    ue.call(component, "SetReceivesDecals", false)
    local paint = ue.result(component, "CreateDynamicMaterialInstance", 0, parent, FName("None"))
    ue.call(paint, "SetTextureParameterValue", FName(names[2]), texture)
    ue.call(paint, "SetTextureParameterValue", FName(names[3]), normal)
    ue.call(paint, "SetTextureParameterValue", FName(names[4]), orm)
    return {actor = actor, material = paint, slot = names[2]}
end

-- One sheet for one run, or nil. ``layer`` is higher for a newer painting.
function window.create(world, look, texture, pose, half, height, run, layer, now)
    local vertices, triangles, normals, uvs = sheet(half, height, run.first, run.last)
    local into = run.depth + (run.body and BODY_CM or LEAF_CM) - window.above(layer)
    return made(world, look, texture, pose, into, {vertices = vertices, triangles = triangles, normals = normals, uvs = uvs}, now, function(actor, component)
        if ue.result(actor, "K2_AttachToComponent", run.parent, FName("None"), 1, 1, 1, false) ~= true then return false end
        -- A leaf is thinner than the decal, which would paint its inner side too.
        if not run.body then ue.call(run.parent, "SetReceivesDecals", false) end
        -- Paint lets no light through, whichever side it comes from.
        pcall(function() component.bCastShadowAsTwoSided = true end)
        ue.call(component, "SetCastShadow", true)
        return true
    end)
end

function window.above(layer) return math.min(layer, LAYERS) * LAYER_CM end

-- Paint on a surface that stays where it is and lies on something solid (brno_wall.lua).
function window.lay(world, look, texture, pose, mesh, now)
    return made(world, look, texture, pose, 0, mesh, now, function(_, component)
        ue.call(component, "SetCastShadow", false)
        return true
    end)
end

function window.picture(item, texture)
    ue.call(item.material, "SetTextureParameterValue", FName(item.slot), texture)
end

return window
