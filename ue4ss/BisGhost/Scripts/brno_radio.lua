-- The radio Tesla Domino 2 on the crates of the pyrotechnicians, tuned to Šalina FM. The SDK
-- prepares its programme in parts of a few minutes, see brno_radio.py; they are played here one
-- after another. Which one it is and where in it follows from the clock of the room, so all players
-- hear the same. Without a programme the radio only stands there.
local ue = require("ghost_unreal")
local mushroom = require("ghost_mushroom")
local recording = require("ghost_recording")
local radio = {}

-- To be set by ear. In front of it, where the pyrotechnicians work: how loud, full up to so many cm
-- and silent from so many on. The barrel organ is 26 m away.
radio.loud, radio.near, radio.far = 0.9, 600, 1600
-- Behind it, to the square: this part of what is heard as far in front of it, silent from so many cm
-- on, and duller. The fence is 1.1 to 1.4 m behind it.
radio.back, radio.back_far = 0.45, 1100
radio.CLEAR_HZ, radio.DULL_HZ = 8000, 1500
radio.UNDER_TALK = 0.35
local STEP_MS, FADE_MS = 100, 700
local ASTRAY_S, SETTLE_MS = 0.4, 1000    -- a sound so far from its place is moved, but not over and over
local SOON_S = 100                       -- the next part is loaded so long before its turn, enough for a second try
local JUMP_MS = 1500
local SEEN_CM = 5000.0                    -- farther than this it is a few dots
local PLAY_SILENT = 1                    -- EVirtualizationMode, see brno_organ.lua
local SILENT = 0.0001
local TURN = 0.15                         -- the most of the way from the front to the back in one step

local plan, stands, retry, items, due, level, shift, told, now_part, behind

function radio.reset()
    plan, stands, retry, items, due, level = nil, {}, 0, {}, 0, 0
    shift, told, now_part, behind = nil, nil, nil, nil
end

-- Its pieces come one in a frame, so that no frame gets long.
local function stand(base, folder, model, now)
    if not plan then plan = dofile(folder .. "radio.lua") return end
    if now < retry then return end
    for index, parts in ipairs(plan.pieces) do
        if not ue.valid(stands[index]) then
            retry = now + (stands[index] and 3000 or 0)
            local actor, component = model("radio", load(parts, "radio", "t", {})())
            stands[index] = actor
            ue.call(component, "SetCullDistance", SEEN_CM)
            ue.call(stands[index], "K2_SetActorLocationAndRotation", ue.xyz({x = base.x + plan.point.x, y = base.y + plan.point.y, z = base.z + plan.point.z}),
                {Pitch = 0, Yaw = plan.yaw, Roll = 0}, false, {}, true)
            return
        end
    end
end

-- The clock of the room, in seconds since 1970; it goes smoothly between the messages from the SDK.
function radio.clock(payload, now)
    local at = payload.generated_ms
    if type(at) == "number" and at ~= told then
        told = at
        local fresh = at + (type(payload.forager) == "table" and tonumber(payload.forager.clock_offset_ms) or 0) - now
        if not shift or math.abs(fresh - shift) > JUMP_MS then shift = fresh else shift = shift + (fresh - shift) * 0.05 end
    end
    return shift and (now + shift) / 1000
end

-- Which of the prepared parts is on at ``at`` seconds of the loop, and which one comes and when.
function radio.choose(parts, loop, at)
    local current, following, wait
    for _, part in ipairs(parts) do
        local since = (at - part.start) % loop
        if since < part.seconds then
            -- A part has a bit of silence at its end, there the next one is already on.
            if not current or since < (at - current.start) % loop then current = part end
        end
    end
    for _, part in ipairs(parts) do
        local left = (part.start - at) % loop
        if part ~= current and (not wait or left < wait) then following, wait = part, left end
    end
    return current, following, wait
end

local function usable(show)
    if type(show) ~= "table" or type(show.loop) ~= "number" or show.loop <= 0 or type(show.parts) ~= "table" then return false end
    for _, part in ipairs(show.parts) do
        if not recording.usable(part) or type(part.start) ~= "number" then return false end
    end
    return #show.parts > 0
end

local function drop(file)
    local item = items[file]
    items[file] = nil
    if item.sound and ue.valid(item.sound.component) then ue.call(item.sound.component, "Stop") end
    ue.destroy(item.actor)
end

local function loudness(item, value)
    if item.level == value or not ue.valid(item.sound.component) then return end
    item.level = value
    ue.call(item.sound.component, "SetVolumeMultiplier", math.max(SILENT, value))
end

