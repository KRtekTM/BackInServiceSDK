-- The signals of the turnbacks on the line when the trains of the computer run in each game on their own.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\\\])") .. "?.lua;" .. package.path

local function object(name, fields)
    local item = fields or {}
    function item:IsValid() return self.gone ~= true end
    function item:GetAddress() return tostring(self) end
    function item:GetFName() return {ToString = function() return name end} end
    return item
end
local world = object("Metromap")
local function placed(name, x, fields)
    local item = object(name, fields)
    function item:K2_GetActorLocation() return {X = x, Y = 0, Z = 0} end
    function item:K2_GetActorRotation() return {Pitch = 0, Yaw = 90, Roll = 0} end   -- for trains that go along X
    function item:GetWorld() return world end
    function item:GetOuter() return object("PersistentLevel", {OwningWorld = world}) end
    return item
end
FName = function(name) return {ToString = function() return name end} end
local actors, exported = {}, ""
FindAllOf = function(name) return actors[name] or {} end
FindFirstOf = function(name) return (actors[name] or {})[1] end
StaticFindObject = function() return object("GameplayStatics", {GetCurrentLevelName = function() return "Metromap" end}) end
ModRef = {SetSharedVariable = function(_, _, text) exported = text end}
local sync = require("ghost_world")

local OPEN, STOP, FREE = 1, 5, "nezamceno"
local now, revision = 1000, 0
local signal, train, mine, sections, desk, occupied

local function car(number, x, computer)
    local item = placed("Train", 0, {evidencni_cislo = FName(number), ["isNAI?"] = computer})
    item.Loco, item.train = item, object("Body", {x = x, y = 0})
    function item.train:K2_GetComponentLocation() return {X = self.x, Y = self.y, Z = 0} end
    function item.train:K2_GetComponentRotation() return {Pitch = 0, Yaw = 0, Roll = 0} end
    return item
end

local function tick(options, steps)
    for _ = 1, steps or 1 do
        local state = {world_id = "Metromap", signals = {}, signal_requests = options.requests}
        if options.room then state.signals[tostring(signal.ID)] = options.room end
        local peers = options.section and {{player_id = "a1", world_id = "Metromap", train = {traffic = {section = options.section, busy = {}}}}} or {}
        sync.tick(world, {world_authority = options.admin == true, player_id = "me", world = state, peers = peers, routes = options.routes or {},
            dispatch = {desk = {holds = options.holds or {}}}}, now, now, options.seat)
        now = now + 50
        if options.each then options.each() end
    end
end

-- A new world with one signal at 0 that is open, and a train of the computer before it.
local function begin(id, layout, admin, state)
    sync.reset()
    now = now + 100000
    signal = placed("Signal", 0, {ID = id, State = state or OPEN, obratove_navestidlo = true, locked_to_EVC = FName(FREE)})
    function signal:set_state_to_lights() end
    function signal:remote_trigger(name) occupied[name:ToString()] = self.ID; self.State = STOP end
    train, mine = car("7288", -5000, true), nil
    occupied = {["7288"] = 9}
    sections = placed("Sections", 0, {useky = {ForEach = function(_, visit)
        for key, value in pairs(occupied) do visit({get = function() return FName(key) end}, {get = function() return FName(tostring(value)) end}) end
    end}})
    function sections:LOK_unregister_train(name) occupied[name:ToString()] = nil end
    function sections:LOK_begin_report(section, name) occupied[name:ToString()] = section end
    local manager = placed("Manager", 0)
    function manager:LOK_unregister_train() end
    desk = placed("Desk", 0, {obratID = FName(layout), ready_for_next_train = true, waiting = 1})
    desk.waiting_list = {ForEach = function(_, visit) for index = 1, desk.waiting do visit(index) end end}
    actors = {BP_svetelna_navestidlo_A_Navestidlo_C = {signal}, BP_train_master_BASE_C = {train},
        lokalizator_manager_C = {sections}, BP_navest_manager_C = {manager}, Rint_obrat_manager_C = {desk}}
    tick({admin = admin, room = not admin and signal.State or nil}, 20)
