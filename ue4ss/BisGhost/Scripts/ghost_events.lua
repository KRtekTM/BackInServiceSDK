local ue = require("ghost_unreal")
local motion = require("ghost_motion")
local events = {}

-- "Mimořádné události": the stations closed in this game, kept by the game
-- instance as row names of its events table. The game reads the list when a
-- level starts; here a running level is brought in line with another list.
local TABLE = "/Game/GEN3/MIMORADNOSTI/DT_Mimoradnosti.DT_Mimoradnosti"
local PROPERTY = "aktivni_mimoradnosti"
local INTERVAL_MS = 1000
local CLOSED_SPEED = 1600       -- trains pass a closed station at this speed
local REBUILD_DISTANCE_CM = 30000
local next_check, closing, rebuilding, station_ids
-- What the room plays with, and on which map. It outlives a change of the world:
-- who becomes the administrator while loading must not bring events of their own.
local room_list, room_level

function events.reset()
    next_check, closing, rebuilding, station_ids = 0, {}, {}, {}
end

local function text(value)
    if type(value) == "string" then return value end
    return ue.result(value, "ToString") or ue.result(ue.result(value, "get"), "ToString")
end

-- Sorted, so equal choices compare equal.
local function names(array)
    local ok, list = pcall(function()
        local found = {}
        for index = 1, #array do
            local name = text(array[index])
            if name and name:match("^[%w_]+$") then found[#found + 1] = name end
        end
        table.sort(found)
        return found
    end)
    return ok and list or nil
end

function events.write(owner, property, list)
    local array = ue.get(owner, property)
    local current = names(array)
    if not current then return false end
    if table.concat(current, ",") == table.concat(list, ",") then return false end
    return pcall(function()
        array:Empty()
        for index, name in ipairs(list) do array[index] = FName(name) end
    end)
end

local function game_instance(world)
    return ue.result(ue.object("/Script/Engine.Default__GameplayStatics"), "GetGameInstance", world)
end

-- Until this player chooses for the room themselves, its events stay in force.
function events.follow(state)
    if type(state) ~= "table" or type(state.world_id) ~= "string" then return end
    room_list, room_level = type(state.events) == "table" and state.events or nil, state.world_id
end

function events.choose() room_list, room_level = nil, nil end

-- For an administrator: the events of the room they took over on this map.
function events.inherited(level) return room_level == level and room_list and {events = room_list} or nil end

function events.read(world)
    return names(ue.get(game_instance(world), PROPERTY))
end

-- The room's list, without anything this game does not know.
function events.wanted(state)
    if type(state) ~= "table" or type(state.events) ~= "table" then return nil end
    local rows = ue.result(ue.object(TABLE), "GetRowNames")
    local known, list = {}, {}
    if type(rows) ~= "table" then return nil end
    for _, row in ipairs(rows) do known[text(row) or ""] = true end
    for _, name in ipairs(state.events) do
        if type(name) == "string" and known[name] then list[#list + 1] = name; known[name] = nil end
    end
    table.sort(list)
    return list, rows
end

local function update_stations(closed, rows)
    local listed = {}
    for _, row in ipairs(rows) do listed[text(row) or ""] = true end
    for _, station in ipairs(ue.find_all("Rint_NAI_station_C")) do
        local id = ue.valid(station) and text(ue.get(station, "Station ID"))
        if id and listed[id] then
            -- The game's own update only closes stations.
            if closed[id] then ue.call(station, "mimoradnosti_update")
            elseif ue.get(station, "NAIspeed") == CLOSED_SPEED then pcall(function() station.NAIspeed = 0 end) end
        end
    end
end

local function update_boards(world, context, used)
    local library = ue.object("/Script/UMG.Default__WidgetBlueprintLibrary")
    for _, board in ipairs(ue.find_all("Stand_Gregory_Zverev_C")) do
        if ue.valid(board) then
            -- A board throws its unused lines away, so it needs new ones.
            for _, name in ipairs({"uzavirky", "uzavirky1"}) do
                local part = ue.get(board, name)
                -- GetClass of a missing widget would crash the game.
                local old = ue.result(part, "GetUserWidgetObject")
                local class = ue.valid(old) and ue.result(old, "GetClass")
                local sheet = class and ue.result(library, "Create", world, class, context)
                if ue.valid(sheet) then ue.call(part, "SetWidget", sheet) end
            end
            ue.call(board, "ReceiveBeginPlay")
            for _, name in ipairs({"uzavirky", "uzavirky1", "Title", "title1"}) do
                ue.call(ue.get(board, name), "SetVisibility", used, true)
            end
        end
    end
end

local function streaming_levels(world)
    local levels, closures = ue.sublevels(world), {}
    for package, level in pairs(levels) do
        local place = package:match("/([^/_]+)_close[^/]*$")
        if place then closures[place] = level end
    end
    return levels, closures
end

local function show_level(level, value)
    if value then
        ue.call(level, "SetShouldBeLoaded", true)
        ue.call(level, "SetShouldBeVisible", true)
    else
        ue.call(level, "SetShouldBeVisible", false)
        ue.call(level, "SetShouldBeLoaded", false)
    end
end

-- Dark stations. Closing destroys parts of the station, so reopening loads its
-- level again, and only while the player is not there to fall through it.
local function update_places(world, closed, viewer)
    local levels, closures = streaming_levels(world)
    for package, place in pairs(rebuilding) do
        local level = levels[package]
        if not ue.valid(level) then rebuilding[package] = nil
        elseif ue.result(level, "IsLevelLoaded") == false and ue.result(closures[place], "IsLevelLoaded") ~= true then
            show_level(level, true)
            rebuilding[package] = nil
        end
    end
    for _, actor in ipairs(ue.find_all("BP_mimoradnost_svetla_C")) do
        local package = ue.valid(actor) and (ue.result(actor, "GetFullName") or ""):match("^%S+ ([^.]+)%.")
        local place = package and package:match("/([^/_]+)_LevelInstance_[^/]*$")
        local id, closure = text(ue.get(actor, "StaniceID")), place and closures[place]
        if id and place then station_ids[place] = id end
        if id and ue.valid(closure) and levels[package] and not rebuilding[package] then
            local dark, key = ue.get(closure, "bShouldBeLoaded") == true, ue.key(actor)
            if closed[id] and not dark then
                -- A station that has just been loaded closes by itself.
                closing[key] = (closing[key] or 0) + 1
                if closing[key] == 3 then ue.call(actor, "ReceiveBeginPlay") end
            elseif dark and not closed[id] then
                local point = motion.point(ue.result(actor, "K2_GetActorLocation"))
                if point and viewer and motion.distance_squared(point, viewer) > REBUILD_DISTANCE_CM ^ 2 then
                    closing[key], rebuilding[package] = nil, place
                    show_level(closure, false)
                    show_level(levels[package], false)
                end
            end
        end
    end
end

-- A station far away may be unloaded by the game while its closure stays.
local function open_absent_places(world, closed)
    local levels, closures = streaming_levels(world)
    local present = {}
    for package, level in pairs(levels) do
        local place = package:match("/([^/_]+)_LevelInstance_[^/]*$")
        if place and ue.get(level, "bShouldBeLoaded") == true then present[place] = true end
    end
    for place, id in pairs(station_ids) do
        if not present[place] and not closed[id] and ue.get(closures[place], "bShouldBeLoaded") == true then
            show_level(closures[place], false)
        end
    end
end

-- ``state`` is the room's world when it plays the same map as this game and
-- somebody else administers it.
function events.tick(world, context, state, viewer, now)
    if now < next_check then return end
    next_check = now + INTERVAL_MS
    local list, rows = events.wanted(state)
    if not list then return end
    local closed = {}
    for _, name in ipairs(list) do closed[name] = true end
    if events.write(game_instance(world), PROPERTY, list) then
        closing = {}
        update_stations(closed, rows)
        update_boards(world, context, #list > 0)
    end
    update_places(world, closed, viewer)
    open_absent_places(world, closed)
end

events.reset()
return events
