-- The seen beam under a lamp of the square: wide, down to a third of the mast and without a hard
-- side, the same in both variants; and the lamps of the light variant are mirrored softly.
local scripts = assert(arg[1]):match("^(.*[/\\])")
package.path = scripts .. "?.lua;" .. package.path
StaticFindObject, FindFirstOf = function() end, function() end
FindAllOf, FName = function() return {} end, function(name) return name end
local ue = require("ghost_unreal")
local actors, alive = {}, 0
ue.valid = function(one) return type(one) == "table" and not one.dead end
ue.spawn = function(_, kind, pose)
    local actor = {kind = kind, pose = pose, part = {}}
    actor.part.actor = actor
    actors[#actors + 1], alive = actor, alive + 1
    return actor
end
ue.destroy = function(one) if one and not one.dead then one.dead, alive = true, alive - 1 end end
ue.straighten = function() end
ue.get = function(one) return one.part end
ue.result = function(one, name) return name == "CreateDynamicMaterialInstance" and {actor = one.actor} or {} end
ue.call = function(one, name, a, b)
    if name == "SetScalarParameterValue" then one.actor.glow = b else one[name] = a end
    return true
end
package.loaded.brno_asset = {get = function(path) return {path = path} end}
local lights, lamps, easy = require("brno_lights"), require("brno_lamps"), require("brno_easy")
local folder, MAST = scripts .. "../../../src/bis_telemetry/static/brno/", 1140

local function beams(light)
    easy.set(light)
    lights.reset()
    actors, alive = {}, 0
    for n = 1, 200 do lights.tick({}, {x = 0, y = 0, z = 0}, folder, true, n * 100) end
    local seen = {}
    for _, actor in ipairs(actors) do
        local size = actor.SetActorScale3D
        if actor.kind == "StaticMeshActor" and actor.pose.rotation.roll < -89 and size.X * 280 > 600 then
            seen[#seen + 1] = string.format("%.0f %.0f %.3f", size.Y * 267, size.X * 280, actor.glow)
            assert(actor.glow <= 0.012 and actor.part.SetCastShadow == false)
        end
    end
    -- The beams under the lamps are turned down with them, those of the stage are not.
    local function shines()
        lights.tick({}, {x = 0, y = 0, z = 0}, folder, true, 1e5)
        local under, others = 0, 0
        for _, actor in ipairs(actors) do
            if actor.glow == nil then goto next elseif actor.lamp == nil then actor.lamp = actor.glow <= 0.012 end
            if actor.lamp then under = under + actor.glow else others = others + actor.glow end
            ::next::
        end
        return under, others
    end
    local under, others = shines()
    -- The two lights before the cloths of the stage too; they have no beam and are not mirrored.
    local function cloths()
        local list = {}
        for _, actor in ipairs(actors) do if actor.kind == "SpotLight" and actor.part.SetAttenuationRadius == lights.KINDS.plachta.reach then list[#list + 1] = actor.part end end
        assert(#list == 2 and list[1].SetSpecularScale == 0 and list[1].SetCastShadows == false and list[1].SetIntensity == list[2].SetIntensity)
        return list[1].SetIntensity
    end
    assert(cloths() == lights.KINDS.plachta.power)
    lamps.dim = 0.3
    local less, same = shines()
    assert(math.abs(cloths() - 0.3 * lights.KINDS.plachta.power) < 1e-6)
    assert(under > 0 and others > 0 and math.abs(less / under - 0.3) < 0.001 and same == others, "beams turned down")
    lamps.dim = 1
    assert(shines() == under and cloths() == lights.KINDS.plachta.power)
    lights.tick({}, {x = 0, y = 0, z = 0}, folder, false, 1e6)
    for _, actor in ipairs(actors) do assert(actor.SetActorHiddenInGame == true, "by day no beam") end
    lights.release()
    assert(alive == 0, "a beam stayed")
    return seen
end
local full, light = beams(false), beams(true)
assert(#full == 19 * 3 and table.concat(full, ";") == table.concat(light, ";"), "the same in both variants: " .. #full)
local long = tonumber(full[1]:match("^%d+"))
assert(long / MAST > 0.66 and long / MAST < 0.75)

local mast, seen = {k = "stozar", x = 0, y = 0, z = 1100, w = 1500, r = 2800, c = {1, 0.6, 0.3}}, {}
easy.set(false)
lamps.dress(seen, mast, "main")
assert(seen.SetSourceRadius == 36 and seen.SetSoftSourceRadius == 7 and seen.SetSpecularScale == 0.8, "the full variant stays")
easy.set(true)
lamps.dress(seen, mast, "whole")
assert(seen.SetSourceRadius > 80 and seen.SetSoftSourceRadius > 40 and seen.SetSpecularScale > 1)
print("BisGhost Brno beam harness passed")
