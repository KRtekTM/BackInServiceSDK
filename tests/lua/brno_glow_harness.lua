-- The letters BRNO never jump from day to night (how they change: brno_letters_harness.lua); what
-- shines lights what is around it, and nothing stays behind.
local scripts = assert(arg[1]):match("^(.*[/\\])")
package.path = scripts .. "?.lua;" .. package.path
StaticFindObject = function() return nil end
FName = function(name) return name end
local ue = require("ghost_unreal")
local live, told = 0, 0
ue.valid = function(one) return type(one) == "table" and not one.dead end
ue.spawn = function(_, kind, pose) live = live + 1 return {kind = kind, pose = pose, light = {}} end
ue.straighten = function() end
ue.destroy = function(one) if one then assert(not one.dead) one.dead, one.light.dead, live = true, true, live - 1 end end
ue.get = function(one) return one.light end
ue.call = function(one, name, ...) one[name], told = {...}, told + 1 return true end
local letters, glow, easy = require("brno_letters"), require("brno_glow"), require("brno_easy")

-- From day to night the letters go without a jump.
assert(letters.night(12 * 3600) == 0 and letters.night(0) == 1 and letters.night(20 * 3600) == 1)
for part = 0, 1, 0.25 do
    local was
    for minute = 0, 1440 do
        local c, cover = letters.skin(part, letters.night(minute * 60))
        local shines = {c[1] * cover, c[2] * cover, c[3] * cover}
        if was then for n = 1, 3 do assert(math.abs(shines[n] - was[n]) < 0.02) end end
        was = shines
    end
end
local now

-- The lights.
local BASE, folder = {x = 10, y = 20, z = 30}, scripts .. "../../../src/bis_telemetry/static/brno/"
local at = {eye = {x = -4500, y = 1500}, dark = true, night = 1, part = 0}
now = 0
local function run(seconds) for _ = 1, seconds * 50 do now = now + 0.02 glow.tick({}, BASE, folder, at, now) end end
glow.front({0.03, 0.24, 1.5})
run(14)
local full = glow.count()
assert(full == live and full > 8 and full <= 8 + glow.NEON.count, "letters, Omega, ball, column and a few signs: " .. full)
told = 0
run(2)
assert(told == 0, "nothing is told again")
-- A neon sign never burns a circle into its wall: wide, in front of it, turned out and down.
local signs = 0
for _, one in ipairs(glow.lights()) do
    if one.SetSpecularScale then
        signs = signs + 1
        assert(one.SetSpecularScale[1] == 0 and one.SetSourceWidth[1] >= 80 and one.SetIntensity[1] <= 720)
    end
end
assert(signs > 0)
for _, sign in ipairs(dofile(folder .. "neony.lua")) do assert(sign.yaw and sign.wide >= 80 and sign.w > 0 and sign.w <= 720) end
-- Walking along the signs: only a few, and each fades.
for x = -7000, 4000, 20 do
    at.eye = {x = x, y = 1500}
    now = now + 0.05
    glow.tick({}, BASE, folder, at, now)
    assert(live <= 8 + glow.NEON.count * 2)
end
for name in pairs({letters = 1, omega = 1, ball = 1, column = 1, neon = 1}) do
    local had = glow.count()
    glow.on[name] = false
    run(3)
    assert(glow.count() < had or name == "neon", name)
    glow.on[name] = true
    run(3)
end
-- By day only the letters.
at.dark, at.night = false, 0
run(3)
assert(live == 2)
-- They throw shadows only by night, near, one after another and never in the light variant.
local function casting()
    local count = 0
    for _, one in ipairs(glow.lights()) do if one.SetCastShadows[1] then count = count + 1 end end
    return count
end
assert(casting() == 0)
at.dark, at.night, at.eye = true, 1, {x = 0, y = 0}
local had = 0
for _ = 1, 14 * 50 do
    run(0.02)
    assert(casting() <= had + 1)
    had = casting()
end
assert(had == 7, had)
at.eye = {x = 0, y = 9000}
run(2)
assert(casting() < 7)
at.eye = {x = -4500, y = 1500}
easy.set(true)
at.dark, at.night = true, 1
run(4)
local whole = live
assert(whole > 6, "the light variant has all of them")
for _, name in ipairs({"column", "neon", "reach"}) do easy.back[name] = false end
run(4)
assert(live == 6, "half of the column and no signs: " .. live)
for _, name in ipairs({"column", "neon", "reach"}) do easy.back[name] = true end
run(4)
assert(live == whole)
assert(casting() == 0, "never a shadow there")
easy.set(false)
glow.release()
assert(live == 0)
print("BisGhost Brno glow harness passed")
