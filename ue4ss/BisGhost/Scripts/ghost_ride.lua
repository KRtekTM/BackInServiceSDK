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
local current

function ride.reset()
    current = nil
end

-- Call before the displayed cars move: the character was carried by the pose
-- they were given last time.
function ride.tick(context, ghosts, enabled)
    current = nil
    local pawn = enabled and ue.get(context, "Pawn")
    if not ue.valid(pawn) or ue.valid(ue.get(pawn, "Loco")) then return end
    local point = crouch.standing(pawn, motion.point(ue.result(pawn, "K2_GetActorLocation")))
    local rotation = motion.rotation(ue.result(pawn, "K2_GetActorRotation"))
    if not point or not rotation then return end
    for id, ghost in pairs(ghosts) do
        for key, slot in pairs(ghost.slots) do
            local name = ghost.metadata[key] and ghost.metadata[key].name
            if slot.collision and slot.pose and name and id:match("^[%w_%-]+$") and name:match("^[%w_%-]+$")
                and motion.distance_squared(slot.pose.point, point) < 1200 ^ 2 then
                local place = ue.pose_in_frame({point = point, rotation = rotation}, slot.pose)
                local p = place.point
                if math.abs(p.x) < HALF_LENGTH_CM and math.abs(p.y) < HALF_WIDTH_CM and p.z > 0 and p.z < HEIGHT_CM then
                    current = string.format('{"with":"%s","car":"%s","x":%.1f,"y":%.1f,"z":%.1f,"yaw":%.1f}',
                        id, name, p.x, p.y, p.z, place.rotation.yaw)
                    return
                end
            end
        end
    end
end

function ride.export()
    return current and ',"ride":' .. current or ""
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
