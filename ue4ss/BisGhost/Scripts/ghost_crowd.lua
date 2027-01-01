local motion = require("ghost_motion")
local ue = require("ghost_unreal")
local events = require("ghost_events")
local crowd = {}

-- "Společní cestující": everybody in a station sees the same people. The game fills
-- only the station its own player is in, so the player who is there the longest makes
-- the people (the relay says who that is) and the others draw copies of them.
--
-- A copy is a real passenger of the game that only does not walk by himself. When the
-- doors of a train open, the game calls the copies on the platform like anybody else:
-- the called one then belongs to the game of the driver and takes a real place in the
-- train. Every person has a number and a revision, which grows with every new owner,
-- so two games never keep the same person.
local NPC_CLASS, SPAWNER_CLASS, ACTIVATOR_CLASS = "BASE_NPC_C", "npc_spawner_C", "station_activator_C"
local NPC_PATH = "/Game/GEN2/characters/BASE_NPC.BASE_NPC_C"
local MAX_PEOPLE = 50
local MAX_ROWS = 120              -- with those who are just leaving a train
local FIELDS = 8                  -- id, revision, look, x, y, z, yaw, state
local LEAVING, GONE = 1, 2
local SCAN_MS, MAP_MS, FIND_MS, CALL_MS = 500, 1000, 4000, 100
local STEP_MS = 550               -- a copy gets to the told place a little after the next one is due
local GRACE_MS = 5000             -- the feed can stop for a moment
local GONE_MS = 5000              -- how long the others are told that somebody has boarded
local ORPHAN_MS = 8000
local REMOVED_MS = 5000           -- the game does not want him at that place
local LAND_MS = 1500
local REFILL_MS = 300000          -- the entrance lets only 25 people in for one visit of the player
local LEAVE_CM = 2000
local VISIT_CM = 3000             -- an entrance so near to the hall above the escalators belongs to it
local JUMP_CM = 300
local SPAWNS_PER_FRAME = 2
local TURN_PER_MS = 0.36
local MODE_WALKING, MODE_FLYING = 1, 5

local active, seen, stations, station, scanned, host, settled, next_map, next_scan, next_call, refill_at
local all_spawners, next_find
local people, copies, copy_keys, sources, revisions, landing, exported, read_rows

function crowd.reset()
    active, seen, stations, station, scanned, host, settled = false, 0, {}, nil, false, nil, false
    next_map, next_scan, next_call, refill_at = 0, 0, 0, 0
    all_spawners, next_find = {}, 0
    people, copies, copy_keys, sources, revisions, landing = {}, {}, {}, {}, {}, {}
    exported, read_rows = "", setmetatable({}, {__mode = "k"})
end

-- Whether the others see this person as one of the station.
function crowd.tells(npc)
    if not active or not station or not host then return false end
    local key = ue.key(npc)
    return copy_keys[key] ~= nil or people[key] ~= nil and not people[key].gone
end

function crowd.export()
    return exported
end

-- The station ---------------------------------------------------------------------

local function text(value)
    return type(value) == "string" and value or ue.result(value, "ToString") or ""
end

local function find_stations()
    local found = {}
    for _, actor in ipairs(ue.find_all(ACTIVATOR_CLASS)) do
        local box = ue.valid(actor) and ue.get(actor, "Box")
        local point = ue.valid(box) and motion.point(ue.result(box, "K2_GetComponentLocation"))
        local rotation = point and motion.rotation(ue.result(box, "K2_GetComponentRotation"))
        local extent = rotation and motion.point(ue.result(box, "GetScaledBoxExtent"))
        if extent then
            -- Two parts of the map can use the same name, the place is always its own.
            local id = string.format("%.0f:%.0f", point.x / 100, point.y / 100)
            found[id] = {id = id, point = point, yaw = math.rad(rotation.yaw), extent = extent}
        end
    end
    return found
end

