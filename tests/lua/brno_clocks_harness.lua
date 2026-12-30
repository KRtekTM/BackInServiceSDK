-- The clocks of the square show the time of the room to whoever looks at them.
local scripts = assert(arg[1]):match("^(.*[/\\])")
package.path = scripts .. "?.lua;" .. package.path
StaticFindObject = function() return nil end
local moving = require("brno_moving")
local function near(a, b) return math.abs(a - b) < 0.01 end
local hour, minute = moving.hands(15 * 3600)
assert(near(hour, 90) and near(minute, 0))
hour, minute = moving.hands(20 * 3600 + 30 * 60)
assert(near(hour, 255) and near(minute, 180))
-- Somebody looks along X, their right hand is +Y.
local face = {x = 100, y = 0, z = 50, yaw = 0, out = 2, hour = {long = 30, wide = 4}, minute = {long = 50, wide = 3}}
local three, noon = moving.hand(face, "hour", 90).point, moving.hand(face, "minute", 0).point
assert(near(three.x, 98) and near(three.y, 12) and near(three.z, 50), "three o'clock points to the right")
assert(noon.x < three.x and near(noon.y, 0) and near(noon.z, 70), "noon points up, the minute hand is in front")
-- Every face of the package has both hands.
local places = dofile(scripts .. "../../../src/bis_telemetry/static/brno/mista.lua").hodiny
assert(#places == 7, "seven faces, got " .. #places)
for _, one in ipairs(places) do assert(one.hour.long < one.minute.long and one.out > 0 and one.yaw) end
print("BisGhost Brno clocks harness passed")
