-- What shines by itself gets the light of the fireworks: only while they shine, only on the side
-- where they are, and in both variants alike.
local scripts = assert(arg[1]):match("^(.*[/\\])")
package.path = scripts .. "?.lua;" .. package.path
StaticFindObject = function() return nil end
FName = function(name) return name end
local ue = require("ghost_unreal")
ue.valid = function(one) return type(one) == "table" end
local told
ue.call = function(_, name, _, value) if name == "SetVectorParameterValue" then told = value end return true end
local burst, letters = require("brno_burst"), require("brno_letters")
local REACH = 16000
local function at(x, y, z, color) return {{x = x, y = y, z = z, color = color or {1, 0.5, 0.2}, power = 26000}} end

for _, add in pairs(burst.all({}, REACH)) do assert(add == burst.NOTHING, "no fireworks, no change") end
local omega = burst.SURFACES.omega
local front, behind = burst.light(omega, at(-3000, 3000, 9000), REACH), burst.light(omega, at(9000, 3664, 9000), REACH)
assert(front[1] > 0.01 and front[1] > front[2] and front[2] > front[3], "the colour of the burst")
assert(behind == burst.NOTHING, "nothing from behind the house")
assert(burst.light(omega, at(-20000, 3664, 1400), REACH) == burst.NOTHING, "and nothing from too far")
-- As the engine has it: a light of 26000 cd at 100 m straight ahead gives 2.6 lux.
local straight = burst.light({x = 0, y = 0, z = 0, yaw = 0, back = {1, 1, 1}}, at(10000, 0, 0, {1, 1, 1}), REACH)
assert(math.abs(straight[1] - 2.6 / math.pi * (1 - (10000 / REACH) ^ 4) ^ 2) < 1e-6)
local two = at(-3000, 3000, 9000)
two[2] = two[1]
assert(math.abs(burst.light(omega, two, REACH)[1] - 2 * front[1]) < 1e-9)
-- The red ball stays red, also below a white burst.
local red = burst.light(burst.SURFACES.ball_red, at(0, 0, 9000, {1, 1, 1}), REACH)
assert(red[1] > 0 and red[2] < red[1] / 5)
burst.on = false
assert(burst.light(omega, at(-3000, 3000, 9000), REACH) == burst.NOTHING)
burst.on = true
for _, surface in pairs(burst.LOOKS) do assert(burst.SURFACES[surface]) end

-- The letters: with nothing added just what they were, and back again after it.
ue.object = function() return {} end
ue.result = function() return {} end
assert(letters.add({}, {t = {}, normals = {}, uvs = {}, tangents = {}}, {}, function() return {} end, function() return {} end))
letters.paint({}, nil, 0, 1)
local calm = told
assert(math.abs(calm.R - letters.NIGHT[1][1]) < 1e-6)
assert(not letters.paint({}, nil, 0, 1, burst.NOTHING), "nothing is told again")
letters.paint({}, nil, 0, 1, {0.02, 0.03, 0.04})
assert(math.abs(told.R - calm.R - 0.02) < 1e-9 and math.abs(told.B - calm.B - 0.04) < 1e-9)
letters.paint({}, nil, 0, 1, burst.NOTHING)
assert(told.R == calm.R and told.G == calm.G and told.B == calm.B)
print("BisGhost Brno burst harness passed")
