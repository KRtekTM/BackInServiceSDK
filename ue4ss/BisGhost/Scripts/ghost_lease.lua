-- One route at a time in the depot and in each turnback, for the whole room.
-- Every way in and out leads through the same switches, but each game has a dispatcher of its own, and two of
-- them could let two trains onto one track. So the dispatcher here sets a route only while
-- the room has lent the layout to this player. The room decides at one place, routes.py;
-- here is only what this player needs it for and that nobody gets round it.
-- The game itself does the rest: a dispatcher that is not ready tells the driver to wait,
-- asks again every 3 s and clears the signals as soon as he may.
local motion = require("ghost_motion")
local own = require("ghost_own")
local ue = require("ghost_unreal")
local dispatcher = require("ghost_dispatcher")
local bar = require("ghost_bar")
local lease = {}

local function set(...)
    local result = {}
    for _, id in ipairs({...}) do result[id] = true end
    return result
end
-- ``first`` are the signals a train enters the layout by, ``next`` the others of its routes,
-- ``inside`` the sections it leaves only when the last car is out. The same in routes.py.
local LAYOUTS = {
    ["85"] = {first = set(8501, 8502, 8503, 8504, 8505, 8506, 8571), next = set(8520, 8521, 8551, 8552, 8553, 8554, 8555),
        inside = set(8501, 8502, 8503, 8504, 8505, 8506, 8520, 8571), towards = 8521},
    -- The game counts an arriving train to its track as soon as the front is there, with the
    -- rest still on the switches, so here the cars between the two signals count as well.
    ["80"] = {first = set(1520, 8009, 8001, 8002, 8003, 8004), next = {}, inside = set(1520, 8009), between = {1520, 8001}},
    -- Trains that only pass these turnbacks get their switches from the same dispatcher, so
    -- he waits only while the driver here wants a route. The signals of the line there open
    -- by themselves and tell nothing: this game knows that its dispatcher has set a route.
    ["81"] = {line = true}, ["82"] = {line = true}, ["83"] = {line = true}, ["84"] = {line = true},
}
-- A route of a turnback on the line crosses the way of trains that only pass. A signal shows
-- Stop while a train is between it and the next one, so for every track the route touches
-- against its direction, or enters from another one, it is the signal BEHIND which the turning
-- train goes and stands, seen from the trains that come: the first one before all of the route.
-- In all games these stay at Stop until it is over. On the track the train starts on in its
-- usual direction it is counted there by the game itself, or by ``cover``.
local GUARDS = {
    ["81"] = {["2in1"] = {1499}, ["1out2"] = {4518}, ["1out2_a"] = {4518}},
    ["82"] = {["1in3"] = {1491}, ["3out1"] = {1491}, ["3out2"] = {4527}},
    ["83"] = {["2in1"] = {1486}, ["1in1"] = {1486}, ["1in0"] = {1487}, ["1in2"] = {1487, 4532},
        ["0out1"] = {1487}, ["2out1"] = {1487, 4532}, ["3out2"] = {4531}},
    -- From the depot straight to the platform: the dispatcher of the game wants 4535 empty too.
    ["84"] = {["2in1"] = {1483}, ["1in1"] = {4535}},
}
-- Where the train stands afterwards without having passed the signal of that track.
local COVERS = {
    ["81"] = {["2in1"] = 1499, ["1out2"] = 4518, ["1out2_a"] = 4518},
    ["82"] = {["3out1"] = 1491, ["3out2"] = 4527},
    ["83"] = {["2in1"] = 1486, ["1in1"] = 1486, ["1in2"] = 4532, ["0out1"] = 1487, ["2out1"] = 1487, ["3out2"] = 4531},
    ["84"] = {["2in1"] = 1483},
}
-- The tracks beside the line, by the signal that leads out of them: a train that stands behind
-- it with all its cars is in nobody's way, whatever switches of the other tracks are near.
local TRACKS = {["82"] = {["2in3"] = 8201, ["1in3"] = 8201}, ["83"] = {["2in3"] = 8340, ["1in0"] = 8370}}
-- Where each route ends. While the train of somebody else is there, the driver waits.
local TARGETS = {
    ["81"] = {["2in1"] = 1499, ["1out2"] = 4518, ["1out2_a"] = 4518, ["2in2"] = 4519, ["1out1"] = 1500},
    ["82"] = {["2in3"] = 8201, ["1in3"] = 8201, ["3out1"] = 1491, ["3out2"] = 4527, ["2in2"] = 4528},
    ["83"] = {["2in3"] = 8340, ["1in0"] = 8370, ["2in1"] = 1486, ["1in1"] = 1486, ["1in2"] = 4532, ["2in2"] = 4532,
        ["0out1"] = 1487, ["2out1"] = 1487, ["1out1"] = 1487, ["3out2"] = 4531},
    ["84"] = {["2in1"] = 1483, ["1in1"] = 1483, ["2in2"] = 4535},
}
-- The sections before them. Whoever is there is coming: the signal does not close in front of him.
local BEFORE = {
    [1499] = {[1498] = true}, [4518] = {[4517] = true}, [1491] = {[1490] = true}, [4527] = {[4526] = true},
    [1486] = {[1485] = true}, [1487] = {[1486] = true}, [4531] = {[4530] = true}, [4532] = {[4531] = true},
    [1483] = {[1482] = true}, [4535] = {[4534] = true},
}
-- What the route is needed for can be unknown for a moment: between the call and the answer,
-- or between the signal that has just closed and the section of the train.
local LINGER_MS, DEAD_MS = 4000, 3000
local STOP, STOP_2 = 5, 6
local WARNING = 4                       -- the next one is at Stop

