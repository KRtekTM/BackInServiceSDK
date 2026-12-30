local motion = require("ghost_motion")
local ue = require("ghost_unreal")
local own = require("ghost_own")
local crouch = require("ghost_crouch")
local ride = {}

-- Every player sees the others slightly in the past, so a passenger's place in
-- the world would lie metres behind a moving train. A passenger of another
-- player's train therefore reports the place inside the car.
local HALF_LENGTH_CM, HALF_WIDTH_CM, HEIGHT_CM = 1020, 145, 330
local unit = {x = 1, y = 1, z = 1}
-- The middle of a player of full height, above the floor of the car and above
-- his own feet.
local FLOOR_CM, STAND_CM = 105, 84
local DEPTH_CM = 150        -- how far below the car he can stand on the track
local CAB_WALL_CM = 817     -- the wall behind the driver, from the middle of the car
local JUMP_CM = 300         -- farther in one frame the engine does not carry him
local CARRY_FRAMES, CARRY_MS = 5, 5000
local current
local seat                  -- where he rode the last time: id, name, place
local carry                 -- where he is being put, for a few frames

function ride.reset()
    current, seat, carry = nil, nil, nil
end

-- The player in whose train he rides now.
function ride.host() return current and current.id end

-- The same, but only when he stands with that player in the cab they drive from.
function ride.cab_host(ghosts)
    local ghost = current and ghosts[current.id]
    return ghost and ghost.in_cab and ghost.cab_slot == current.slot and current.place.point.x > CAB_WALL_CM and current.id or nil
end

-- That player is gone and his train with him.
function ride.left(id)
    if current and current.id == id then current = nil end
end

local function find(ghosts, id, name)
    local ghost = ghosts[id]
    for key, slot in pairs(ghost and ghost.slots or {}) do
        if ghost.metadata[key] and ghost.metadata[key].name == name then return slot end
    end
end

-- Both are written into the message for the SDK as they are.
local function plain(id, name)
    return name and id:match("^[%w_%-]+$") and name:match("^[%w_%-]+$")
end

local function inside(p)
    return math.abs(p.x) < HALF_LENGTH_CM and math.abs(p.y) < HALF_WIDTH_CM and p.z < HEIGHT_CM
end

-- Whether a player stands in one of the cars of a real train.
function ride.inside(cars, pawn)
    local point = motion.point(ue.result(pawn, "K2_GetActorLocation"))
    local pose = point and {point = point, rotation = {pitch = 0, yaw = 0, roll = 0}}
    for _, car in ipairs(pose and cars or {}) do
        local at = own.pose(car)
        local place = at and motion.distance_squared(at.point, point) < 1200 ^ 2 and ue.pose_in_frame(pose, at)
        if place and inside(place.point) and place.point.z > 0 then return true end
    end
    return false
end

-- A car is complete when all its parts for this distance are there.
local function solid(slot)
    return slot.collision and slot.pose and slot.mesh_count >= slot.lod
end

local function walker(context)
    local pawn = ue.get(context, "Pawn")
    if not ue.valid(pawn) or ue.valid(ue.get(pawn, "Loco")) then return nil end
    local point = crouch.standing(pawn, motion.point(ue.result(pawn, "K2_GetActorLocation")))
    local rotation = motion.rotation(ue.result(pawn, "K2_GetActorRotation"))
    return point and rotation and pawn, {point = point, rotation = rotation}
end

local function put(pawn, slot, place)
    local half = ue.get(ue.get(pawn, "CapsuleComponent"), "CapsuleHalfHeight")
    local point = {x = place.point.x, y = place.point.y, z = place.point.z + 2}
    if ue.get(pawn, "bIsCrouched") == true and type(half) == "number" then point.z = point.z - STAND_CM + half end
    ue.call(ue.get(pawn, "CharacterMovement"), "StopMovementImmediately")
    ue.call(pawn, "K2_SetActorLocation", ue.xyz(ride.compose(slot.pose, {point = point, rotation = place.rotation}).point), false, {}, true)
end