local function inside(place, point, margin)
    local dx, dy = point.x - place.point.x, point.y - place.point.y
    local cos, sin = math.cos(place.yaw), math.sin(place.yaw)
    return math.abs(dx * cos + dy * sin) < place.extent.x + margin
        and math.abs(dy * cos - dx * sin) < place.extent.y + margin
        and math.abs(point.z - place.point.z) < place.extent.z + margin
end

local function spawners(place)
    local found = {}
    for _, actor in ipairs(all_spawners) do
        if ue.valid(actor) and (not place or inside(place, ue.xyz_of(actor), 0)) then found[#found + 1] = actor end
    end
    return found
end

local function set(object, field, value)
    if ue.get(object, field) ~= value then pcall(function() object[field] = value end) end
end

-- "station_closed" stops a spawner from starting, "spawner_disabled" one that runs.
local function shut(spawner)
    set(spawner, "station_closed", true)
    set(spawner, "spawner_disabled", true)
end

local function closed_stations(world)
    local closed = {}
    for _, id in ipairs(events.read(world) or {}) do closed[id] = true end
    return closed
end

-- An entrance counts whom it let in, even while closed; a visit that ends clears that. Its start then
-- works only with the player there.
local function begin_visit(spawner)
    ue.call(spawner, "playerLeft")
    set(spawner, "player_in_station?", true)
    ue.call(spawner, "zahajeni_provozu")
end

-- ``crowd_too``: the platforms get people at once, not only those who come in later.
local function open(world, place, crowd_too)
    local closed = closed_stations(world)
    for _, spawner in ipairs(spawners(place)) do
        if not closed[text(ue.get(spawner, "Station ID"))] then
            local entrance = ue.get(spawner, "prubezny_spawner") == true
            if entrance or crowd_too then
                set(spawner, "station_closed", false)
                set(spawner, "spawner_disabled", false)
                if entrance then
                    begin_visit(spawner)
                else
                    ue.call(spawner, "playerEntered", {})
                end
            end
        end
    end
end

-- The game counts the people it lets in through the entrance of a station and stops at 25 until the
-- player has left. Whoever was away in the street and is back comes for a new visit, but the game does
-- not take it as one. With shared passengers the entrance is started again now and then anyway.
function crowd.visit(world, point, now)
    if active then refill_at = math.min(refill_at, now) return end
    local closed = closed_stations(world)
    for _, spawner in ipairs(ue.find_all(SPAWNER_CLASS)) do
        if ue.valid(spawner) and ue.get(spawner, "prubezny_spawner") == true and not closed[text(ue.get(spawner, "Station ID"))] then
            local at = ue.xyz_of(spawner)
            if math.abs(at.x - point.x) < VISIT_CM and math.abs(at.y - point.y) < VISIT_CM and math.abs(at.z - point.z) < VISIT_CM then begin_visit(spawner) end
        end
    end
end

-- The people ------------------------------------------------------------------------

local function location(npc)
    return motion.point(ue.result(npc, "K2_GetActorLocation"))
end

local function kill(npc)
    if ue.valid(npc) then ue.call(npc, "kill") end
end

local function new_id()
    return math.random(1, 2147483647)
end

-- A copy gets legs of its own. Whoever is put on the ground falls a little, and the
-- game removes those who fall.
local function land(npc, now)
    local movement = ue.get(npc, "CharacterMovement")
    set(npc, "fall_killer_enabled", false)
    if ue.valid(movement) then
        pcall(function()
            movement.Velocity = {X = 0, Y = 0, Z = 0}
            movement.BrakingFrictionFactor = 2.0
        end)
        ue.call(movement, "SetComponentTickEnabled", true)
        ue.call(movement, "SetMovementMode", MODE_WALKING, 0)
    end
    landing[ue.key(npc)] = now + LAND_MS
end

local function forget(id)
    local copy = copies[id]
    if copy and copy.key then copy_keys[copy.key] = nil end
    copies[id] = nil
end

local function remove(id)
    local copy = copies[id]
    if copy then kill(copy.npc) end
    forget(id)
end

local function own(id, copy, now)
    people[copy.key] = {id = id, revision = copy.row.revision + 1, look = copy.row.look, npc = copy.npc}
    revisions[id] = copy.row.revision + 1
    land(copy.npc, now)
    forget(id)
    next_scan = 0
end

-- Nobody moves this copy any more: from now on he lives in this game.
local function adopt(id, copy, now)
    if not ue.valid(copy.npc) then forget(id) return end
    local npc, leaving = copy.npc, copy.row.state == LEAVING
    own(id, copy, now)
    set(npc, "isCalled?", false)
    if leaving then ue.call(npc, "vystupovat_interface", "") else ue.call(npc, "NPC1_event") end
end

local function busy(npc)
    return ue.get(npc, "isCalled?") == true or ue.get(npc, "tickets_inspection") == true
        or ue.get(npc, "running") == true
end

local function state_of(npc)
    return (ue.get(npc, "Vystupuje?") == true or ue.get(npc, "vykazan?") == true) and LEAVING or 0
end

-- With somebody else watching, people walk also where this player does not look.
local function keep_walking(npc, record, watched)
    if watched and not record.awake and ue.get(npc, "optimization_disabled") ~= true then
        record.awake = true
        ue.call(npc, "disable optimization")
    elseif record.awake and not watched then
        record.awake = nil
        if not busy(npc) then set(npc, "optimization_disabled", false) end
    end
end

local function scan(now)
    local place, alive, fresh, here = stations[station], {}, {}, {}
    local watched = next(sources) ~= nil
    for _, npc in ipairs(ue.find_all(NPC_CLASS)) do
        local key = ue.valid(npc) and ue.key(npc)
        if key then
            alive[key] = true
            -- In the door of a train people fall for a moment, too, and the game would
            -- remove them there. So who is called stays without that guard.
            if landing[key] and now >= landing[key] and ue.get(npc, "isCalled?") ~= true then
                landing[key] = nil
                set(npc, "fall_killer_enabled", true)
            end
            local record = people[key]
            if copy_keys[key] then -- somebody else's
            elseif ue.get(npc, "isAttached?") == true then
                if record then
                    record.gone = record.gone or now
                    revisions[record.id] = math.huge
                    if now - record.gone < GONE_MS then fresh[key], here[#here + 1] = record, record end
                end
            else
                local point = location(npc)
                if point and inside(place, point, LEAVE_CM) then
                    if not record or record.gone then
                        local look = text(ue.get(npc, "myName"))
                        record = look:match("^[%w_]+$") and {id = new_id(), revision = 1, look = look, npc = npc}
                    end
                    if record then
                        local rotation = motion.rotation(ue.result(npc, "K2_GetActorRotation"))
                        record.point, record.yaw, record.state = point, rotation and rotation.yaw or 0, state_of(npc)
                        fresh[key], here[#here + 1] = record, record
                        keep_walking(npc, record, watched)
                    end
                end
            end
        end
    end
    people = fresh
    for key in pairs(landing) do if not alive[key] then landing[key] = nil end end
    -- The game can remove a copy, too. Its next row makes a new one.
    for _, copy in pairs(copies) do
        if copy.key and not alive[copy.key] then
            copy_keys[copy.key] = nil
            copy.npc, copy.key, copy.retry = nil, nil, now + REMOVED_MS
        end
    end
    return here
end

local function count(list)
    local total = 0
    for _ in pairs(list) do total = total + 1 end
    return total
end

-- The game itself has no limit.
local function limit(here, now)
    local total = count(copies)
    for _, record in ipairs(here) do if not record.gone then total = total + 1 end end
    local kept = {}
    for _, record in ipairs(here) do
        if total > MAX_PEOPLE and not record.gone and record.state == 0 and not busy(record.npc) then
            kill(record.npc)
            total = total - 1
        else
            kept[#kept + 1] = record
        end
    end
    for _, spawner in ipairs(spawners(stations[station])) do
        if ue.get(spawner, "prubezny_spawner") == true and ue.get(spawner, "station_closed") == false then
            set(spawner, "spawner_disabled", total >= MAX_PEOPLE)
        end
    end
    return kept
end

local function tell(here)
    local looks, index, rows = {}, {}, {}
    table.sort(here, function(a, b) return a.id < b.id end)
    for _, record in ipairs(here) do
        if #rows >= MAX_ROWS then break end
        if not index[record.look] then
            looks[#looks + 1] = record.look
            index[record.look] = #looks
        end
        rows[#rows + 1] = string.format("%d,%d,%d,%.0f,%.0f,%.0f,%.0f,%d", record.id, record.revision, index[record.look],
            record.point.x, record.point.y, record.point.z, record.yaw, record.gone and GONE or record.state)
    end
    exported = ',"crowd":{"station":"' .. station .. '","looks":[' .. (#looks > 0 and '"' .. table.concat(looks, '","') .. '"' or "")
        .. ']},"people":[' .. table.concat(rows, ",") .. "]"
end

-- The people of the others -------------------------------------------------------------

local function rows_of(peer)
    local list = type(peer.people) == "table" and peer.people or {}
    if read_rows[list] and read_rows[list].looks == peer.crowd.looks then return read_rows[list].rows end
    local rows, looks = {}, type(peer.crowd.looks) == "table" and peer.crowd.looks or {}
    for at = 1, math.min(#list - FIELDS + 1, MAX_ROWS * FIELDS), FIELDS do
        local fine = true
        for index = at, at + FIELDS - 1 do
            local value = list[index]
            if type(value) ~= "number" or value ~= value or math.abs(value) > 4e9 then fine = false end
        end
        local look = looks[list[at + 2]]
        if fine and type(look) == "string" and look:match("^[%w_]+$") and #look <= 32 then
            rows[list[at]] = {revision = list[at + 1], look = look, state = list[at + 7], yaw = list[at + 6],
                point = {x = list[at + 3], y = list[at + 4], z = list[at + 5]}}
        end
    end
    read_rows[list] = {rows = rows, looks = peer.crowd.looks}
    return rows
end

local function wins(row, by, record, own_id)
    return row.revision > record.revision or row.revision == record.revision and by < own_id
end

local function read_others(payload, now)
    local own_id, own_people, best = payload.player_id, {}, {}
    sources = {}
    for key, record in pairs(people) do own_people[record.id] = key end
    for _, peer in ipairs(type(payload.peers) == "table" and payload.peers or {}) do
        local id = peer.player_id
        if type(id) == "string" and type(peer.crowd) == "table" and peer.crowd.station == station then
            sources[id] = true
            for number, row in pairs(rows_of(peer)) do
                local key = own_people[number]
                local record = key and people[key]
                if record then
                    if not record.gone and wins(row, id, record, own_id) then
                        kill(record.npc)
                        people[key], own_people[number], record = nil, nil, nil
                    end
                end
                if not record and row.revision >= (revisions[number] or 0) then
                    revisions[number] = row.state == GONE and math.huge or row.revision
                    local other = best[number]
                    if row.state ~= GONE and (not other or row.revision > other.row.revision
                        or row.revision == other.row.revision and id < other.by) then
                        best[number] = {row = row, by = id}
                    end
                end
            end
        end
    end
    for id, found in pairs(best) do
        -- Another player may have told a newer owner of the same person meanwhile.
        if found.row.revision < revisions[id] then best[id] = nil end
    end
    for id, copy in pairs(copies) do
        if best[id] then copy.orphan = nil
        elseif sources[copy.by] or revisions[id] == math.huge then remove(id)
        else copy.orphan = copy.orphan or now end
    end
    for id, found in pairs(best) do
        local copy = copies[id]
        if not copy then
            copy = {}
            copies[id] = copy
        elseif copy.row.look ~= found.row.look then
            remove(id)
            copy = {}
            copies[id] = copy
        end
        copy.by = found.by
        if copy.row ~= found.row then copy.row, copy.fresh = found.row, true end
    end
end

local function create(world, id, copy, now)
    if now < (copy.retry or 0) then return false end
    copy.retry = now + 1000
    local class = ue.object(NPC_PATH)
    local npc = class and ue.result(world, "SpawnActor", class, ue.xyz(copy.row.point), ue.pyr({pitch = 0, yaw = copy.row.yaw, roll = 0}))
    if not ue.valid(npc) then return false end
    -- Who is called does not walk around and cannot be asked for a ticket.
    set(npc, "isCalled?", true)
    pcall(function() npc.myName = FName(copy.row.look) end)
    ue.call(npc, "UserConstructionScript")
    local movement = ue.get(npc, "CharacterMovement")
    ue.call(movement, "SetMovementMode", MODE_FLYING, 0)
    set(movement, "BrakingFrictionFactor", 0.0)
    copy.npc, copy.key, copy.yaw, copy.fresh = npc, ue.key(npc), copy.row.yaw, false
    copy_keys[copy.key] = id
    return true
end

local function velocity(copy, x, y, z)
    if x == 0 and y == 0 and z == 0 and not copy.moving then return end
    copy.moving = x ~= 0 or y ~= 0 or z ~= 0
    local movement = ue.get(copy.npc, "CharacterMovement")
    if ue.valid(movement) then pcall(function() movement.Velocity = {X = x, Y = y, Z = z} end) end
end

local function face(copy, yaw)
    copy.yaw = yaw
    ue.call(copy.npc, "K2_SetActorRotation", {Pitch = 0, Yaw = yaw, Roll = 0}, false)
end

-- The game moves a copy by itself between two rows, as long as it is in view.
local function lead(copy, now, dt)
    local row = copy.row
    if copy.fresh then
        copy.fresh = false
        local point = location(copy.npc)
        if not point then return end
        local target = row.point
        local distance = math.sqrt(motion.distance_squared(point, target))
        local movement = ue.get(copy.npc, "CharacterMovement")
        if distance > JUMP_CM or distance > 3 and ue.result(movement, "IsComponentTickEnabled") ~= true then
            velocity(copy, 0, 0, 0)
            ue.call(copy.npc, "K2_SetActorLocation", ue.xyz(target), false, {}, true)
        elseif distance > 3 then
            local s = 1000 / STEP_MS
            velocity(copy, (target.x - point.x) * s, (target.y - point.y) * s, (target.z - point.z) * s)
            copy.ends = now + STEP_MS
        else
            velocity(copy, 0, 0, 0)
        end
    elseif copy.moving and now >= copy.ends then
        velocity(copy, 0, 0, 0)
    end
    local turn = motion.angle_delta(row.yaw, copy.yaw)
    if math.abs(turn) > 2 then
        local most = TURN_PER_MS * dt
        face(copy, copy.yaw + math.max(-most, math.min(most, turn)))
    end
end

local function tick_copies(world, viewer, now, dt, own_id)
    local budget = SPAWNS_PER_FRAME
    local ask = now >= next_call
    if ask then next_call = now + CALL_MS end
    local missing
    for id, copy in pairs(copies) do
        if copy.npc and not ue.valid(copy.npc) then
            copy_keys[copy.key] = nil
            copy.npc, copy.key, copy.retry = nil, nil, now + REMOVED_MS
        end
        if not copy.npc then
            if copy.orphan and now - copy.orphan > ORPHAN_MS then forget(id)
            elseif now >= (copy.retry or 0) then
                missing = missing or {}
                missing[#missing + 1] = {id = id, copy = copy, distance = motion.distance_squared(viewer, copy.row.point)}
            end
        elseif ask and ue.get(copy.npc, "optimization_disabled") == true then
            own(id, copy, now) -- a train of this game has called him
        elseif copy.orphan and host == own_id then adopt(id, copy, now)
        elseif copy.orphan and now - copy.orphan > ORPHAN_MS then remove(id)
        else lead(copy, now, dt) end
    end
    if missing then
        table.sort(missing, function(a, b) return a.distance < b.distance end)
        for index = 1, math.min(budget, #missing) do create(world, missing[index].id, missing[index].copy, now) end
    end
end

-- The room ----------------------------------------------------------------------------

local function leave()
    for id in pairs(copies) do remove(id) end
    for _, record in pairs(people) do
        if not record.gone and ue.valid(record.npc) and ue.get(record.npc, "isAttached?") ~= true then kill(record.npc) end
    end
    if station then
        for _, spawner in ipairs(spawners(stations[station])) do shut(spawner) end
    end
    people, copies, copy_keys, sources, revisions = {}, {}, {}, {}, {}
    station, scanned, host, settled, exported = nil, false, nil, false, ""
end

-- Everything goes back to the game, with the people who are here.
local function stop(world, now)
    if not active then return end
    for id, copy in pairs(copies) do
        if copy.npc then adopt(id, copy, now) else forget(id) end
    end
    for key in pairs(landing) do landing[key] = nil end
    for _, record in pairs(people) do
        if ue.valid(record.npc) then keep_walking(record.npc, record, false) end
    end
    local closed = world and closed_stations(world) or {}
    for _, spawner in ipairs(spawners()) do
        set(spawner, "spawner_disabled", false)
        set(spawner, "station_closed", closed[text(ue.get(spawner, "Station ID"))] == true)
    end
    if world and station and stations[station] then open(world, stations[station], next(people) == nil) end
    crowd.reset()
end

local function find_place(viewer)
    for id, place in pairs(stations) do
        if id ~= station and inside(place, viewer, 0) then return id end
    end
end

-- Looking for actors goes through every object of the game, so not too often.
local function find_actors(now)
    if now < next_find then return end
    next_find = now + FIND_MS
    local found = find_stations()
    -- A part of the map that is being loaded again must not empty the station.
    if station and not found[station] then found[station] = stations[station] end
    stations, all_spawners = found, ue.find_all(SPAWNER_CLASS)
end

local function update_map(viewer, now)
    find_actors(now)
    if not station or not inside(stations[station], viewer, LEAVE_CM) then
        local next_station = find_place(viewer)
        if station then leave() end
        station = next_station
    end
    for _, spawner in ipairs(spawners()) do
        if not (settled and ue.get(spawner, "station_closed") == false and inside(stations[station], ue.xyz_of(spawner), 0)) then
            shut(spawner)
        end
    end
end

local function update_host(world, told, own_id, now)
    if not scanned or type(told) ~= "table" or told.station ~= station or type(told.host) ~= "string" then return end
    if told.host == host then return end
    local first = host == nil
    host = told.host
    if host == own_id then
        settled, refill_at = true, now + REFILL_MS
        open(world, stations[station], next(people) == nil and next(copies) == nil)
    else
        settled = false
        for _, spawner in ipairs(spawners(stations[station])) do shut(spawner) end
        if first then
            -- Those this game had before it knew about the others.
            for key, record in pairs(people) do
                if not record.gone and not busy(record.npc) then
                    kill(record.npc)
                    people[key] = nil
                end
            end
        end
    end
end

function crowd.tick(world, payload, viewer, now, dt)
    local config = payload.config
    if type(config) == "table" and type(payload.modes) == "table" then
        seen = now
        if config.shared_passengers ~= true or type(payload.room) ~= "table" or type(payload.player_id) ~= "string" then
            stop(world, now)
            return
        end
        active = true
    elseif active and now - seen > GRACE_MS then
        stop(world, now)
    end
    if not active then return end
    if now >= next_map then
        next_map = now + MAP_MS
        update_map(viewer, now)
        if not station then exported = ',"crowd":{"station":"","looks":[]},"people":[]' end
    end
    if not station then return end
    if type(config) == "table" then
        update_host(world, payload.crowd, payload.player_id, now)
        read_others(payload, now)
    end
    if settled and now >= refill_at then
        refill_at = now + REFILL_MS
        open(world, stations[station], false)
    end
    if now >= next_scan then
        next_scan = now + SCAN_MS
        local here = scan(now)
        if host == payload.player_id then here = limit(here, now) end
        -- Before the relay has said who makes the people, these may be about to go. The
        -- one who makes them would count them, too, and send his own away as too many.
        tell(host and here or {})
        scanned = true
    end
    tick_copies(world, viewer, now, dt, payload.player_id)
end

function crowd.release(world)
    stop(world, 0)
end

crowd.reset()
return crowd
