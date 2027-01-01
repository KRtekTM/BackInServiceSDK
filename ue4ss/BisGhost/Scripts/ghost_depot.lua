local motion = require("ghost_motion")
local ue = require("ghost_unreal")
local own = require("ghost_own")
local ride = require("ghost_ride")
local voice = require("ghost_radio_voice")
local widget = require("ghost_widget")
local lang = require("ghost_lang")
local lease = require("ghost_lease")
local depot = {}

-- The way out of the depot is allowed only for a while. When the driver does not make it
-- past the last signal, the game closes it and leaves the train there: there is no radio
-- zone to ask from, and the signal back into the depot stays at Stop. So the dispatcher
-- calls the driver, and the way back to the track the train came from is opened.
-- Only that driver and who stands in the same cab hear and read the message.
local LEVEL = "Metromap_03_23"
local STEP_MS, CARS_MS = 250, 2000
local EXIT = {id = 8521, x = -333295, y = 868302}   -- the last one on the way out, allowed for 300 s
local INNER = {id = 8520, x = -327336, y = 870609}  -- the one before it; the depot lies towards +x
local LINE = {id = 8571, x = -346087, y = 865015}   -- the one for the trains coming from the line
local ALLOWED_MS = 285000       -- closed sooner: a train has passed, or somebody else closed it
local MANAGER = "85"            -- the track layout of the depot
-- In the hall the tracks are straight and parallel. ``at`` is a place on the track, the
-- signals out of it and into it stand on both its sides.
local ALONG = {x = 0.9603, y = 0.2790}
local TRACKS = {
    {at = {x = -303999, y = 874037}, out = {id = 8501, x = -307854, y = 872616}, into = {id = 8551, x = -307791, y = 873224}},
    {at = {x = -304124, y = 874468}, out = {id = 8502, x = -307791, y = 873224}, into = {id = 8552, x = -308003, y = 873622}},
    {at = {x = -304253, y = 874913}, out = {id = 8503, x = -308003, y = 873622}, into = {id = 8553, x = -308122, y = 874039}},
    {at = {x = -304377, y = 875339}, out = {id = 8504, x = -308122, y = 874039}, into = {id = 8554, x = -308246, y = 874471}},
    {at = {x = -304506, y = 875784}, out = {id = 8505, x = -308246, y = 874471}, into = {id = 8555, x = -309019, y = 874816}},
}
-- Which track the switches lead to, from the one at the exit on. The dispatcher of the game
-- leaves the last one towards the second track even for a train from the first one.
local FIRST_SWITCH = "Rint_SWITCH_C_18"
local SWITCHES = {
    Rint_SWITCH_C_18 = {RouteSpline_6 = "Rint_SWITCH_C_16", RouteSpline_9 = "Rint_SWITCH_C_21"},
    Rint_SWITCH_C_16 = {RouteSpline_6 = "Rint_SWITCH_C_13", RouteSpline_7 = 3},
    Rint_SWITCH_C_13 = {RouteSpline_6 = 1, RouteSpline_3 = 2},
    Rint_SWITCH_C_21 = {RouteSpline_9 = 4, RouteSpline_2 = 5},
}
local SPLINES = {"default_track", "stred", "prava 1", "leva 1"}  -- what a switch can lead to
local OFF_SWITCH_CM = 2000                          -- no car may be so near when it is moved
-- Between the last signal and the hall all the tracks are close together.
local LADDER = {x1 = -334300, x2 = -307900, y1 = 867000, y2 = 876500}
local CAR_END_CM, BESIDE_CM = 960, 200              -- from the middle of a car to its end, and from the track
local HALL_CM = 14000                               -- how deep the tracks in the hall are
local STANDS_CM_S = 10
local AGREED_MS, REFUSED_MS, BUSY_MS, AGAIN_MS = 1000, 8000, 1000, 10000
local CLOSE_MS, OPEN_MS = 1500, 510000              -- the game itself closes the signal after 500 s
local CALL_MS = 10000                               -- how long the others are told of the call
local LEFT_MS, FORGET_MS = 10000, 60000 -- a driver may come back, ADOPT_S in peer_room.py is the same
local YELLOW, STOP = 3, 5
local LINE_LETTERS, READ_MS, REPLY_READ_MS = 64, 15000, 9000 -- to read both without the recordings

local next_step, track, granted, allowed_at, missed, retry_at, seated, back
local waits                     -- before the inner signal, which is at Stop
local manager, held, strangers, next_strangers, switches
local call, call_ends, heard, promised, orphans
local message                   -- the text on the screen

local function hide()
    if message then widget.remove(message.item) end
    message = nil
