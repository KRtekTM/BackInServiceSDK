-- Trains held by the dispatcher: the signal in front of a standing train shows Stop until he lets
-- it go. This is done only in the game that decides about the signals, the one of the administrator
-- of the room or of who plays alone; the other games follow it as always. ``wanted`` comes from the
-- room, which forgets it when the dispatcher gets up or is gone for ten seconds, so in the end every
-- signal is given back, also by a game that has become the administrator only meanwhile.
local ue = require("ghost_unreal")
local desk = require("ghost_dispatch_desk")
local bar = require("ghost_bar")
local hold = {}

hold.LONGEST_S = 600                -- of the clock of the computer
-- So long a signal that was let go is looked after: the administrator may leave in the same moment,
-- and the one after him first takes over the signals of the room as they were.
hold.AFTER_S = 30
-- And as long as a train is behind it, for its lamp would stay red: the game does not open it then.
hold.AT_MOST_S = 600
local LOOK_MS, STOP = 250, 5
local SIGNALS, SECTIONS = "BP_svetelna_navestidlo_A_Navestidlo_C", "lokalizator_manager_C"
local kept, signals, next_look, sections

function hold.reset() kept, signals, next_look, sections = {}, nil, 0, nil end
hold.reset()

local function text_of(value)
    if type(value) == "string" or type(value) == "number" then return tostring(value) end
    local ok, text = pcall(function() return value:ToString() end)
    return ok and type(text) == "string" and text or nil
end

-- A number that is on two signals is on none that we would touch. Neither are the signals of the
-- turnbacks: the dispatcher of the game does not open them again when somebody has closed them.
local function find(id)
    if not signals then
        signals = {}
        for _, actor in ipairs(ue.find_all(SIGNALS)) do
            local number = ue.valid(actor) and tonumber(ue.get(actor, "ID"))
            if number then signals[number] = signals[number] and "twice" or actor end
        end
    end
    local actor = signals[id]
    return type(actor) ~= "string" and not desk.ROUTED[id] and ue.valid(actor) and actor or nil
end

hold.find = find

-- section -> true, where the game counts a train.
local function taken()
    if not ue.valid(sections) then sections = ue.find_first(SECTIONS) end
    local map, found, any = sections and ue.get(sections, "useky"), {}, false
    local ok = map and pcall(function()
        map:ForEach(function(_, value)
            local section = tonumber(text_of(value:get()) or "")
            if section then found[math.floor(section)], any = true, true end
        end)
    end)
    return ok and any and found or nil
end

local function set(actor, state)
    pcall(function() actor:new_state_to_navest(state, FName("obrat"), false) end)
    if ue.get(actor, "State") ~= state then
        pcall(function() actor.State = state end)
        bar.lights(actor, state == STOP)
    end
end

-- What it shows when nobody holds it: behind it a train, then only the game knows; a train one
-- section further, or nothing. False while it still has to be done.
local function give(id, item, trains)
    local actor = find(id)
    if not actor then return true end           -- its part of the map is gone, and it with it
    bar.take(actor, "hold")
    if ue.get(actor, "State") ~= STOP then return true end
    trains = trains or taken()
    if not trains then return false end
    if trains[id] then return false end
    local state = trains[id + 1] and 4 or item.state or 1
    set(actor, state)
    if not item.told then print(string.format("[BisGhost] signal %d is let go, state %d", id, state)) end
    item.told = true
    return true
end

-- The same in a game that may not decide: it only sees whether it has been done.
local function give_now(id, item, trains, decides)
    if decides then return give(id, item, trains) end
    local actor = find(id)
    if actor then bar.take(actor, "hold") end
    return not actor or ue.get(actor, "State") ~= STOP
end

-- ``wanted``: the numbers as in the room, or nil for none. ``decides``: whether it is this game.
-- ``comes``: whether a player already rides to a signal; it waits then until he stands or has passed.
function hold.tick(wanted, decides, now, comes)
    if now < next_look then return end
    next_look = now + LOOK_MS
    if not wanted and not next(kept) then return end
    local want, time = {}, os.clock()
    for _, id in ipairs(type(wanted) == "table" and wanted or {}) do
        id = tonumber(id)
        if id then want[id] = true end
    end
    local trains
    for id in pairs(want) do
        local item = kept[id]
        if not item then
            item = {since = time}
            kept[id], signals = item, nil         -- the map may have grown since the last time
            if decides then print("[BisGhost] signal " .. id .. (find(id) and " holds a train" or " cannot be held")) end
        end
        local actor = not item.over and find(id)
        if actor and not decides then bar.take(actor, "hold") actor = nil end
        if actor then
            trains = trains or taken()
            -- One that was there from the beginning is the train before him, or he was quicker.
            if trains and not trains[id] then item.free = true end
            if trains and trains[id] and item.free or time - item.since > hold.LONGEST_S then item.passed = true end
            if item.passed then
                -- He has gone through, or everybody has forgotten him.
                item.over = give(id, item, trains) or nil
            else
                local state = tonumber(ue.get(actor, "State"))
                if state and state >= 1 and state <= 4 and (item.closed or not (comes and comes(id))) then
                    item.state, item.closed = state, true
                    set(actor, STOP)
                end
                if item.closed then bar.put(actor, "hold") end
            end
        end
    end
    for id, item in pairs(kept) do
        if want[id] then
            if item.let then item.let, item.since, item.told, item.free, item.passed, item.done, item.closed = nil, time, nil, nil, nil, nil, nil end
        else
            item.let = item.let or time
            local done = not item.over and give_now(id, item, trains, decides)
            item.done = done and (item.done or time) or nil
            if item.over or item.done and time - item.done >= hold.AFTER_S or time - item.let > hold.AT_MOST_S then kept[id] = nil end
        end
    end
end

function hold.release()
    for id, item in pairs(kept) do if not item.over then give(id, item) end end
    hold.reset()
end

return hold
