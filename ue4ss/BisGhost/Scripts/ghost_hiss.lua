local ue = require("ghost_unreal")
local mushroom = require("ghost_mushroom")
local recording = require("ghost_recording")
local hiss = {}

-- The game has no sound of a spray can, so the shaking and the spraying are files of
-- the SDK (made by _analysis/build_spray_sounds.py). A wave sounds only in one place
-- at a time, so there are some of each: for the player and for others around.
local KINDS, COPIES = {"hiss", "shake"}, 3
-- A wet mop on the floor, played faster, is the nib rubbing on the wall.
local RUB = {
    "/Game/Vehicle/Hydrodyne_III/sound/fx/Mopping_Floor_01.Mopping_Floor_01",
    "/Game/Vehicle/Hydrodyne_III/sound/fx/Mopping_Floor_02.Mopping_Floor_02",
}
local HEARD_CM, HISS_VOLUME, SHAKE_VOLUME, RUB_VOLUME = 2500, 0.55, 0.7, 0.3
local RUB_MS = 520
-- Shaking, the same for the own can and for those of the others.
hiss.SHAKE_MS = 2400
local STROKE_MS = 105
-- Who comes to somebody in the middle of the shaking does not hear the rest of it.
local LATE_MS, FADE_MS = 400, 120
local retry, speakers, clock = {}, {}, 0

function hiss.reset()
    retry, speakers = {}, {}
end

function hiss.release()
    for _, speaker in ipairs(speakers) do ue.destroy(speaker.actor) end
    hiss.reset()
end

-- Call in every frame. Loads the sounds one after another, ``look`` has their files.
function hiss.tick(world, look, now)
    clock = now
    if type(look) ~= "table" or not recording.usable(look.hiss) or not recording.usable(look.shake) then
        if #speakers > 0 then hiss.release() end
        return
    end
    for index = 1, #KINDS * COPIES do
        local speaker = speakers[index]
        if speaker and not ue.valid(speaker.actor) then speaker = nil end
        local kind = KINDS[(index - 1) % #KINDS + 1]
        if not speaker then
            local actor = mushroom.empty(world, {point = {x = 0, y = 0, z = 0}, rotation = {pitch = 0, yaw = 0, roll = 0}})
            if actor then speakers[index] = {kind = kind, actor = actor, free = 0, sound = recording.load(actor, look[kind], now)} end
            return
        end
        if recording.waiting(speaker.sound, look[kind], now) then
            if speaker.sound.wave and kind == "hiss" then ue.call(speaker.sound.wave, "SetLooping", true) end
            return
        end
    end
    for _, speaker in ipairs(speakers) do
        if recording.again(speaker.sound, look[speaker.kind], now) then return end
    end
end

local function sound(path, now)
    local found = ue.object(path)
    if not found and now >= (retry[path] or 0) then
        retry[path] = now + 5000
        if LoadAsset then pcall(LoadAsset, (path:match("^[^.]+"))) end
    end
    return found
end

-- The sounds have no range of their own, so a distant can is quiet because of its
-- volume. ``distance`` is squared; nil is the player's own can.
local function loudness(distance)
    return distance and math.max(0, 1 - math.sqrt(distance) / HEARD_CM) ^ 2 or 1
end

local function play(world, path, point, distance, volume, pitch, now)
    local loud = loudness(distance)
    local wave = loud > 0 and sound(path, now)
    if not wave then return nil end
    return ue.result(ue.object("/Script/Engine.Default__GameplayStatics"), "SpawnSoundAtLocation", world, wave, ue.xyz(point),
        {Pitch = 0, Yaw = 0, Roll = 0}, volume * loud, pitch, 0, nil, nil, true)
end

-- Sounds from a free speaker of the kind, which is returned.
local function sound_from(kind, point, distance, volume)
    local loud = volume * loudness(distance)
    if loud <= 0 then return nil end
    for _, speaker in ipairs(speakers) do
        local sounding = speaker.sound
        if speaker.kind == kind and sounding.wave and clock >= speaker.free and ue.valid(speaker.actor) and ue.valid(sounding.component) then
            speaker.free = kind == "hiss" and math.huge or clock + 1000 * sounding.seconds
            ue.move(speaker, {point = point, rotation = {pitch = 0, yaw = 0, roll = 0}})
            ue.call(sounding.component, "SetVolumeMultiplier", loud)
            ue.call(sounding.component, "Play", 0)
            return speaker
        end
    end
end

function hiss.start(point, distance)
    return sound_from("hiss", point, distance, HISS_VOLUME)
end

function hiss.stop(speaker)
    if not speaker then return end
    if ue.valid(speaker.actor) and ue.valid(speaker.sound.component) then ue.call(speaker.sound.component, "FadeOut", FADE_MS / 1000, 0, 0) end
    speaker.free = clock + 2 * FADE_MS
end

-- The marker is heard as long as this is called.
function hiss.write(world, state, point, distance, now)
    if now < (state.rub or 0) then return end
    state.rub = now + RUB_MS * (0.85 + 0.3 * math.random())
    play(world, RUB[math.random(#RUB)], point, distance and distance * 4, RUB_VOLUME, 1.7 + 0.3 * math.random(), now)
end

-- Where the shaken hand is, -1 to 1, ``age`` milliseconds after it began.
function hiss.hand(age) return math.cos(math.pi * age / STROKE_MS) end

-- The ball in the can. Call as long as it is shaken; ``state`` remembers that it
-- sounds already. The marker is shaken silently.
function hiss.rattle(state, point, distance, age)
    local began = clock - age
    if state.began and math.abs(began - state.began) < 50 then return end
    state.began = began
    hiss.still(state)
    if age < LATE_MS then state.rattle = sound_from("shake", point, distance, SHAKE_VOLUME) end
end

-- The can was put away: a shaking that did not end by itself does now.
function hiss.still(state)
    if state and state.rattle and clock < state.rattle.free then hiss.stop(state.rattle) end
    if state then state.rattle = nil end
end

return hiss
