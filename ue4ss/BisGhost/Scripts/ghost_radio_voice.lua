local motion = require("ghost_motion")
local ue = require("ghost_unreal")
local mushroom = require("ghost_mushroom")
local recording = require("ghost_recording")
local handset = require("ghost_handset")
local voice = {}

-- The prepared messages are also heard: from the radio of the own cab, from the own
-- hand-held one, or from that of somebody who stands nearby. A hand-held radio is
-- heard only while it is in the hand; everybody else has just the text. The SDK says
-- which recording belongs to a message, see radio.py. Each is loaded when it is first needed.
local FULL_CM, HEARD_CM = 200, 1800
local CAB, IN_HAND = 0.9, 0.9
local MAX_WAITING, GIVE_UP_MS = 3, 15000
local PAUSE_MS = 300                -- between two messages
local PHONE_CLASS, PHONE_CM = "BP_phone_MASTER_C", 400
local NEAR_CM, CAB_FLOOR_CM = 45, 150 -- the own radio from the eyes, that of a cab from its floor

local mouth, lines, waiting, current, phone

function voice.reset() mouth, lines, waiting, current, phone = nil, {}, {}, nil, nil end

function voice.release()
    if mouth then ue.destroy(mouth.actor) end
    voice.reset()
end

local function near_eyes(context, point, down)
    local turn = ue.result(ue.get(context, "PlayerCameraManager"), "GetCameraRotation")
    local yaw = math.rad(tonumber(ue.get(turn, "Yaw")) or 0)
    -- Ahead and to the right, where the hand is.
    return {x = point.x + NEAR_CM * (math.cos(yaw) - 0.5 * math.sin(yaw)), y = point.y + NEAR_CM * (math.sin(yaw) + 0.5 * math.cos(yaw)), z = point.z - down}
end

-- The radio of the own cab, looked up once for every message.
local function cab_radio(point)
    if phone == nil then
        phone = false
        local nearest = PHONE_CM ^ 2
        for _, actor in ipairs(ue.find_all(PHONE_CLASS)) do
            local place = motion.point(ue.result(actor, "K2_GetActorLocation"))
            local distance = place and motion.distance_squared(point, place)
            if distance and distance < nearest then phone, nearest = actor, distance end
        end
    end
    return phone and ue.valid(phone) and motion.point(ue.result(phone, "K2_GetActorLocation")) or nil
end

local function in_cab(context)
    local pawn = ue.get(context, "Pawn")
    return ue.valid(pawn) and ue.valid(ue.get(pawn, "Loco"))
end

-- Whether the player's own radio can be heard: that of the cab, or the one in the hand.
function voice.listening(context) return in_cab(context) or handset.ready() == true end

-- Where the nearest radio is and how loud it is heard. Nil: there is none.
local function source(context, ghosts, point)
    if in_cab(context) then return cab_radio(point) or near_eyes(context, point, 30), CAB end
    if handset.ready() then return near_eyes(context, point, 15), IN_HAND end
    local found, nearest = nil, HEARD_CM ^ 2
    for _, ghost in pairs(ghosts) do
        local place
        if ghost.in_cab then
            place = ghost.anchor and ghost.anchor.point
            place = place and {x = place.x, y = place.y, z = place.z + CAB_FLOOR_CM}
        elseif ghost.on_foot and ghost.peer and ghost.peer.handset then
            place = ghost.world_place and ghost.world_place.point
        end
        local distance = place and motion.distance_squared(point, place)
        if distance and distance < nearest then found, nearest = place, distance end
    end
    if not found then return nil end
    local distance = math.sqrt(nearest)
    return found, IN_HAND * math.min(1, FULL_CM / math.max(1, distance)) * math.min(1, 2 * (1 - distance / HEARD_CM))
end

local function put(place, loud)
    ue.move(mouth, {point = place, rotation = {pitch = 0, yaw = 0, roll = 0}})
    if current.loud and math.abs(loud - current.loud) < 0.01 then return end
    current.loud = loud
    ue.call(current.line.component, "SetVolumeMultiplier", loud)
end

-- A message to be heard as soon as nothing else sounds. False: there is no recording
-- of it, or no radio around.
function voice.say(spec, context, ghosts, point, now)
    if not recording.usable(spec) or not point or not source(context, ghosts, point) then return false end
    if #waiting >= MAX_WAITING then return false end
    waiting[#waiting + 1] = {spec = spec, since = now}
    return true
end

function voice.tick(world, context, ghosts, point, now)
    if mouth and not ue.valid(mouth.actor) then voice.reset() end
    if current then
        if now >= current.ends or not ue.valid(current.line.component) then
            current = nil
        elseif point then
            local place, loud = source(context, ghosts, point)
            if place then put(place, loud) elseif current.loud ~= 0 then
                current.loud = 0
                ue.call(current.line.component, "SetVolumeMultiplier", 0)
            end
        end
        return
    end
    local next_one = waiting[1]
    if not next_one or not point then return end
    if now - next_one.since > GIVE_UP_MS then
        table.remove(waiting, 1)
        return
    end
    if not mouth then
        local actor = mushroom.empty(world, {point = point, rotation = {pitch = 0, yaw = 0, roll = 0}})
        if not actor then return end
        mouth = {actor = actor}
    end
    local spec = next_one.spec
    local line = lines[spec.file]
    if not line then
        lines[spec.file] = recording.load(mouth.actor, spec, now)
        return
    end
    if recording.waiting(line, spec, now) then return end
    table.remove(waiting, 1)
    if not line.wave or not ue.valid(line.component) then
        lines[spec.file] = nil -- asked for again with the next such message
        return
    end
    phone = nil
    local place, loud = source(context, ghosts, point)
    if not place then return end
    current = {line = line, ends = now + 1000 * line.seconds + PAUSE_MS}
    put(place, loud)
    ue.call(line.component, "Play", 0)
end

voice.reset()
return voice