end
local function ask(state)
    revision = revision + 1
    return {[tostring(signal.ID)] = {revision, state}}
end
local function told() return exported:match('"signal_changes":(%b{})') end

-- Another game says Stop, because a train of the computer has just passed there.
local TURNBACKS = {{8401, "84"}, {4535, "84"}, {8201, "82"}, {8250, "82"}, {8370, "83"}, {8380, "83"}, {1500, "81"}}
for _, place in ipairs(TURNBACKS) do
    begin(place[1], place[2], true)
    tick({admin = true, requests = ask(STOP)}, 40)
    assert(signal.State == OPEN, place[1] .. ": the train that has the permission is not stopped by the train of another game")
    begin(place[1], place[2], false)
    tick({room = STOP}, 40)
    assert(signal.State == OPEN, place[1] .. ": the same in the game of a guest")
    assert(told() == "{}", "and the other games do not hear of it: " .. told())
end

-- It ends as soon as the train is past the signal.
begin(8401, "84", true)
local asked = ask(STOP)
tick({admin = true, requests = asked}, 20)
train.train.x = 1500
tick({admin = true, requests = asked}, 4)
assert(signal.State == STOP, "the Stop comes behind the train")
begin(8401, "84", false)
tick({room = STOP}, 40)
train.train.x = 1500
tick({room = STOP}, 4)
assert(signal.State == STOP)

-- Or when it is gone, or does not go.
begin(8401, "84", true)
asked = ask(STOP)
tick({admin = true, requests = asked}, 20)
train.gone, actors.BP_train_master_BASE_C = true, {}
tick({admin = true, requests = asked}, 4)
assert(signal.State == STOP, "a train that has disappeared holds nothing up")
begin(8401, "84", true)
asked = ask(STOP)
tick({admin = true, requests = asked}, 1300)
assert(signal.State == STOP, "nor does one that stands there for long")
begin(8401, "84", false)
tick({room = STOP}, 1300)
assert(signal.State == STOP)
-- Such a train turns its cabs first and leaves half a minute after the signal has opened. Until then nothing
-- closes it, also when the room lends the turnback to a player meanwhile: it would stand there for ever.
for _, admin in ipairs({true, false}) do
    begin(8401, "84", admin, STOP)
    train.train.x = -1200
    signal.State = OPEN
    tick({admin = admin, room = not admin and STOP or nil, requests = admin and ask(STOP) or nil}, 160)
    local cab = car("7288", -1200, true)        -- the other cab
    actors.BP_train_master_BASE_C = {cab}
    asked = ask(STOP)
    tick({admin = admin, room = not admin and STOP or nil, requests = admin and asked or nil, routes = {["84"] = "a1", ["84="] = "1out1"}}, 600)
    assert(signal.State == OPEN, "38 s after it has opened, administrator: " .. tostring(admin))
    cab.train.x = 1500
    tick({admin = admin, room = not admin and STOP or nil, requests = admin and asked or nil, routes = {["84"] = "a1", ["84="] = "1out1"}}, 4)
    assert(signal.State == STOP, "and behind it")
end
-- At Skalka the platform belongs to the next section. While a train of the computer stands there, the signal
-- before it stays closed, whatever the platform is like in the game of the administrator.
begin(4535, "84", false, 6)
signal.additional_timeout_check_ID, occupied["7288"], train.train.x = 8401, 8401, 20000
tick({room = OPEN}, 60)
assert(signal.State == 6, "no second train to the same platform")
occupied["7288"], train.train.x = 1484, 90000
tick({room = OPEN}, 60)
assert(signal.State == OPEN, "free again")
-- One that has begun to pass is never stopped.
begin(8401, "84", true)
asked = ask(STOP)
tick({admin = true, requests = asked}, 20)
signal.locked_to_EVC, train.train.x = FName("7288"), -900
tick({admin = true, requests = asked}, 500)
assert(signal.State == OPEN, "the game itself closes the signal behind this train")