end

function depot.reset()
    hide()
    next_step, track, granted, allowed_at, missed, retry_at, seated, back = 0, nil, {}, nil, false, 0, true, nil
    waits = false
    manager, held, strangers, next_strangers, switches = nil, false, {}, 0, {}
    call_ends, heard, promised, orphans = nil, {}, {}, {}
end

local function text_of(value)
    return type(value) == "string" and value or ue.result(value, "ToString")
end

local function aspect(signal)
    local state = signal and ue.get(signal, "State")
    return type(state) == "number" and state or nil
end

local function allows(state) return type(state) == "number" and state >= 1 and state <= 4 end

-- A place by the track in the hall: how far along it and how far beside it.
local function on_track(number, point)
    local at = TRACKS[number].at
    local x, y = point.x - at.x, point.y - at.y
    return x * ALONG.x + y * ALONG.y, y * ALONG.x - x * ALONG.y
end

local function set(signal, state)
    ue.call(signal, "new_state_to_navest", state, FName("obrat"), false)
    -- The same as for a state from the room, see set_signal in ghost_world.lua.
    if allows(aspect(signal)) ~= allows(state) and pcall(function() signal.State = state end) then ue.call(signal, "set_state_to_lights") end
end

local function dispatcher()
    if not ue.valid(manager) then
        manager = nil
        for _, actor in ipairs(ue.find_all("Rint_obrat_manager_C")) do
            if text_of(ue.get(actor, "obratID")) == MANAGER then manager = actor end
        end
    end
    return manager
end

-- While the way back is open, nobody gets another route here: the game waits with it, and
-- the others hold their dispatchers too, see update_dispatchers in ghost_traffic.lua.
local function hold(on)
    if not on and not held then return end
    held = on
    if ue.valid(manager) then pcall(function() manager.ready_for_next_train = not on end) end
end

local function switched_to()
    if not ue.valid(switches[FIRST_SWITCH]) then
        switches = {}
        for _, actor in ipairs(ue.find_all("Rint_SWITCH_C")) do
            local name = ue.name(actor)
            if name and SWITCHES[name] then switches[name] = actor end
        end
    end
    local step = FIRST_SWITCH
    while SWITCHES[step] do
        local spline = ue.valid(switches[step]) and ue.get(switches[step], "PreviousTrack")
        step = SWITCHES[step][ue.valid(spline) and ue.name(spline) or ""]
    end
    return step
end

-- The switches from the exit to the track, each with the name of the spline it is to lead to.
local function route(number, step)
    for name, target in pairs(SWITCHES[step or FIRST_SWITCH]) do
        if target == number then return {{step or FIRST_SWITCH, name}} end
        local rest = SWITCHES[target] and route(number, target)
        if rest then
            table.insert(rest, 1, {step or FIRST_SWITCH, name})
            return rest
        end
    end
end

-- Sets the switches to the track. Never one with a car on it.
local function lay(number, cars)
    if switched_to() == number then return true end
    for _, item in ipairs(route(number)) do
        local switch = switches[item[1]]
        local current = ue.valid(switch) and ue.get(switch, "PreviousTrack")
        if (ue.valid(current) and ue.name(current)) ~= item[2] then
            local at = ue.valid(switch) and ue.result(switch, "K2_GetActorLocation")
            if not at then return false end
            for _, car in ipairs(cars) do
                if (car.x - at.X) ^ 2 + (car.y - at.Y) ^ 2 < OFF_SWITCH_CM ^ 2 then return false end
            end
            for _, key in ipairs(SPLINES) do
                local spline = ue.get(switch, key)
                if ue.valid(spline) and ue.name(spline) == item[2] then
                    ue.call(switch, "reportTrackUse", spline)
                    break
                end
            end
        end
    end
    return switched_to() == number
end

local function in_way(number, point)
    if point.x > LADDER.x1 and point.x < LADDER.x2 and point.y > LADDER.y1 and point.y < LADDER.y2 then return true end
    local along, beside = on_track(number, point)
    return math.abs(beside) < BESIDE_CM and along > -6000 and along < HALL_CM
end

