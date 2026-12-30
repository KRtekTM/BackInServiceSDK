-- The hand of the organ grinder stays on the handle of the crank during the whole turn.
local scripts = assert(arg[1]):match("^(.*[/\\])")
package.path = scripts .. "?.lua;" .. package.path
StaticFindObject = function() return nil end
local grinder, typing = require("brno_grinder"), require("brno_typing")
local m = typing.math
local plan = dofile(scripts .. "../../../src/bis_telemetry/static/brno/flasinet.lua")
local out = math.rad(plan.yaw)
local across, front = {math.cos(out), math.sin(out), 0}, {-math.sin(out), math.cos(out), 0}
local right = {-front[2], front[1], 0}
assert(right[1] * across[1] + right[2] * across[2] < -0.99, "the organ is on his right")
-- A standing man of 178 cm, the arm hanging down with bent fingers.
local function at(side, ahead, up)
    return {plan.grinder.x + right[1] * side + front[1] * ahead, plan.grinder.y + right[2] * side + front[2] * ahead, plan.grinder.z + up}
end
local source = {}
local function bone(name, p) source[name] = {p = p, q = {0, 0, 0, 1}} end
bone("upperarm_r", at(17, 0, 145)) bone("lowerarm_r", at(20, -2, 117)) bone("hand_r", at(20, 4, 92))
for index, finger in ipairs({"index", "middle", "ring", "pinky"}) do
    for i = 1, 3 do bone(finger .. "_0" .. i .. "_r", at(20, 7 - index * 2 + 3, 86 - i * 3)) end
end
local worst, highest, lowest = 0, -math.huge, math.huge
for angle = 0, 345, 15 do
    local handle, axis = grinder.handle(plan, angle)
    local r = math.sqrt((handle[3] - plan.axle.z) ^ 2 + ((handle[1] - plan.axle.x) * front[1] + (handle[2] - plan.axle.y) * front[2]) ^ 2)
    assert(math.abs(r - plan.arm) < 0.01)
    highest, lowest = math.max(highest, handle[3]), math.min(lowest, handle[3])
    local list, about = grinder.arm(source, handle, axis, 1)
    assert(#list == 15)
    worst = math.max(worst, about.missing)
    assert(about.elbow[3] < source.upperarm_r.p[3] - 5, "the elbow is not raised")
    for _, item in ipairs(list) do
        local q = item[2]
        assert(math.abs(q[1] ^ 2 + q[2] ^ 2 + q[3] ^ 2 + q[4] ^ 2 - 1) < 1e-6)
    end
    -- The upper arm really leads to the elbow, the lower one to the wrist.
    local tip = m.add(source.upperarm_r.p, m.turn(list[1][2], m.sub(source.lowerarm_r.p, source.upperarm_r.p)))
    assert(m.long(m.sub(tip, about.elbow)) < 0.01)
    local wrist = m.add(tip, m.turn(list[2][2], m.sub(source.hand_r.p, source.lowerarm_r.p)))
    assert(m.long(m.sub(wrist, about.wrist)) < 0.01)
end
assert(math.abs(highest - lowest - 2 * plan.arm) < 0.5)
assert(worst < 3, "his arm is too short by " .. worst)
print("BisGhost Brno grinder harness passed")
