-- The big egg: how its look changes, what each part of it wears, and that nothing jumps on the way.
local scripts = assert(arg[1]):match("^(.*[/\\])")
package.path = scripts .. "?.lua;" .. package.path
StaticFindObject = function() return {} end
FName = function(name) return name end
local ue = require("ghost_unreal")
local told = 0
ue.valid = function(one) return type(one) == "table" end
ue.call = function(one, name, ...) one[name], told = {...}, told + 1 return true end
ue.result = function() return {} end
require("brno_keep").material = function() return true end
local egg = require("brno_egg")
local RED, WHITE = {0.3, 0.0095, 0.0047}, {0.158, 0.147, 0.129}
local function colors() return {RED, WHITE} end
local materials, made = {}, {}
for name in pairs(egg.PARTS) do materials[name .. "/night"] = {} end
for name in pairs(egg.BODY) do
    assert(egg.add({}, name, {t = {}, normals = {}, uvs = {}, tangents = {}}, {}, function() made[name] = {} return made[name] end, function() return {} end))
end
local now, dark = 0, true
local function run(seconds, watch)
    for _ = 1, seconds * 50 do
        now = now + 0.02
        egg.follow(now)
        egg.turned(dark)
        egg.paint(materials, colors, dark)
        if watch then watch() end
    end
end
local function tint(name) return materials[name .. "/night"].SetVectorParameterValue[2] end
local function near(c, wanted) return math.abs(c.R - wanted[1]) + math.abs(c.G - wanted[2]) + math.abs(c.B - wanted[3]) < 1e-6 end
local function seen(name) return made[name].SetVisibility[1] end

-- The usual look is exactly the one it had before.
run(1)
assert(near(tint("vejce_cervene"), RED) and near(tint("vejce_bile"), WHITE) and near(tint("chlup_bily"), WHITE))
local c = egg.light()
assert(math.abs(c[2] - 0.23) < 0.005 and math.abs(c[3] - 0.19) < 0.005 and egg.power() == 1)
assert(not seen("vejce_bile") and not seen("vejce_cervene"))
told = 0
run(1)
assert(told == 0, "nothing is told again")

-- All white, all red and back: evenly, in WAY_S, and only what is to change does.
egg.set("white", "red")
local was, steps = egg.whiteness("vejce_cervene"), 0
run(egg.WAY_S + 0.1, function()
    local new = egg.whiteness("vejce_cervene")
    assert(new >= was and new - was < 0.006 and egg.whiteness("vejce_bile") == 1)
    if new > was then steps = steps + 1 end
    was = new
end)
assert(math.abs(steps * 0.02 - egg.WAY_S) < 0.05 and near(tint("vejce_cervene"), WHITE) and near(tint("chlup_cerveny"), WHITE))
egg.set("red", "white")
run(egg.WAY_S + 0.1)
assert(near(tint("vejce_bile"), RED) and near(tint("vejce_cervene"), RED))
assert(math.abs(egg.ink()[3] - egg.INK.white[3]) < 1e-9)

-- Off: less and less, the last bit as a skin, then nothing but the surface; the light around goes too.
egg.set("off", "white")
local last, swapped = 1, false
run(egg.WAY_S + 0.1, function()
    assert(egg.power() <= last) last = egg.power()
    if egg.glows(true) then assert(not swapped and not seen("vejce_bile")) else swapped = true end
end)
assert(swapped and egg.power() == 0 and egg.level() == 0 and not seen("vejce_bile") and egg.whiteness("vejce_bile") == 0)
-- Where the glow becomes a skin the colour stays the same.
local skin, cover = egg.skin(0, 0.3499999, true, RED, WHITE)
assert(cover > 0.99 and math.abs(skin[1] - RED[1] * 0.35 ^ 2.2) < 1e-3)
-- From off it comes in its own colours, without passing through the last ones.
egg.set("stripes", "red")
run(0.1)
assert(egg.whiteness("vejce_bile") == 1 and egg.whiteness("vejce_cervene") == 0 and seen("vejce_bile"))
run(egg.WAY_S)
assert(near(tint("vejce_cervene"), RED) and near(tint("vejce_bile"), WHITE) and egg.glows(true))

-- By day only the skin shines, by night it is gone again.
dark = false
run(0.1)
assert(seen("vejce_bile") and not egg.glows(false))
egg.set("off")
run(egg.WAY_S + 0.1)
assert(not seen("vejce_bile"))
egg.set("cosi", 5)
assert(egg.state():find("egg stripes red"), "an unknown look is the usual one")
egg.reset()
print("BisGhost Brno egg harness passed")
