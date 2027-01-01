-- What the driver sees of a hold: red in the signal and 0 on his ARS. In every game, for the State of
-- a signal comes from the one that decides, see ghost_dispatch_hold.lua, but the lamps and the cab
-- belong to this one.
-- The red is the same for a signal closed for a turnback, see ghost_lease.lua. Its ARS is left alone:
-- measured on the way to 1499, the game tells who comes there of the Stop ahead (60, and 0 blinks)
-- exactly as before a signal with a red of its own.
-- The permissive signals of the line have no red to be seen and the game never shows Stop on them, so
-- with the State of Stop they only go dark. And the game changes the ARS of a train only when the train
-- passes a signal, so who stands at one in a station would still be told 60.
local moving = require("ghost_map_trains")
local own = require("ghost_own")
local scheme = require("ghost_dispatch_scheme")
local hold = require("ghost_dispatch_hold")
local ars = require("ghost_ars")
local ue = require("ghost_unreal")
local stop = {}

local LOOK_MS, STOP = 250, 5
local REACH_M, PAST_M, HALF_CAR_M, LANE = 60, -8, 8, 0.2   -- as in scheme.ahead and ghost_dispatch_watch.lua
local STANDS_KMH = 1
local DARK_MS = 1000                -- the lamps of the game do not change at once
local OPENS_MS = 10000              -- so long the signal may take to open after it was let go, longer only for who stands before it
local lamps, cab, next_look, refused, broken

function stop.reset() lamps, cab, next_look, refused = {}, nil, 0, nil end
stop.reset()

local function number(value) return type(value) == "number" and value == value and value or nil end

-- ---- the lamp ----

-- Whether its own red is seen. Measured in the game on 1495 and 4522: a permissive signal (Type 0) at
-- Stop has its red lamp on at full intensity, but hidden, and there is no glass before it either. So it
-- is not uncovered: it would shine out of a bare case. All other types have it visible.
local function red(actor, full)
    local lamp = ue.get(actor, "cervena")
    return ue.valid(lamp) and ue.result(lamp, "IsVisible") ~= false and (number(ue.get(lamp, "Intensity")) or 0) >= full * 0.05
end

local function paint(lamp, tone)
    ue.call(lamp, "SetLightColor", {R = tone[1] / 255, G = tone[2] / 255, B = tone[3] / 255, A = 1}, true)
end

local function tone_of(lamp)
    local value = ue.valid(lamp) and ue.get(lamp, "LightColor")
    local r, g, b = value and number(ue.get(value, "R")), value and number(ue.get(value, "G")), value and number(ue.get(value, "B"))
    return r and g and b and {r, g, b} or nil
end

-- The yellow lamp shines red as long as the signal is held.
local function lend(item, actor)
    local lamp, full = ue.get(actor, "zluta"), number(ue.get(actor, "default_intensity_on"))
    if not ue.valid(lamp) or not full or full <= 0 or red(actor, full) then
        item.fine = true
        return
    end
    local tone = tone_of(lamp)
    if not tone then item.fine = true return end
    item.lamp, item.tone, item.full = lamp, tone, full
    item.before, item.shown = number(ue.get(lamp, "Intensity")) or 0, ue.result(lamp, "IsVisible")
    paint(lamp, tone_of(ue.get(actor, "cervena")) or {255, 0, 0})
    if item.shown == false then ue.call(lamp, "SetVisibility", true, false) end
    print("[BisGhost] signal " .. tostring(ue.get(actor, "ID")) .. " shows no red, its yellow one shines red")
end

local function give_back(item)
    if ue.valid(item.lamp) then
        paint(item.lamp, item.tone)
        ue.call(item.lamp, "SetIntensity", item.before)
        if item.shown == false then ue.call(item.lamp, "SetVisibility", false, false) end
        if ue.valid(item.actor) then ue.call(item.actor, "set_state_to_lights") end
    end
    item.lamp = nil
end

-- By the signals themselves and not by their numbers: so one that is held and closed for a turnback at
-- once is lent only once, or the second loan would take the red for its own colour.
local function light(want, now)
    for key, actor in pairs(want) do lamps[key] = lamps[key] or {actor = actor} end
    for key, item in pairs(lamps) do
        local actor = item.actor
        if ue.valid(actor) and ue.get(actor, "State") == STOP then
            item.since = item.since or now
            if not item.lamp and not item.fine and want[key] and now - item.since >= DARK_MS then lend(item, actor) end
            if item.lamp and ue.valid(item.lamp) and (number(ue.get(item.lamp, "Intensity")) or 0) < item.full * 0.9 then
                ue.call(item.lamp, "SetIntensity", item.full)
            end
        else
            if item.lamp then give_back(item) end
            item.since, item.fine = nil, nil
            if not want[key] then lamps[key] = nil end
        end
    end
end

-- ---- the ARS ----

-- Where the train is and which way the driver looks: from the other cars to his cab.
local function driven(context, now)
    local pawn = ue.get(context, "Pawn")
    if not ue.valid(pawn) or not number(ue.get(pawn, "speedLIMIT")) then return nil end
    own.loco(context)
    local low, high, sum, lanes, head = math.huge, -math.huge, 0, 0, nil
    local key, count = ue.key(pawn), 0
    for _, car in ipairs(own.cars(now)) do
        local pose = own.pose(car)
        local s, lane
        if pose then s, lane = scheme.locate(moving.place(pose.point)) end
        if s then
            low, high, sum, lanes, count = math.min(low, s), math.max(high, s), sum + s, lanes + lane, count + 1
            if ue.key(car) == key then head = s end
        end
    end
    if not head or count < 2 then return nil end
    local others = (sum - head) / (count - 1)
    return {pawn = pawn, key = key, low = low - HALF_CAR_M, high = high + HALF_CAR_M, lane = lanes / count,
        way = head > others and scheme.TO_DEJVICKA or scheme.TO_SKALKA, speed = (number(ue.get(pawn, "Speed")) or 0) * 0.036}
