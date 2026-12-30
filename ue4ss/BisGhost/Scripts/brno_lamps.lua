-- How the lamps of the square shine: the same way as those in the stations and in the depot
-- of the game. Each of the three can be switched off alone, also while the square stands;
-- with all of them off the lamps shine as they did before.
local ue = require("ghost_unreal")
local easy = require("brno_easy")
local lamps = {on = {
    main = true,        -- a lamp on a mast throws its light down like in the depot, and only a part of it to all sides
    source = true,      -- a lamp is as large as in the stations, so in the wet paving it is no sharp point
    white = true,       -- warm white of the stations, on the masts that of the depot
    between = true,     -- a dim light where no lamp reaches
    aim = true,         -- a lamp near to a house shines away from it, so less of it is seen behind the house
}}
lamps.POWER = 8
-- Stretches the reach of a kind. The lamps of the passage stay behind its walls.
lamps.REACH = {stozar = 1.5, visuta = 1.4, retezy = 1.3, pasaz = 0.9}
-- The part that shines to all sides. The rest goes down, where both together are as strong as
-- the whole lamp, so nothing on the ground gets darker and no wall loses more than what is missing here.
lamps.FILL = 0.65
-- Wide and without an edge: the light of one lamp goes over into that of the next. The depot has
-- 51 and 61, but it has 57 lamps in rows.
lamps.CONE = {30, 80}
lamps.MAIN_CM = 3200
-- The darkest places of the paving had a sixth of what it has on average, with these a third.
-- ``easy``: only where the lamps of the light variant do not reach.
lamps.BETWEEN = {{x = -1640, y = -1180, z = 910}, {x = 2040, y = -3640, z = 880}, {x = 4600, y = 2350, z = 840}, {x = 470, y = -4290, z = 930}, {x = 3600, y = -3150, z = 850},
    {x = -2850, y = -1650, z = 940, easy = true}, {x = 250, y = 3900, z = 850, easy = true}}
for _, lamp in ipairs(lamps.BETWEEN) do lamp.k, lamp.w, lamp.r, lamp.c = "mezi", 250, 2100, {1, 0.8550, 0.5271} end
lamps.SOURCE = {radius = 36, soft = 7, shine = 0.8}
-- The lamp in a stall hangs low, right above the wet paving: as a point it was a sharp white spot
-- in front of the counter. Now it is as wide as the counter and hardly mirrored.
lamps.WIDE = {stanek = {radius = 60, soft = 40, shine = 0.2}}
-- ``same`` keeps the lamp as bright as it was with its old, darker colour.
lamps.WHITE = {
    stozar = {color = {1, 0.9734, 0.6240}, kelvin = 4000, same = 0.700},
    visuta = {color = {1, 0.8550, 0.5271}, same = 0.879},
}
local STREET = {stozar = true, visuta = true}
-- During the fireworks the lamps of the streets are turned down (brno_evening.lua), with the beams
-- under them and their heads. It saves the graphics card nothing; a shorter reach would, but already
-- a tenth less leaves places between them where nothing shines. What is between them stays as it is.
lamps.DIM = 0.3
lamps.dim = 1
function lamps.street(lamp) return STREET[lamp.k] == true end
function lamps.dims(lamp) return STREET[lamp.k] and lamps.dim or 1 end

function lamps.white(lamp) return lamps.on.white and lamps.WHITE[lamp.k] or nil end
-- The light variant gets no lights more.
function lamps.parted(lamp) return lamps.on.main and lamp.k == "stozar" and not easy.any() end
function lamps.wanted(lamp) return lamp.k ~= "mezi" or lamps.on.between and (not lamp.easy or easy.on.lamps == true) end
-- How a lamp is turned from the walls (smery.lua): {part of its reach, degrees from straight down,
-- to where}; without the degrees only its reach is shorter. The main light always shines down.
lamps.AIMED = {40, 80}
function lamps.aim(lamp, role)
    if not lamps.on.aim or role == "main" then return nil end
    if easy.on.lamps then return lamp.aim_easy end
    return lamp.aim
end
function lamps.kind(lamp, role)
    local aim = lamps.aim(lamp, role)
    return (role == "main" or aim and aim[2]) and "SpotLight" or "PointLight"
end
local function whole_reach(lamp, role)
    local own = lamp.r * (lamps.REACH[lamp.k] or 1)
    if role == "main" then return math.min(own, lamps.MAIN_CM) end
    if not easy.on.lamps then return own end
    return lamp.k == "visuta" and own * easy.LAMP.reach or lamp.k == "stozar" and easy.LAMP.mast * (lamp.both and 1.1 or 1) or lamp.k == "retezy" and easy.LAMP.chains or own