-- A train that goes away, or runs on the other track, is not the one the signal is open for.
begin(8401, "84", true)
asked = ask(STOP)
tick({admin = true, requests = asked, each = function() train.train.x = train.train.x - 40 end}, 20)
assert(signal.State == STOP, "a train that goes away")
begin(8401, "84", true)
train.train.y = 2000
tick({admin = true, requests = ask(STOP)}, 4)
assert(signal.State == STOP, "a train on another track")

-- What concerns a real player always applies at once, also later.
begin(8401, "84", true)
tick({admin = true, requests = ask(STOP), routes = {["84"] = "a1"}}, 4)
assert(signal.State == STOP, "a route lent to a player")
begin(8401, "84", false)
tick({room = STOP}, 40)
assert(signal.State == OPEN)
tick({room = STOP, routes = {["84"] = "a1"}}, 4)
assert(signal.State == STOP, "lent only while the train was coming")
begin(8401, "84", false)
tick({room = STOP}, 40)
tick({room = STOP, section = 8401}, 6)
assert(signal.State == STOP, "the train of a player is in the section")
begin(8401, "84", false)
tick({room = STOP, section = 8401}, 200)
assert(signal.State == STOP, "and it stays so")

-- So does a signal held by the dispatcher.
begin(4522, "84", false)
signal.obratove_navestidlo = false
tick({room = STOP, holds = {"4522"}}, 60)
assert(signal.State == STOP, "a train held by the dispatcher")
-- The depot too: there every route is lent.
begin(8503, "85", true)
tick({admin = true, requests = ask(STOP)}, 4)
assert(signal.State == STOP, "the depot")

-- The dispatcher of a guest opens the signal for a train of the computer: nobody else needs to know,
-- and the room must not take it back every time.
begin(4535, "84", false, STOP)
desk.ready_for_next_train, desk.waiting, signal.State = false, 0, 3   -- he was the first of those who wait
tick({room = 6}, 100)
assert(signal.State == 3 and told() == "{}", "the train of the computer gets its route: " .. signal.State .. told())
-- It passes: the Stop is not told either, and the room does not open the signal behind it.
signal.locked_to_EVC, signal.State, train.train.x = FName("7288"), 6, 0
tick({room = OPEN}, 100)
assert(signal.State == 6 and told() == "{}", "the signal stays closed behind the own train: " .. signal.State .. told())
signal.locked_to_EVC, occupied["7288"], train.train.x = FName(FREE), 4535, 3000
tick({room = OPEN}, 100)
assert(signal.State == 6, "for as long as it is in the section")
occupied["7288"] = 4550
tick({room = OPEN}, 60)
assert(signal.State == OPEN, "then the room decides again")

-- The train of the player himself: the room hears of its route as before.
begin(4535, "84", false, STOP)
mine = car("7585", -5000, false)
actors.BP_train_master_BASE_C = {mine, train}
train.train.x = -90000
local seat = {Pawn = object("Pawn", {Loco = mine})}
tick({room = 6, seat = seat}, 20)
desk.ready_for_next_train, desk.waiting, signal.State = false, 0, 3   -- he was the first of those who wait
tick({room = 6, seat = seat}, 20)
assert(signal.State == 3 and told():match('"4535":%[%d+,3%]'), "the way of the player is told: " .. told())

-- A signal of the line is opened by the game itself: every ten seconds it looks whether the track is
-- free, and at once when the train that has closed it gets behind the next one.
local opened
local function line_signal(id, admin, state)
    begin(id, "81", admin, state)
    signal.obratove_navestidlo, signal.additional_timeout_check_ID, opened = false, 0, 0
    signal.reloadNavest = function(self) self.looks(self) end
    train.train.x, occupied["7288"] = -90000, 9
end
local function taken(section)
    for _, value in pairs(occupied) do if value == section then return true end end
    return false
end
local function game_opens() signal.State, opened = OPEN, opened + 1 end
local function looks()
    if (signal.State == 5 or signal.State == 6) and not taken(signal.ID)
        and (signal.additional_timeout_check_ID == 0 or not taken(signal.additional_timeout_check_ID)) then game_opens() end