end

local function limit(train, value)
    ue.call(train, "speedLimitChange", value)
    if ue.get(train, "speedLIMIT") ~= value then pcall(function() train.speedLIMIT = value end) end
    ue.call(train, "ARS_lights")
end

local function blinking(train)
    local line = ue.get(train, "ARS_blinking")
    return ue.valid(line) and ue.result(line, "IsPlaying") == true and number(ue.get(train, "last_blink_speed")) or nil
end

local function free()
    local item = cab
    cab = nil
    if not item or not ue.valid(item.pawn) then return end
    if ue.get(item.pawn, "speedLIMIT") == 0 then
        limit(item.pawn, item.limit)
        if item.blink then ue.call(item.pawn, "Predvest Start Speed Blinking", math.floor(item.blink)) end
        print(string.format("[BisGhost] ARS: signal %d is let go, %g again", item.signal, item.limit))
    else
        ars.instead(item.pawn, 0, item.limit)
    end
end

-- The signal he stands at, seen from the cab he sits in.
local function before_it(context, now)
    local train = driven(context, now)
    if not train or math.abs(train.speed) >= STANDS_KMH then return nil end
    local signal = scheme.ahead(train, REACH_M)
    return signal and signal[1], train
end

local function code(context, want, now)
    if cab then
        local actor, pawn = hold.find(cab.signal), ue.get(context, "Pawn")
        cab.let = not want[cab.signal] and (cab.let or now) or nil
        cab.open = actor and ue.get(actor, "State") ~= STOP and (cab.open or now) or nil
        -- A cab he has left must not brake him when he drives from the other one.
        if not actor or not ue.valid(cab.pawn) or not ue.valid(pawn) or ue.key(pawn) ~= cab.key
            or cab.open and (cab.let or now - cab.open >= DARK_MS) then return free() end
        local waited = cab.let and now - cab.let or 0
        if waited >= OPENS_MS and (waited >= hold.AT_MOST_S * 1000 or before_it(context, now) ~= cab.signal) then return free() end
        -- 0 is new for a train that stands: should the game take a tremble for speed, it is not worth it.
        if ue.get(cab.pawn, "ARSwarning") == true and not cab.warned and math.abs(number(ue.get(cab.pawn, "Speed")) or 0) * 0.036 < STANDS_KMH then
            refused = cab.signal
            print("[BisGhost] ARS: the game warns a standing train at 0")
            return free()
        end
        return
    end
    if refused and not want[refused] then refused = nil end
    if not next(want) then return end
    -- Who moves already sees the signal; the code comes once he stands, or it would brake him at once.
    local id, train = before_it(context, now)
    if not id or not want[id] or refused == id then return end
    local actor, before = hold.find(id), ue.get(train.pawn, "speedLIMIT")
    -- Without the limits (ghost_ars.lua) and in the depot there is nothing to show.
    if not actor or ue.get(actor, "State") ~= STOP or before <= 0 or before > 200 then return end
    cab = {pawn = train.pawn, key = train.key, signal = id, limit = before, blink = blinking(train.pawn), warned = ue.get(train.pawn, "ARSwarning") == true}
    if cab.blink then ue.call(train.pawn, "stop ARS blink") end
    limit(train.pawn, 0)
    print(string.format("[BisGhost] ARS: signal %d holds this train, 0 instead of %g", id, before))
end

-- ``wanted``: the numbers as in the room, or nil for none. After hold.tick. ``closed`` gives the signals
-- closed for a turnback, as actors.
function stop.tick(context, wanted, now, closed)
    if now < next_look then return end
    next_look = now + LOOK_MS
    closed = closed and closed() or {}
    if not wanted and not cab and not next(lamps) and #closed == 0 then return end
    local want, red_ones = {}, {}
    for _, id in ipairs(type(wanted) == "table" and wanted or {}) do
        id = tonumber(id)
        if id then want[id] = true end
    end
    -- What goes wrong here must not take the hall with it in every frame.
    local fine, problem = pcall(function()
        for id in pairs(want) do
            local actor = hold.find(id)
            if actor then red_ones[ue.key(actor)] = actor end
        end
        for _, actor in ipairs(closed) do red_ones[ue.key(actor)] = actor end
        light(red_ones, now)
        code(context, want, now)
    end)
    if not fine and not broken then
        broken = true
        print("[BisGhost] held signal: " .. tostring(problem))
    end
end

-- Whether a player already rides to this signal: then it must not fall to Stop right before him.
-- The desk only holds who stands, but it hears of him a moment later, and this game of the desk too.
function stop.comes(id, trains)
    local signal
    for _, item in ipairs(scheme.signals) do if item[1] == id then signal = item end end
    for _, train in ipairs(signal and trains or {}) do
        local speed = train.kind ~= "game" and moving.about(train).speed
        if speed and speed >= STANDS_KMH then
            for _, car in ipairs(train.cars) do
                local s, lane = scheme.locate(car.x, car.y)
                local far = s and (signal[2] - s) * signal[4] - HALF_CAR_M
                if far and math.abs(lane - signal[3]) < LANE and far > PAST_M and far < REACH_M then return true end
            end
        end
    end
    return false
end

function stop.release()
    for _, item in pairs(lamps) do if item.lamp then give_back(item) end end
    free()
    stop.reset()
end

return stop
