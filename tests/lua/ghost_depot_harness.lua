-- The driver who missed the time to leave the depot: when the way back opens, who hears it.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path
FName = function(name) return {ToString = function() return name end} end

local function object(name, fields)
    local item = fields or {}
    function item:IsValid() return not self.dead end
    function item:GetAddress() return tostring(self) end
    function item:GetFName() return {ToString = function() return name end} end
    return item
end

-- What is drawn and what sounds is only written down here; the rules of both are real.
local shown, said, replies = {}, {}, {}
package.preload.ghost_widget = function() return {
    create = function(_, text) local item = {text = text, visible = true} shown[#shown + 1] = item return item end,
    show = function(item, visible) item.visible = visible end,
    valid = function(item) return item ~= nil and not item.removed end,
    set_text = function(item, text) item.text = text end,
    remove = function(item) if item then item.removed = true end end,
} end
local host
package.preload.ghost_ride = function() return {cab_host = function(ghosts) return ghosts[host] and host or nil end, export = function() return "" end} end
package.preload.ghost_radio_voice = function() return {
    own_cab = function(context) if context.Pawn.Loco then return {x = 0, y = 0, z = 0}, 1 end end,
    their_cab = function(ghost) return ghost and {x = 0, y = 0, z = 0}, 1 end,
    say = function(spec, context, ghosts, point, _, tones, from, after)
        if spec and spec.file == "reply.wav" then replies[#replies + 1] = {after = after, from = from} return true end
        said[#said + 1] = {spec = spec, tones = tones, heard = from(context, ghosts, point) ~= nil, from = from}
        return true
    end,
} end

local actors = {}
FindAllOf = function(class) return actors[class] or {} end
FindFirstOf = function(class) return (actors[class] or {})[1] end
StaticFindObject = function() return nil end

local signals = {}
local function signal(id, x, y, state)
    local item = object("signal", {ID = id, State = state or 5, locked_to_EVC = FName("nezamceno"), x = x, y = y, lamps = 0})
    function item:K2_GetActorLocation() return {X = x, Y = y, Z = 9546} end
    function item:new_state_to_navest(to, why) assert(why:ToString() == "obrat") if not self.deaf then self.State = to end end
    function item:set_state_to_lights() self.lamps = self.lamps + 1 end
    signals[#signals + 1] = item
    return item
end
local entries, outs = {}, {}
-- The leftover with the number of the first one, which the game has there too.
local leftover = signal(8551, -307665, 872670, 1)
for number, place in ipairs({{-307791, 873224}, {-308003, 873622}, {-308122, 874039}, {-308246, 874471}, {-309019, 874816}}) do entries[number] = signal(8550 + number, place[1], place[2]) end
for number, place in ipairs({{-307854, 872616}, {-307791, 873224}, {-308003, 873622}, {-308122, 874039}, {-308246, 874471}}) do outs[number] = signal(8500 + number, place[1], place[2]) end
local inner, exit, line = signal(8520, -327336, 870609), signal(8521, -333295, 868302), signal(8571, -346087, 865015)
local function find(id, x, y)
    local best, nearest
    for _, item in ipairs(signals) do
        local distance = item.ID == id and (item.x - x) ^ 2 + (item.y - y) ^ 2
        if distance and (not nearest or distance < nearest) then best, nearest = item, distance end
    end
    return best, best and "s" .. best.ID
end

local manager = object("manager", {obratID = FName("85"), ready_for_next_train = true})
actors.Rint_obrat_manager_C = {object("other", {obratID = FName("80"), ready_for_next_train = false}), manager}
-- As in the game: where the switches are and what they can lead to.
local switches, splines = {}, {}
for _, number in ipairs({2, 3, 6, 7, 9}) do splines[number] = object("RouteSpline_" .. number) end
for number, item in pairs({
    [13] = {x = -311084, y = 872880, default_track = 6, stred = 3, ["prava 1"] = 3},
    [16] = {x = -313734, y = 872698, default_track = 6, stred = 6, ["prava 1"] = 7},
    [18] = {x = -318620, y = 872453, default_track = 6, stred = 9, ["leva 1"] = 6},
    [21] = {x = -311865, y = 873730, default_track = 2, stred = 9, ["prava 1"] = 2},
}) do
    local fields, can = {}, {}
    for key, value in pairs(item) do
        if key ~= "x" and key ~= "y" then fields[key], can[splines[value]] = splines[value], true end
    end
    local one = object("Rint_SWITCH_C_" .. number, fields)
    function one:K2_GetActorLocation() return {X = item.x, Y = item.y, Z = 9292} end
    function one:reportTrackUse(spline) if can[spline] and not self.stuck then self.PreviousTrack, self.moved = spline, (self.moved or 0) + 1 end end
    switches[number] = one
end
local function switch(number, spline) switches[number].PreviousTrack = splines[spline] end
-- What the dispatcher of the game leaves behind a train that got the way out. The one at the
-- first two tracks ends towards the second one for both, seen in the game on 2026-12-29.
local function lay(number)
    switch(18, number <= 3 and 6 or 9)
    switch(16, number == 3 and 7 or 6)
    switch(13, number <= 2 and 3 or 6)
    switch(21, number == 5 and 2 or 9)
    for _, item in pairs(switches) do item.moved, item.stuck = nil, nil end
end
lay(1)
actors.Rint_SWITCH_C = {switches[13], switches[16], switches[18], switches[21]}

local gates = {}
for number = 26, 30 do
    local gate = object("gate", {TrackNumberParent = number, IsOpen = true, s_vrata_open = object("noise", {Play = function() end})})
    gate.DoorTimeline = object("timeline", {IsPlaying = function() return false end, Play = function() gate.IsOpen = true end})
    gates[number] = gate
end
actors.BP_vrata_C = {gates[26], gates[27], gates[28], gates[29], gates[30]}

local function car(x, y)
    local item = object("car", {x = x, y = y})
    item.train = object("body")
    function item.train:K2_GetComponentLocation() return {X = item.x, Y = item.y, Z = 9500} end
    function item.train:K2_GetComponentRotation() return {Pitch = 0, Yaw = 196, Roll = 0} end
    return item
end
local loco = car(0, 0)
loco.Loco, loco.Speed = loco, 0
local cars = {loco}
for _ = 2, 5 do local item = car(0, 0) item.Loco = loco cars[#cars + 1] = item end
local stranger = car(500000, 0)
stranger.Loco = stranger
actors.BP_train_master_BASE_C = {stranger, table.unpack(cars)}
-- The front of the train in the middle of its first car: in the hall on a track, else on the way.
local AT = {{-303999, 874037}, {-304124, 874468}, {-304253, 874913}, {-304377, 875339}, {-304506, 875784}}
local function in_hall(number, along)
    for index, item in ipairs(cars) do
        local far = along + (index - 1) * 1960
        item.x, item.y = AT[number][1] + far * 0.9603, AT[number][2] + far * 0.2790
    end
end
-- How far beside the straight the rails out of each track are, read from the game on 2026-12-30.
local BENDS = {
    {{-3000, 16}, {-3500, 39}, {-4000, 85}, {-4500, 154}, {-5000, 330}, {-5500, 436}, {-6000, 457}},
    {{-5000, 24}, {-5500, 38}, {-6000, 78}}, {{-5500, 17}, {-6000, 25}},
    {{-3500, 17}, {-4000, 35}, {-4500, 66}, {-5000, 109}, {-5500, 162}, {-6000, 215}},
    {{-3500, -7}, {-4000, -32}, {-4500, -65}, {-5000, -98}, {-5500, -127}, {-6000, -139}},
}
local function bend_of(number, along)
    local before = {0, 0}
    for _, item in ipairs(BENDS[number]) do
        if along > item[1] then return before[2] + (item[2] - before[2]) * (along - before[1]) / (item[1] - before[1]) end
        before = item
    end
    return before[2]
end
local function outside(x) for index, item in ipairs(cars) do item.x, item.y = x + (index - 1) * 1900, 869500 end end

local pawn = object("pawn", {Loco = loco})
local context = object("controller", {Pawn = pawn})
local depot = require("ghost_depot")
local own = require("ghost_own")
local now, payload, ghosts, level = 0, {}, {}, "Metromap_03_23"
local VOICE = {file = "missed.wav", seconds = 14}
payload.depot = {voice = VOICE, reply = {file = "reply.wav", seconds = 8}, tones = {}}
local function run(ms)
    for _ = 1, math.ceil(ms / 50) do
        now = now + 50
        depot.tick(object("world"), context, payload, level, ghosts, {x = 0, y = 0, z = 0}, find, now)
    end
end
local function visible() local last = shown[#shown] return last ~= nil and not last.removed and last.visible end
local STOP, YELLOW = 5, 3

-- Everything as at the beginning, and the train leaves by this track.
local function leave(number)
    depot.reset()
    own.reset()
    for _, item in ipairs(signals) do item.State, item.locked_to_EVC, item.deaf, item.lamps = item == leftover and 1 or STOP, FName("nezamceno"), nil, 0 end
    lay(number)
    manager.ready_for_next_train, stranger.x, payload.peers, payload.room, payload.world, payload.world_authority = true, 500000, nil, nil, nil, nil
    ghosts, host, said, replies, shown, pawn.Loco, loco.Speed = {}, nil, {}, {}, {}, loco, 0
    for _, item in ipairs(cars) do item.Loco = loco end
    in_hall(number, 0)
    run(1000)
    exit.State, inner.State = YELLOW, 1
    -- Out over the first switches, as the rails lie in the game: from the first track they come
    -- right to where the second one goes straight on.
    for far = 0, -14000, -100 do
        in_hall(number, far)
        for _, item in ipairs(cars) do
            local along = (item.x - AT[number][1]) * 0.9603 + (item.y - AT[number][2]) * 0.2790
            local bend = bend_of(number, along)
            item.x, item.y = item.x - bend * 0.2790, item.y + bend * 0.9603
        end
        run(250)
    end
    inner.State = STOP
    outside(-331500)
end
local function miss(number)
    leave(number)
    run(298500)
    assert(#said == 0 and entries[number].State == STOP, "the time is still running")
    exit.State = STOP
end

-- Out of every track and back onto it. The signal opens first, then the call comes.
for number = 1, 5 do
    miss(number)
    run(400)
    assert(entries[number].State == YELLOW and #said == 0 and manager.ready_for_next_train == false, "track " .. number)
    assert(switches[13].PreviousTrack == splines[number == 2 and 3 or 6] and switches[13].moved == (number == 1 and 1 or nil))
    for _, other in ipairs({16, 18, 21}) do assert(not switches[other].moved, "only what has to be moved") end
    assert(depot.export() == ',"depot":{"track":' .. number .. "}", depot.export())
    run(1200)
    assert(#said == 1 and said[1].spec == VOICE and said[1].heard and visible())
    assert(shown[1].text:gsub("\n", " ") == require("ghost_text_cs")["game.depot.missed"] and shown[1].text:find("\n"), shown[1].text)
    assert(depot.export():match('"call":(%d+)}'), depot.export())
    run(12000)
    assert(not depot.export():find("call") and #said == 1, "called once")
    for other, item in ipairs(entries) do assert((item.State == YELLOW) == (other == number)) end
    -- He walks to the other end: neither text nor voice in the car.
    pawn.Loco = nil
    run(300)
    assert(not visible() and said[1].from(context) == nil, "only in the cab")
    pawn.Loco = loco
    run(100000)
    -- The first car passes the signal, it closes; the last one makes room for the next route.
    in_hall(number, -9000)
    run(2000)
    assert(entries[number].State == STOP and manager.ready_for_next_train == false, "closed behind the first car")
    in_hall(number, 0)
    run(500)
    assert(manager.ready_for_next_train and depot.export() == "" and #said == 1)
    -- With a new permission everything starts again.
    exit.State = YELLOW
    in_hall(number, -4000)
    run(1000)
    outside(-331500)
    run(290000)
    exit.State = STOP
    run(2000)
    assert(#said == 2 and entries[number].State == YELLOW, "the next time as well")
end
assert(leftover.State == 1, "the leftover is left alone")

-- An ordinary Stop, a signal closed too soon, and a train that has passed are no missed time.
leave(1)
exit.State = STOP
run(400000)
assert(#said == 0 and entries[1].State == STOP, "closed after a second")
leave(1)
run(290000)
exit.State, exit.locked_to_EVC = STOP, FName("12345678")
run(20000)
assert(#said == 0, "a train has passed")
leave(1)
run(290000)
outside(-335000)
exit.State = STOP
run(20000)
assert(#said == 0, "the own one too")
-- A route for the next train starts the time anew while the signal stays open. When the first
-- one passes then, only its own game knows the lock: here it is no missed time.
leave(2)
run(250000)
outs[1].State = YELLOW
run(40000)
outs[1].State, exit.State = STOP, STOP
run(20000)
assert(#said == 0 and entries[2].State == STOP, "the time of the second route is still running")
-- And the first driver, still standing there, is called when that time ends, not sooner.
leave(1)
run(250000)
outs[2].State = YELLOW
run(200000)
outs[2].State = STOP
run(98000)
assert(#said == 0 and entries[1].State == STOP)
exit.State = STOP
run(2000)
assert(#said == 1 and entries[1].State == YELLOW and entries[2].State == STOP)
-- Nor when the train has not left the hall yet.
leave(1)
in_hall(1, 0)
run(299000)
exit.State = STOP
run(20000)
assert(#said == 0 and entries[1].State == STOP)

-- A moving train and one before the inner signal that is open wait.
miss(1)
loco.Speed = 300
run(3000)
assert(entries[1].State == STOP)
loco.Speed = 0
run(3000)
assert(entries[1].State == YELLOW)
miss(1)
inner.State = 1
outside(-320000)
run(3000)
assert(entries[1].State == STOP)

-- While something is in the way, neither the signal opens nor anybody calls.
local obstacles = {
    {"a train on the track", function() stranger.x, stranger.y = AT[1][1], AT[1][2] end, function() stranger.x = 500000 end},
    {"a train among the switches", function() stranger.x, stranger.y = -315000, 872700 end, function() stranger.x = 500000 end},
    {"a train of another player", function() ghosts.a = {slots = {x = {pose = {point = {x = -315000, y = 872700, z = 0}}}}} end, function() ghosts.a = nil end},
    {"one not drawn yet", function() payload.peers = {{player_id = "a", world_id = level, train = {traffic = {section = 8502}}}} end, function() payload.peers = nil end},
    {"a switch that does not move", function() switches[13].stuck = true end, function() switches[13].stuck = nil end},
    {"the end of the own train on the switch to be moved", function() outside(-327400) cars[5].x, cars[5].y = -319500, 872400 switch(18, 9) end, function() outside(-331500) end},
    {"a route out", function() outs[3].State = YELLOW end, function() outs[3].State = STOP end},
    {"a route from the line", function() line.State = YELLOW end, function() line.State = STOP end},
    {"a route into another track", function() entries[2].State = YELLOW end, function() entries[2].State = STOP end},
    {"a dispatcher at work", function() manager.ready_for_next_train = false end, function() manager.ready_for_next_train = true end},
}
for _, item in ipairs(obstacles) do
    miss(1)
    item[2]()
    run(30000)
    assert(entries[1].State == STOP and #said == 0 and #shown == 0, item[1])
    item[3]()
    run(5000)
    assert(entries[1].State == YELLOW and #said == 1, item[1] .. " is gone")
end
-- Nor while somebody has just dropped out: their train may come back to any track.
local lease = require("ghost_lease")
local holds = lease.holds
miss(1)
function lease.holds() return true end
run(30000)
assert(entries[1].State == STOP and #said == 0, "somebody has just dropped out")
lease.holds = holds
run(3000)
assert(entries[1].State == YELLOW and #said == 1)
-- The driver got past the signal of the track, but not to the inner one: both on the way out fall to
-- Stop, and the way back opens as well.
local function miss_inside(number, front, before)
    leave(number)
    inner.State = 1
    outside(front or -326000)
    run(298500)
    if before then before() end
    assert(#said == 0 and entries[number].State == STOP, "the time is still running")
    exit.State, inner.State = STOP, STOP
end
for number = 1, 5 do
    miss_inside(number)
    run(400)
    assert(entries[number].State == YELLOW and #said == 0 and manager.ready_for_next_train == false, "before the inner signal, track " .. number)
    run(1200)
    assert(#said == 1 and said[1].spec == VOICE and #replies == 1 and visible(), "the same call")
    in_hall(number, -9000)
    run(2000)
    assert(entries[number].State == STOP and manager.ready_for_next_train == false, "closed behind the first car")
    in_hall(number, 0)
    run(500)
    assert(manager.ready_for_next_train and depot.export() == "" and #said == 1)
end
-- With the inner signal open he can go on to the last one; there he is called.
miss_inside(1)
inner.State = 1
run(20000)
assert(#said == 0 and entries[1].State == STOP, "he can go on")
outside(-331500)
inner.State = STOP
run(2000)
assert(#said == 1 and entries[1].State == YELLOW, "and is called at the last one")
-- Who passes the inner signal at Stop gets no route, as before the signal of the track.
miss_inside(1)
loco.Speed = 300
run(1000)
outside(-329000)
run(1000)
loco.Speed = 0
run(20000)
assert(#said == 0 and entries[1].State == STOP, "passed at Stop")
for number = 1, 5 do
    miss_inside(number, outs[number].x + 1200)
    run(20000)
    assert(#said == 0 and entries[number].State == STOP, "still before the signal of the track " .. number)
    outside(-326000)
    run(20000)
    assert(#said == 0 and entries[number].State == STOP, "and passed it at Stop then")
end
-- Nobody else is in danger: what stops the way back from the last signal stops it here as well.
for _, item in ipairs(obstacles) do
    if not item[1]:find("own train") then
        miss_inside(1)
        item[2]()
        run(30000)
        assert(entries[1].State == STOP and #said == 0 and #shown == 0, item[1])
        item[3]()
        run(5000)
        assert(entries[1].State == YELLOW and #said == 1, item[1] .. " is gone")
    end
end
miss_inside(2)
function lease.holds() return true end
run(30000)
assert(entries[2].State == STOP and #said == 0, "the layout is lent to somebody else")
lease.holds = holds
run(3000)
assert(entries[2].State == YELLOW and #said == 1)
for _, taken in ipairs({true, false}) do
    miss_inside(2)
    payload.room, payload.world = {}, {world_id = level, signals = {s8552 = taken and YELLOW or STOP}}
    run(9000)
    assert(#said == (taken and 1 or 0) and entries[2].State == (taken and YELLOW or STOP), "as the room says")
end
-- A train on the next track is in nobody's way. A closed gate is opened.
miss(1)
stranger.x, stranger.y, gates[30].IsOpen = AT[2][1], AT[2][2], false
run(3000)
assert(entries[1].State == YELLOW and #said == 1 and gates[30].IsOpen)
-- Something comes into the way later: Stop again.
stranger.x, stranger.y = -315000, 872700
run(3000)
assert(entries[1].State == STOP and manager.ready_for_next_train)

-- So is a switch somebody moves then.
miss(1)
run(3000)
assert(entries[1].State == YELLOW)
switch(13, 3)
run(500)
assert(entries[1].State == STOP and manager.ready_for_next_train)

-- In a room the call waits until the administrator's game shows the same.
miss(1)
payload.room, payload.world = {}, {world_id = level, signals = {s8551 = STOP}}
run(4000)
assert(entries[1].State == YELLOW and #said == 0, "not agreed yet")
payload.world.signals.s8551 = YELLOW
run(500)
assert(#said == 1)
miss(1)
payload.room, payload.world = {}, {world_id = level, signals = {s8551 = STOP}}
run(9000)
assert(entries[1].State == STOP and #said == 0 and manager.ready_for_next_train, "the room did not take it")
miss(1)
payload.room, payload.world_authority = {}, true
run(2000)
assert(#said == 1, "the administrator asks nobody")

-- The driver stays: the signal closes after its time and he is called again only after he
-- sits down anew.
miss(1)
run(2000)
entries[1].State = STOP
run(60000)
assert(#said == 1 and entries[1].State == STOP and manager.ready_for_next_train)
pawn.Loco = nil
run(1000)
pawn.Loco = loco
run(3000)
assert(#said == 2 and entries[1].State == YELLOW)
-- In the other cab the game tells the cars of it only a moment later: the way back stays open.
miss(1)
run(3000)
assert(#said == 1 and entries[1].State == YELLOW)
pawn.Loco = nil
run(3000)
pawn.Loco, cars[5].Speed = cars[5], 0
for step = 1, 1200 do
    if step == 20 then for index = 1, 3 do cars[index].Loco = cars[5] end end
    if step == 25 then for _, item in ipairs(cars) do item.Loco = cars[5] end end
    run(50)
    assert(entries[1].State == YELLOW and #said == 1 and manager.ready_for_next_train == false, "after " .. step * 50)
end
-- Measured in the game too: it tells the cars of the other cab a second before the driver sits there.
for early = 0, 4000, 250 do
    miss(1)
    run(3000)
    assert(#said == 1 and entries[1].State == YELLOW)
    pawn.Loco = nil
    run(3000)
    for _, item in ipairs(cars) do item.Loco = cars[5] end
    for step = 1, 40 + early // 50 do
        run(50)
        assert(entries[1].State == YELLOW and #said == 1 and manager.ready_for_next_train == false, "before the driver sits, " .. step * 50)
    end
    pawn.Loco, cars[5].Speed = cars[5], 0
    for step = 1, 200 do
        run(50)
        assert(entries[1].State == YELLOW and #said == 1 and manager.ready_for_next_train == false, "after " .. step * 50)
    end
end
-- Without the other train in it the hall counts only once all the cars are clear of the switches.
in_hall(1, -3800)
run(4000)
assert(not own.in_hall(now), "the first cars are still at the signals")
for number = 1, 5 do
    in_hall(number, -2800)
    assert(own.in_hall(now), "track " .. number)
    in_hall(number, 16000)
    assert(own.in_hall(now), "as far as the end of the track " .. number)
end
cars[5].x = cars[5].x - 60000
assert(not own.in_hall(now), "all the cars")
in_hall(1, 0)
cars[3].train.dead = true
assert(not own.in_hall(now), "one car is not known")
cars[3].train.dead = nil

-- A signal that does not listen is set directly, and closed even without the timer of the game.
miss(1)
entries[1].deaf = true
run(3000)
assert(entries[1].State == YELLOW and entries[1].lamps == 1 and #said == 1)
run(520000)
assert(entries[1].State == STOP and #said == 1)

-- The train is gone, or the mod ends: Stop.
miss(1)
run(3000)
loco.dead = true
run(500)
assert(entries[1].State == STOP and manager.ready_for_next_train)
loco.dead = nil
miss(1)
run(3000)
depot.release()
assert(entries[1].State == STOP and manager.ready_for_next_train and depot.export() == "")

-- In the games of the others.
local function guest(authority)
    leave(1)
    pawn.Loco, exit.State = nil, STOP
    own.reset()
    for _, item in ipairs(cars) do item.Loco = nil end
    payload.room, payload.world_authority, ghosts = {}, authority, {driver = {slots = {}}}
    payload.peers = {{player_id = "driver", world_id = level, train = {traffic = {section = 8520, depot = {track = 1}}}}}
    entries[1].State = YELLOW
    run(1000)
end
local function report() return payload.peers[1].train.traffic end
-- Who is anywhere else in the room, in the saloon too, gets nothing.
guest(false)
report().depot.call = 7
run(5000)
assert(#said == 0 and #shown == 0, "not for the others")
-- Who stands in the cab hears it once, and only there.
guest(false)
host = "driver"
run(1000)
assert(#said == 0 and #shown == 0, "nothing said yet")
report().depot.call = 7
run(5000)
assert(#said == 1 and said[1].heard and visible())
host = nil
run(100)
assert(said[1].from(context, ghosts) == nil and not visible(), "he went to the saloon")

-- The driver answers when the dispatcher has finished, to the same ears; the text follows.
for _, both in ipairs({false, true}) do
    if both then
        guest(false)
        host, report().depot.call = "driver", 7
        run(300)
    else
        miss(1)
        run(1600)
    end
    local text = require("ghost_text_cs")
    assert(#said == 1 and #replies == 1 and replies[1].after == 16000 and replies[1].from == said[1].from)
    assert(not shown[#shown].text:gsub("\n", " "):find(text["game.depot.reply"], 1, true))
    run(16500)
    assert(visible() and shown[#shown].text:gsub("\n", " "):find(text["game.depot.reply"], 1, true), shown[#shown].text)
    run(11000)
    assert(not visible(), "both have been read")
end

-- The driver leaves the room: the administrator's game closes the signal, nobody else's.
guest(true)
run(20000)
assert(entries[1].State == YELLOW, "the driver is on the way")
payload.peers = {}
run(9000)
assert(entries[1].State == YELLOW, "he may come back")
run(2000)
assert(entries[1].State == STOP)
guest(false)
payload.peers = {}
run(15000)
assert(entries[1].State == YELLOW)
payload.world_authority = true
run(500)
assert(entries[1].State == STOP, "the new administrator does it")
guest(true)
line.State, payload.peers = YELLOW, {}
run(30000)
assert(entries[1].State == YELLOW, "that is a route of the dispatcher")
line.State, stranger.x, stranger.y = STOP, -340000, 866500
run(30000)
assert(entries[1].State == YELLOW, "and its train is on the way")
stranger.x = 500000
for _, item in ipairs(cars) do item.x = 500000 end
run(14000)
assert(entries[1].State == STOP)

-- The driver and the administrator left at once; this game has just come and knows nothing.
guest(true)
depot.reset()
own.reset()
for _, item in ipairs(cars) do item.x = 500000 end
payload.peers, entries[1].State = {}, YELLOW
run(9000)
assert(entries[1].State == YELLOW)
run(4000)
assert(entries[1].State == STOP, "nobody is going to use it")

-- A route out that appears later closes the way back: never two against each other.
miss(1)
run(3000)
assert(entries[1].State == YELLOW)
outs[2].State = YELLOW
run(500)
assert(entries[1].State == STOP and manager.ready_for_next_train)
-- Nothing of it in other places.
level = "StartMenu"
run(1000)
io.write("BisGhost depot harness passed\n")
