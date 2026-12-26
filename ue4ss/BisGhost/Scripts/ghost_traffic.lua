local motion = require("ghost_motion")
local own = require("ghost_own")
local ue = require("ghost_unreal")
local traffic = {}

-- Trains of other players as traffic for the game's own signalling.
-- The game keeps a table "train number -> section" in lokalizator_manager_C:
-- signals ask it before they clear and the dispatcher before he sets a route.
-- Each player reports the section of their train; every game passes the signal
-- in the name of that train and leaves the rest to its own logic.
-- A signal closes when the front of a train passes, but the game notes the
-- section only once the end has passed too. Until then the train stands in
-- both, so its front has an entry of its own.
local PREFIX, FRONT = "MP.", ".front"
-- The front of the own train, noted in this game as well: on its own the game
-- opens a signal again after a while even with a train standing across it.
local OWN_FRONT = PREFIX .. "own" .. FRONT
-- From the centre of a car to its end, with some reserve.
local ACROSS_CM = 1600
local INTERVAL_MS = 200
local GRACE_MS = 5000
local sections, signals_manager, dispatchers, trains, placed, next_tick, next_lookup, clean
local own_sections, own_busy, own_name, head

function traffic.reset()
    sections, signals_manager, dispatchers, trains, placed = nil, nil, {}, {}, {}
    own_sections, own_busy, own_name, head = {}, {}, nil, nil
    next_tick, next_lookup, clean = 0, 0, false
end

local function text_of(value)
    if type(value) == "string" or type(value) == "number" then return tostring(value) end
    return ue.result(value, "ToString")
end

local function in_world(actor, world_key)
    return ue.valid(actor) and ue.key(ue.world(actor)) == world_key
end

local function lookup(world_key)
    if not in_world(sections, world_key) then sections = nil end
    for _, actor in ipairs(sections and {} or ue.find_all("lokalizator_manager_C")) do
        if in_world(actor, world_key) then sections = actor end
    end
    if not in_world(signals_manager, world_key) then signals_manager = nil end
    for _, actor in ipairs(signals_manager and {} or ue.find_all("BP_navest_manager_C")) do
        if in_world(actor, world_key) then signals_manager = actor end
    end
    local found = {}
    for _, actor in ipairs(ue.find_all("Rint_obrat_manager_C")) do
        local id = in_world(actor, world_key) and text_of(ue.get(actor, "obratID"))
        if id and id:match("^%w+$") then
            found[id] = dispatchers[id] and ue.key(dispatchers[id].actor) == ue.key(actor) and dispatchers[id] or {actor = actor}
        end
    end
    dispatchers = found
end

local function read_sections()
    local table_of_sections, result = ue.get(sections, "useky"), {}
    pcall(function()
        table_of_sections:ForEach(function(key, value)
            local train, section = text_of(key:get()), tonumber(text_of(value:get()) or "")
            if train and section and section % 1 == 0 then result[train] = math.floor(section) end
        end)
    end)
    return result
end

local function unregister(name)
    local value = FName(name)
    ue.call(sections, "LOK_unregister_train", value)
    ue.call(signals_manager, "LOK_unregister_train", value)
end

-- Whether a car of the own train stands at this signal; nil when unknown.
local function across(signal, now)
    local at = motion.point(ue.result(signal, "K2_GetActorLocation"))
    local known
    for _, car in ipairs(at and own.cars(now) or {}) do
        local pose = own.pose(car)
        if pose then
            known = false
            if (pose.point.x - at.x) ^ 2 + (pose.point.y - at.y) ^ 2 < ACROSS_CM ^ 2 then return true end
        end
    end
    return known
end

local function update_front(now, find_signal)
    if not head then return end
    local signal = find_signal(head.id)
    local standing = across(signal, now)
    if standing == nil then standing = text_of(ue.get(signal, "locked_to_EVC")) == own_name end
    if standing then head.seen = now end
    if own_name ~= head.train or own_sections[own_name] ~= head.section or now - head.seen > 2000 then
        head = nil
        unregister(OWN_FRONT)
    end
end

