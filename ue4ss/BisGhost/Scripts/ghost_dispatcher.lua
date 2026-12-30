-- The dispatcher in the conversations of the game itself: his voice lies in the noise of
-- the radio but is as clear as if he sat in the cab. While he speaks, the radio of the
-- cab loses its highs; the driver, who answers in the same recording, keeps his voice.
-- Nothing else is touched: only the one component of the radio the game speaks from.
local ue = require("ghost_unreal")
local dispatcher = {}

local ON = true                 -- false leaves the conversations as the game has them
local CUT_HZ = 2000
-- When the dispatcher is heard, in seconds of the recording; without ``to`` he speaks
-- alone. The ends lie in the silence before the driver.
local SPEAKS = {
    S_zadost_cesta = {from = 3.5, to = 5.45},
    S_zadost_cesta_depo = {from = 3.5, to = 5.4},
    S_odpoved_OK = {from = 0, to = 6.9},
    S_odpoved_OK_depo = {from = 0, to = 6.7},
    S_odpoved_wait = {from = 0},
    S_odpoved_wait_depo = {from = 0},
    S_odpoved_waitOK = {from = 0},
    S_odpoved_waitOK_depo = {from = 0, to = 5.5},
}
local LOOK_MS = 100
local LATE_S = 0.25             -- a start that was noticed later is not known well enough
local ENABLED, FREQUENCY = "bEnableLowPassFilter", "LowPassFilterFrequency"

local radio, playing, name, started, looked, original, next_look
local broken = false

-- The radio goes with its map and a new one has the values of the game, so nothing is
-- called on it here.
function dispatcher.reset()
    radio, playing, name, started, looked, original, next_look = nil, nil, nil, nil, nil, nil, 0
end
dispatcher.reset()

-- By its path every time: the radio of a train that is gone must not be called.
local function component() return radio and ue.object(radio) end

-- The two functions change the sound that plays, not the properties of the component, so
-- reading those back says nothing; they still hold what the game has set.
local function set(item, enabled, frequency)
    return ue.call(item, "SetLowPassFilterFrequency", frequency) and ue.call(item, "SetLowPassFilterEnabled", enabled)
end

local function restore(item)
    if original and ue.valid(item) then set(item, original.enabled, original.frequency) end
    original = nil
end

local function muffle(item)
    local enabled, frequency = ue.get(item, ENABLED), ue.get(item, FREQUENCY)
    if type(enabled) ~= "boolean" or type(frequency) ~= "number" then broken = true return end
    if enabled and frequency <= CUT_HZ then return end
    original = {enabled = enabled, frequency = frequency}
    if not set(item, true, CUT_HZ) then
        restore(item)
        broken = true
    end
end

function dispatcher.release()
    restore(component())
    dispatcher.reset()
end

-- The radio he looked at last, as the game remembers it for its own key. The answer can
-- come much later, so it stays until he looks at another one or leaves the cab.
local function find(context)
    local pawn = ue.get(context, "Pawn")
    if not ue.valid(pawn) or not ue.valid(ue.get(pawn, "Loco")) then return dispatcher.release() end
    local part = ue.get(ue.get(pawn, "AC_Interact_Basic_CAB"), "comp_able")
    local phone = ue.valid(part) and ue.result(part, "GetOwner")
    local class = phone and ue.class_name(phone)
    if not class or not class:find("[Pp]hone") then return end
    local path = ue.path(ue.get(phone, "hovor"))
    if path and path ~= radio then
        dispatcher.release()
        radio = path
    end
end

-- The phone from which the driver is just asking for a route.
function dispatcher.calling()
    if not playing or not name or not name:find("^S_zadost_cesta") then return nil end
    local item = component()
    local phone = item and ue.result(item, "GetOwner")
    return ue.valid(phone) and phone or nil
end

-- ``world`` is only for its clock, which stands while the game is paused, as the sound does.
function dispatcher.tick(world, context, now)
    if not ON or broken or now < next_look then return end
    find(context)
    next_look = now + LOOK_MS
    local item = component()
    if not item then return end
    local seconds = ue.result(ue.object("/Script/Engine.Default__GameplayStatics"), "GetTimeSeconds", world)
    local sounding = ue.result(item, "IsPlaying")
    if type(seconds) ~= "number" or type(sounding) ~= "boolean" then return restore(item) end
    local recording = sounding and ue.name(ue.get(item, "Sound")) or nil
    if not sounding then
        name, started = nil, nil
    elseif not playing or recording ~= name then
        name = recording
        -- What already sounded at the first look, or began in a long frame, is left alone.
        started = looked and seconds - looked <= LATE_S and seconds or nil
    end
    playing, looked = sounding, seconds
    local part = started and SPEAKS[name]
    local at = started and seconds - started
    if part and at >= part.from and (not part.to or at < part.to) then
        if not original then muffle(item) end
    else
        restore(item)
    end
end

return dispatcher
