local motion = require("ghost_motion")
local own = require("ghost_own")
local ue = require("ghost_unreal")
local lease = require("ghost_lease")
local bar = require("ghost_bar")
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
-- Where a train stands on the line that came from a turnback, see ghost_lease.lua.
local COVER = ".cover"
-- The front of the own train, noted in this game as well: on its own the game
-- opens a signal again after a while even with a train standing across it.
local OWN_FRONT, OWN_COVER = PREFIX .. "own" .. FRONT, PREFIX .. "own" .. COVER
-- From the centre of a car to its end, with some reserve.
local ACROSS_CM = 1600
local INTERVAL_MS = 200
-- A train this near may not stop before a signal any more. Its track may bend on the way.
local COMING_CM, ASIDE_CM, BEND = 12000, 300, 0.08
local CARS_MS = 500
-- The middle of a car is about 10 m behind its nose. Until the last axle is past the signal, one of its
-- cars is this near.
local NOSE_CM, BEHIND_CM = 1000, 2500
-- A train at this distance from a flood gate, with its middle of a car, is at it; within the other one it
-- must not be coming, at 80 km/h it stops in some 250 m. What moves less than this in half a second stands.
local AT_CM, COMES_CM, LOOK_MS, MOVES_CM = 5000, 40000, 500, 25
local GRACE_MS, LOST_GRACE_MS = 5000, 15000
local sections, signals_manager, dispatchers, trains, placed, next_tick, next_lookup, clean
local own_sections, own_busy, own_name, own_section, head, all_sections, own_cover
local computer_cars, next_cars

function traffic.reset()
    sections, signals_manager, dispatchers, trains, placed = nil, nil, {}, {}, {}
    own_sections, own_busy, own_name, own_section, head, all_sections, own_cover = {}, {}, nil, nil, nil, {}, nil
    next_tick, next_lookup, clean = 0, 0, false
    computer_cars, next_cars = {}, 0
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
    if own_name ~= head.train or own_section ~= head.section or now - head.seen > 2000 then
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

-- Its own game does not always know where a train is. Until it does, the train is where it was.
-- Section 0 says that it is on none: it stands in the hall of the depot.
local function known_place(name, train, report, place_of)
    local section, front = place_of.section, place_of.head
    if type(section) == "number" and section > 0 then
        train.evc = report.evc
    elseif section ~= 0 and placed[name] and type(report.class_name) == "string" and (report.evc == nil or report.evc == train.evc) then
        section = placed[name].section
        front = front or placed[name .. FRONT] and placed[name .. FRONT].section
    end
    return section, front
end

