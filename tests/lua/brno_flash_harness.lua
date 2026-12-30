-- The lights of the fireworks over the square: they throw shadows only when told so, the
-- strongest one first, and never in the light variant.
local scripts = assert(arg[1]):match("^(.*[/\\])")
package.path = scripts .. "?.lua;" .. package.path
StaticFindObject, FindFirstOf = function() end, function() end
FindAllOf, FName = function() return {} end, function(name) return name end
local ue = require("ghost_unreal")
local lamps = {}
ue.valid = function(one) return type(one) == "table" end
ue.object = function(path) return {path = path} end
ue.find_all = function() return {} end
ue.destroy = function() end
ue.spawn = function(_, kind)
    local actor = {part = {}}
    if kind == "PointLight" then lamps[#lamps + 1] = actor.part end
    return actor
end
ue.get = function(one, name) if name == "Time of Day" then return 0 end return one.part or {} end
ue.result = function() return {} end
ue.call = function(one, name, value)
    if name == "SetCastShadows" then one.casts = value elseif name == "SetIntensity" then one.power = value end
    return true
end
local sky, show, easy = require("brno_sky"), require("brno_show"), require("brno_easy")
local BASE, EYE = {x = 0, y = 0, z = 0}, {x = 0, y = 0, z = 200}
sky.use(show)
sky.begin(1000)
local ready, now = false, 0
while not ready do
    now = now + 1000
    ready = sky.prepare({}, {sparks = "a", smoke = "b"}, BASE, now)
    assert(now < 1e8, "never prepared")
end
assert(#lamps == 3)
-- The most lights with a shadow at once, and whether it was always the strongest.
local function most()
    local count = 0
    for step = 0, 300 do
        now = now + 50
        sky.tick(5 + step * 0.05, show.BOXES, {x = 0, y = -1}, {x = 1, y = 0}, EYE, now)
        local casting = 0
        for _, lamp in ipairs(lamps) do
            if lamp.casts then
                casting = casting + 1
                for _, other in ipairs(lamps) do assert(other.casts or lamp.power >= other.power, "not the strongest") end
            end
        end
        count = math.max(count, casting)
    end
    return count
end
assert(show.LIGHT_SHADOWS == 1 and most() == 1)
show.LIGHT_SHADOWS = 0
assert(most() == 0)
show.LIGHT_SHADOWS = 1
easy.on.people = true
assert(most() == 0, "never in the light variant")
local shining = 0
for _, lamp in ipairs(lamps) do if (lamp.power or 0) > 0 then shining = shining + 1 end end
assert(shining <= 1, "one light in the light variant")
easy.on.people = false

-- How strong they are: weak enough for the night, stronger in the finale and no jump on the way.
assert(show.light(0) == 20000 and show.light(show.FINALE.from) == 20000)
assert(show.light(show.FINALE.to) == 30000 and show.light(show.LENGTH_S) == 30000)
for t = 0, show.LENGTH_S, 0.05 do
    local step = show.light(t + 0.05) - show.light(t)
    assert(step >= 0 and step < 200, "a jump in the light")
end
-- What the lamps are told and what the shining surfaces get is this light and nothing else.
local told = show.light
local function strongest(from, to, power)
    show.light = power or told
    local best = 0
    for t = from, to, 0.05 do
        now = now + 50
        sky.tick(t, show.BOXES, {x = 0, y = -1}, {x = 1, y = 0}, EYE, now)
        local sum, lit = 0, 0
        for _, lamp in ipairs(lamps) do sum = sum + (lamp.power or 0) best = math.max(best, lamp.power or 0) end
        for _, light in ipairs((sky.lit(BASE))) do lit = lit + light.power end
        assert(math.abs(sum - lit) < 1e-3, "the surfaces see other lights")
    end
    show.light = told
    return best
end
local function one() return 1 end
for _, low in ipairs({false, true}) do
    easy.on.people = low
    local part, finale = strongest(20, 40) / strongest(20, 40, one), strongest(200, 212) / strongest(200, 212, one)
    assert(math.abs(part - 20000) < 1 and math.abs(finale - 30000) < 1, "both variants alike")
end
easy.on.people = false

-- The fireworks at the depot in Prague have their own light.
local depot, other = require("ghost_fireworks_sky"), require("ghost_fireworks_show")
assert(other.light == nil and other.LIGHT_POWER == nil)
lamps, now = {}, 0
depot.begin(1000)
repeat now = now + 1000 until depot.prepare({}, {sparks = "a", smoke = "b"}, BASE, now) or now > 1e8
local boxes = {}
for index = 1, 12 do boxes[index] = BASE end
-- The strongest light of its first tall shell, always the same for this beginning.
local course = other.COURSES[1]
local first
for _, shot in ipairs(course) do if shot.high > 0 and (not first or shot.at < first.at) then first = shot end end
local best = 0
for t = first.at - 0.05, first.at + 0.3, 0.01 do
    now = now + 10
    depot.tick(t, boxes, {x = 0, y = -1}, {x = 1, y = 0}, EYE, now)
    for _, lamp in ipairs(lamps) do best = math.max(best, lamp.power or 0) end
end
assert(math.abs(best - 42213.16) < 1, "the depot is as it was: " .. best)
print("BisGhost Brno flash harness passed")