end
local function train_leaves(name)
    if signal.locked_to_EVC:ToString() == name or signal.locked_to_EVC:ToString() == FREE then
        signal.locked_to_EVC = FName(FREE)
        game_opens()
    end
end

-- Closed for the turnback of a player: nothing opens it at anybody, not for one frame.
local TURNS = {["81"] = "a1", ["81="] = "1out2"}
for _, admin in ipairs({true, false}) do
    for _, before in ipairs({OPEN, 6}) do
        line_signal(4518, admin, before)
        tick({admin = admin, room = not admin and before or nil}, 10)
        tick({admin = admin, room = not admin and before or nil, routes = TURNS}, 10)
        assert(signal.State == STOP, "red also where the yellow one was: " .. signal.State)
        opened = 0
        tick({admin = admin, room = not admin and STOP or nil, routes = TURNS, each = looks}, 400)
        train_leaves("7288")
        assert(opened == 0 and signal.State == STOP, "the game does not open a signal closed for a turnback")
        -- The route is over: everything is as it was.
        tick({admin = admin, room = not admin and STOP or nil}, 20)
        tick({admin = admin, room = not admin and OPEN or nil, each = admin and looks or nil}, 40)
        assert(signal.State == OPEN)
        assert(signal.additional_timeout_check_ID == 0 and signal.locked_to_EVC:ToString() == FREE, "the game may look again")
        for name, section in pairs(occupied) do assert(section == 9, name .. " is left in the table of the game") end
    end
end
-- The section the game asks about besides stays what it was.
line_signal(4535, true, OPEN)
signal.additional_timeout_check_ID = 8401
tick({admin = true, routes = {["84"] = "a1", ["84="] = "1in1"}}, 20)
assert(signal.State == STOP and signal.additional_timeout_check_ID ~= 8401)
tick({admin = true}, 20)
assert(signal.additional_timeout_check_ID == 8401)

-- A Stop of the room is not opened by the game of a guest all the time.
line_signal(4522, false, OPEN)
tick({room = STOP}, 60)
assert(signal.State == STOP)
opened = 0
tick({room = STOP, each = looks}, 400)
assert(opened == 0 and signal.State == STOP, "opened " .. opened .. " times")
tick({room = OPEN, each = looks}, 20)
assert(signal.State == OPEN and signal.additional_timeout_check_ID == 0, "and follows the room when it opens")
-- The same when this game has closed it first.
line_signal(4522, false, STOP)
tick({room = STOP}, 10)
opened = 0
tick({room = STOP, each = looks}, 200)
assert(opened == 0, "opened " .. opened .. " times")
-- The train that has closed it here gets behind the next signal: the Stop of the room comes back at once.
train_leaves("7288")
assert(signal.State == OPEN)
tick({room = STOP}, 2)
assert(signal.State == STOP, "at once")
-- When the room is gone, the game goes on by itself.
tick({room = STOP}, 60)
sync.tick(world, {world = {}, peers = {}, modes = {multiplayer = false}}, now, now)
assert(signal.additional_timeout_check_ID == 0, "the signals are the game's own again")
for name, section in pairs(occupied) do assert(section == 9, name) end

-- On the line too, no Stop right before a train of the computer that is just passing,
line_signal(4522, false, OPEN)
train.train.x = -3000
tick({room = STOP}, 40)
assert(signal.State == OPEN, "the train of the computer passes first")
-- but it holds nothing up when the player himself is the first who comes,
line_signal(4522, false, OPEN)
mine = car("7585", -2000, false)
actors.BP_train_master_BASE_C, train.train.x = {mine, train}, -6000
seat = {Pawn = object("Pawn", {Loco = mine})}
tick({room = STOP, seat = seat}, 60)
assert(signal.State == STOP, "the train of a player gets the Stop at once")
-- and behind such a train the room does not open the signal.
line_signal(4522, false, OPEN)
occupied["7288"], signal.State = 4522, 6
tick({room = OPEN}, 60)
assert(signal.State == 6, "no permission into a section where a train is in this game")
occupied["7288"] = 4523
tick({room = OPEN}, 60)
assert(signal.State == OPEN)
-- The game leaves the name of the last train on the signal until the next one comes. That is no reason
-- to keep it closed, or nobody would open it here any more and the trains would stop one after another.
local function named(section, x, state)
    line_signal(4522, false, OPEN)
    signal.locked_to_EVC, occupied["7288"], train.train.x, signal.State = FName("7288"), section, x, state or 6
    tick({room = OPEN}, 60)
    return signal.State