end
function lamps.reach(lamp, role)
    local aim = lamps.aim(lamp, role)
    return whole_reach(lamp, role) * (aim and aim[1] or 1)
end
-- Two heads on one mast are one light in the light variant.
function lamps.place(lamp) return easy.on.lamps and lamp.both or lamp end

-- ``role``: "whole" lamp, or its "main" light and the "fill".
function lamps.power(lamp, role)
    local white = lamps.white(lamp)
    local part = role == "main" and 1 - lamps.FILL or role == "fill" and lamps.FILL or 1
    return lamp.w * lamps.POWER * lamps.dims(lamp) * part * (white and white.same or 1) * (easy.on.lamps and lamp.k == "visuta" and easy.LAMP.power or 1) * (easy.on.lamps and lamp.both and 2 or 1)
end

-- The colour that is really seen, for things around the lamp.
function lamps.seen(lamp)
    return lamps.white(lamp) and lamp.k == "stozar" and {1, 0.636, 0.236} or lamps.white(lamp) and lamps.white(lamp).color or lamp.c
end

-- Says when all lamps have to be dressed again.
function lamps.state()
    return string.format("%s %s %s %s %s %s %s", tostring(lamps.on.aim), tostring(lamps.on.between), tostring(lamps.on.main), tostring(lamps.on.source), tostring(lamps.on.white), tostring(easy.on.lamps), tostring(easy.any()))
end

function lamps.dress(component, lamp, role)
    local white, large = lamps.white(lamp), lamps.on.source and role ~= "fill" and (STREET[lamp.k] and (easy.any() and easy.SOURCE or lamps.SOURCE) or lamps.WIDE[lamp.k])
    local c = white and white.color or lamp.c
    ue.call(component, "SetLightColor", {R = c[1], G = c[2], B = c[3], A = 1}, true)
    ue.call(component, "SetUseTemperature", white ~= nil and white.kelvin ~= nil)
    ue.call(component, "SetTemperature", white and white.kelvin or 6500)
    ue.call(component, "SetSourceRadius", large and large.radius or 0)
    ue.call(component, "SetSoftSourceRadius", large and large.soft or 0)
    ue.call(component, "SetSpecularScale", (role == "fill" or lamp.k == "mezi") and 0 or large and large.shine or 1)
    ue.call(component, "SetAttenuationRadius", lamps.reach(lamp, role))
    if role == "main" then
        ue.call(component, "SetInnerConeAngle", lamps.CONE[1])
        ue.call(component, "SetOuterConeAngle", lamps.CONE[2])
    elseif lamps.kind(lamp, role) == "SpotLight" then
        ue.call(component, "SetInnerConeAngle", lamps.AIMED[1])
        ue.call(component, "SetOuterConeAngle", lamps.AIMED[2])
    end
    ue.call(component, "SetIntensity", lamps.power(lamp, role))
end

local function pose(base, lamp, role)
    local aim, at = lamps.aim(lamp, role), lamps.place(lamp)
    local tilt = role ~= "main" and aim and aim[2]
    return {point = {x = base.x + at.x, y = base.y + at.y, z = base.z + at.z},
        rotation = {pitch = tilt and tilt - 90 or role == "main" and -90 or 0, yaw = tilt and aim[3] or 0, roll = 0}}
end

-- An actor of the same kind to another lamp.
function lamps.move(actor, base, lamp, role)
    local to = pose(base, lamp, role)
    ue.call(actor, "K2_TeleportTo", {X = to.point.x, Y = to.point.y, Z = to.point.z}, {Pitch = to.rotation.pitch, Yaw = to.rotation.yaw, Roll = 0})
end

-- A light of this lamp without a shadow, or nothing.
function lamps.make(world, base, lamp, role)
    local kind, to = lamps.kind(lamp, role), pose(base, lamp, role)
    local actor = ue.spawn(world, kind, to)
    local component = actor and ue.get(actor, kind .. "Component")
    if not ue.valid(component) then ue.destroy(actor) return nil end
    ue.call(component, "SetMobility", 2)
    if kind == "SpotLight" then ue.straighten(actor, to) end
    ue.call(component, "SetCastShadows", false)
    pcall(function() component.MaxDrawDistance, component.MaxDistanceFadeRange = 0, 0 end)
    lamps.dress(component, lamp, role)
    return actor, component
end

return lamps
