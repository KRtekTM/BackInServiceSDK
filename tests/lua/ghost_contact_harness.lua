-- Contact of the player's own train with displayed trains, and passengers.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path

local function object(name, fields)
    local item = fields or {}
    function item:IsValid() return not self.dead end
    function item:GetAddress() return tostring(self) end
    function item:GetFName() return {ToString = function() return name end} end
    return item
end
local function own_car(name, x)
    local car = object(name, {["crashed?"] = false, crashes = 0, x = x})
    car.train = object("train")
    function car.train:K2_GetComponentLocation() return {X = car.x, Y = 0, Z = 0} end
    function car.train:K2_GetComponentRotation() return {Pitch = 0, Yaw = 0, Roll = 0} end
    function car:crash_to_loco() self.crashes = self.crashes + 1; self["crashed?"] = true end
    return car
end
local front, rear = own_car("Train_1", 0), own_car("Train_2", -2051)
front.Loco, rear.Loco = front, front
local parked = own_car("Train_9", 0)
parked.Loco = parked
FindAllOf = function(name) return name == "BP_train_master_BASE_C" and {front, rear, parked} or {} end
StaticFindObject = function() end
local context = object("controller", {Pawn = front})

local crash, ride = require("ghost_crash"), require("ghost_ride")
local flat = {pitch = 0, yaw = 0, roll = 0}
local karel, eva = {id = "karel"}, {id = "eva"}
local ghosts = {karel = karel, eva = eva}
local place, now = {karel = 5000, eva = 9000}, 0
local side, enabled = 0, true
local function step(count)
    for _ = 1, count or 1 do
        now = now + 16
        local cars = {}
        for id, x in pairs(place) do
            cars[#cars + 1] = {ghost = ghosts[id], pose = {point = {x = x, y = id == "karel" and side or 0, z = 0}, rotation = flat}}
        end
        crash.tick(context, cars, ghosts, "me", enabled, now)
    end
end
local function approach(id, target, speed)
    while math.abs(place[id] - target) > speed do
        place[id] = place[id] + (target > place[id] and speed or -speed)
        step()
    end
    place[id] = target
    step()
end

step(5)
-- Two other players collide with each other: nothing happens here.
approach("eva", 5200, 20)
assert(front.crashes == 0 and crash.export() == "", "a crash of others is not ours")
approach("eva", 9000, 20)
-- Someone drives into the player's train.
approach("karel", 1950, 20)
assert(front.crashes == 1 and rear.crashes == 0 and parked.crashes == 0)
assert(crash.export():match('^,"crash":{"with":"karel","count":%d+}$'), crash.export())
step(800)
assert(front.crashes == 1, "one contact is one crash")
assert(front["crashed?"] == false, "the controls must come back")
-- A train on the neighbouring track, and one that appears inside ours.
approach("karel", 5000, 20)
side = 400
approach("karel", -1000, 20)
approach("karel", 5000, 20)
side = 0
place.karel = 500
step(5)
assert(front.crashes == 1, "neither passing nor appearing is a crash")
place.karel = 5000
step(5)
-- The other participant measured a crash; it is meant only for its partner.
step(300)
karel.crash = {with = "eva", count = 7}
step(2)
assert(front.crashes == 1)
karel.crash = {with = "me", count = 8}
step(3)
assert(front.crashes == 2)
-- With collisions off nothing is measured.
step(400)
enabled = false
approach("karel", 1950, 20)
assert(front.crashes == 2)

-- Passengers -----------------------------------------------------------------
local pawn = object("walker", {x = 5300})
function pawn:K2_GetActorLocation() return {X = self.x, Y = 1050, Z = 105} end
function pawn:K2_GetActorRotation() return {Pitch = 0, Yaw = 90, Roll = 0} end
local walker = object("controller", {Pawn = pawn})
local root = object("root")
local slot = {collision = true, lod = 7, actor = object("car", {RootComponent = root}),
    pose = {point = {x = 5000, y = 1000, z = 0}, rotation = flat}}
local riders = {karel = {metadata = {a = {name = "Car_1"}}, slots = {a = slot}}}
ride.tick(walker, riders, true)
assert(ride.export() == ',"ride":{"with":"karel","car":"Car_1","x":300.0,"y":50.0,"z":105.0,"yaw":90.0}', ride.export())
ride.tick(walker, riders, false)
assert(ride.export() == "")
pawn.x = 6200
ride.tick(walker, riders, true)
assert(ride.export() == "", "beside the train is not a ride")
ride.tick(context, riders, true)
assert(ride.export() == "", "a driver is no passenger")

assert(ride.read(nil) == nil and ride.read({with = "me", car = "Train_2", x = 1e6, y = 0, z = 0, yaw = 0}) == nil)
local seat = assert(ride.read({with = "me", car = "Train_2", x = 100, y = 0, z = 105, yaw = 0}))
local pose, body = ride.car(seat, riders, "me", context, now)
assert(pose.point.x == -2051 and body == rear.train, "a passenger of our train hangs on its real body")
assert(math.abs(ride.compose(pose, seat.place).point.x + 1951) < 0.01)
pose, body = ride.car(assert(ride.read({with = "karel", car = "Car_1", x = 1, y = 0, z = 0, yaw = 0})), riders, "me", context, now)
assert(pose == slot.pose and body == root)
assert(ride.car({with = "nobody", car = "Car_1"}, riders, "me", context, now) == nil)

-- A train that comes back around its passenger -----------------------------------
local function near(a, b) return math.abs(a - b) < 0.1 end
local fallen = object("walker", {x = 5300, y = 1050, z = 105, CharacterMovement = object("movement", {stops = 0})})
function fallen.CharacterMovement:StopMovementImmediately() self.stops = self.stops + 1 end
function fallen:K2_GetActorLocation() return {X = self.x, Y = self.y, Z = self.z} end
function fallen:K2_GetActorRotation() return {Pitch = 0, Yaw = 90, Roll = 0} end
function fallen:K2_SetActorLocation(p, sweep, hit, teleport)
    assert(sweep == false and type(hit) == "table" and teleport == true)
    self.x, self.y, self.z = p.X, p.Y, p.Z
end
local passenger = object("controller", {Pawn = fallen})
local function new_slot(x)
    return {collision = true, lod = 7, mesh_count = 0, actor = slot.actor, pose = {point = {x = x, y = 1000, z = 0}, rotation = flat}}
end
local function frame(enabled)
    now = now + 16
    ride.tick(passenger, riders, enabled ~= false)
    ride.follow(passenger, riders, now)
end
ride.reset()
riders.karel.slots.a = new_slot(5000)
riders.karel.slots.a.mesh_count = 7
frame() frame()
assert(ride.host() == "karel" and fallen.x == 5300 and fallen.z == 105, "a passenger who stands well is left alone")
ride.left("karel")
assert(ride.host() == nil and ride.export() == "", "no place in a train that is gone")
riders.karel.slots.a = nil
fallen.z = -44
frame()
assert(ride.export() == "")
riders.karel.slots.a = new_slot(5000)
frame()
assert(fallen.z == -44, "there is no floor to stand on yet")
riders.karel.slots.a.mesh_count = 7
frame()
assert(near(fallen.x, 5300) and near(fallen.y, 1050) and near(fallen.z, 107), "back at his place in the car")
for _ = 1, 8 do frame() end
assert(ride.export():find('"car":"Car_1"', 1, true) and fallen.CharacterMovement.stops == 1)
-- He falls to the floor and walks on by himself.
fallen.x, fallen.z = 5200, 105
frame()
assert(fallen.x == 5200, "he can walk again")
-- The train goes on far away: the engine moves him too, or twice as far.
now = now + 16
ride.tick(passenger, riders, true)
riders.karel.slots.a.pose = {point = {x = 45000, y = 1000, z = 50}, rotation = flat}
ride.follow(passenger, riders, now)
assert(near(fallen.x, 45200) and near(fallen.z, 157), "carried along")
fallen.x = 85200
frame()
assert(near(fallen.x, 45200), "and not twice")
for _ = 1, 8 do frame() end
-- He gets off, and stands on the track when another train appears there.
fallen.y = 3000
frame()
assert(ride.host() == nil)
fallen.x, fallen.y, fallen.z = 5400, 1100, -40
riders.karel.slots.a = new_slot(5000)
riders.karel.slots.a.mesh_count = 7
frame()
assert(near(fallen.x, 5400) and near(fallen.y, 1000) and near(fallen.z, 107), "into the aisle of a car he was not in")
for _ = 1, 8 do frame() end
-- Beside the train nothing happens, and with the collisions off neither.
fallen.y, fallen.z = 1300, -40
frame()
riders.karel.slots.a = new_slot(5000)
riders.karel.slots.a.mesh_count = 7
frame()
assert(fallen.y == 1300 and fallen.z == -40)
fallen.y = 1000
frame(false)
assert(fallen.z == -40 and ride.export() == "")
io.write("BisGhost contact harness passed\n")
