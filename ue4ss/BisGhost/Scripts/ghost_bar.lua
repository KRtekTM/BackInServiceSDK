local ue = require("ghost_unreal")
local bar = {}

-- Who may open a signal of the line that somebody has closed: nobody but who has closed it.
-- The game opens such a signal by itself. Every ten seconds it asks its table of trains whether the
-- section behind it is free, and one more section that each signal may have (additional_timeout_check_ID,
-- mostly none). So for as long as a signal is barred it asks about a section that is always taken.
-- A signal of a turnback is opened only by the dispatcher and is left alone.
local SECTION, TRAIN = 99999, "MP.bar"
local FREE, LOCKED = "nezamceno", "zamceno"
local barred, sections = {}, nil

bar.TRAIN = TRAIN

local function text_of(value) return type(value) == "string" and value or ue.result(value, "ToString") end

local function in_table()
    local found = false
    pcall(function()
        ue.get(sections, "useky"):ForEach(function(key) if text_of(key:get()) == TRAIN then found = true end end)
    end)
    return found
end

-- ``why`` is the one who closes it; it is free again when all of them have let it go. With ``train_too``
-- also the train that has closed it does not open it when it gets behind the next signal.
function bar.put(actor, why, train_too)
    if ue.get(actor, "obratove_navestidlo") == true then return end
    local key = ue.key(actor)
    local item = barred[key]
    if not item then
        local besides = ue.get(actor, "additional_timeout_check_ID")
        if type(besides) ~= "number" then return end
        if not ue.valid(sections) then sections = ue.find_first("lokalizator_manager_C") end
        if not ue.valid(sections) then return end
        if not next(barred) and not in_table() then ue.call(sections, "LOK_begin_report", SECTION, FName(TRAIN)) end
        item = {actor = actor, besides = besides ~= SECTION and besides or 0, why = {}}
        if not pcall(function() actor.additional_timeout_check_ID = SECTION end) then return end
        barred[key] = item
    end
    item.why[why] = true
    if train_too and text_of(ue.get(actor, "locked_to_EVC")) ~= LOCKED then
        item.locked = pcall(function() actor.locked_to_EVC = FName(LOCKED) end)
    end
end

-- The other section the game asks about for this signal.
function bar.besides(actor)
    local item = barred[ue.key(actor)]
    return item and item.besides or ue.get(actor, "additional_timeout_check_ID")
end

local function let(key, item)
    barred[key] = nil
    if ue.valid(item.actor) then
        pcall(function() item.actor.additional_timeout_check_ID = item.besides end)
        if item.locked and text_of(ue.get(item.actor, "locked_to_EVC")) == LOCKED then
            pcall(function() item.actor.locked_to_EVC = FName(FREE) end)
        end
    end
    if not next(barred) and ue.valid(sections) then ue.call(sections, "LOK_unregister_train", FName(TRAIN)) end
end

function bar.take(actor, why)
    local key = ue.key(actor)
    local item = key and barred[key]
    if not item then return end
    item.why[why] = nil
    if not next(item.why) then let(key, item) end
end

-- Everything one of them has closed; without ``why`` everything.
function bar.release(why)
    for key, item in pairs(barred) do
        if why then item.why[why] = nil else item.why = {} end
        if not next(item.why) then let(key, item) end
    end
end

-- That part of the map is gone: it must not be touched any more.
function bar.drop(key)
    if not key or not barred[key] then return end
    barred[key] = nil
    if not next(barred) and ue.valid(sections) then ue.call(sections, "LOK_unregister_train", FName(TRAIN)) end
end

-- The lamps after a change of State. They need a second and a half for it and begin with what was before.
-- A signal that was open only for a frame would so show a full green light first, with Stop behind it.
function bar.lights(actor, stop)
    local change = ue.get(actor, "light_switcher")
    local unfinished = stop and ue.valid(change) and ue.result(change, "IsPlaying") == true
    ue.call(actor, "set_state_to_lights")
    local length = unfinished and ue.result(change, "GetTimelineLength")
    if type(length) == "number" then pcall(function() change:SetPlaybackPosition(length, false, true) end) end
end

-- The map is gone, and the signals with it.
function bar.forget() barred, sections = {}, nil end

return bar