local function place(name, section, current, now, find_signal)
    local entry = placed[name]
    if type(section) ~= "number" or section % 1 ~= 0 or section <= 0 then
        if entry then
            placed[name] = nil
            unregister(name)
        end
    elseif not entry or entry.section ~= section then
        placed[name] = {section = section, check_at = now + 1000}
        local signal = find_signal(math.floor(section))
        if signal then ue.call(signal, "remote_trigger", FName(name)) end
    elseif current[name] ~= section and now >= entry.check_at then
        entry.check_at = now + 1000
        ue.call(sections, "LOK_begin_report", math.floor(section), FName(name))
    end
end

-- A route being set for another player: the dispatcher here must finish
-- nothing in the same track layout meanwhile. The game's own flag does that,
-- a waiting request is then handled as soon as the flag is back.
local function update_dispatchers(busy)
    own_busy = {}
    for id, item in pairs(dispatchers) do
        local ready = ue.get(item.actor, "ready_for_next_train")
        if busy[id] then
            if ready == true and pcall(function() item.actor.ready_for_next_train = false end) then item.held = true end
        elseif item.held then
            item.held = nil
            pcall(function() item.actor.ready_for_next_train = true end)
        elseif ready == false then
            own_busy[#own_busy + 1] = id
        end
    end
    table.sort(own_busy)
end

-- find_signal(id) returns the loaded signal of that number.
function traffic.tick(world_key, peers, level, now, find_signal, context)
    if now < next_tick then return end
    next_tick = now + INTERVAL_MS
    if now >= next_lookup then
        lookup(world_key)
        next_lookup = now + 4000
    end
    if not ue.valid(sections) then return end
    local current, busy = read_sections(), {}
    for _, peer in ipairs(type(peers) == "table" and peers or {}) do
        local id = type(peer.player_id) == "string" and peer.player_id:gsub("[^%w]", ""):sub(1, 16) or ""
        local report = type(peer.train) == "table" and type(peer.train.traffic) == "table" and peer.train.traffic
        if id ~= "" and peer.world_id == level and report then
            local name = PREFIX .. id
            local train = trains[name] or {}
            trains[name], train.seen = train, now
            train.busy = type(report.busy) == "table" and report.busy or {}
            -- First the end of the train, so that a section it shares with
            -- the front is never free in between.
            place(name, report.section, current, now, find_signal)
            place(name .. FRONT, report.head ~= report.section and report.head or nil, current, now, find_signal)
        end
    end
    for name, train in pairs(trains) do
        if now - train.seen > GRACE_MS then
            place(name)
            place(name .. FRONT)
            trains[name] = nil
        else
            for _, id in ipairs(train.busy) do busy[id] = true end
        end
    end
    own_sections = {}
    for name, section in pairs(current) do
        if name:sub(1, #PREFIX) ~= PREFIX then
            own_sections[name] = section
        elseif not clean and not placed[name] and name ~= OWN_FRONT then
            unregister(name) -- left by a previous run of this mod
        end
    end
    own_name = text_of(ue.get(own.loco(context), "evidencni_cislo"))
    update_front(now, find_signal)
    clean = true
    update_dispatchers(busy)
end

-- A signal just closed here: whether the front of the own train did it.
function traffic.passed(id, actor, now)
    if own_name and text_of(ue.get(actor, "locked_to_EVC")) == own_name and own_sections[own_name] ~= id then
        head = {id = id, train = own_name, section = own_sections[own_name], seen = now}
        ue.call(sections, "LOK_begin_report", id, FName(OWN_FRONT))
        return true
    end
    return false
end

function traffic.at_head(id)
    return head ~= nil and head.id == id
end

-- Whether the dispatcher here is just setting a route.
function traffic.routing()
    for _, item in pairs(dispatchers) do
        if not item.held and ue.get(item.actor, "ready_for_next_train") == false then return true end
    end
    return false
end

-- The room is over: give the sections back.
function traffic.release()
    if ue.valid(sections) then
        for name in pairs(placed) do unregister(name) end
        if head then unregister(OWN_FRONT) end
        update_dispatchers({})
    end
    traffic.reset()
end

function traffic.export()
    local parts = {}
    for train, section in pairs(own_sections) do
        if train:match("^[%w_.-]+$") then parts[#parts + 1] = string.format('"%s":%d', train, section) end
    end
    table.sort(parts)
    return (head and string.format(',"head":%d', head.id) or "") .. ',"sections":{' .. table.concat(parts, ",") .. '},"routing":['
        .. (#own_busy > 0 and '"' .. table.concat(own_busy, '","') .. '"' or "") .. "]"
end

traffic.reset()
return traffic
