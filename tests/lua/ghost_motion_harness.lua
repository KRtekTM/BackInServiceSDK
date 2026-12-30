local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path
local motion = require("ghost_motion")

local function pose(x, yaw) return {point = {x = x, y = 0, z = 0}, rotation = {pitch = 0, yaw = yaw, roll = 0}} end
local track = {}

-- Equal sender times used to hide genuine observations for an entire second.
motion.push(track, {car = pose(0, 179)}, 1000, 240, 850)
motion.push(track, {car = pose(60, -179)}, 1000, 290, 850)
local middle = motion.at(track, 327).car
assert(math.abs(middle.point.x - 30) < 0.001 and math.abs(middle.rotation.yaw - 180) < 0.001)
local a = motion.at(track, 365).car.point.x
local b = motion.at(track, 400).car.point.x
local c = motion.at(track, 800).car.point.x
assert(60 < a and a < b and b < c and c < 145)
assert(motion.at(track, 1000).car.point.x == c)
motion.push(track, {car = pose(20000, 20)}, 1020, 1016, 850)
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
-- Doors are shown as late as the car they belong to, and every change of them is.
local owner = {motion = {delay = 100}}
local function told(open, at)
    local cars = {car = {left_door = open, right_door = false}}
    motion.note_doors(owner, cars, at)
    owner.metadata = cars
end
local function shown(now) motion.move_doors(owner, now) return owner.metadata.car.left_door end
told(false, 1000)
assert(shown(1000) == false)
told(true, 1050)
assert(shown(1149) == false and shown(1150) == true and owner.metadata.car.right_door == false)
told(true, 1200) told(false, 1210) told(true, 1220)
assert(shown(1300) == true and shown(1310) == false and shown(1320) == true)
told(true, 1400)
assert(shown(1400) == true, "a new message keeps what is shown")
owner.doors = nil
told(true, 1500)
assert(shown(1500) == true, "a car that comes with open doors")

-- Trains: 45 km/h from a game with uneven frames over a network that is late at random.
local function ride(place, seconds, lost, lost_ms)
    math.randomseed(5)
    local rail, game, at, samples = {}, 1000, 0, {}
    while game < seconds * 1000 + 1000 do
        game = game + 50 * (0.7 + 0.6 * math.random())
        at = math.max(at + 0.1, game - 700 + 25 * math.random() + (math.random() < 0.03 and 70 or 0))
        if not (lost and game > lost and game < lost + (lost_ms or 500)) then samples[#samples + 1] = {stamp = game, at = at} end
    end
    local shown, next_sample = {}, 1
    for now = 400, seconds * 1000 - 200, 17 do
        while samples[next_sample] and samples[next_sample].at <= now do
            local item = samples[next_sample]
            local x = place(item.stamp - 1000)
            motion.push(rail, {a = pose(x, 179.5 + x / 1e5), b = pose(x - 2050, -0.5 + x / 1e5)}, item.stamp, item.at, 5500)
            next_sample = next_sample + 1
        end
        local poses = motion.at(rail, now)
        if poses then
            assert(math.abs(poses.a.point.x - poses.b.point.x - 2050) < 0.001)
            assert(motion.at(rail, now) == poses) -- the map asks again in the same frame
            shown[#shown + 1] = {now = now, x = poses.a.point.x, yaw = poses.a.rotation.yaw}
        end
    end
    return shown, rail
end

local shown, rail = ride(function(t) return t * 1.25 end, 20)
for index = 60, #shown do
    local speed = (shown[index].x - shown[index - 1].x) / (shown[index].now - shown[index - 1].now)
    assert(math.abs(speed / 1.25 - 1) < 0.045, speed)
    assert(math.abs(motion.angle_delta(shown[index].yaw, 179.5 + shown[index].x / 1e5)) < 0.01)
end
assert(rail.delay > 120 and rail.delay < 260 and #rail.samples < 20)
-- Setting off and stopping: never back, never beyond the end, and at rest at the end.
shown = ride(function(t)
    t = t / 1000
    if t < 5 then return 0 elseif t < 13 then return 55 * (t - 5) ^ 2 elseif t < 21 then return 7040 - 55 * (21 - t) ^ 2 end
    return 7040
end, 25)
for index = 2, #shown do
    assert(shown[index].x >= shown[index - 1].x - 0.3 and shown[index].x > -0.3 and shown[index].x < 7040.5)
end
assert(math.abs(shown[#shown].x - 7040) < 0.01)
-- A gap of 0.3 s is a long frame of the other game, a train goes over it as before.
shown = ride(function(t) return t * 1.25 end, 20, 9000, 300)
for index = 60, #shown do
    local speed = (shown[index].x - shown[index - 1].x) / 17
    assert(math.abs(speed / 1.25 - 1) < 0.1, speed)
end
-- Half a second without data: it slows down and catches up, it does not jump.
shown = ride(function(t) return t * 1.25 end, 20, 9000)
local slowest, fastest = 9, 0
for index = 60, #shown do
    local speed = (shown[index].x - shown[index - 1].x) / 17
    slowest, fastest = math.min(slowest, speed), math.max(fastest, speed)
end
assert(slowest > -0.001 and fastest < 1.25 * 2.2, slowest .. " " .. fastest)
-- A teleport is not a ride, another train neither.
rail = {}
motion.push(rail, {a = pose(0, 0)}, 1000, 0, 5500)
motion.push(rail, {a = pose(60, 0)}, 1050, 50, 5500)
motion.push(rail, {a = pose(90000, 0)}, 1100, 100, 5500)
assert(motion.at(rail, 101).a.point.x == 90000)
motion.push(rail, {b = pose(5, 0)}, 1150, 150, 5500)
assert(motion.at(rail, 151).b.point.x == 5 and motion.at(rail, 151).a == nil)
io.write("BisGhost motion harness passed\n")
