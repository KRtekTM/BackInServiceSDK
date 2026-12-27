local ue = require("ghost_unreal")
local mushroom = require("ghost_mushroom")
local recording = require("ghost_recording")
local voice = {}

-- The voice of Hóstibař: a recording for every line in ghost_forager_talk.lua.
-- It comes from him and gets quiet with the distance. Without a recording only the
-- text is there.
local VOLUME = 1.0
local FULL_CM, HEARD_CM = 250, 2500
local HEAD_CM = 165

local mouth, lines, current

function voice.reset() mouth, lines, current = nil, {}, nil end

function voice.release()
    if mouth then ue.destroy(mouth.actor) end
    voice.reset()
end

-- One after another, see ghost_recording.lua.
local function load(recordings, now)
    for name, spec in pairs(recordings) do
        if lines[name] and recording.usable(spec) and recording.waiting(lines[name], spec, now) then return end
    end
    for name, spec in pairs(recordings) do
        if not lines[name] and recording.usable(spec) then
            lines[name] = recording.load(mouth.actor, spec, now)
            return
        end
    end
    for name, spec in pairs(recordings) do
        if lines[name] and recording.again(lines[name], spec, now) then return end
    end
end

local function loudness(distance)
    if distance >= HEARD_CM then return 0 end
    return VOLUME * math.min(1, FULL_CM / math.max(1, distance)) * math.min(1, 2 * (1 - distance / HEARD_CM))
end

-- Only one line sounds at a time.
function voice.stop()
    if current then ue.call(current.component, "FadeOut", 0.25, 0, 0) end
    current = nil
end

-- Says a line and returns how many seconds it takes.
function voice.say(kind, number, distance)
    voice.stop()
    local line = lines[kind .. number]
    if not line or not line.wave or not ue.valid(line.component) then return 0 end
    current = line
    line.loud = loudness(distance or 0)
    ue.call(line.component, "SetVolumeMultiplier", line.loud)
    ue.call(line.component, "Play", 0)
    return line.seconds
end

-- He stands at ``point`` and the player hears him from ``distance``.
function voice.tick(world, recordings, point, distance, now)
    if type(recordings) ~= "table" or not next(recordings) then return end
    local pose = {point = {x = point.x, y = point.y, z = point.z + HEAD_CM}, rotation = {pitch = 0, yaw = 0, roll = 0}}
    if mouth and not ue.valid(mouth.actor) then voice.reset() end
    if not mouth then
        local actor = mushroom.empty(world, pose)
        if not actor then return end
        mouth = {actor = actor}
    end
    ue.move(mouth, pose)
    load(recordings, now)
    if current then
        local loud = loudness(distance)
        if math.abs(loud - current.loud) > 0.01 then
            current.loud = loud
            ue.call(current.component, "SetVolumeMultiplier", loud)
        end
    end
end

voice.reset()
return voice