local LOOK_MS = 100
local ASIDE_CM = 6000
local ON_CM, NEAR_CM, FAR_CM = 2500, 15000, 50000   -- a car from the next switch: on it, coming to it, going away by
local STANDS_CM_S = 30
local HALF_CAR_CM = 1100                -- from the centre of a car to its end, with some reserve
local FRONT_CM = 800                    -- the same without any: with its centre this near the front has passed
local END_CM = 920                      -- from the centre of a car to its end: the signal closes when that passes
local PASSES_CM = 3000                  -- from a signal to the centre of the car that is just passing it
local IDLE_MS, LOCK_MS, YIELD_MS = 60000, 5000, 25000
local COMES_MS, REOPEN_MS = 1000, 6000
local HELD_UP_MS = 30000
local BRAKES_CM, SOON_MS, REOPENS_MS = 30000, 8000, 2000   -- a train this near may not stop in time any more
local GUARDED_MS = 2000                 -- until every game has closed the signals that lead into a route
local LOST_MS = 15000                   -- the room keeps for 10 s what it has lent to who dropped out

local lost_at                           -- since when the room has not been heard
local guest                             -- this game was in the room under another administrator
local owners, mine, until_at, dead_at, asked, stage, next_look
local entries                           -- the signal the route set last begins with, until the train is all behind it
-- The turnbacks on the line: what the driver here waits for, has got, and gives up for a while.
local wants, routes, yields, wanted
local calls                             -- the call that waits, by the flag the game keeps for it
local barred                            -- where the train of somebody else is on the track the driver wants to
local held_up                           -- since when a train that only passes waits for this player
local codes, settled                    -- the names of these routes, and whether the line is closed for them
local warnings                          -- the signals that show a warning only because of this
local cover                             -- the signal the train stands behind without having passed it
local distances                         -- how far the train was from the switches at the last look, and whether it comes nearer
local nearest_yet                       -- how near the train has been since he called: some call 600 m before
local passed                            -- the signals the own train has been behind, until it is before them again
local train                             -- the own one: its cars, whether it moves and since when it stands

function lease.reset()
    lost_at, distances, guest, calls = nil, {}, false, {}
    codes, settled, cover, held_up, barred, warnings, passed = {}, {}, nil, {}, {}, {}, {}
    owners, mine, until_at, dead_at, asked, stage, next_look, entries = nil, nil, {}, {}, {}, {}, 0, {}
    wants, routes, yields, nearest_yet, wanted, train = {}, {}, {}, {}, nil, {cars = {}, moves = false, stands = 0}
end
lease.reset()

-- Whether a route of this game is set there, or its train still on it.
local function active(id) return until_at[id] ~= nil and (stage[id] or "") ~= "" end

-- The connection has dropped out, or the room is just getting another administrator: for a
-- while what it has lent still holds, and nobody gets anything new.
function lease.remembers(modes, now)
    return owners ~= nil and not (type(modes) == "table" and modes.multiplayer == false) and now - (lost_at or now) < LOST_MS
end

function lease.lost() return lost_at ~= nil end

-- Somebody has just dropped out with a train, see VanishDesk.unsure: they may come back with
-- it any moment. What is set already stays, but nothing new.
function lease.holds() return owners ~= nil and (lost_at ~= nil or owners["~"] ~= nil) end

local function has(id) return owners[id] == mine and not lost_at and (not LAYOUTS[id].line or settled[id] == true and not barred[id]) end
local function lent(id) return has(id) and not lease.holds() end    -- also for a new route

-- Not the tracks beside the line: there the dispatcher here would refuse the way out.
function lease.cover() return cover and not cover.off and not cover.track and cover.id or nil end

-- Whether the dispatcher of this layout must wait now. While a route is set he also sets no
-- other one, so that no switch moves under a train or in front of it.
function lease.closed(id)
    local layout = LAYOUTS[id]
    if not layout or not owners then return false end
    if yields[id] or active(id) and (not wants[id] or layout.line and stage[id] == "#" and train.moves) then return true end
    return not lent(id) and (not layout.line or wants[id] == true)
end

local function count(map)
    local found = 0
    if map then pcall(function() map:ForEach(function() found = found + 1 end) end) end
    return found
end

-- Whether a route just being set by another game is a matter for the dispatcher here: a
-- train that only passes must get its switches at once.
function lease.minds(id, item)
    local layout = LAYOUTS[id]
    if not (layout and layout.line and owners) then return true end
    return wants[id] == true or count(ue.get(item.actor, "waiting_list")) > 0