-- A route being set for another player: the dispatcher here must finish
-- nothing in the same track layout meanwhile. The game's own flag does that,
-- a waiting request is then handled as soon as the flag is back.
local function update_dispatchers(busy)
    own_busy = {}
    for id, item in pairs(dispatchers) do
        local ready = ue.get(item.actor, "ready_for_next_train")
        if busy[id] and lease.minds(id, item) or lease.closed(id) then
            -- Not an answer to a call, see ``granted`` in ghost_lease.lua.
            if ready == true and pcall(function() item.actor.ready_for_next_train = false end) then item.held, item.was_ready = true, false end
        elseif item.held then
            item.held, item.was_ready = nil, true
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
            local section, front = known_place(name, train, peer.train, report)
            place(name, section, current, now, find_signal)
            place(name .. FRONT, front ~= section and front or nil, current, now, find_signal)
            place(name .. COVER, report.cover, current, now, find_signal)
        end
    end
    for name, train in pairs(trains) do
        if now - train.seen > (lease.lost() and LOST_GRACE_MS or GRACE_MS) then
            place(name)
            place(name .. FRONT)
            place(name .. COVER)
            trains[name] = nil
        else
            for _, id in ipairs(train.busy) do busy[id] = true end
        end
    end
    own_sections = {}
    for name, section in pairs(current) do
        if name:sub(1, #PREFIX) ~= PREFIX then
            own_sections[name] = section
        elseif not clean and not placed[name] and name ~= OWN_FRONT and name ~= OWN_COVER and name ~= bar.TRAIN then
            unregister(name) -- left by a previous run of this mod
        end
    end
    own_name = text_of(ue.get(own.loco(context), "evidencni_cislo"))
    own_section = own_sections[own_name]
    if own_section and own.in_hall(now) then own_sections[own_name] = 0 end
    update_front(now, find_signal)
    if own_cover ~= lease.cover() then
        own_cover = lease.cover()
        if own_cover then ue.call(sections, "LOK_begin_report", own_cover, FName(OWN_COVER)) else unregister(OWN_COVER) end
    end
    all_sections = current
    clean = true
    update_dispatchers(busy)
end

-- A signal just closed here: whether the front of the own train did it.
function traffic.passed(id, actor, now)
    if own_name and text_of(ue.get(actor, "locked_to_EVC")) == own_name and own_section ~= id then
        head = {id = id, train = own_name, section = own_section, seen = now}
        ue.call(sections, "LOK_begin_report", id, FName(OWN_FRONT))
        return true
    end
    return false
end

function traffic.at_head(id)
    return head ~= nil and head.id == id
end

function traffic.dispatchers() return dispatchers end

-- Whether a train of this game, also one driven by the computer, is in one of these sections.
function traffic.within(set)
    if head and set[head.id] then return true end
    for _, section in pairs(own_sections) do if set[section] then return true end end
    return false
end

-- The same only for the train of the player here.
function traffic.own_in(set)
    return head ~= nil and set[head.id] == true or set[own_sections[own_name]] == true
end

-- Whether the train of another player is there.
function traffic.player_in(set)
    for _, entry in pairs(placed) do if set[entry.section] then return true end end
    return false
end

-- Whether any train is there, also one of another player.
function traffic.occupied(set)
    for _, section in pairs(all_sections) do if set[section] then return true end end
    for _, entry in pairs(placed) do if set[entry.section] then return true end end   -- not in the table of the game yet
    return traffic.within(set)
end

-- Whether the train of somebody else is there, or one driven by the computer. Who stands on the
-- track of a turnback is still counted to the signal he came by, but ``cover`` knows better.
function traffic.taken(set)
    for name, section in pairs(all_sections) do
        if set[section] and name:sub(1, #PREFIX) ~= PREFIX and name ~= own_name then return true end
    end
    for name, entry in pairs(placed) do
        if set[entry.section] and not placed[name .. COVER] then return true end
    end
    return false
end

-- The trains the computer drives here: every car with the key of its train.
local function computers(now)
    if now >= next_cars then
        next_cars, computer_cars = now + CARS_MS, {}
        for _, car in ipairs(ue.find_all("BP_train_master_BASE_C")) do
            local cab = ue.valid(car) and ue.get(car, "Loco")
            if not ue.valid(cab) then cab = car end
            if ue.valid(cab) and ue.get(cab, "isNAI?") == true then computer_cars[#computer_cars + 1] = {actor = car, train = ue.key(cab), cab = cab} end
        end
    end
    return computer_cars
end

-- Whether a train the computer drives here is counted in this section.
function traffic.computer_in(id)
    for name, section in pairs(own_sections) do if name ~= own_name and section == id then return true end end
    return false
end

-- Whether a train the computer drives here is between this signal and the next one; its front may
-- have only just passed. The signal keeps the name of the last train until the next one comes, so the
-- name alone counts only while that train stands across it: then the section is not noted yet.
function traffic.computer_behind(id, actor, now)
    local locked, named = text_of(ue.get(actor, "locked_to_EVC")), false
    for name, section in pairs(own_sections) do
        if name ~= own_name then
            if section == id then return true end
            named = named or name == locked
        end
    end
    local at = named and motion.point(ue.result(actor, "K2_GetActorLocation"))
    local turned = at and motion.rotation(ue.result(actor, "K2_GetActorRotation"))
    if not turned then return false end
    local way = math.rad(turned.yaw - 90)      -- of the trains it is for
    for _, car in ipairs(computers(now)) do
        local pose = ue.valid(car.actor) and own.pose(car.actor)
        local dx, dy = pose and pose.point.x - at.x or math.huge, pose and pose.point.y - at.y or 0
        if dx ^ 2 + dy ^ 2 < BEHIND_CM ^ 2 and dx * math.cos(way) + dy * math.sin(way) > -NOSE_CM
            and ue.valid(car.cab) and text_of(ue.get(car.cab, "evidencni_cislo")) == locked then return true end
    end
    return false
end

-- How far from the signal the front of the nearest train driven by the computer is that still has it
-- ahead, below zero, and which train it is. Such a train reads the signal in the very moment it
-- passes: with a Stop just then it gets the speed 0 and never goes on. Nothing when the own train is before it.
-- ``reach`` is how far before it to look, otherwise as far as a train may be just coming.
function traffic.computer_before(actor, now, reach)
    local at = motion.point(ue.result(actor, "K2_GetActorLocation"))
    local turned = motion.rotation(ue.result(actor, "K2_GetActorRotation"))
    if not at or not turned then return nil end
    local way = math.rad(turned.yaw - 90)      -- of the trains it is for
    local x, y, fronts = math.cos(way), math.sin(way), {}
    for _, car in ipairs(computers(now)) do
        local pose = ue.valid(car.actor) and own.pose(car.actor)
        if pose then
            local dx, dy = pose.point.x - at.x, pose.point.y - at.y
            local along, front = dx * x + dy * y, fronts[car.train]
            if not front or along > front.along then fronts[car.train] = {along = along, aside = math.abs(dx * y - dy * x), point = pose.point, cab = car.cab} end
        end
    end
    for _, car in ipairs(own.cars(now)) do
        local pose = own.pose(car)
        local dx, dy = pose and pose.point.x - at.x or 0, pose and pose.point.y - at.y or 0
        local along, front = dx * x + dy * y, fronts[OWN_FRONT]
        if pose and (not front or along > front.along) then fronts[OWN_FRONT] = {along = along, aside = math.abs(dx * y - dy * x)} end
    end
    local nearest, train
    for key, front in pairs(fronts) do
        if front.along < 0 and front.along > -(reach or COMING_CM) and front.aside < ASIDE_CM - front.along * BEND
            and (not nearest or front.along > nearest) then nearest, train = front.along, key end
    end
    if train == OWN_FRONT then return nil end
    return nearest, train, train and fronts[train].point, train and fronts[train].cab
end

-- Whether a train of this game, also one driven by the computer, is at this place or comes to it.
-- ``seen`` keeps how far each car was. One that is further and seen for the first time may be coming.
function traffic.comes_to(actor, now, seen)
    local at, comes, all = motion.point(ue.result(actor, "K2_GetActorLocation")), false, {}
    if not at then return false end
    for _, car in ipairs(own.cars(now)) do all[#all + 1] = car end
    for _, car in ipairs(computers(now)) do all[#all + 1] = car.actor end
    for _, car in ipairs(all) do
        local pose = ue.valid(car) and own.pose(car)
        if pose then
            local key, far = ue.key(car), math.sqrt((pose.point.x - at.x) ^ 2 + (pose.point.y - at.y) ^ 2)
            local last = seen[key]
            if far >= COMES_CM then seen[key] = nil
            elseif not last then
                seen[key], comes = {far = far, at = now, comes = true}, true
            else
                if now - last.at >= LOOK_MS then
                    last.comes, last.far, last.at = last.far - far > MOVES_CM, far, now
                end
                comes = comes or last.comes or far < AT_CM
            end
        end
    end
    return comes
end

-- Where the own train is for the game.
function traffic.section() return own_sections[own_name] end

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
        if own_cover then unregister(OWN_COVER) end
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
