local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path
local motion = require("ghost_motion")

local function pose(x, yaw) return {point = {x = x, y = 0, z = 0}, rotation = {pitch = 0, yaw = yaw, roll = 0}} end
local track = {}

-- Equal sender times used to hide genuine observations for an entire second.
motion.push(track, {car = pose(0, 179)}, 1000, 240, 5000)
motion.push(track, {car = pose(60, -179)}, 1000, 290, 5000)
local middle = motion.at(track, 327).car
assert(math.abs(middle.point.x - 30) < 0.001 and math.abs(middle.rotation.yaw - 180) < 0.001)
local a = motion.at(track, 365).car.point.x
local b = motion.at(track, 400).car.point.x
local c = motion.at(track, 800).car.point.x
assert(60 < a and a < b and b < c and c < 145)
assert(motion.at(track, 1000).car.point.x == c)
motion.push(track, {car = pose(20000, 20)}, 1020, 1016, 5000)
assert(motion.at(track, 1016).car.point.x == 20000)

local cars = motion.consist({
    train = {class_name = "BP_Train_8171_C"},
    consist = {
        {name = "CAB", class_name = "BP_Train_8171_C", possessed = true,
            world_position = {x = -40000, y = 50000}, rotation = {x = 12, y = 40, z = 4}},
        {name = "CAB", class_name = "BP_Train_8171_C",
            world_position = {x = -40400, y = 48402}, rotation = {x = -12, y = -140, z = -4}},
    },
})
assert(cars["1/BP_Train_8171_C/cab"].point.x == -40000)
local measured = cars["2/BP_Train_8171_C/cab"]
assert(measured.point.x == -40400 and measured.point.y == 48402)
assert(measured.rotation.yaw == -140 and measured.rotation.pitch == -12)
-- Reordering Vagons must not change a named car's render identity.
local reordered = motion.consist({
    train = {class_name = "BP_Train_8171_C"},
    consist = {
        {name = "CAB", class_name = "BP_Train_8171_C",
            world_position = {x = -40400, y = 48402}, rotation = {x = -12, y = -140, z = -4}},
        {name = "CAB2", class_name = "BP_Train_8171_C", possessed = true,
            world_position = {x = -40000, y = 50000}, rotation = {x = 12, y = 40, z = 4}},
    },
})
local reordered_point = reordered["CAB/BP_Train_8171_C/cab"].point
assert(reordered_point.x == measured.point.x and reordered_point.y == measured.point.y
    and reordered_point.z == measured.point.z)
-- Without measured cars the consist is laid out behind the driven cab and the
-- rear cab is turned around.
local estimated = motion.consist({
    train = {class_name = "BP_Train_8171_C", world_position = {x = -40000, y = 50000}, rotation = {x = 0, y = 90, z = 0}},
    consist = {{role = "cab", possessed = true}, {role = "wagon"}, {role = "cab"}},
})
local rear = estimated["3/BP_Train_8171_C/cab"]
assert(math.abs(rear.point.x + 40000) < 0.01 and math.abs(rear.point.y - 45900) < 0.01)
assert(math.abs(motion.angle_delta(rear.rotation.yaw, -90)) < 0.001)
assert(estimated["2/BP_Train_8171_vagon_C/wagon"].rotation.yaw == 90)
io.write("BisGhost motion harness passed\n")
