-- Shadows of the nearest lamps: as many as wanted, what sees the lamp is lit the same all the
-- time, nothing flickers between two lamps, and nothing stays behind.
local scripts = assert(arg[1]):match("^(.*[/\\])")
package.path = scripts .. "?.lua;" .. package.path
StaticFindObject = function() return nil end
FName = function(name) return name end
local ue = require("ghost_unreal")
local live, moves = 0, 0
ue.valid = function(one) return type(one) == "table" and not one.dead end
ue.spawn = function(_, kind, pose) live, moves = live + 1, moves + 1 return {kind = kind, at = pose.point, part = {}} end
ue.straighten = function(one, pose) one.pitch = pose.rotation.pitch end
ue.destroy = function(one) assert(not one.dead) one.dead, live = true, live - 1 end
ue.get = function(one) return one.part end
ue.call = function(one, name, value)
    if name == "K2_TeleportTo" then moves, one.at = moves + 1, {x = value.X, y = value.Y, z = value.Z} end
    if name == "SetIntensity" then one.power = value
    elseif name == "SetCastShadows" then one.casts = value
    elseif name == "SetVisibility" then one.seen = value
    elseif name == "SetAttenuationRadius" then one.reach = value
    elseif name == "SetSpecularScale" then one.shine = value
    elseif name == "SetTemperature" then one.kelvin = value
    elseif name == "SetLightColor" then one.color = value end
    return true
end
local shade, easy, lamps = require("brno_shade"), require("brno_easy"), require("brno_lamps")
local data = dofile(scripts .. "../../../src/bis_telemetry/static/brno/svetla.lua")
local lights = {}
local plain = 0
for index, lamp in ipairs(data) do
    local light = {lamp = lamp, on = true, component = {}}
    if lamps.parted(lamp) then
        light.main = {}
        lamps.dress(light.main, lamp, "main")
        plain = plain + 1
    end
    lamps.dress(light.component, lamp, light.main and "fill" or "whole")
    lights[index] = light
end
assert(plain == 19)
local function whole(light) return lamps.power(light.lamp, "whole") end
-- With everything off the lamps are as before; the new color is as bright as the old one.
for name in pairs(lamps.on) do lamps.on[name] = false end
for _, light in ipairs(lights) do
    local one = {}
    lamps.dress(one, light.lamp, "whole")
    assert(one.power == light.lamp.w * 8 and one.color.G == light.lamp.c[2] and one.kelvin == 6500 and one.shine == 1 and not lamps.parted(light.lamp))
end
for name in pairs(lamps.on) do lamps.on[name] = true end
for _, light in ipairs(lights) do
    local street = shade.KINDS[light.lamp.k] == true
    assert((lamps.white(light.lamp) ~= nil) == street, "only the lamps of the street are whiter")
    assert(light.component.shine == (light.main and 0 or street and 0.8 or light.lamp.k == "stanek" and 0.2 or 1))
end
local BASE, now = {x = 100, y = 200, z = 300}, 0
-- Every lamp together with its second light always shines as much as alone.
local function step(eye)
    now = now + 0.02
    shade.tick({}, BASE, lights, eye, now)
    local sum = {}
    for _, light in ipairs(lights) do sum[light] = light.component.power + (light.main and light.main.power or 0) end
    for _, twin in ipairs(shade.lamps()) do
        assert(twin.component.casts == true and twin.component.reach == lamps.reach(twin.light.lamp, twin.role) and twin.actor.at.x == BASE.x + twin.light.lamp.x)
        assert(twin.actor.kind == (twin.light.main and "SpotLight" or "PointLight") and twin.actor.pitch == (twin.light.main and -90 or nil))
        assert(twin.component.ShadowResolutionScale == 0.5 and shade.KINDS[twin.light.lamp.k])
        sum[twin.light] = sum[twin.light] + (twin.component.power or 0)
    end
    for light, all in pairs(sum) do assert(math.abs(all - whole(light)) < 1.01, "a lamp got darker or brighter") end
end
local function stay(eye, seconds) for _ = 1, seconds * 50 do step(eye) end end
assert(shade.COUNT == 2)
shade.COUNT = 0
stay({x = 0, y = 0}, 2)
assert(live == 0, "none unless wanted")
shade.COUNT = 2

for _, count in ipairs({2, 4, 6}) do
    shade.COUNT = count
    stay({x = 0, y = 0}, 14)
    local found, far = shade.lamps(), 0
    assert(#found == count and live >= count and live <= count * 2)
    local has = {}
    for _, twin in ipairs(found) do
        assert(twin.share == 1 and twin.plain.power == 0)
        has[twin.light], far = true, math.max(far, math.sqrt(twin.light.lamp.x ^ 2 + twin.light.lamp.y ^ 2))
    end
    for _, light in ipairs(lights) do
        assert(has[light] or not shade.KINDS[light.lamp.k] or math.sqrt(light.lamp.x ^ 2 + light.lamp.y ^ 2) >= far - shade.MARGIN_CM, "a nearer one is left out")
    end
end
-- Walking through: never more than wanted. Standing on the border between lamps changes nothing.
shade.COUNT = 4
stay({x = -6000, y = 1000}, 8)
-- Nothing is made anew on the way and there is a second between two that begin.
local start, last_move, had = moves, -1, moves
for x = -6000, 6000, 3 do
    step({x = x, y = 1000})
    assert(live <= 8 and #shade.lamps() <= 4)
    if moves ~= had then
        assert(moves == had + 1 and now - last_move >= 0.99, "two at once")
        had, last_move = moves, now
    end
    for _, twin in ipairs(shade.lamps()) do if now < twin.ready then assert(twin.share == 0 and twin.component.power == 1) end end
end
print("lamps that got shadows on 120 m: " .. moves - start)
stay({x = 6000, y = 1000}, 14)
assert(#shade.lamps() == 4)
local before = moves
for n = 1, 400 do step({x = 6000 + (n % 2) * 150, y = 1000}) end
assert(moves <= before + 1, "it swings between two lamps")

-- In the morning they go out at once, in the evening they come back.
for _, light in ipairs(lights) do light.on = false end
step({x = 6000, y = 1000})
assert(#shade.lamps() == 0)
for _, light in ipairs(lights) do light.on = true end
stay({x = 6000, y = 1000}, 8)
assert(#shade.lamps() == 4)
-- Not in the light variant, and switched off everything is as it was.
easy.on.mirrors = true
stay({x = 6000, y = 1000}, 4)
assert(live == 0 and #shade.lamps() == 0)
easy.on.mirrors = false
stay({x = 0, y = 0}, 8)
assert(live >= 4 and #shade.lamps() == 4)
shade.release()
assert(live == 0)
print("BisGhost Brno shade harness passed")
