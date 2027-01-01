-- The desk of the dispatcher: what is chosen on the screens, which stations he has taken over by
-- hand, which trains he holds, who calls him and what goes wrong. While nobody sits here the game
-- sets the routes itself as always, that is the automatic mode; so an empty desk changes nothing.
-- Nothing here touches the game: ``desk.orders`` are to be carried out by ghost_dispatch.lua.
local scheme = require("ghost_dispatch_scheme")
local watch = require("ghost_dispatch_watch")
local desk = {}

desk.AUTO, desk.HAND = "auto", "hand"
local LOST_S = 5         -- so long a held train may be out of sight
desk.able = true        -- false: the desk only shows, it cannot hold a train
desk.routing = false    -- whether stations can be taken over and routes set; the game does not obey that yet
-- The routes of the game by its own names: "2in3" leads from track 2 to track 3. ``from`` is the
-- signal they begin at, ``to`` the one behind which the train then stands, see ghost_lease.lua.
-- Tracks: 1 towards Dejvicka, 2 towards Skalka, 3 and 0 the ones beside them.
desk.ROUTES = {
    ["81"] = {{code = "2in2", from = 4519, to = 4518}, {code = "1out1", from = 1500, to = 1501}, {code = "2in1", from = 4519, to = 1499}, {code = "1out2", from = 1500, to = 4518}},
    ["82"] = {{code = "2in2", from = 4528, to = 4527}, {code = "2in3", from = 4528, to = 8201}, {code = "1in3", from = 8250, to = 8201}, {code = "3out1", from = 8201, to = 1491}, {code = "3out2", from = 8201, to = 4527}},
    ["83"] = {{code = "2in2", from = 4532, to = 4531}, {code = "1out1", from = 1487, to = 1488}, {code = "2in3", from = 4532, to = 8340}, {code = "1in0", from = 8380, to = 8370}, {code = "3out2", from = 8340, to = 4531},
        {code = "0out1", from = 8370, to = 1487}, {code = "2in1", from = 4532, to = 1486}, {code = "2out1", from = 8320, to = 1487}},
    ["84"] = {{code = "2in2", from = 4535, to = 4550}, {code = "2in1", from = 4535, to = 1483}, {code = "1in1", from = 1482, to = 1483}},
}
desk.HOLD_S = 600        -- of the clock of the game
local WAITS_S, OVERSTAYS_S = 60, 90      -- before a signal at Stop, and in a station
local KEEP_ALARMS, KEEP_S = 40, 900
local CONFIRM_S = 30                      -- a route that has not come until then has failed
local LAYOUT_OF = {}
-- Dejvicka stays with the dispatcher of the game.
for _, station in ipairs(scheme.stations) do if desk.ROUTES[station.layout] then LAYOUT_OF[station.code] = station.layout end end

function desk.reset()
    desk.seat, desk.other, desk.modes, desk.held, desk.calls, desk.alarms = nil, nil, {}, {}, {}, {}
    desk.station, desk.train, desk.screen = "SK", nil, "station"
    desk.orders, desk.routes, desk.open, desk.heard = {}, {}, {}, 0
    desk.talk, desk.sure = nil, nil
end
desk.reset()

-- The signals where the routes of the turnbacks begin or end: closed by us, the game never opens them again.
local ROUTED = {}
desk.ROUTED = ROUTED
for _, routes in pairs(desk.ROUTES) do for _, route in ipairs(routes) do ROUTED[route.from], ROUTED[route.to] = true, true end end

