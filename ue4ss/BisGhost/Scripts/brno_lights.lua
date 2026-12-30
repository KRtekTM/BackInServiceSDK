-- The beams of the lights by night: cones of the headlights of the game's own trains,
-- below the lamps on masts and before the spotlights of the stage and of the launching
-- place, together with the light they throw. Places come from svetla.lua and paprsky.lua.
local ue = require("ghost_unreal")
local assets, lamps = require("brno_asset"), require("brno_lamps")
local thrown = require("brno_glow")
local lights = {}

local CONE, GLOW = "/Game/GEN3/ECS/PARTS/Cones/ECS_light_Cone2", "/Game/GlowMat/MM_GlowMat_Inst"
local CONE_LONG, CONE_WIDE = 267, 280
local TONES = {tepla = {1, 0.74, 0.42}, jantar = {1, 0.45, 0.10}, modra = {0.18, 0.38, 1}, cervena = {1, 0.07, 0.05}, tyrkys = {0.05, 0.75, 1}}
-- ``power`` of the light, its ``cone`` in degrees and ``reach``, and the seen beam.
lights.KINDS = {
    hlava = {power = 1100, strong = 3000, cone = {8, 20}, reach = 2500, long = 640, wide = 300, glow = 0.28},
    par = {power = 700, cone = {10, 24}, reach = 1800, long = 480, wide = 230, glow = 0.18},
    pracovni = {power = 500, cone = {30, 50}, reach = 1500, long = 300, wide = 330, glow = 0.08},
    -- The floodlights of the plague column: what they throw on it is baked (brno_shine.lua).
    -- Here are their beams, weaker than those of the stage and as strong as the light on the
    -- stone, and a little light around the stand for the paving and the balustrade.
    sloup = {long = 520, wide = 380, glow = 0.09, near = {power = 60, reach = 320}},
    drik = {long = 1050, wide = 330, glow = 0.07, near = {}},
    -- Before each cloth beside the stage, whose own lights are all behind it: weak, from above, not
    -- mirrored and without a beam. It is turned down with the lamps of the streets (``dims``).
    plachta = {power = 1500, cone = {10, 50}, reach = 700, matte = true, dims = true},
    -- A gentle shine under the head of a lamp, down to a third of the mast and as wide as the lamp
    -- really shines. One cone has a hard side and bottom when it is bright enough to be seen, so
    -- there are three of them in each other: to the middle and up it gets brighter step by step.
    lampa = {long = 800, wide = 1800, glow = 0.012, more = {{long = 670, wide = 1200, glow = 0.012}, {long = 530, wide = 680, glow = 0.012}}},
}
local PER_FRAME = 3
local places, items, next_try, shown, toned, strong, dimmed

function lights.reset() places, items, next_try, shown, toned, strong, dimmed = nil, {}, 0, false, nil, nil, nil end