-- True once the part can be played. One after another, see ghost_recording.lua.
local function load(world, base, part, now)
    local item = items[part.file]
    if item and not ue.valid(item.actor) then items[part.file], item = nil, nil end
    if not item then
        local actor = mushroom.empty(world, {point = {x = base.x + plan.point.x, y = base.y + plan.point.y, z = base.z + plan.point.z + 8}, rotation = {pitch = 0, yaw = 0, roll = 0}})
        if actor then items[part.file] = {actor = actor, sound = recording.load(actor, part, now, radio.near, radio.far)} end
        return false
    end
    local sound = item.sound
    if recording.waiting(sound, part, now) then return false end
    if not sound.wave then recording.again(sound, part, now) return false end
    if not item.ready then
        item.ready = true
        ue.call(sound.wave, "SetVirtualizationMode", PLAY_SILENT)
        loudness(item, 0)
    end
    return true
end

-- A wave can be moved only when it really plays, so until it is at its place it is silent.
local function play(item, wanted, now)
    local sound = item.sound
    if not item.began then
        item.began, item.seen = now, ue.result(sound.wave, "GetPlaybackTime") or 0
        ue.call(sound.component, "Play", 0)
        return
    end
    local at = ue.result(sound.wave, "GetPlaybackTime") or 0
    if at == item.seen then
        -- The game has no sound, or it was stopped with the window in the background.
        if now - item.began > SETTLE_MS and ue.result(sound.component, "IsPlaying") == false then item.began, item.tone = nil, nil end
        return
    end
    item.seen = at
    if math.abs(at - wanted) <= ASTRAY_S then item.placed = true
    elseif now >= (item.moved or 0) then
        item.moved = now + SETTLE_MS
        ue.call(sound.wave, "RewindPlaybackTime", wanted)
        item.seen = ue.result(sound.wave, "GetPlaybackTime") or wanted
    end
end

-- How loud it may be: ``show`` during the evening until the end of the applause,
-- ``talk`` while somebody talks to the player.
function radio.wanted(show, talk)
    return show and 0 or radio.loud * (talk and radio.UNDER_TALK or 1)
end

-- Where the player is: how far, and from 0 right in front of the loudspeaker to 1 right behind it.
function radio.side(base, eye)
    local x, y, z = eye.x - base.x - plan.point.x, eye.y - base.y - plan.point.y, eye.z - base.z - plan.point.z
    local flat, yaw = math.sqrt(x * x + y * y), math.rad(plan.yaw)
    local ahead = flat > 1 and (x * math.cos(yaw) + y * math.sin(yaw)) / flat or 0
    return math.sqrt(x * x + y * y + z * z), (1 - ahead) / 2
end

-- What is left there of the loudness in front of it; the game itself makes it quieter with the distance.
function radio.part(away, side)
    local back = radio.back * math.max(0, math.min(1, (radio.back_far - away) / (radio.back_far - radio.near)))
    return 1 + (back - 1) * side
end

-- Only a sound that plays takes it, see ghost_dispatcher.lua.
local function tone(item, side)
    local hz = radio.CLEAR_HZ * (radio.DULL_HZ / radio.CLEAR_HZ) ^ side
    if item.tone and math.abs(hz / item.tone - 1) < 0.03 or not ue.valid(item.sound.component) then return end
    if not item.tone then ue.call(item.sound.component, "SetLowPassFilterEnabled", true) end
    item.tone = hz
    ue.call(item.sound.component, "SetLowPassFilterFrequency", hz)
end

function radio.tick(world, base, folder, model, payload, eye, show, talk, now)
    stand(base, folder, model, now)
    local clock = radio.clock(payload, now)
    if now < due or not plan then return end
    due = now + STEP_MS
    local files = type(payload.forager) == "table" and payload.forager.brno
    local told_show = type(files) == "table" and files.radio
    local on = clock and usable(told_show)
    -- A message can be late; the part that plays goes on without it.
    if not on and next(payload) ~= nil then
        for file in pairs(items) do drop(file) end
        now_part, level = nil, 0
    end
    if not on then return end
    local at = clock % told_show.loop
    local current, following, wait = radio.choose(told_show.parts, told_show.loop, at)
    for file in pairs(items) do
        if not (current and current.file == file) and not (following and following.file == file) then drop(file) end
    end
    now_part = current
    local step = radio.loud * STEP_MS / FADE_MS
    local away, side = radio.side(base, eye)
    behind = behind and behind + math.max(-TURN, math.min(TURN, side - behind)) or side
    local wanted = radio.wanted(show, talk) * radio.part(away, behind)
    level = level + math.max(-step, math.min(step, wanted - level))
    if current then
        if load(world, base, current, now) then
            local item = items[current.file]
            play(item, (at - current.start) % told_show.loop, now)
            loudness(item, item.placed and level or 0)
            if item.placed and item.began then tone(item, behind) end
        elseif items[current.file] then return end
    end
    if following and wait < SOON_S then load(world, base, following, now) end
end

function radio.state()
    local count = 0
    for _ in pairs(items) do count = count + 1 end
    return string.format("radio %s loaded=%d loud=%.2f", now_part and string.format("part %.0f", now_part.start) or "silent", count, level)
end

function radio.release()
    for file in pairs(items) do drop(file) end
    for _, actor in pairs(stands) do ue.destroy(actor) end
    radio.reset()
end

radio.reset()
return radio
