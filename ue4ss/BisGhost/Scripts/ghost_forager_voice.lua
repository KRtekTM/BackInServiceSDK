local ue = require("ghost_unreal")
local mushroom = require("ghost_mushroom")
local voice = {}

-- The voice of Hóstibař: a recording for every line in ghost_forager_talk.lua.
-- It comes from him and gets quiet with the distance. Without a recording only the
-- text is there.
local VOLUME = 1.0
local FULL_CM, HEARD_CM = 250, 2500
local HEAD_CM = 165
local TRIES, IMPORTS, AGAIN_MS = 25, 4, 60000
-- The game reads its station announcements the same way and plays copies of them; one is
-- only 5 ms shorter than a line of his. The length of a wave is exact to a sample.
local SAME_S = 0.001
local IDENTITY = {Rotation = {X = 0, Y = 0, Z = 0, W = 1}, Translation = {X = 0, Y = 0, Z = 0}, Scale3D = {X = 1, Y = 1, Z = 1}}

local mouth, lines, current

function voice.reset() mouth, lines, current = nil, {}, nil end

function voice.release()
    if mouth then ue.destroy(mouth.actor) end
    voice.reset()
end

local function import(line, recording, now)
    local importers = ue.object("/Script/RuntimeAudioImporter.Default__RuntimeAudioImporterLibrary")
    line.importer = importers and ue.result(importers, "CreateRuntimeAudioImporter")
    line.imports, line.tries, line.retry = (line.imports or 0) + 1, 0, now + 200
    if line.importer then ue.call(line.importer, "ImportAudioFromFile", recording.file, 2) end
end

-- Every recording has its own component, which also keeps the wave alive.
local function start_loading(line, recording, now)
    local class = ue.object("/Script/Engine.AudioComponent")
    line.component = class and ue.result(mouth.actor, "AddComponentByClass", class, false, IDENTITY, false)
    if not ue.valid(line.component) then
        line.failed = math.huge
        return
    end
    line.old = {}
    for _, wave in ipairs(ue.find_all("ImportedSoundWave")) do line.old[ue.key(wave)] = true end
    import(line, recording, now)
end

local function find_wave(line, recording, now)
    if now < line.retry then return end
    line.retry, line.tries = now + 200, line.tries + 1
    for _, wave in ipairs(ue.find_all("ImportedSoundWave")) do
        if not line.old[ue.key(wave)] and math.abs((ue.get(wave, "Duration") or 0) - recording.seconds) < SAME_S then
            line.wave, line.old, line.importer = wave, nil, nil
            ue.call(line.component, "SetSound", wave)
            pcall(function()
                line.component.bOverrideAttenuation = true
                line.component.AttenuationOverrides.bAttenuate = false
                line.component.AttenuationOverrides.bSpatialize = true
            end)
            return
        end
    end
    if line.tries < TRIES then return end
    -- An import can get lost while the map is still being loaded.
    if line.imports < IMPORTS then import(line, recording, now) else line.failed, line.importer, line.imports = now + AGAIN_MS, nil, 0 end
end

-- One after another, so that a new wave can only be the one that is awaited.
local function load(recordings, now)
    for name, recording in pairs(recordings) do
        if type(recording) == "table" and type(recording.file) == "string" and type(recording.seconds) == "number" then
            local line = lines[name]
            if line and not line.wave and not line.failed then return find_wave(line, recording, now) end
        end
    end
    for name, recording in pairs(recordings) do
        if not lines[name] and type(recording) == "table" and type(recording.file) == "string" and type(recording.seconds) == "number" then
            lines[name] = {seconds = recording.seconds}
            return start_loading(lines[name], recording, now)
        end
    end
    -- A line that did not come is asked for again later, when the game has less to load.
    for name, recording in pairs(recordings) do
        local line = lines[name]
        if line and line.failed and now >= line.failed then
            line.failed = nil
            return import(line, recording, now)
        end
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
