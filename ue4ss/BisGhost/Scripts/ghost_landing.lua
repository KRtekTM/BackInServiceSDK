-- A map is still being read from the disk when the player already stands in it, and who
-- takes a step before the floor is there falls below the world. So he is held where the
-- map begins until there is a floor, and whoever falls out of the world anyway is put
-- back where he stood last. Who sits in a train is left alone.
local motion = require("ghost_motion")
local ue = require("ghost_unreal")
local landing = {}

landing.HOLD_MS, landing.EDGE_MS = 10000, 3000      -- nobody is held longer; the second one when only the surroundings are missing
local TIMES = 3                    -- the floor has to be found in a row
local DEEP_CM, BOTTOM_CM = 400, 20000
local START_CM = 150               -- this near a start of the map he has just come
local FALLEN_CM, STEP_MS, AGAIN_MS = 300, 500, 4000
local NEAR = {{35, 0}, {-35, 0}, {0, 35}, {0, -35}}
local FAR = {{200, 0}, {-200, 0}, {0, 200}, {0, -200}}
local NO_COLOR = {R = 0, G = 0, B = 0, A = 0}
local fresh, hold, stood, step_at, saved_at

function landing.reset() fresh, hold, stood, step_at, saved_at = true, nil, {}, 0, nil end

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
local function catch(context, pawn, player, safe, now)
    if ue.result(ue.get(pawn, "CharacterMovement"), "IsFalling") ~= true then
        if now >= step_at then
            step_at = now + STEP_MS
            stood = {player, stood[1]}
        end
        return
    end
    local last = stood[1]
    if not last or player.z > last.z - FALLEN_CM or landing.floor(context, player, BOTTOM_CM) then return end
    local again = saved_at and now - saved_at < AGAIN_MS
    local to = again and safe or stood[2] or last
    saved_at = now
    put(context, pawn, {x = to.x, y = to.y, z = to.z + 5})
    print(string.format("[BisGhost] a player fell out of the world at %.0f %.0f %.0f and is back", player.x, player.y, player.z))
end

-- Whether he already stands in the new map, or sits in a train and needs no floor.
function landing.settled(context)
    local pawn = ue.get(context, "Pawn")
    if not ue.valid(pawn) then return false end
    return ue.class_name(pawn) ~= "BP_FirstPersonCharacter_C" or not fresh and not hold
end

-- ``busy`` is true while somebody else moves him and holds him, ``covered`` while he sees
-- only a loading screen (ghost_veil): then he is held as long as there is no floor.
function landing.tick(context, safe, busy, now, covered)
    local pawn = ue.get(context, "Pawn")
    if ue.class_name(pawn) ~= "BP_FirstPersonCharacter_C" then stood = {} return end
    if busy then fresh, hold, stood = false, nil, {} return end
    local player = motion.point(ue.result(pawn, "K2_GetActorLocation"))
    if player and not arrive(context, pawn, player, now, covered) then catch(context, pawn, player, safe, now) end
end

function landing.release()
    if hold and hold.held then landing.free(ue.get(ue.find_first("playerController_C"), "Pawn")) end
    landing.reset()
end

landing.reset()
return landing