-- Trains the game drives itself, and those that only stand here.
local function other_cars(now)
    if now >= next_strangers then
        next_strangers, strangers = now + CARS_MS, {}
        local mine = {}
        for _, car in ipairs(own.cars(now)) do mine[ue.key(car)] = true end
        for _, car in ipairs(ue.find_all("BP_train_master_BASE_C")) do
            if not mine[ue.key(car)] then strangers[#strangers + 1] = car end
        end
    end
    return strangers
end

local function occupied(number, peers, ghosts, now)
    for _, car in ipairs(other_cars(now)) do
        local pose = ue.valid(car) and own.pose(car)
        if pose and in_way(number, pose.point) then return true end
    end
    for _, ghost in pairs(ghosts) do
        for _, slot in pairs(ghost.slots or {}) do
            if slot.pose and in_way(number, slot.pose.point) then return true end
        end
    end
    -- One that is not drawn yet has already told its section.
    local sections = {[8520] = true, [TRACKS[number].into.id] = true}
    for _, item in ipairs(TRACKS) do sections[item.out.id] = true end
    for _, peer in ipairs(peers) do
        local report = type(peer.train) == "table" and type(peer.train.traffic) == "table" and peer.train.traffic
        if report and peer.world_id == LEVEL and (sections[report.section] or sections[report.head]) then return true end
    end
    return false
end

-- No other route leads here: every signal into the same tracks is at Stop.
local function closed(number, find)
    local line = aspect(find(LINE.id, LINE.x, LINE.y))
    if not line or allows(line) then return false end
    for index, item in ipairs(TRACKS) do
        local out = aspect(find(item.out.id, item.out.x, item.out.y))
        if not out or allows(out) then return false end
        if index ~= number and allows(aspect(find(item.into.id, item.into.x, item.into.y))) then return false end
    end
    return true
end

local function is_free(number, peers, ghosts, find, now)
    return closed(number, find) and not occupied(number, peers, ghosts, now)
end

-- The gate of the hall: somebody could have closed it behind the train.
local function open_gate(number)
    for _, gate in ipairs(ue.find_all("BP_vrata_C")) do
        local timeline = ue.get(gate, "DoorTimeline")
        if ue.get(gate, "TrackNumberParent") == 31 - number and ue.get(gate, "IsOpen") == false and ue.valid(timeline)
            and ue.result(timeline, "IsPlaying") ~= true then
            ue.call(ue.get(gate, "s_vrata_open"), "Play", 0)
            ue.call(timeline, "Play")
        end
    end
end

-- How far the own train reaches: towards the line by x, and in the hall along the track.
local function reach(now)
    local cars, front = {}, nil
    for _, car in ipairs(own.cars(now)) do
        local pose = own.pose(car)
        if pose then
            cars[#cars + 1] = pose.point
            front = math.min(front or math.huge, pose.point.x - CAR_END_CM)
        end
    end
    return front, cars
end

local function in_cab(context)
    local pawn = ue.get(context, "Pawn")
    return ue.valid(pawn) and ue.valid(ue.get(pawn, "Loco"))
end

-- In lines, as the text of the game does not wrap.
local function wrapped(text)
    local lines, line = {}, ""
    for word in text:gmatch("%S+") do
        if line ~= "" and (utf8.len(line .. " " .. word) or 0) > LINE_LETTERS then
            lines[#lines + 1], line = line, word
        else
            line = line == "" and word or line .. " " .. word
        end
    end
    lines[#lines + 1] = line
    return table.concat(lines, "\n")
end

-- How long a recording and what is around it takes.
local function length(spec, without)
    return type(spec) == "table" and type(spec.seconds) == "number" and 1000 * spec.seconds + 2000 or without
end

local function words(now)
    local text = wrapped(lang.text("game.depot.missed"))
    return now >= message.reply_at and text .. "\n\n" .. wrapped(lang.text("game.depot.reply")) or text
end

-- ``from`` finds the radio of the one cab the message is for.
local function tell(context, payload, ghosts, point, now, from)
    local set = type(payload.depot) == "table" and payload.depot or {}
    -- The driver answers as soon as the dispatcher has finished.
    local asks, answers = length(set.voice, READ_MS), length(set.reply, REPLY_READ_MS)
    voice.say(set.voice, context, ghosts, point, now, set.tones, from)
    voice.say(set.reply, context, ghosts, point, now, set.tones, from, asks)
    hide()
    message = {from = from, reply_at = now + asks, ends = now + asks + answers}
end

local function show(world, context, ghosts, point, now)
    if not message then return end
    if now >= message.ends then hide() return end
    if message.item and not widget.valid(message.item) then message.item = nil end
    local here = point and message.from(context, ghosts, point) ~= nil
    if message.item then
        widget.set_text(message.item, words(now))
        widget.show(message.item, here)
    elseif here and now >= (message.retry or 0) then
        message.retry = now + 1000
        message.item = widget.create(world, words(now),
            {size = 18, order = 100, front = true, centered = true, anchor = {X = 0.5, Y = 0.2}, alignment = {X = 0.5, Y = 0}})
    end
end

local function finish(again)
    if back and allows(aspect(back.signal)) then set(back.signal, STOP) end
    hold(false)
    back, retry_at = nil, again or 0
end

local function shared(payload, key)
    if type(payload.room) ~= "table" or payload.world_authority == true then return true end
    local signals = type(payload.world) == "table" and payload.world.world_id == LEVEL and payload.world.signals
    return type(signals) == "table" and allows(signals[key])
end

local function begin(peers, ghosts, find, cars, now)
    local into = TRACKS[track].into
    local signal, key = find(into.id, into.x, into.y)
    retry_at = now + BUSY_MS
    lease.ask(MANAGER, now)
    if lease.holds() or not signal or allows(aspect(signal)) or not dispatcher() or ue.get(manager, "ready_for_next_train") ~= true
        or not is_free(track, peers, ghosts, find, now) then return end
    -- First the dispatcher: a signal that changes while he sets a route is told to the room.
    hold(true)
    if not lay(track, cars) then hold(false) return end
    open_gate(track)
    set(signal, YELLOW)
    back = {track = track, signal = signal, key = key, at = now, into = on_track(track, into)}
end

local function follow(context, payload, peers, ghosts, point, find, front, cars, now)
    if not ue.valid(back.signal) then finish(now + AGAIN_MS) return end
    lease.ask(MANAGER, now)
    hold(true)
    local open = allows(aspect(back.signal))
    if not back.told then
        if not open or switched_to() ~= back.track or not is_free(back.track, peers, ghosts, find, now) then
            finish(now + AGAIN_MS)
        elseif not shared(payload, back.key) then
            if now - back.at > REFUSED_MS then finish(now + AGAIN_MS) end
        elseif now - back.at >= AGREED_MS and in_cab(context) then
            -- Only now: before that the signal could still go back to Stop.
            back.told = true
            call, call_ends = math.max(os.time(), (call or 0) + 1), now + CALL_MS
            tell(context, payload, ghosts, point, now, voice.own_cab)
        elseif now - back.at > OPEN_MS then
            finish(now + AGAIN_MS)
        end
        return
    end
    local first, last = -math.huge, math.huge
    for _, car in ipairs(cars) do
        local along = on_track(back.track, car)
        first, last = math.max(first, along + CAR_END_CM), math.min(last, along - CAR_END_CM)
    end
    if first > back.into + 100 then
        back.entered = back.entered or now
        if open and now - back.entered > CLOSE_MS then set(back.signal, STOP) end
        if last > back.into then
            missed = false
            finish()
        end
    elseif front < EXIT.x then
        missed = false
        finish()
    elseif not open or now - back.at > OPEN_MS then
        -- The driver let this one pass too. Called again only after sitting down anew.
        seated = false
        finish(now + AGAIN_MS)
    elseif switched_to() ~= back.track or not is_free(back.track, peers, ghosts, find, now) then
        finish(now + FORGET_MS)
    end
end

local function step(context, payload, peers, ghosts, point, find, now)
    if not own.loco(context) then
        if back then finish() end
        track, allowed_at, missed = nil, nil, false
        return
    end
    local front, cars = reach(now)
    if not front then
        if back then finish(now + AGAIN_MS) end
        return
    end
    for _, car in ipairs(cars) do
        for number in ipairs(TRACKS) do
            -- No farther out: the rails from the first track come there to where the second one goes on.
            local along, beside = on_track(number, car)
            if math.abs(along + 2500) < 1500 and math.abs(beside) < BESIDE_CM then track = number end
        end
    end
    -- Out of the hall, and past the signal of the track.
    local outside = front < math.min(LADDER.x2, track and TRACKS[track].out.x or LADDER.x2) and front > EXIT.x
    local signal = find(EXIT.id, EXIT.x, EXIT.y)
    local state = aspect(signal)
    if allows(state) then
        -- A route for the next train starts the time anew, though the signal stays the same.
        local another = false
        for number, item in ipairs(TRACKS) do
            local open = allows(aspect(find(item.out.id, item.out.x, item.out.y)))
            another, granted[number] = another or open and not granted[number], open
        end
        allowed_at = not another and allowed_at or now
        if not back then missed = false end
    elseif state then
        -- A passing train locks the signal for itself, the end of the time unlocks it.
        local lock = text_of(ue.get(signal, "locked_to_EVC"))
        if allowed_at and outside and now - allowed_at >= ALLOWED_MS and (lock == nil or lock == "nezamceno") then missed = true end
        granted, allowed_at = {}, nil
    end
    local inner = front > INNER.x and aspect(find(INNER.id, INNER.x, INNER.y))
    -- Who passes the inner signal at Stop waits for the word of the dispatcher, not for a route.
    if waits and front <= INNER.x then missed = false end
    waits = outside and inner and not allows(inner) or false
    if not in_cab(context) then seated = true end
    if back then
        follow(context, payload, peers, ghosts, point, find, front, cars, now)
    elseif not outside then
        missed = false
    elseif missed and seated and now >= retry_at and (front <= INNER.x or waits) and in_cab(context) then
        local speed = ue.get(own.loco(context), "Speed")
        track = track or switched_to()
        if track and type(speed) == "number" and math.abs(speed) < STANDS_CM_S then begin(peers, ghosts, find, cars, now) end
    end
end

-- Whether any train is on the way in, from the signal at the line to the hall.
local function anybody(number, ghosts, now)
    local function coming(pose)
        return pose and (in_way(number, pose.point) or pose.point.x > LINE.x - 2500 and pose.point.x < LADDER.x1
            and pose.point.y > LINE.y - 2500 and pose.point.y < LADDER.y2)
    end
    for _, list in ipairs({other_cars(now), own.cars(now)}) do
        for _, car in ipairs(list) do if ue.valid(car) and coming(own.pose(car)) then return true end end
    end
    for _, ghost in pairs(ghosts) do
        for _, slot in pairs(ghost.slots or {}) do if coming(slot.pose) then return true end end
    end
    return false
end

-- The driver and the administrator can leave at once, and who takes over may not have
-- known of the way back. An open signal nobody is going to use tells it by itself.
local function adopt(ghosts, find, authority, now)
    local line = aspect(find(LINE.id, LINE.x, LINE.y))
    for number, item in ipairs(TRACKS) do
        local signal = authority and line and not allows(line) and not (back and back.track == number) and not promised[number]
            and find(item.into.id, item.into.x, item.into.y)
        if signal and allows(aspect(signal)) and not anybody(number, ghosts, now) then
            orphans[number] = orphans[number] or now
            if now - orphans[number] > LEFT_MS then set(signal, STOP) end
        else
            orphans[number] = nil
        end
    end
end

-- The driver told of a way back and is gone: their game closes the signal no more.
local function watch(peers, find, authority, now)
    for _, peer in ipairs(peers) do
        local report = type(peer.train) == "table" and type(peer.train.traffic) == "table" and peer.train.traffic.depot
        local number = type(report) == "table" and peer.world_id == LEVEL and report.track
        if TRACKS[number] then promised[number] = now end
    end
    for number, seen in pairs(promised) do
        if back and back.track == number or now - seen > FORGET_MS then
            promised[number] = nil
        elseif authority and now - seen > LEFT_MS then
            promised[number] = nil
            local into = TRACKS[number].into
            local signal = find(into.id, into.x, into.y)
            -- With the one from the line open it is a route of the dispatcher.
            if allows(aspect(signal)) and not allows(aspect(find(LINE.id, LINE.x, LINE.y))) then set(signal, STOP) end
        end
    end
end

-- Who stands in the cab with the driver hears the call as well.
local function listen(context, payload, peers, ghosts, point, now)
    local host = ride.cab_host(ghosts)
    if not host then return end
    for _, peer in ipairs(peers) do
        local report = peer.player_id == host and type(peer.train) == "table" and type(peer.train.traffic) == "table" and peer.train.traffic.depot
        local id = type(report) == "table" and report.call
        if type(id) == "number" and id ~= heard[host] then
            heard[host] = id
            tell(context, payload, ghosts, point, now, function(_, all)
                if ride.cab_host(all) == host then return voice.their_cab(all[host]) end
            end)
        end
    end
end

-- ``find`` gives the signal of a number at a place, and its key in the room.
function depot.tick(world, context, payload, level, ghosts, point, find, now)
    if level ~= LEVEL then return end
    if now >= next_step then
        next_step = now + STEP_MS
        local peers = type(payload.peers) == "table" and payload.peers or {}
        step(context, payload, peers, ghosts, point, find, now)
        watch(peers, find, payload.world_authority == true, now)
        adopt(ghosts, find, payload.world_authority == true, now)
        listen(context, payload, peers, ghosts, point, now)
        if call_ends and now >= call_ends then call_ends = nil end
    end
    show(world, context, ghosts, point, now)
end

function depot.export()
    if not back then return "" end
    return string.format(',"depot":{"track":%d%s}', back.track, call_ends and string.format(',"call":%d', call) or "")
end

function depot.release()
    if back then finish() end
    depot.reset()
end

depot.reset()
return depot
