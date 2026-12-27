local ue = require("ghost_unreal")
local hiss = {}

-- The sounds of a spray can, made of what the game has: air escaping from a
-- valve, and a tin bucket or a padlock, which played faster are the ball in the
-- can. The engine plays nothing faster than twice.
local HISS = "/Game/Monosynth/source/air/Sound_air_release_loop.Sound_air_release_loop"
local BALL = {
    "/Game/GEN3/ITEMS/sound/sound_bucket1.sound_bucket1",
    "/Game/GEN3/ITEMS/sound/sound_bucket2.sound_bucket2",
    "/Game/GEN3/ITEMS/sound/sound_bucket4.sound_bucket4",
    "/Game/PadlockAndKeypadPack/Padlock/Audio/S_padlock_click.S_padlock_click",
}
local HEARD_CM, HISS_VOLUME, BALL_VOLUME = 2500, 0.35, 0.4
-- Shaking, the same for the own can and for those of the others.
hiss.SHAKE_MS = 2400
local STROKE_MS = 105
local retry = {}

function hiss.reset()
    retry = {}
end

local function sound(path, now)
    local found = ue.object(path)
    if not found and now >= (retry[path] or 0) then
        retry[path] = now + 5000
        if LoadAsset then pcall(LoadAsset, (path:match("^[^.]+"))) end
    end
    return found
end

-- The sounds of the game have no range of their own, so a distant can is quiet
-- because of its volume. ``distance`` is squared; nil is the player's own can.
local function play(world, path, point, distance, volume, pitch, now)
    local loud = distance and 1 - math.sqrt(distance) / HEARD_CM or 1
    local wave = loud > 0 and sound(path, now)
    if not wave then return nil end
    return ue.result(ue.object("/Script/Engine.Default__GameplayStatics"), "SpawnSoundAtLocation", world, wave, ue.xyz(point),
        {Pitch = 0, Yaw = 0, Roll = 0}, volume * loud * loud, pitch, 0, nil, nil, true)
end

function hiss.start(world, point, distance, now)
    local playing = play(world, HISS, point, distance, HISS_VOLUME, 1.7, now)
    return ue.valid(playing) and playing or nil
end

function hiss.stop(playing)
    if ue.valid(playing) then ue.call(playing, "FadeOut", 0.12, 0, 0) end
end

-- Where the shaken hand is, -1 to 1, ``age`` milliseconds after it began. The
-- ball knocks at every turn; ``state`` remembers the turns that were heard.
function hiss.shake(world, state, point, distance, age, now)
    local stroke = math.floor(age / STROKE_MS)
    if state.stroke ~= stroke then
        state.stroke = stroke
        play(world, BALL[math.random(#BALL)], point, distance, BALL_VOLUME * (0.7 + 0.3 * math.random()),
            1.6 + 0.4 * math.random(), now)
    end
    return math.cos(math.pi * age / STROKE_MS)
end

return hiss