local function gather(folder)
    places = {}
    for _, p in ipairs(dofile(folder .. "paprsky.lua")) do
        places[#places + 1] = {point = p, dir = {p.dx, p.dy, p.dz}, tone = TONES[p.tone] or TONES.tepla, kind = lights.KINDS[p.kind], lit = not lights.KINDS[p.kind].near}
    end
    for _, p in ipairs(dofile(folder .. "svetla.lua")) do
        if p.k == "stozar" then places[#places + 1] = {point = p, dir = {0, 0, -1}, lamp = p, tone = lamps.seen(p), kind = lights.KINDS.lampa} end
    end
end

-- The cone lies along its own Y and its origin is in the middle of it.
local function beam(world, at, d, yaw, pitch, size, color, now, dims)
    local half = size.long / 2
    local actor = ue.spawn(world, "StaticMeshActor", {point = {x = at.x + d[1] * half, y = at.y + d[2] * half, z = at.z + d[3] * half},
        rotation = {pitch = 0, yaw = yaw + 90, roll = pitch}})
    local component = actor and ue.get(actor, "StaticMeshComponent")
    local cone, glow = assets.get(CONE, now), assets.get(GLOW, now)
    if ue.valid(component) and cone and glow then
        ue.call(component, "SetMobility", 2)
        ue.straighten(actor, {rotation = {pitch = 0, yaw = yaw + 90, roll = pitch}})
        ue.call(component, "SetStaticMesh", cone)
        ue.call(component, "SetCastShadow", false)
        ue.call(component, "SetCollisionEnabled", 0)
        ue.call(actor, "SetActorScale3D", {X = size.wide / CONE_WIDE, Y = size.long / CONE_LONG, Z = size.wide / CONE_WIDE})
        local material = ue.result(component, "CreateDynamicMaterialInstance", 0, glow, FName("None"))
        if ue.valid(material) then
            ue.call(material, "SetVectorParameterValue", FName("Light Color"), color)
            ue.call(material, "SetScalarParameterValue", FName("Glow Brightness"), size.glow * (dims and lamps.dim or 1))
            if dims then dims[#dims + 1] = {material = material, glow = size.glow} end
        end
    end
    return actor
end

local function make(world, base, place, now)
    local kind, d, p = place.kind, place.dir, place.point
    local at = {x = base.x + p.x, y = base.y + p.y, z = base.z + p.z}
    local flat = math.sqrt(d[1] * d[1] + d[2] * d[2])
    local yaw, pitch = flat > 0.001 and math.deg(math.atan(d[2], d[1])) or 0, math.deg(math.atan(d[3], flat))
    local item = {}
    local color = {R = place.tone[1], G = place.tone[2], B = place.tone[3], A = 1}
    if place.lit then
        item.spot = ue.spawn(world, "SpotLight", {point = at, rotation = {pitch = pitch, yaw = yaw, roll = 0}})
        local light = item.spot and ue.get(item.spot, "SpotLightComponent")
        if ue.valid(light) then
            ue.call(light, "SetMobility", 2)
            ue.straighten(item.spot, {rotation = {pitch = pitch, yaw = yaw, roll = 0}})
            ue.call(light, "SetCastShadows", false)
            ue.call(light, "SetInnerConeAngle", kind.cone[1])
            ue.call(light, "SetOuterConeAngle", kind.cone[2])
            ue.call(light, "SetAttenuationRadius", kind.reach)
            ue.call(light, "SetLightColor", color, true)
            ue.call(light, "SetIntensity", (thrown.on.stage and kind.strong or kind.power) * (kind.dims and lamps.dim or 1))
            if kind.matte then ue.call(light, "SetSpecularScale", 0) end
        end
    end
    if kind.near and kind.near.power then
        item.spot = ue.spawn(world, "PointLight", {point = {x = at.x + d[1] * 25, y = at.y + d[2] * 25, z = at.z + d[3] * 25}, rotation = {pitch = 0, yaw = 0, roll = 0}})
        local light = item.spot and ue.get(item.spot, "PointLightComponent")
        if ue.valid(light) then
            ue.call(light, "SetMobility", 2)
            ue.call(light, "SetCastShadows", false)
            ue.call(light, "SetAttenuationRadius", kind.near.reach)
            ue.call(light, "SetLightColor", color, true)
            ue.call(light, "SetIntensity", kind.near.power)
        end
    end
    place.dims = place.lamp and {} or nil
    if kind.long then item.beam = beam(world, at, d, yaw, pitch, kind, color, now, place.dims) end
    for n, size in ipairs(kind.more or {}) do item["beam" .. n] = beam(world, at, d, yaw, pitch, size, color, now, place.dims) end
    return item
end

-- Made on the first evening, a few in a frame; by day they are only hidden.
function lights.tick(world, base, folder, dark, now)
    if dark and not places then gather(folder) end
    -- The beam under a lamp has its colour.
    if dark and toned ~= lamps.on.white then
        toned = lamps.on.white
        for index, item in ipairs(items) do
            local place = places[index]
            if place.lamp then
                place.tone = lamps.seen(place.lamp)
                for _, actor in pairs(item) do ue.destroy(actor) end
                items[index] = make(world, base, place, now)
            end
        end
        for _, place in ipairs(places) do if place.lamp then place.tone = lamps.seen(place.lamp) end end
    end
    -- The coloured heads of the stage are to be seen on the paving before it too.
    if dark and strong ~= thrown.on.stage then
        strong = thrown.on.stage
        for index, item in ipairs(items) do
            local kind = places[index].kind
            if kind.strong and ue.valid(item.spot) then ue.call(ue.get(item.spot, "SpotLightComponent"), "SetIntensity", strong and kind.strong or kind.power) end
        end
    end
    if dark and #items < #places and now >= next_try then
        next_try = now + 30
        for _ = 1, PER_FRAME do
            local place = places[#items + 1]
            if not place then break end
            items[#items + 1] = make(world, base, place, now)
        end
    end
    -- Turned down for the fireworks together with the lamps above them.
    if places and dimmed ~= lamps.dim then
        dimmed = lamps.dim
        for index, place in ipairs(places) do
            local spot = place.kind.dims and items[index] and items[index].spot
            if ue.valid(spot) then ue.call(ue.get(spot, "SpotLightComponent"), "SetIntensity", place.kind.power * dimmed) end
            for _, one in ipairs(place.dims or {}) do
                if ue.valid(one.material) then ue.call(one.material, "SetScalarParameterValue", FName("Glow Brightness"), one.glow * dimmed) end
            end
        end
    end
    if shown ~= dark then
        shown = dark
        for _, item in ipairs(items) do
            for _, actor in pairs(item) do ue.call(actor, "SetActorHiddenInGame", not dark) end
        end
    end
end

function lights.state() return string.format("beams %d of %d, shown %s", #items, places and #places or 0, tostring(shown)) end

function lights.release()
    for _, item in ipairs(items) do for _, actor in pairs(item) do ue.destroy(actor) end end
    lights.reset()
end

lights.reset()
return lights