end
assert(named(4531, 300000) == OPEN, "the train is far away, however long ago it was")
assert(named(4523, 9000) == OPEN, "it is behind the next signal")
assert(named(4521, -1500, 5) == OPEN, "its name is from the last time, now it only waits for the signal")
assert(named(4521, -900) == 6, "its front is passing")
line_signal(4522, false, OPEN)      -- five cars, the first ones are far behind the signal and the last one is not
actors.BP_train_master_BASE_C = {train}
train.train.x = 8500
for index = 1, 4 do
    local wagon = car("", 8500 - 2050 * index, false)
    wagon.Loco = train
    table.insert(actors.BP_train_master_BASE_C, wagon)
end
signal.locked_to_EVC, occupied["7288"], signal.State = FName("7288"), 4521, 6
tick({room = OPEN}, 60)
assert(signal.State == 6, "its end is still passing")
occupied["7288"] = 4522
tick({room = OPEN}, 60)
assert(signal.State == 6, "and then it is in the section")
occupied["7288"], train.train.x = 4523, 90000
for index = 2, 5 do actors.BP_train_master_BASE_C[index].train.x = 90000 - 2050 * index end
tick({room = OPEN}, 60)
assert(signal.State == OPEN)

-- All the way along the line: whatever passed there before, the room opens every signal behind the train.
line_signal(4522, false, OPEN)
for lap = 1, 3 do
    for x = -9000, 60000, 1000 do
        train.train.x = x
        if x >= 0 and signal.State == OPEN and x < 1000 then signal.State, signal.locked_to_EVC = 6, FName("7288") end
        occupied["7288"] = x < 2000 and 4521 or x < 20000 and 4522 or 4523
        tick({room = x >= 20000 and OPEN or lap > 1 and x < 0 and OPEN or 6}, 4)
        assert(x < 23000 or signal.State == OPEN, "lap " .. lap .. " " .. x)
    end
end

-- The player's own train as the last name, also after a new map or a rejoin.
line_signal(4522, false, OPEN)
mine = car("7585", 90000, false)
actors.BP_train_master_BASE_C, seat = {mine, train}, {Pawn = object("Pawn", {Loco = mine})}
signal.locked_to_EVC, occupied["7585"], signal.State = FName("7585"), 4530, 6
tick({room = OPEN, seat = seat}, 200)
assert(signal.State == OPEN, "the own train is far away")

-- A guest who has become the administrator: his game opens again what the last one had closed, and as a
-- guest again he follows the next one.
line_signal(4522, false, OPEN)
signal.reloadNavest = looks
signal.locked_to_EVC, occupied["7288"], train.train.x = FName("7288"), 4531, 300000
tick({room = 6}, 60)
assert(signal.State == 6 and opened == 0)
tick({admin = true}, 200)
assert(signal.State == OPEN, "the old name does not keep it closed for the new administrator")
tick({room = 6}, 60)
assert(signal.State == 6)
tick({room = OPEN}, 60)
assert(signal.State == OPEN, "nor when he is a guest again")

-- A map that has just been loaded, still with the old name: before its trains are counted and after that.
for _, counted in ipairs({false, true}) do
    line_signal(4522, false, 6)
    signal.locked_to_EVC, occupied["7288"], train.train.x = FName("7288"), counted and 4531 or nil, 300000
    sync.reset()
    tick({room = OPEN}, 200)
    assert(signal.State == OPEN, "a new map, counted: " .. tostring(counted))
