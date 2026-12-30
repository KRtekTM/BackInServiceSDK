-- What the square sounds like: the blower that keeps the cover of the clock inflated,
-- which is a sound of the game itself, and the city around: our own recording of
-- the real square, six quiet seconds of it mixed into a minute without a seam (sum_kratky.py).
local ue = require("ghost_unreal")
local asset = require("brno_asset")
local mushroom = require("ghost_mushroom")
local recording = require("ghost_recording")
local sounds = {}

-- ``near`` is how far a sound is at its loudest, ``far`` where it ends (cm).
sounds.LOOPS = {
    blower = {asset = "/Game/Monosynth/source/kompresor/kompresor_loop.kompresor_loop", x = 1890, y = 3390, z = 60, loud = 0.32, near = 180, far = 1700},
}
-- The guitarist has peaks of 0.3 to 0.6 from ten metres; these stay under a third of it.
-- ``night`` is what is left of the sound at the quietest hour.
sounds.AROUND = {city = {loud = 0.5, night = 0.4}}
local RETRY_MS, STEP_MS = 5000, 200
local HUSHED = 0.5           -- of the city while somebody talks or the evening is on
local items, retry, due, around

function sounds.reset() items, retry, due, around = {}, {}, 0, {} end

-- How loud a sound of the city is at this hour: quiet at night, never silent.
function sounds.city(seconds, night)
    local hour = seconds / 3600
    local day = math.max(0, math.min(1, (hour - 5) / 3, (24.5 - hour) / 4))
    return night + (1 - night) * day
end

local function start(world, base, name, spec, now)
    if now < (retry[name] or 0) then return end
    retry[name] = now + RETRY_MS
    local wave = asset.get(spec.asset, now)
    if not wave then return end
    local point = {x = base.x + (spec.x or 0), y = base.y + (spec.y or 0), z = base.z + (spec.z or 300)}
    local actor = ue.spawn(world, "StaticMeshActor", {point = point, rotation = {pitch = 0, yaw = 0, roll = 0}})
    local class = ue.object("/Script/Engine.AudioComponent")
    local component = actor and class and ue.result(actor, "AddComponentByClass", class, false, ue.IDENTITY, false)
    if not ue.valid(component) then ue.destroy(actor) return end
    ue.call(component, "SetSound", wave)
    pcall(function()
        component.bOverrideAttenuation = true
        local a = component.AttenuationOverrides
        a.bAttenuate, a.bSpatialize = true, true
        a.AttenuationShapeExtents = {X = spec.near, Y = 0, Z = 0}
        a.FalloffDistance = spec.far - spec.near
    end)
    ue.call(component, "SetVolumeMultiplier", 0.001)
    ue.call(component, "Play", 0)
    items[name] = {actor = actor, component = component, loud = 0.001}
end

-- The recordings are loaded one after another; each begins at the place given by the clock.
local function city(world, base, specs, seconds, hush, now)
    for _, name in ipairs({"city"}) do
        local spec, item = specs[name], around[name]
        if recording.usable(spec) then
            if item and not ue.valid(item.actor) then around[name], item = nil, nil end
            if not item then
                local actor = mushroom.empty(world, {point = {x = base.x, y = base.y, z = base.z + 300}, rotation = {pitch = 0, yaw = 0, roll = 0}})
                if actor then around[name] = {actor = actor, sound = recording.load(actor, spec, now), loud = 0.001} end
                return
            end
            local sound = item.sound
            if recording.waiting(sound, spec, now) then return end
            if sound.wave and ue.valid(sound.component) then
                if not item.ready then
                    item.ready = true
                    pcall(function() sound.component.AttenuationOverrides.bSpatialize = false end)
                    pcall(function() sound.wave.bLooping = true end)
                    ue.call(sound.component, "SetVolumeMultiplier", item.loud)
                    ue.call(sound.component, "Play", 0)
                    ue.call(sound.wave, "RewindPlaybackTime", seconds % spec.seconds)
                elseif ue.result(sound.component, "IsPlaying") == false then ue.call(sound.component, "Play", 0) end
                local plan = sounds.AROUND[name]
                local wanted = plan.loud * sounds.city(seconds, plan.night) * (hush and HUSHED or 1)
                if math.abs(wanted - item.loud) > 0.002 then
                    item.loud = item.loud + math.max(-0.03, math.min(0.03, wanted - item.loud))
                    ue.call(sound.component, "SetVolumeMultiplier", item.loud)
                end
            else recording.again(sound, spec, now) end
        end
    end
end

-- ``specs`` are the recordings of the city; ``hush`` is true while something more
-- important is to be heard.
function sounds.tick(world, base, specs, seconds, hush, now)
    if now < due then return end
    due = now + STEP_MS
    city(world, base, specs or {}, seconds, hush, now)
    for name, spec in pairs(sounds.LOOPS) do
        local item = items[name]
        if item and not ue.valid(item.component) then items[name], item = nil, nil end
        if not item then start(world, base, name, spec, now)
        else
            local wanted = spec.loud
            if math.abs(wanted - item.loud) > 0.002 then
                item.loud = item.loud + math.max(-0.03, math.min(0.03, wanted - item.loud))
                ue.call(item.component, "SetVolumeMultiplier", item.loud)
            end
            -- A sound of the game that is no loop begins again.
            if ue.result(item.component, "IsPlaying") == false then ue.call(item.component, "Play", 0) end
        end
    end
end

function sounds.release()
    for _, list in ipairs({items, around}) do
        for _, item in pairs(list) do ue.destroy(item.actor) end
    end
    sounds.reset()
end

sounds.reset()
return sounds