-- Call before the displayed cars move: the character was carried by the pose
-- they were given last time.
function ride.tick(context, ghosts, enabled)
    current = nil
    local pawn, pose
    if enabled then pawn, pose = walker(context) end
    if not pawn then
        seat, carry = nil, nil
        return
    end
    if carry then
        -- He is on the way back to his place, wherever he is just now.
        local slot = find(ghosts, carry.id, carry.name)
        if slot and slot.pose then current = {id = carry.id, name = carry.name, place = carry.place, slot = slot, pose = slot.pose} end
        return
    end
    for id, ghost in pairs(ghosts) do
        for key, slot in pairs(ghost.slots) do
            local name = ghost.metadata[key] and ghost.metadata[key].name
            if slot.collision and slot.pose and plain(id, name)
                and motion.distance_squared(slot.pose.point, pose.point) < 1200 ^ 2 then
                local place = ue.pose_in_frame(pose, slot.pose)
                if inside(place.point) and place.point.z > 0 then
                    current = {id = id, name = name, place = place, slot = slot, pose = slot.pose}
                    -- Not the place of somebody stuck in the floor.
                    if slot.settled then seat = {id = id, name = name, place = place} end
                    return
                end
            end
        end
    end
    -- He has walked out of the train.
    local left = seat and find(ghosts, seat.id, seat.name)
    if left and left.settled then seat = nil end
end

-- Call after the displayed cars have moved. A car can appear around a player: the
-- train of somebody who was away for a while comes back, and he has fallen on the
-- track meanwhile. The floor would hold him there, so he is put on it.
function ride.follow(context, ghosts, now)
    if not carry and current and current.slot.pose and current.slot.pose ~= current.pose
        and motion.distance_squared(current.slot.pose.point, current.pose.point) > JUMP_CM ^ 2 then
        carry = {id = current.id, name = current.name, place = current.place, frames = CARRY_FRAMES, ends = now + CARRY_MS}
    end
    local pawn, pose
    for id, ghost in pairs(ghosts) do
        for key, slot in pairs(ghost.slots) do
            if not slot.collision then
                slot.settled = nil
            elseif not slot.settled and solid(slot) then
                slot.settled = true
                if not pawn then pawn, pose = walker(context) end
                local name = ghost.metadata[key] and ghost.metadata[key].name
                if pawn and plain(id, name) and not carry and motion.distance_squared(slot.pose.point, pose.point) < 1200 ^ 2 then
                    local place = ue.pose_in_frame(pose, slot.pose)
                    if inside(place.point) and place.point.z > -DEPTH_CM and place.point.z < FLOOR_CM - 25 then
                        if seat and seat.id == id and seat.name == name then
                            place = seat.place
                        else
                            -- In the aisle there is nothing to stand in.
                            place.point.y, place.point.z = 0, FLOOR_CM
                        end
                        carry = {id = id, name = name, place = place, frames = CARRY_FRAMES, ends = now + CARRY_MS}
                    end
                end
            end
        end
    end
    if not carry then return end
    local slot = find(ghosts, carry.id, carry.name)
    if not pawn then pawn, pose = walker(context) end
    if not slot or not slot.pose or not pawn or now > carry.ends then
        carry = nil
        return
    end
    -- The engine adds the way of the car once more after that, so his place is
    -- checked in the next frames too.
    if motion.distance_squared(ue.pose_in_frame(pose, slot.pose).point, carry.place.point) > 30 ^ 2 then put(pawn, slot, carry.place) end
    if solid(slot) then carry.frames = carry.frames - 1 end
    if carry.frames <= 0 then carry = nil end
end

function ride.export()
    if not current then return "" end
    local p = current.place.point
    return string.format(',"ride":{"with":"%s","car":"%s","x":%.1f,"y":%.1f,"z":%.1f,"yaw":%.1f}',
        current.id, current.name, p.x, p.y, p.z, current.place.rotation.yaw)
end

-- A place reported by another player.
function ride.read(value)
    if type(value) ~= "table" or type(value.with) ~= "string" or type(value.car) ~= "string" then return nil end
    for _, key in ipairs({"x", "y", "z", "yaw"}) do
        if type(value[key]) ~= "number" or math.abs(value[key]) > HALF_LENGTH_CM + 100 then return nil end
    end
    return {with = value.with, car = value.car, place = {point = {x = value.x, y = value.y, z = value.z},
        rotation = {pitch = 0, yaw = value.yaw, roll = 0}}}
end

-- The car a passenger stands in: its pose, and what the figure is attached to.
function ride.car(seat, ghosts, player_id, context, now)
    if seat.with == player_id then
        local car = own.loco(context) and own.find(seat.car, now)
        local pose = car and own.pose(car)
        return pose, pose and own.body(car)
    end
    local ghost = ghosts[seat.with]
    for id, slot in pairs(ghost and ghost.slots or {}) do
        if ghost.metadata[id] and ghost.metadata[id].name == seat.car and slot.pose and slot.lod and slot.lod > 0 then
            return slot.pose, ue.get(slot.actor, "RootComponent")
        end
    end
end

function ride.compose(car, place)
    return ue.compose_pose({point = car.point, rotation = car.rotation, scale = unit}, place.point, place.rotation, unit)
end

return ride