local function order(kind, more)
    more.kind = kind
    desk.orders[#desk.orders + 1] = more
end

-- What is to be done now; every order is given once.
function desk.take_orders()
    local list = desk.orders
    desk.orders = {}
    return list
end

function desk.layout(code) return LAYOUT_OF[code] end
function desk.mode(code) return LAYOUT_OF[code] and (desk.modes[code] or desk.AUTO) or nil end

function desk.alarm(level, where, text, now, key)
    local old = key and desk.open[key]
    if old then return old end
    local item = {level = level, where = where, text = text, at = now, key = key, seen = false}
    table.insert(desk.alarms, 1, item)
    if #desk.alarms > KEEP_ALARMS then table.remove(desk.alarms) end
    if key then desk.open[key] = item end
    return item
end

-- What the alarm was about is over; it stays in the list as a record.
local function over(key, now)
    local item = desk.open[key]
    if item then item.over, desk.open[key] = now, nil end
end

-- ``who`` is the player; only one sits here, the room decides who (dispatch_room.py).
function desk.sit(who, now)
    if desk.seat and desk.seat ~= who or desk.other then return false end
    desk.seat = who
    return true
end

-- What the room says about the desk: somebody else who sits there, by name, and the stations he
-- has by hand. True when he sits where this player thought to sit.
function desk.room(state, me)
    local other = type(state) == "table" and type(state.by) == "string" and state.by ~= me and state or nil
    if not other then
        if desk.other then desk.other, desk.modes = nil, {} end
        return false
    end
    if desk.seat then return true end
    desk.other, desk.modes = type(other.name) == "string" and other.name ~= "" and other.name or "?", {}
    for _, code in ipairs(type(other.modes) == "table" and other.modes or {}) do
        if LAYOUT_OF[code] then desk.modes[code] = desk.HAND end
    end
    return false
end

-- For the room, as long as he sits here.
function desk.export()
    if not desk.seat then return "" end
    local modes, routes, holds = {}, {}, {}
    for code in pairs(desk.modes) do modes[#modes + 1] = '"' .. code .. '"' end
    for code, route in pairs(desk.routes) do routes[#routes + 1] = string.format('"%s":"%s"', code, route.code) end
    for signal in pairs(desk.held) do holds[#holds + 1] = string.format('"%d"', signal) end
    -- Always in the same order, so that only a real change is sent.
    for _, list in ipairs({modes, routes, holds}) do table.sort(list) end
    return string.format(',"dispatch":{"modes":[%s],"routes":{%s},"holds":[%s]}', table.concat(modes, ","), table.concat(routes, ","), table.concat(holds, ","))
end

-- Everything goes back to the automatic mode, no train stays held by nobody.
function desk.leave(now)
    for code in pairs(desk.modes) do order("mode", {station = code, layout = LAYOUT_OF[code], mode = desk.AUTO}) end
    for signal, held in pairs(desk.held) do order("release", {signal = signal, train = held.train}) end
    desk.seat, desk.modes, desk.held, desk.routes, desk.talk, desk.sure = nil, {}, {}, {}, nil, nil
end

function desk.take_over(code, now)
    if not desk.routing or not desk.seat or not LAYOUT_OF[code] or desk.modes[code] then return false end
    desk.modes[code] = desk.HAND
    order("mode", {station = code, layout = LAYOUT_OF[code], mode = desk.HAND})
    desk.alarm(1, code, "manual", now)
    return true
end

function desk.give_back(code, now)
    if not desk.modes[code] then return false end
    desk.modes[code], desk.routes[code] = nil, nil
    order("mode", {station = code, layout = LAYOUT_OF[code], mode = desk.AUTO})
    desk.alarm(1, code, "automatic", now)
    return true
end

-- Whether another train is where this route leads to. Whoever waits for the route stands before its
-- first signal and does not count.
local TRAIN_M = 110
function desk.busy(route, trains)
    local a, b
    for _, signal in ipairs(scheme.signals) do
        if signal[1] == route.from then a = signal elseif signal[1] == route.to then b = signal end
    end
    if not a or not b then return false end
    local way = b[2] > a[2] and 1 or -1
    -- Behind a signal of the other way there has to be room for the whole train.
    local stop = b[4] ~= way and b[2] + way * TRAIN_M or b[2]
    local low, high = math.min(a[2], stop), math.max(a[2], stop)
    for _, train in ipairs(trains) do
        local waits = train.low < a[2] + 8 and train.high > a[2] - 8 or (a[2] - train.s) * way > 0
        if not waits and train.high > low and train.low < high and math.abs(train.lane - b[3]) < 0.4 then return true end
    end
    return false
end

-- The routes of a station that can be asked for now: only by hand, and one at a time.
function desk.choices(code)
    if not desk.seat or desk.modes[code] ~= desk.HAND or desk.routes[code] then return {} end
    return desk.ROUTES[LAYOUT_OF[code]] or {}
end

function desk.set_route(code, name, now)
    for _, route in ipairs(desk.choices(code)) do
        if route.code == name and not desk.busy(route, watch.trains()) then
            desk.routes[code] = {code = name, from = route.from, to = route.to, at = now, state = "asked"}
            order("route", {station = code, layout = LAYOUT_OF[code], code = name, from = route.from, to = route.to})
            return true
        end
    end
    return false
end

-- The dispatcher of the game has really set it. The signal alone says nothing: it may have been
-- open before for a train that only passes.
function desk.confirm(code, name)
    local route = desk.routes[code]
    if route and route.code == name and route.state == "asked" then route.state = "open" end
end

function desk.cancel_route(code, now)
    local route = desk.routes[code]
    -- Under a train, or right before it, a route is never taken back.
    if not route or route.state == "used" then return false end
    desk.routes[code] = nil
    order("cancel", {station = code, layout = LAYOUT_OF[code], code = route.code, from = route.from})
    return true
end

-- A train is held by the signal in front of it, and only while it stands in a station: a signal must
-- not fall to Stop right before a train that runs. One far away moves by jumps in the game and seems
-- to stand between two of them, so it has to stand for a while.
-- A train of the computer looks at the signal once, a good quarter of a minute after it stopped, and
-- from then on nothing stops it. ``train.waits`` is what the game itself says about it: true until
-- then, false after it, nil for a train that somebody drives.
local HOLD_AFTER_S = 8
function desk.can_hold(train)
    if not desk.able or not desk.seat or not train or not train.stands_since or not train.stop
        or train.waits == false or train.waits == nil and watch.stands(train) < HOLD_AFTER_S then return nil end
    -- The two ends of the line belong to the dispatcher of the game.
    local _, station = watch.stands(train)
    if station and (station.code == "DE" or station.code == "SK") then return nil end
    local signal = scheme.ahead(train, 60)
    return signal and signal[1] < 8000 and not ROUTED[signal[1]] and signal[1] or nil
end

-- The signal that holds this train.
function desk.holds(train)
    for signal, held in pairs(desk.held) do if held.train == train.id then return signal end end
end

-- ``offered``: the signal of the button he has clicked, ``from``: where the train was when it was
-- painted. A train that only moved a bit is still held; to one that has set off the signal must not
-- fall any more, and he is told so instead of nothing. The same when the computer has decided.
local STARTED_M = 3
function desk.hold(train, now, offered, from)
    if train and train.waits ~= nil and desk.fresh then train.waits = desk.fresh(train) end
    local signal = desk.can_hold(train)
    if not signal and offered and desk.able and desk.seat and train and train.s and not desk.held[offered] and not ROUTED[offered] then
        local ahead = scheme.ahead(train, 60)
        signal = train.waits ~= false and ahead and ahead[1] == offered and from and math.abs(train.s - from) < STARTED_M and offered or nil
        if not signal then
            desk.alarm(2, nil, "escaped", now).train = train.id
            return true
        end
    end
    if not signal or desk.held[signal] then return false end
    desk.held[signal] = {train = train.id, at = now}
    order("hold", {signal = signal, train = train.id})
    return true
end

function desk.release(signal, now)
    local held = desk.held[signal]
    if not held then return false end
    desk.held[signal] = nil
    order("release", {signal = signal, train = held.train})
    return true
end

-- What the drivers say by the radio, each once. ``messages`` are those of Prague, see ghost_radio.lua.
function desk.hear(messages, trains, now)
    for _, message in ipairs(type(messages) == "table" and messages or {}) do
        if type(message.id) == "number" and message.id > desk.heard and type(message.name) == "string" and type(message.text) == "string" then
            desk.heard = message.id
            if message.own ~= true and message.dispatcher ~= true then
                local hour, minute = tostring(message.time or ""):match("^(%d+):(%d%d)$")
                local train
                for _, item in ipairs(trains) do if item.kind == "player" and item.name == message.name then train = item.id end end
                desk.call(message.name, message.text, hour and hour * 3600 + minute * 60 or now, train)
            end
        end
    end
end

function desk.call(from, text, now, train)
    table.insert(desk.calls, 1, {from = from, text = text, at = now, train = train})
    if #desk.calls > 12 then table.remove(desk.calls) end
end

-- He takes a call, or calls a player himself; then he picks what to say.
function desk.answer(index)
    local call = desk.calls[index]
    if not call then return nil end
    desk.talk = call
    if call.train then desk.train = call.train end
    return call
end
function desk.speak(train)
    if not desk.seat or not train or train.kind ~= "player" then return false end
    desk.talk = {from = train.name or "", train = train.id}
    return true
end
-- What he says goes to the whole room by the radio, also when the desk gives no orders to the game.
-- ``what``: the mark of a prepared message and to whom, or nil when he changed his mind.
function desk.reply(what)
    if not desk.seat or not desk.talk then return false end
    if what then order("say", what) end
    for index, call in ipairs(desk.calls) do if call == desk.talk and what then table.remove(desk.calls, index) break end end
    desk.talk = nil
    return true
end
-- What cannot be taken back needs a second click soon after the first one.
local SURE_S = 8
function desk.asked(key, now) return desk.sure and desk.sure.key == key and now - desk.sure.at >= 0 and now - desk.sure.at <= SURE_S or false end
function desk.make_sure(key, now)
    if desk.asked(key, now) then desk.sure = nil return true end
    desk.sure = {key = key, at = now}
    return false
end

local function is_stop(state) return state == 5 or state == 6 end

-- ``signals``: number -> state of the lamp in the game. ``sections``: where the game counts trains.
function desk.tick(trains, signals, now)
    -- Nobody is held any more by a signal he is not standing at, and nobody for ever.
    for signal, held in pairs(desk.held) do
        local here, there, decided
        for _, train in ipairs(trains) do
            there = there or train.id == held.train and not train.gone
            decided = decided or train.id == held.train and train.waits == false
            local ahead = train.id == held.train and not train.gone and scheme.ahead(train, 90)
            here = here or ahead and ahead[1] == signal
        end
        held.lost = not here and (held.lost or now) or nil
        -- Twice, for a train that is held keeps on waiting: the click came in the very last moment.
        held.gone = decided and (held.gone or 0) + 1 or 0
        if held.lost and now - held.lost > LOST_S or held.gone >= 2 or now - held.at > desk.HOLD_S then
            -- The computer looks at the signal only some seconds before it starts: he was quicker.
            if (held.lost or held.gone >= 2) and there then desk.alarm(2, nil, "escaped", now).train = held.train end
            desk.release(signal, now)
        end
    end
    local waits = {}
    for _, train in ipairs(trains) do
        local stands, station = watch.stands(train)
        local signal, far = scheme.ahead(train, 40)
        local key = "stop:" .. train.id
        -- The rule: a driver who stands before Stop without a known reason calls within a minute.
        if signal and train.s > -420 and stands >= WAITS_S and is_stop(signals[signal[1]]) and not desk.held[signal[1]] then
            waits[key] = true
            if not desk.open[key] then
                desk.alarm(3, station and station.code or nil, "waits", now, key)
                desk.open[key].train, desk.open[key].signal = train.id, signal[1]
            end
        end
        key = "long:" .. train.id
        if station and stands >= OVERSTAYS_S and not (station.code == "DE" or station.code == "SK") and not desk.held[signal and signal[1] or 0] then
            waits[key] = true
            if not desk.open[key] then desk.alarm(4, station.code, "stays", now, key).train = train.id end
        end
        if (train.delay or 0) >= 180 then
            key = "late:" .. train.id
            waits[key] = true
            if not desk.open[key] then desk.alarm(2, nil, "late", now, key).train = train.id end
        end
    end
    for key in pairs(desk.open) do if not waits[key] and key:find("^%l+:") then over(key, now) end end
    for code, route in pairs(desk.routes) do
        local inside = false
        for _, train in ipairs(trains) do
            for _, signal in ipairs(scheme.signals) do
                if signal[1] == route.from and train.low < signal[2] and train.high > signal[2] and math.abs(train.lane - signal[3]) < 0.4 then inside = true end
            end
        end
        if inside and route.state ~= "asked" then route.state, route.used = "used", now
        elseif route.state == "used" and now - route.used > 5 then desk.routes[code] = nil
        elseif route.state == "asked" and now - route.at > CONFIRM_S then
            desk.routes[code] = nil
            order("cancel", {station = code, layout = LAYOUT_OF[code], code = route.code, from = route.from})
            desk.alarm(5, code, "refused", now)
        end
    end
    for index = #desk.alarms, 1, -1 do
        local item = desk.alarms[index]
        if (item.over or not item.key) and now - (item.over or item.at) > KEEP_S then table.remove(desk.alarms, index) end
    end
end

return desk