end

-- Whether the route over this signal is now the matter of somebody else.
function lease.foreign(signal)
    for id, layout in pairs(LAYOUTS) do
        if not layout.line and (layout.first[signal] or layout.next[signal]) then return owners ~= nil and owners[id] ~= nil and owners[id] ~= mine end
    end
    return false
end

-- The SDK itself is going to open a route there.
function lease.ask(id, now) asked[id] = now + LINGER_MS end

local function id_of(manager)
    local id = ue.get(manager, "obratID")
    return type(id) == "string" and id or ue.result(id, "ToString")
end

-- The layout the driver is calling about: the phone chooses it in the same way.
local function called(dispatchers, context)
    local phone = dispatcher.calling()
    if not phone then return nil end
    local chosen = ue.get(phone, "Obrat Mng")
    if ue.valid(chosen) then return id_of(chosen) end
    local pose, nearest, found = own.pose(own.loco(context)), nil, nil
    for id, item in pairs(pose and dispatchers or {}) do
        local at = motion.point(ue.result(item.actor, "K2_GetActorLocation"))
        local distance = at and motion.distance_squared(at, pose.point)
        if distance and (not nearest or distance < nearest) then nearest, found = distance, id end
    end
    return found
end

-- The dispatcher here has just set a route for the driver, and not for a train of the computer.
-- He never takes back that the call came by itself, so without this it would wait for ever.
local function granted(item)
    local ready, waiting = ue.get(item.actor, "ready_for_next_train"), count(ue.get(item.actor, "waiting_list"))
    local just = item.was_ready == true and ready == false and waiting >= (item.was_waiting or 0)
        and ue.get(item.actor, "player_waiting") ~= true
    item.was_ready, item.was_waiting = ready, waiting
    if just then pcall(function() item.actor["Automatic?"] = false end) end
    return just
end

-- When a train of the computer comes to a turnback, the game sets its switches, at the latest 20 s
-- afterwards, and forgets every call there. The driver would stand before Stop for ever, so his call is
-- put back. An answer takes the flag of the dispatcher back in the same frame, this does not.
local function keep_call(id, item, answered)
    local waiting, automatic = ue.get(item.actor, "player_waiting") == true, ue.get(item.actor, "Automatic?") == true
    local call = calls[id]
    if call and not (answered or waiting or automatic) and (item.held or ue.get(item.actor, "ready_for_next_train") == true) then
        pcall(function() item.actor[call] = true end)
        ue.call(item.actor, "manual obrat no")
    else
        calls[id] = not answered and (waiting and "player_waiting" or automatic and "Automatic?") or nil
    end
end

local function text_of(value) return type(value) == "string" and value or ue.result(value, "ToString") end

local function code_of(item)
    local code = text_of(ue.get(item.actor, "player_requested_obrat_ID"))
    return type(code) == "string" and (code:match("^%d%a+%d$") or code:match("^%d%a+%d_a$")) or nil
end

local function guards_of(id, code) return code and GUARDS[id] and GUARDS[id][code] or {} end

