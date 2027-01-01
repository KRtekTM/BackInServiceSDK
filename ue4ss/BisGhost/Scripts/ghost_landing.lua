-- A map is still being read from the disk when the player already stands in it, and who
-- takes a step before the floor is there falls below the world. So he is held where the
-- map begins until there is a floor, and whoever falls out of the world anyway is put
-- back where he stood last. Who sits in a train is left alone. In Brno it is known how low
-- one can stand, so who got stuck in a pit of the ground is put back as well.
local motion = require("ghost_motion")
local ue = require("ghost_unreal")
local landing = {}

landing.HOLD_MS, landing.EDGE_MS = 10000, 3000      -- nobody is held longer; the second one when only the surroundings are missing
local TIMES = 3                    -- the floor has to be found in a row
local DEEP_CM, BOTTOM_CM = 400, 20000
local START_CM = 150               -- this near a start of the map he has just come
local FALLEN_CM, STEP_MS, AGAIN_MS = 300, 500, 4000
local PIT_CM, STAND_CM = 50, 84    -- this deep is a pit; the middle of who stands is this high
local NEAR = {{35, 0}, {-35, 0}, {0, 35}, {0, -35}}
local FAR = {{200, 0}, {-200, 0}, {0, 200}, {0, -200}}
local NO_COLOR = {R = 0, G = 0, B = 0, A = 0}
local fresh, hold, stood, step_at, saved_at, pit

function landing.reset() fresh, hold, stood, step_at, saved_at, pit = true, nil, {}, 0, nil, nil end

-- Whether there is something to stand on below ``point``, ``deep`` cm at the most.
function landing.floor(context, point, deep)
    local system, world = ue.object("/Script/Engine.Default__KismetSystemLibrary"), ue.result(context, "GetWorld")
    if not system or not ue.valid(world) then return false end
    return ue.result(system, "LineTraceSingle", world, {X = point.x, Y = point.y, Z = point.z}, {X = point.x, Y = point.y, Z = point.z - deep},
        0, false, {}, 0, {}, true, NO_COLOR, NO_COLOR, 0) == true
end

-- The floor is there under him, around him and where his first step leads.
function landing.solid(context, point)
    if not landing.floor(context, point, DEEP_CM) then return false end
    for _, ring in ipairs({NEAR, FAR}) do
        local found = 0
        for _, a in ipairs(ring) do
            if landing.floor(context, {x = point.x + a[1], y = point.y + a[2], z = point.z}, DEEP_CM) then found = found + 1 end
        end
        if found < 3 then return false end
    end
    return true
end

function landing.freeze(pawn) ue.call(ue.get(pawn, "CharacterMovement"), "DisableMovement") end
function landing.free(pawn) ue.call(ue.get(pawn, "CharacterMovement"), "SetMovementMode", 1, 0) end

local function put(context, pawn, point)
    ue.call(ue.get(pawn, "CharacterMovement"), "StopMovementImmediately")
    local turn = ue.result(context, "GetControlRotation")
    return ue.call(pawn, "K2_TeleportTo", ue.xyz(point), {Pitch = 0, Yaw = turn and turn.Yaw or 0, Roll = 0})
end

-- He may have begun to fall before we saw him.
local function start_of(player)
    for _, actor in ipairs(ue.find_all("PlayerStart")) do
        local p = ue.valid(actor) and motion.point(ue.result(actor, "K2_GetActorLocation"))
        if p and (p.x - player.x) ^ 2 + (p.y - player.y) ^ 2 < START_CM ^ 2 and player.z < p.z + 50 then return p end
    end
    return player
end

local function arrive(context, pawn, player, now, covered)
    if fresh then
        fresh = false
        hold = {point = start_of(player), ends = now + landing.HOLD_MS, times = 0}
    end
    if not hold then return false end
    hold.times = landing.solid(context, hold.point) and hold.times + 1 or 0
    local floor = landing.floor(context, hold.point, DEEP_CM)
    local ends = floor and hold.ends - landing.HOLD_MS + landing.EDGE_MS or hold.ends
    if hold.times >= TIMES or now >= ends and (floor or not covered) then
        if hold.held then landing.free(pawn) end
        hold = nil
        return false
    end
    if hold.times == 0 then
        if not hold.held then put(context, pawn, hold.point) end
        hold.held = true
    end
    if hold.held then landing.freeze(pawn) end
    return true
end

-- ``safe`` is where he is put when the last place does not hold him either.
local function back(context, pawn, player, safe, now, what)
    local again = saved_at and now - saved_at < AGAIN_MS
    local to = again and safe or stood[2] or stood[1] or safe
    if not to then return end
    saved_at, pit = now, nil
    put(context, pawn, {x = to.x, y = to.y, z = to.z + 5})
    print(string.format("[BisGhost] a player %s at %.0f %.0f %.0f and is back", what, player.x, player.y, player.z))
end

-- How deep his feet are below the lowest place one can stand on there; below zero he is above it.
local function depth(pawn, player, level)
    local floor = level and ue.get(pawn, "IsSitting") ~= true and level(player)
    if not floor then return nil end
    local half = ue.get(pawn, "bIsCrouched") == true and ue.get(ue.get(pawn, "CapsuleComponent"), "CapsuleHalfHeight")
    return floor - player.z + (type(half) == "number" and half or STAND_CM)
end

local function catch(context, pawn, player, safe, now, level)
    local falling = ue.result(ue.get(pawn, "CharacterMovement"), "IsFalling") == true
    if now >= step_at then
        step_at = now + STEP_MS
        local deep = depth(pawn, player, level)
        if deep and deep > PIT_CM then
            if pit then return back(context, pawn, player, safe, now, "was in a pit") end
            pit = true
        else
            pit = nil
            if not falling and (not deep or deep <= 0) then stood = {player, stood[1]} end
        end
    end
    local last = stood[1]
    if not falling or not last or player.z > last.z - FALLEN_CM or landing.floor(context, player, BOTTOM_CM) then return end
    back(context, pawn, player, safe, now, "fell out of the world")
end

-- Whether he already stands in the new map, or sits in a train and needs no floor.
function landing.settled(context)
    local pawn = ue.get(context, "Pawn")
    if not ue.valid(pawn) then return false end
    return ue.class_name(pawn) ~= "BP_FirstPersonCharacter_C" or not fresh and not hold
end

-- ``busy`` is true while somebody else moves him and holds him, ``covered`` while he sees
-- only a loading screen (ghost_veil): then he is held as long as there is no floor.
-- ``level`` tells how low one can stand at a point, only on the square (brno_ground).
function landing.tick(context, safe, busy, now, covered, level)
    local pawn = ue.get(context, "Pawn")
    if ue.class_name(pawn) ~= "BP_FirstPersonCharacter_C" then stood, pit = {}, nil return end
    if busy then fresh, hold, stood, pit = false, nil, {}, nil return end
    local player = motion.point(ue.result(pawn, "K2_GetActorLocation"))
    if player and not arrive(context, pawn, player, now, covered) then catch(context, pawn, player, safe, now, level) end
end

function landing.release()
    if hold and hold.held then landing.free(ue.get(ue.find_first("playerController_C"), "Pawn")) end
    landing.reset()
end

landing.reset()
return landing