end

-- The lamps: a signal that the game has opened only for a moment is red again in the same frame.
line_signal(4522, false, STOP)
local green, playing = 0, false
signal.light_switcher = object("Switcher")
function signal.light_switcher:IsPlaying() return playing end
function signal.light_switcher:GetTimelineLength() return 1.5 end
function signal.light_switcher:SetPlaybackPosition(at) assert(at == 1.5) green, playing = 0, false end
function signal:set_state_to_lights() green, playing = 80, true end
tick({room = STOP}, 20)
signal.State, green, playing = OPEN, 8, true
tick({room = STOP}, 40)
assert(signal.State == STOP and green == 0, "no green light with Stop: " .. green)
signal.State, green, playing = OPEN, 80, false
tick({room = STOP}, 40)
assert(signal.State == STOP and playing, "one that was really open changes slowly as always")
-- The dispatcher opens the signal of a turnback for a train of the computer and forgets it. When the room
-- closes it for the route of a player, nobody would open it again: the train asks once more.
local queue, asked_again
local function platform(admin)
    begin(8401, "84", admin, STOP)
    queue, asked_again = {}, 0
    train.train.x = -1200
    local stop = placed("Station", -900, {obratMNG = desk, vazana_navest = signal})
    actors.Rint_NAI_station_C = {stop}
    desk.smer1_navest, desk.smer2_navest = signal, nil
    desk.waiting_list = {ForEach = function(_, visit)
        for key, value in pairs(queue) do visit({get = function() return key end}, {get = function() return value end}) end
    end}
    stop["smer1?"], train.Smer1 = false, false
    function stop:NAI_omng_process(who)     -- as if the train had just come there
        assert(who == train)
        queue[self], asked_again = true, asked_again + 1
    end
    return stop
end
for _, admin in ipairs({true, false}) do
    local stop = platform(admin)
    local function wait(steps, lent) tick({admin = admin, room = not admin and STOP or nil, routes = lent and {["84"] = "a1", ["84="] = "1out1"}}, steps) end
    wait(1000)
    assert(asked_again == 0, "it stands there for a while before it asks by itself")
    wait(2000, true)
    assert(asked_again == 0, "a player has the turnback")
    wait(60)
    assert(asked_again == 1, "and then it asks: " .. asked_again)
    wait(3000)
    assert(asked_again == 1, "it is in the queue")
    queue, signal.State = {}, OPEN
    tick({admin = admin, room = not admin and OPEN or nil}, 1100)
    assert(asked_again == 1, "it has got its signal and time to go")
    train.Smer1 = true
    tick({admin = admin, room = not admin and OPEN or nil}, 3000)
    assert(asked_again == 1, "it has turned its cabs already")
    train.Smer1 = false
    tick({admin = admin, room = not admin and OPEN or nil}, 1900)
    assert(asked_again == 2, "it has got its signal and does not go")
    asked_again = 1
    train.train.x, signal.State = 60000, STOP
    wait(3000)
    assert(asked_again == 1, "it is gone")
    for step = 1, 300 do train.train.x = -60000 + step * 190 wait(10) end
    assert(asked_again == 1, "it is only coming")
    stop.gone = true
end
-- The room, or the whole SDK, ends while it stands there forgotten.
local function on(steps) for _ = 1, steps do sync.tick(world, {player_id = "me"}, now, now) now = now + 50 end end
platform(false)
tick({room = STOP, routes = {["84"] = "a1"}}, 200)
on(1600)
assert(asked_again == 1, "without a room: " .. asked_again)
platform(false)
tick({room = STOP, routes = {["84"] = "a1"}}, 200)
sync.release()
assert(asked_again == 0, "it still asks by itself")
platform(false)
tick({room = STOP, routes = {["84"] = "a1"}}, 1700)
sync.release()
assert(asked_again == 1, "without the SDK: " .. asked_again)
actors.Rint_NAI_station_C = nil
io.write("BisGhost turnback signals harness passed\n")
