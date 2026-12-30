-- Who stands in the cab with the driver of somebody else's train.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path

local function object(name, fields)
    local item = fields or {}
    function item:IsValid() return true end
    function item:GetAddress() return tostring(self) end
    function item:GetFName() return {ToString = function() return name end} end
    return item
end
package.preload.ghost_crouch = function() return {standing = function(_, point) return point end} end
StaticFindObject = function() return nil end
FindAllOf = function() return {} end
local ride = require("ghost_ride")

local place = {X = 0, Y = 0, Z = 190}
local pawn = object("pawn", {K2_GetActorLocation = function() return place end, K2_GetActorRotation = function() return {Pitch = 0, Yaw = 0, Roll = 0} end})
local context = object("controller", {Pawn = pawn})
local function slot(x, yaw) return {collision = true, settled = true, pose = {point = {x = x, y = 0, z = 0}, rotation = {pitch = 0, yaw = yaw, roll = 0}}} end
-- The front car and the rear one, whose cab looks the other way.
local front, rear = slot(0, 0), slot(-1960, 180)
local ghost = {slots = {a = front, b = rear}, metadata = {a = {name = "Train_1"}, b = {name = "Train_2"}}, in_cab = true, cab_slot = front}
local ghosts = {driver = ghost}
local function at(x) place.X = x ride.tick(context, ghosts, true) return ride.cab_host(ghosts) end

assert(at(900) == "driver" and ride.host() == "driver", "beside the driver")
assert(at(700) == nil and ride.host() == "driver", "behind the wall of the cab")
assert(at(-900) == nil, "at the other end of the car")
assert(at(-2860) == nil and ride.host() == "driver", "in the empty cab at the end of the train")
ghost.cab_slot = rear
assert(at(-2860) == "driver" and at(900) == nil, "the driver has changed cabs")
ghost.in_cab = false
assert(at(-2860) == nil, "nobody drives")
ghost.in_cab = true
assert(at(5000) == nil and ride.host() == nil, "outside")
pawn.Loco = object("own train")
assert(at(-2860) == nil, "in the own train")
io.write("BisGhost cab harness passed\n")