-- In every game, whoever turns there.
local function guard_line(signals, occupied, now)
    local needed = {}
    for id, layout in pairs(LAYOUTS) do
        if layout.line and owners[id] then
            for _, signal in ipairs(guards_of(id, owners[id .. "="])) do needed[signal] = true end
        end
    end
    for _, signal in ipairs(signals) do
        if not needed[signal.id] then signal.guard = nil
        elseif not signal.guard then
            local state = ue.get(signal.actor, "State")
            if state == STOP or state == STOP_2 or not occupied(BEFORE[signal.id]) then signal.guard = now end
        end
    end
    for id, layout in pairs(LAYOUTS) do
        if layout.line then
            local guards, ready = guards_of(id, codes[id]), true
            for _, number in ipairs(guards) do
                for _, signal in ipairs(signals) do
                    if signal.id == number and not (signal.guard and now - signal.guard >= GUARDED_MS) then ready = false end
                end
            end
            settled[id] = ready and (#guards == 0 or owners[id .. "="] == codes[id])
        end
    end
end

-- The train has left the switches for the track of the line. The game goes on counting it to
-- the turnback until it passes another signal, so the one behind it would show a free track.
local function covered(id, route)
    local track = route.code and TRACKS[id] and TRACKS[id][route.code]
    local number = track or route.code and COVERS[id] and COVERS[id][route.code]
    return number and {id = number, section = route.signal, track = track ~= nil} or nil
end

-- Whether the whole train stands behind the signal of such a track, seen from the signal it came by.
local function parked(id, by, signals)
    local at, from
    for _, signal in ipairs(signals) do
        if signal.id == id or signal.id == by then
            local point = ue.valid(signal.actor) and motion.point(ue.result(signal.actor, "K2_GetActorLocation")) or nil
            if signal.id == id then at = point else from = point end
        end
    end
    if not at or not from or #train.cars == 0 then return nil end
    local x, y = at.x - from.x, at.y - from.y
    local long = math.sqrt(x ^ 2 + y ^ 2)
    if long == 0 then return nil end
    for _, car in ipairs(train.cars) do
        if ((car.x - at.x) * x + (car.y - at.y) * y) / long < HALF_CAR_CM then return false end
    end
    return true
end

local function look_at_train(now)
    local cars, before = {}, train
    for _, car in ipairs(own.cars(now) or {}) do
        local pose = own.pose(car)
        if pose then cars[#cars + 1] = pose.point end
    end
    train = {cars = cars, at = now, moves = false, stands = before.stands, gone = #cars == 0 and (before.gone or now) or nil}
    local old, new = before.cars[1], cars[1]
    if old and new and now > before.at then
        train.moves = (new.x - old.x) ^ 2 + (new.y - old.y) ^ 2 > (STANDS_CM_S * (now - before.at) / 1000) ^ 2
    end
    if train.moves or not old then train.stands = now end
end

-- How far the nearest car is from the nearest switch; nil when it is unknown.
local function to_switch(item)
    if train.gone then return train.at - train.gone > LINGER_MS and math.huge or nil end
    if not item.switches or #item.switches == 0 then
        item.switches = {}
        pcall(function()
            ue.get(item.actor, "switches"):ForEach(function(_, value)
                local at = motion.point(ue.result(value:get(), "K2_GetActorLocation"))
                if at then item.switches[#item.switches + 1] = at end
            end)
        end)
    end
    if #item.switches == 0 then return nil end
    local nearest = math.huge
    for _, car in ipairs(train.cars) do
        for _, at in ipairs(item.switches) do nearest = math.min(nearest, (at.x - car.x) ^ 2 + (at.y - car.y) ^ 2) end
    end
    return math.sqrt(nearest)
end

-- On a switch, or on the way to one: then a route is not taken back.
local function in_the_way(distance)
    return distance ~= nil and (distance < ON_CM or train.moves and distance < NEAR_CM)
end

-- With a route and on the way to it, however far. The room holds it then for a game that freezes, too.
local function comes(id, distance)
    local before = distances[id] or {}
    if before.at ~= train.at then
        local nearer = train.moves and (not distance or not before.distance or distance < before.distance)
        distances[id] = {at = train.at, distance = distance, came = nearer and train.at or before.came}
    end
    return distances[id].came ~= nil and train.at - distances[id].came < COMES_MS
end

-- Whether he has called and gone away since then.
local function went_away(id, distance)
    if not distance then return false end
    if distance == math.huge then return true end
    nearest_yet[id] = math.min(nearest_yet[id] or distance, distance)
    return distance > nearest_yet[id] + FAR_CM
end

local function clear_call(id, item)
    calls[id] = nil
    pcall(function() item.actor.player_waiting, item.actor["Automatic?"] = false, false end)
end

-- The same refusal the game itself uses: the driver is told to wait and it asks again every 3 s.
local function refuse(id, item)
    wants[id], routes[id] = true, nil
    pcall(function() item.actor["Automatic?"] = true end)
    if pcall(function() item.actor.ready_for_next_train = false end) then item.held, item.was_ready = true, false end
    ue.call(item.actor, "manual obrat no")
end

-- Whether a car of the own train is on the switches between two signals.
local function on_switches(ids, signals)
    local ends = {}
    for _, signal in ipairs(signals) do
        for index, id in ipairs(ids) do
            if signal.id == id then ends[index] = ue.valid(signal.actor) and motion.point(ue.result(signal.actor, "K2_GetActorLocation")) or nil end
        end
    end
    local a, b = ends[1], ends[2]
    local long = a and b and (b.x - a.x) ^ 2 + (b.y - a.y) ^ 2 or 0
    if long == 0 then return false end
    for _, point in ipairs(train.cars) do
        local x, y = point.x - a.x, point.y - a.y
        local along = (x * (b.x - a.x) + y * (b.y - a.y)) / long
        local aside = (x * (b.y - a.y) - y * (b.x - a.x)) ^ 2 / long
        if along > 0 and along < 1 and aside < ASIDE_CM ^ 2 then return true end
    end
    return false
end

-- The route of this game. What was open before the room began is the administrator's, but not
-- what the last administrator has left to this one.
local function open(item, own_all)
    return (item.granted or own_all) and type(item.seen) == "number" and item.seen ~= STOP and item.seen ~= STOP_2
end

-- Whether this open signal is one of the routes there. The depot has a second signal 8551 that
-- always shows a free track and belongs to none.
local function on_route(layout, signal, own_all)
    return (layout.first[signal.id] or layout.next[signal.id]) and open(signal, own_all)
        and ue.get(signal.actor, "obratove_navestidlo") ~= false
end

-- Whether a train that only passes stands before a signal closed for this player's route.
local function holds_up(id, signals, occupied, now)
    local found = false
    for _, number in ipairs(owners[id] == mine and guards_of(id, codes[id]) or {}) do
        for _, signal in ipairs(signals) do
            if signal.id == number and signal.guard and occupied(BEFORE[number]) then found = true end
        end
    end
    held_up[id] = found and (held_up[id] or now) or nil
    return found
end

-- Whether the whole own train still stands before this signal. The game counts a train it has made
-- on the track of a turnback behind the signal in front of it. nil when it is unknown.
local function before(id, signals)
    for _, signal in ipairs(signals) do
        if signal.id == id and ue.valid(signal.actor) and #train.cars > 0 then
            local at = motion.point(ue.result(signal.actor, "K2_GetActorLocation"))
            local turned = motion.rotation(ue.result(signal.actor, "K2_GetActorRotation"))
            if not at or not turned then return nil end
            local way = math.rad(turned.yaw - 90)      -- of the trains it is for
            local x, y = math.cos(way), math.sin(way)
            local far = true
            for _, car in ipairs(train.cars) do
                if (car.x - at.x) * x + (car.y - at.y) * y > -FRONT_CM then
                    if (car.x - at.x) ^ 2 + (car.y - at.y) ^ 2 < PASSES_CM ^ 2 then return false, true end
                    far = false
                end
            end
            return far, false
        end
    end
    return nil
end

-- Whether the own train is just passing the signal its route begins with. The game counts it to the
-- section behind only when all of it is there, and until then it may stand there for minutes.
local function enters(id, layout, signals)
    local at, to
    for _, signal in ipairs(entries[id] and layout.towards and signals or {}) do
        if signal.id == entries[id] or signal.id == layout.towards then
            local point = ue.valid(signal.actor) and motion.point(ue.result(signal.actor, "K2_GetActorLocation")) or nil
            if signal.id == entries[id] then at = point else to = point end
        end
    end
    if not at or not to then return false end
    local x, y = to.x - at.x, to.y - at.y
    local long = math.sqrt(x ^ 2 + y ^ 2)
    for _, car in ipairs(long > 0 and train.cars or {}) do
        local dx, dy = car.x - at.x, car.y - at.y
        if dx ^ 2 + dy ^ 2 < PASSES_CM ^ 2 and (dx * x + dy * y) / long > -END_CM then return true end
    end
    return false
end

-- Whether the own train has already gone by this signal, with its last car too. A call may be answered as
-- late as that, and nobody needs such a route.
local function gone_by(id, own_in, signals)
    if not id or not passed[id] or own_in({[id] = true}) then return false end
    local ahead, passes = before(id, signals)
    if ahead then passed[id] = nil end
    return ahead == false and not passes
end

local function line_tick(id, item, own_in, now, signals, occupied)
    local passing = holds_up(id, signals, occupied, now)
    local route, distance = routes[id], to_switch(item)
    if route and route.stood == nil and gone_by(route.signal, own_in, signals) then
        routes[id], until_at[id], stage[id] = nil, nil, nil
    elseif route then
        -- Only the own train: one of the computer in that section has nothing to do with this route.
        local at_signal = own_in({[route.signal] = true})
        local ahead, passes = before(route.signal, signals)
        if route.stood == nil then route.stood = at_signal and ahead == true end
        if route.stood then route.passed = route.passed or ahead == false
        else
            -- The game counts a train behind a signal only when all of it is there, and some
            -- signals have the next one so near that this never happens.
            route.passed = route.passed or at_signal or route.ahead and passes
            route.ahead = route.ahead or ahead
        end
        if route.passed then
            route.seen = route.seen or distance ~= nil and distance < ON_CM
            local track, there = route.code and TRACKS[id] and TRACKS[id][route.code], nil
            if track then there = parked(track, route.signal, signals) end
            local on = there == false or there == nil and in_the_way(distance)
            if on or not route.seen and at_signal then until_at[id], stage[id] = now + LINGER_MS, "#"
            elseif now >= (until_at[id] or 0) then
                routes[id] = nil
                if at_signal then cover = covered(id, route) end
            end
        elseif went_away(id, distance) then
            routes[id] = nil
        else
            until_at[id], stage[id] = now + LINGER_MS, (comes(id, distance) or in_the_way(distance)) and "#" or "!"
            -- Somebody else waits and he does not go. First Stop, and only when he still stands
            -- after a while is the route taken back.
            -- When the room has already lent it to somebody else, as after a long pause of this game, Stop comes at once.
            local lost = owners[id] and owners[id] ~= mine
            if not route.closing and (lost or (owners[id .. "?"] or passing) and now - math.max(route.at, train.stands) >= IDLE_MS) then route.closing = now end
            if route.closing and now - math.max(route.closing, train.stands) >= LOCK_MS then
                yields[id] = now + YIELD_MS
                refuse(id, item)
                until_at[id], stage[id] = nil, nil
            end
        end
    elseif barred[id] then
        -- Meanwhile somebody else may turn, above all the one who stands there.
        until_at[id], stage[id] = nil, nil
    elseif wants[id] and not yields[id] then
        until_at[id], stage[id] = now + LINGER_MS, ""
        -- The dispatcher still has not set the route, so the line does not wait any longer.
        if passing and now - held_up[id] >= HELD_UP_MS then yields[id] = now + YIELD_MS end
    end
end

-- Whether the own train is coming to this signal.
local function runs_to(signal, now)
    local at, nearest = motion.point(ue.result(signal.actor, "K2_GetActorLocation")), math.huge
    for _, car in ipairs(at and train.cars or {}) do nearest = math.min(nearest, (at.x - car.x) ^ 2 + (at.y - car.y) ^ 2) end
    if train.moves and signal.away and nearest < signal.away then signal.nearer = now end
    signal.away = nearest
    return nearest < BRAKES_CM ^ 2 and signal.nearer ~= nil and now - signal.nearer < COMES_MS
end

-- Whether this signal belongs to a route this player has, on the line the one it begins with.
-- One that is held at Stop for a turnback is never opened, whoever turns there.
local function of_route(id, layout, signal)
    if signal.guard or signal.blocked or not has(id) then return false end
    if not layout.line then return layout.first[signal.id] or layout.next[signal.id] or false end
    local route = routes[id]
    return route ~= nil and route.signal == signal.id and not route.passed and not route.closing
end

-- The game closes the signals of the depot and of the turnbacks some time after it has opened
-- them, even right in front of a train. So before the time is up it opens them once more, as the
-- dispatcher does, and its time begins again. Nothing of it stays when the room is over.
local function keep_open(signals, close, now)
    for id, layout in pairs(LAYOUTS) do
        local route, coming = {}, false
        for _, signal in ipairs(signals) do
            local ours = of_route(id, layout, signal)
            if (ours or signal.renewed_for == id) and ue.valid(signal.actor) then
                local state = ue.get(signal.actor, "State")
                local stop = state == STOP or state == STOP_2
                if signal.renewed_for == id then
                    -- The game opens it half a second later. Meanwhile the train has passed it,
                    -- or the route is over.
                    if now - signal.renewed >= REOPENS_MS then signal.renewed, signal.renewed_for, signal.passed = nil, nil, nil
                    elseif stop then signal.passed = true
                    elseif signal.passed or not ours then
                        close(signal, not has(id))
                        signal.passed = true
                    end
                end
                if ours and signal.granted and not stop and not signal.passed and ue.get(signal.actor, "obratove_navestidlo") == true then
                    route[#route + 1] = signal
                    coming = runs_to(signal, now) or coming
                end
            end
        end
        for _, signal in ipairs(coming and route or {}) do
            local time = ue.get(signal.actor, "Obrat_navest_allow_delay")
            if type(time) == "number" and signal.opened_at and now - signal.opened_at >= time * 1000 - math.min(SOON_MS, time * 500)
                and ue.call(signal.actor, "new_state_to_navest", 3, FName("obrat"), false) then
                signal.opened_at, signal.renewed, signal.renewed_for = now, now, id
            end
        end
    end
end

-- The signal the driver here has called for.
local function called_for(item)
    local text = ue.get(item.actor, "Player Request Navest ID")
    local signal = tonumber(type(text) == "string" and text or ue.result(text, "ToString") or "")
    return signal and math.floor(signal)
end

-- The signal in front of a driver who waits, or whose route is just being taken back.
local function stop_for(id, item, within, signals)
    local route = routes[id]
    if route then return route.closing and not route.passed and route.signal or nil end
    if ue.get(item.actor, "player_waiting") ~= true and ue.get(item.actor, "Automatic?") ~= true then return nil end
    local signal = called_for(item)
    return signal and (not within({[signal] = true}) or before(signal, signals) == true) and signal or nil
end

-- Red, and not the yellow light of the other Stop: a driver may pass that one at sight. The game does
-- not open it meanwhile; the frame is only for what it did before, and for the dispatcher here.
local function keep_stop(signals, close)
    for _, signal in ipairs(signals) do
        if signal.blocked then
            bar.put(signal.actor, "turnback", true)
            if ue.get(signal.actor, "State") ~= STOP then close(signal, true) end
        end
    end
end

-- A signal of the line that was closed from here. The game opens again only what it has closed
-- itself, so it has to look whether the track is free: it then opens the signal, or goes on looking.
local function reopen(signal)
    if ue.get(signal.actor, "obratove_navestidlo") ~= true then ue.call(signal.actor, "reloadNavest") end
end

-- One that shows Stop only because another game said so is the same.
function lease.look_later(signal, now)
    if not signal.blocked then signal.reopen_at = now + REOPEN_MS end
end

local function reopen_signals(signals, authority, now)
    for _, signal in ipairs(signals) do
        if signal.reopen_at and now >= signal.reopen_at and ue.valid(signal.actor) then
            local state = ue.get(signal.actor, "State")
            if state ~= STOP and state ~= STOP_2 then signal.reopen_at = nil
            elseif authority and not lease.holds() then
                -- The others see what its game shows. Who has dropped out may come back with the train.
                signal.reopen_at = now + REOPEN_MS
                reopen(signal)
            end
        end
    end
end

-- The game shows the warning before a signal closed by a train, but it knows nothing of one that
-- was closed from here, and a driver would come to that Stop at full speed. As in the game, the
-- signal before has the number one lower. What already asks for a lower speed stays as it is.
local function at_stop(signal)
    local state = ue.get(signal.actor, "State")
    return state == STOP or state == STOP_2
end

local function warn_before(signals, occupied, now)
    local numbered = {}
    for _, signal in ipairs(signals) do numbered[signal.id] = signal end
    for _, signal in ipairs(signals) do
        -- Or by a train the game has made right behind it, which has never come by the signal before.
        local before = (signal.blocked or signal.reopen_at or occupied({[signal.id] = true})) and numbered[signal.id - 1]
        if before and not before.blocked and ue.valid(before.actor) and ue.valid(signal.actor) and at_stop(signal)
            and ue.get(signal.actor, "obratove_navestidlo") ~= true and ue.get(before.actor, "obratove_navestidlo") ~= true then
            local state = ue.get(before.actor, "State")
            if (state == 1 or state == 2) and pcall(function() before.actor.State = WARNING end) then
                before.warns = true
                ue.call(before.actor, "set_state_to_lights")
            end
        end
    end
    for _, signal in ipairs(signals) do
        if signal.warns and ue.valid(signal.actor) then
            local after = numbered[signal.id + 1]
            if ue.get(signal.actor, "State") ~= WARNING then signal.warns = nil
            elseif after and ue.valid(after.actor) and not at_stop(after) then
                signal.warns, signal.settles = nil, now + REOPENS_MS
                reopen(signal)
            end
        end
    end
end

-- The room knows which warnings were set like this, for the next administrator. The game has some
-- signals that show it from the beginning, and those are not touched.
local function remember_warnings(signals, now)
    warnings = {}
    for _, signal in ipairs(signals) do
        if owners["^" .. signal.id] and now >= (signal.settles or 0) and ue.valid(signal.actor)
            and ue.get(signal.actor, "State") == WARNING then signal.warns = true end
        if signal.warns then warnings[#warnings + 1] = signal.id end
    end
end

-- The room is over, for good without ``now``: then no train of the others may be counted any more.
function lease.release(signals, now)
    for _, signal in ipairs(signals) do
        if signal.blocked then
            signal.reopen_at = now or 0
            if ue.valid(signal.actor) then bar.take(signal.actor, "turnback") end
        end
        signal.blocked, signal.guard = nil, nil
        if not now then
            if ue.valid(signal.actor) and (signal.reopen_at or signal.warns and ue.get(signal.actor, "State") == WARNING) then reopen(signal) end
            signal.reopen_at, signal.warns = nil, nil
        end
    end
    if now then reopen_signals(signals, true, now) end
end

local function hold_signals(dispatchers, within, signals, close, now)
    local stops = {}
    for id, layout in pairs(LAYOUTS) do
        local item = layout.line and dispatchers[id]
        local signal = item and ue.valid(item.actor) and stop_for(id, item, within, signals)
        if signal then stops[signal] = true end
    end
    for _, signal in ipairs(signals) do
        local stop = stops[signal.id] or signal.guard and true or nil
        if signal.blocked and not stop then
            signal.reopen_at = now
            if ue.valid(signal.actor) then bar.take(signal.actor, "turnback") end
        end
        signal.blocked = stop
        if signal.blocked then signal.reopen_at = nil end
    end
    keep_stop(signals, close)
end

-- ``within`` tells whether a train of this game is in one of the sections, ``close`` puts a signal back to Stop.
function lease.tick(room, player_id, dispatchers, within, signals, context, authority, close, now, modes, occupied, section, taken, own_in)
    if type(room) == "table" then owners, mine, lost_at = room, player_id, nil
    elseif lease.remembers(modes, now) then lost_at = lost_at or now
    else owners, lost_at = nil, nil end
    if not owners then
        until_at, dead_at, wants, routes, yields, codes, settled, cover, barred = {}, {}, {}, {}, {}, {}, {}, nil, {}
        calls = {}
        entries = {}
        guest = false
        lease.release(signals, now)
        return
    end
    guest = guest or not authority
    local own_all = authority and not guest
    local refused = false
    for id, layout in pairs(LAYOUTS) do
        -- Every frame: the game gives the flag back by itself 20 s after a route.
        local item = dispatchers[id]
        if item and ue.valid(item.actor) then
            if yields[id] and (now >= yields[id] or owners[id] and owners[id] ~= mine) then yields[id] = nil end
            local answered = granted(item)
            if layout.line then keep_call(id, item, answered) end
            if answered and layout.line then
                -- A call that came by itself gets its route before anybody can stop it.
                if not lent(id) then
                    refuse(id, item)
                    refused = true
                else
                    local signal = tonumber(ue.get(item.actor, "last player navest set")) or 0
                    routes[id] = signal > 0 and {signal = math.floor(signal), at = now, code = code_of(item)} or nil
                    until_at[id], stage[id] = now + LINGER_MS, "!"
                end
            end
            wants[id] = wanted == id or now < (asked[id] or 0) or ue.get(item.actor, "player_waiting") == true
                or ue.get(item.actor, "Automatic?") == true
            if lease.closed(id) and ue.get(item.actor, "ready_for_next_train") == true
                and pcall(function() item.actor.ready_for_next_train = false end) then item.held, item.was_ready = true, false end
        end
    end
    if refused then hold_signals(dispatchers, within, signals, close, now) else keep_stop(signals, close) end
    if now < next_look then return end
    next_look = now + LOOK_MS
    look_at_train(now)
    if section() then passed[section()] = true end
    wanted = called(dispatchers, context)
    for id, layout in pairs(LAYOUTS) do
        local item = layout.line and dispatchers[id]
        local asks = item and ue.valid(item.actor) and (ue.get(item.actor, "player_waiting") == true or ue.get(item.actor, "Automatic?") == true)
        codes[id] = routes[id] and routes[id].code or asks and code_of(item) or nil
        local target = not routes[id] and codes[id] and TARGETS[id] and TARGETS[id][codes[id]]
        barred[id] = target and taken({[target] = true}) or nil
        if routes[id] then
            routes[id].shows = false
            for _, signal in ipairs(signals) do
                if signal.id == routes[id].signal and open(signal) then routes[id].shows = true end
            end
        end
    end
    guard_line(signals, occupied, now)
    if cover then
        local at = section()
        local there = nil
        if cover.track then there = parked(cover.id, cover.section, signals) end
        if there == false or there == nil and at and at ~= cover.section or train.gone and now - train.gone > LINGER_MS then cover = nil end
        -- While the line is closed for its next route anyway, it is not in its own way there: the
        -- dispatcher wants that track empty. When it does not go after all, it is counted again.
        if cover then
            cover.off = false
            for id, code in pairs(codes) do
                for _, number in ipairs(has(id) and guards_of(id, code) or {}) do
                    if number <= cover.id and cover.id - number < 1000 then cover.off = true end
                end
            end
        end
    end
    for id, layout in pairs(LAYOUTS) do
        local item = dispatchers[id]
        local known = item and ue.valid(item.actor)
        -- He has called and gone away.
        if not wants[id] and not routes[id] then nearest_yet[id] = nil
        elseif known and layout.line and wants[id] and not routes[id] and gone_by(called_for(item), own_in, signals) then
            clear_call(id, item)
            wants[id], codes[id], until_at[id], stage[id] = wanted == id, nil, nil, nil
        elseif known and wants[id] and not wanted and went_away(id, to_switch(item)) then clear_call(id, item) end
        if known and layout.line then
            line_tick(id, item, own_in, now, signals, occupied)
        elseif known then
            local lost = owners[id] and owners[id] ~= mine
            local entry, rest = false, {}
            for _, signal in ipairs(signals) do
                if on_route(layout, signal, own_all and not lost) then
                    if layout.first[signal.id] then entry, entries[id] = true, signal.id
                    else rest[#rest + 1] = signal end
                end
            end
            local there = within(layout.inside)
            if there or lost then entries[id] = nil end
            local inside = there or layout.between ~= nil and on_switches(layout.between, signals)
                or not entry and active(id) and enters(id, layout, signals)
                or active(id) and now < until_at[id] and (comes(id, to_switch(item)) or in_the_way(to_switch(item)))
            local waits = wants[id] or wanted == id or count(ue.get(item.actor, "waiting_list")) > 0
            if inside or entry or #rest > 0 or waits then until_at[id] = now + LINGER_MS end
            if inside or entry or #rest > 0 then stage[id] = inside and "#" or "!"
            elseif waits or now >= (until_at[id] or 0) then stage[id] = "" end
            -- The time to enter has run out, or the room has lent the layout to somebody
            -- else while this player was away: nobody will use what is left of the route.
            if #rest > 0 and not inside and not entry and not (now < (asked[id] or 0)) or lost and entry and not inside then
                dead_at[id] = dead_at[id] or now
                if lost or now - dead_at[id] >= DEAD_MS then
                    for _, signal in ipairs(signals) do
                        if on_route(layout, signal, own_all and not lost) and (layout.next[signal.id] or lost) then close(signal, lost) end
                    end
                end
            else
                dead_at[id] = nil
            end
        end
        if until_at[id] and now >= until_at[id] then until_at[id], stage[id] = nil, nil end
    end
    keep_open(signals, close, now)
    hold_signals(dispatchers, within, signals, close, now)
    reopen_signals(signals, authority, now)
    if authority then warn_before(signals, occupied, now) end
    remember_warnings(signals, now)
end

function lease.export(now)
    if not owners then return "" end
    local parts = {}
    for id, ends in pairs(until_at) do if now < ends then parts[#parts + 1] = '"' .. id .. (stage[id] or "") .. (codes[id] or "") .. '"' end end
    -- Which signal the route has opened: when this player is gone, the room closes it.
    for id, route in pairs(routes) do if route.shows then parts[#parts + 1] = '"' .. id .. "@" .. route.signal .. '"' end end
    if cover and not cover.off then parts[#parts + 1] = '"=' .. cover.id .. '"' end
    for _, id in ipairs(warnings) do parts[#parts + 1] = '"^' .. id .. '"' end
    table.sort(parts)
    return ',"claims":[' .. table.concat(parts, ",") .. "]"
end

return lease
