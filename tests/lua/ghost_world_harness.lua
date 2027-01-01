local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\\\])") .. "?.lua;" .. package.path

local function object(name, fields)
    local item = fields or {}
    function item:IsValid() return true end
    function item:GetAddress() return tostring(self) end
    function item:GetFName() return {ToString = function() return name end} end
    return item
end
local world, package_world = object("Metromap"), object("DepotSublevel")

local function placed(name, x, fields)
    local item = object(name, fields)
    function item:K2_GetActorLocation() return {X = x, Y = 20, Z = 30} end
    -- A streamed actor's outer chain ends in its package world.
    function item:GetWorld() return package_world end
    function item:GetOuter() return object("PersistentLevel", {OwningWorld = world}) end
    return item
end

local timeline = object("DoorTimeline", {playing = false, reversing = false, position = 0})
function timeline:IsPlaying() return self.playing end
function timeline:IsReversing() return self.reversing end
function timeline:Play() self.playing, self.reversing = true, false end
function timeline:Reverse() self.playing, self.reversing = true, true end
function timeline:GetTimelineLength() return 21 end
function timeline:SetPlaybackPosition(position) self.position = position end
local depot = placed("BP_vrata_C", 100, {IsOpen = false, DoorTimeline = timeline})
depot.s_vrata_open = object("s_vrata_open", {plays = 0, Play = function(self) self.plays = self.plays + 1 end})
local function finish() depot.IsOpen, timeline.playing = not timeline.reversing, false end

local flood = placed("BP_hermetic_gate_Blueprint1_C", 200, {gate_closed = false})
local sequence = object("SequencePlayer", {GetEndTime = function() return {Time = {FrameNumber = {Value = 615}}} end})
function sequence:SetPlaybackPosition(to) self.frame = to.Frame.FrameNumber.Value end
flood.ActorSequence = object("ActorSequence", {SequencePlayer = sequence})
function flood:open_gate_1() self.gate_closed = false end
function flood:close_gate_1() self.gate_closed = true end

-- The wickets of the game have their functions the other way round.
local wicket = placed("vratka_malo_FIX_C", 400, {["Door Is Open"] = false, sounds = 0})
wicket.Timeline = object("Timeline", {playing = false, reversing = false, IsPlaying = timeline.IsPlaying, IsReversing = timeline.IsReversing,
    Play = timeline.Play, Reverse = timeline.Reverse, GetTimelineLength = function() return 1 end, SetPlaybackPosition = timeline.SetPlaybackPosition})
wicket["Open Door"] = function(self) self.sounds = self.sounds + 1 self.Timeline:Reverse() end
wicket["Close Door"] = function(self) self.sounds = self.sounds + 1 self.Timeline:Play() end
-- Their sound has no range in the game, so it is heard all over the map.
wicket["door sound"] = object("door sound", {bOverrideAttenuation = false, AttenuationOverrides = {bAttenuate = true, FalloffDistance = 3600}})
local function finish_wicket() wicket["Door Is Open"], wicket.Timeline.playing = not wicket.Timeline.reversing, false end

local signal = placed("BP_svetelna_navestidlo_A_Navestidlo_C", 300, {ID = 8503, State = 5, lamps = 5})
function signal:set_state_to_lights() self.lamps = self.State end

local actors = {BP_vrata_C = {depot}, BP_hermetic_gate_Blueprint1_C = {flood}, vratka_malo_FIX_C = {wicket}, BP_svetelna_navestidlo_A_Navestidlo_C = {signal}}
FindAllOf = function(name) return actors[name] or {} end
FindFirstOf = function(name) return (actors[name] or {})[1] end
-- Closed stations: the game instance holds their row names.
FName = function(name) return {ToString = function() return name end} end
local closed_list = {FName("12")}
function closed_list:Empty() for index = #self, 1, -1 do self[index] = nil end end
local game = object("GameInstance", {aktivni_mimoradnosti = closed_list})
local events_table = object("events", {GetRowNames = function() return {"5", "9", "12"} end})
local function station(name, id, speed)
    local item = placed(name, 0, {["Station ID"] = FName(id), NAIspeed = speed})
    function item:mimoradnosti_update() self.NAIspeed = 1600 end
    return item
end
local flora, hradcanska, other = station("flora", "5", 0), station("hrad", "12", 1600), station("other", "33", 1600)
actors.Rint_NAI_station_C = {flora, hradcanska, other}
-- One station that is loaded now and streamed out later.
local part = object("streamed", {visible = true})
function part:GetWorldAssetPackageFName() return FName("/Game/MAP/FLORA_LevelInstance_1") end
function part:IsLevelVisible() return self.visible end
world.StreamingLevels = {part}
StaticFindObject = function(path)
    if path:find("DT_Mimoradnosti", 1, true) then return events_table end
    return object("GameplayStatics", {GetCurrentLevelName = function() return "Metromap" end,
        GetGameInstance = function() return game end})
end
local exported = ""
ModRef = {SetSharedVariable = function(_, _, text) exported = text end}

local sync = require("ghost_world")
local now = 1000
local function run(state, authority)
    for _ = 1, 20 do
        sync.tick(world, {world_authority = authority, world = state}, now, now)
        now = now + 50
    end
end
local DEPOT, FLOOD, WICKET = "depot:10:2:3", "gate:20:2:3", "wicket:40:2:3"

-- While the administrator is in the menu a guest still reports itself.
run(nil, false)
assert(exported == '"signals":{"8503":5}', "outside a room only the dashboard gets the signals: " .. exported)
assert(sync.signals()["8503"] == 5, "and the map in the game")
for _ = 1, 20 do
    sync.tick(world, {world_authority = false, room = {admin = false}}, now, now)
    now = now + 50
end
assert(exported:find('"world_id":"Metromap"', 1, true), exported)

-- A guest takes over every state of the room.
run({world_id = "Metromap", signals = {["8503"] = 1}, gates = {[DEPOT] = true, [FLOOD] = false}}, false)
assert(timeline.playing and not timeline.reversing and timeline.position > 20.9, "whoever comes later finds the gate open")
assert(depot.s_vrata_open.plays == 0, "and does not hear it")
assert(sequence.frame == 612, "and a closed flood gate closed")
assert(flood.gate_closed and signal.State == 1 and signal.lamps == 1)
finish()
run({world_id = "Metromap", signals = {}, gates = {[DEPOT] = true, [FLOOD] = false}}, false)
assert(exported:find('"gate_changes":{}', 1, true), "applied remote states must not echo: " .. exported)

-- A map that is just being loaded puts the gate back: that is no change by the player.
depot.IsOpen, timeline.position = false, 0
run({world_id = "Metromap", signals = {}, gates = {[DEPOT] = true, [FLOOD] = false}}, false)
assert(exported:find('"gate_changes":{}', 1, true) and timeline.playing and not timeline.reversing and timeline.position > 20.9, "opened again: " .. exported)
finish()
-- A control that cannot be moved does not close it for the others either.
for _ = 1, 8 do
    run({world_id = "Metromap", signals = {}, gates = {[DEPOT] = true, [FLOOD] = false}}, false)
    assert(exported:find('"gate_changes":{}', 1, true), exported)
end

-- A wicket goes where the room says, with its sound when somebody moves it.
assert(wicket["door sound"].bOverrideAttenuation and wicket["door sound"].AttenuationOverrides.FalloffDistance == 1600,
    "only those nearby hear a wicket")
local function wickets(open)
    run({world_id = "Metromap", signals = {}, gates = {[DEPOT] = true, [FLOOD] = false, [WICKET] = open}}, false)
    finish_wicket()
    run({world_id = "Metromap", signals = {}, gates = {[DEPOT] = true, [FLOOD] = false, [WICKET] = open}}, false)
    assert(wicket["Door Is Open"] == open and exported:find('"gate_changes":{}', 1, true), exported)
end
wickets(true)
assert(wicket.sounds == 0, "it was open before the player came") for _ = 1, 5 do wickets(true) end
wickets(false)
wickets(true)
assert(wicket.sounds == 2)
wickets(false)

-- So does a depot gate, which the game itself only sounds from its button.
for count, open in ipairs({false, true}) do
    run({world_id = "Metromap", signals = {}, gates = {[DEPOT] = open, [FLOOD] = false}}, false)
    assert(timeline.playing and timeline.reversing ~= open and depot.s_vrata_open.plays == count, "the gate is heard both ways")
    finish()
end

-- A flood gate closed by somebody else waits here for the trains of this game, which his game does not see.
do
    local function flood_to(open, steps, move)
        for _ = 1, steps do
            for _, car in ipairs(actors.BP_train_master_BASE_C or {}) do car.train.x = car.train.x + move end
            sync.tick(world, {world_authority = false, world = {world_id = "Metromap", signals = {}, gates = {[FLOOD] = open}}}, now, now)
            assert(not exported:match('"gate_changes":{"'), "waiting is no change by the player: " .. exported)
            now = now + 50
        end
    end
    flood_to(true, 60, 0)
    assert(not flood.gate_closed)
    local body = object("train", {x = 30200})
    function body:K2_GetComponentLocation() return {X = self.x, Y = 20, Z = 30} end
    function body:K2_GetComponentRotation() return {Pitch = 0, Yaw = 0, Roll = 0} end
    local car = placed("car", 0, {["isNAI?"] = true, train = body})
    actors.BP_train_master_BASE_C = {car}
    flood_to(true, 20, 0)
    flood_to(false, 200, -100)
    assert(not flood.gate_closed, "not in front of a train that is coming")
    body.x = 3000
    flood_to(false, 100, 0)
    assert(not flood.gate_closed, "nor on one that stands at it")
    flood_to(false, 50, 100)
    assert(flood.gate_closed, "but once it has gone")
    flood_to(true, 60, 0)
    body.x = 10000
    flood_to(false, 100, 0)
    assert(flood.gate_closed, "a train that stands further away does not matter")
    flood_to(true, 60, 0)
    body.x = 3000
    flood_to(false, 20, 0)
    flood_to(true, 20, 0)
    body.x = 90000
    flood_to(true, 20, 0)
    assert(not flood.gate_closed, "opened meanwhile, so it does not close any more")
    flood_to(false, 20, 0)
    assert(flood.gate_closed)
    actors.BP_train_master_BASE_C = nil
end

-- The local player closes the depot gate; it is reported while still moving.
timeline:Reverse()
run({world_id = "Metromap", signals = {}, gates = {[DEPOT] = false, [FLOOD] = false}, gate_revisions = {[DEPOT] = 2}}, false)
assert(exported:match('"gate_changes":{"depot:10:2:3":%[%d+,false%]}'), exported)
assert(timeline.reversing)

-- The events of the room replace the local ones in a running level.
assert(exported:find('"events":["12"]', 1, true), exported)
run({world_id = "Metromap", events = {"9", "5", "unknown"}}, false)
assert(exported:find('"events":["5","9"]', 1, true), exported)
assert(flora.NAIspeed == 1600 and hradcanska.NAIspeed == 0 and other.NAIspeed == 1600, "only listed stations change")
run({world_id = "Metromap"}, false)
assert(exported:find('"events":["5","9"]', 1, true), "an older administrator leaves the events alone")
run({world_id = "Metromap", events = {}}, true)
assert(exported:find('"events":["5","9"]', 1, true), "the administrator keeps their own events")
run({world_id = "Other", events = {}}, false)
assert(exported:find('"events":["5","9"]', 1, true), "another map has its own events")
run({world_id = "Metromap", events = {}}, false)
assert(exported:find('"events":[]', 1, true) and flora.NAIspeed == 0, exported)

-- Each game draws its random events on its own. Whoever takes the room over, even while
-- the level is being loaded, keeps to its events and tells them to those who come later.
local function drawn(name) closed_list:Empty() closed_list[1] = FName(name) end
run({world_id = "Metromap", events = {"9", "5"}}, false)
drawn("12")
sync.reset()
sync.tick(world, {world_authority = true, world = {world_id = "Metromap", events = {"9", "5"}}}, now, now)
assert(exported:find('"events":["5","9"]', 1, true), "not even once its own: " .. exported)
run({world_id = "Metromap", events = {"9", "5"}}, true)
assert(exported:find('"events":["5","9"]', 1, true) and flora.NAIspeed == 1600 and hradcanska.NAIspeed == 0, exported)
-- What the administrator chose in the menu for the next level is theirs.
require("ghost_events").choose()
drawn("12")
sync.reset()
run({world_id = "Metromap", events = {"9", "5"}}, true)
assert(exported:find('"events":["12"]', 1, true), exported)
run({world_id = "Metromap", events = {}}, false)
assert(exported:find('"events":[]', 1, true), exported)

-- The clock of the room.
local time = object("GLOBAL_TIME_C", {["Current Time"] = {Ticks = 57601 * 1e7}, skies = 0})
function time:GetWorld() return world end
function time:denni_doba_to_skyboxes() self.skies = self.skies + 1 end
actors.GLOBAL_TIME_C = {time}
local function seconds() return time["Current Time"].Ticks / 1e7 end
local function clock(state, authority)
    state.world_id = "Metromap"
    for _ = 1, 100 do -- long enough to find the clock
        sync.tick(world, {world_authority = authority, world = state}, now, now)
        now = now + 50
    end
end
local at = now
clock({game_time_sec = 57900, received_ms = at, clock_received_ms = at}, false)
assert(math.abs(seconds() - 57905) < 3, "a guest follows the running room: " .. seconds())
time["Current Time"].Ticks = 57601 * 1e7
at = now
clock({game_time_sec = 57900, received_ms = at, clock_received_ms = at}, true)
assert(seconds() == 57601, "the administrator chooses the time")
clock({game_time_sec = 57900, received_ms = at, clock_received_ms = at, clock_behind = true}, true)
assert(seconds() > 57900, "after a pause the administrator catches up")
time["Current Time"].Ticks = 57601 * 1e7
clock({game_time_sec = 57900, received_ms = now - 60000}, false)
assert(seconds() == 57601, "an old message of an older SDK is not used")

-- Trains of the others are traffic for the game's own signalling.
local function map(values)
    return {ForEach = function(_, visit)
        for key, value in pairs(values) do
            visit({get = function() return FName(key) end}, {get = function() return FName(tostring(value)) end})
        end
    end}
end
local occupied = {["45456669"] = 8004, ["MP.left"] = 1505}
local sections = placed("lokalizator_manager_C", 0, {useky = map(occupied)})
function sections:LOK_unregister_train(train) occupied[train:ToString()] = nil end
function sections:LOK_begin_report(section, train) occupied[train:ToString()] = section end
local freed = {}
local manager = placed("BP_navest_manager_C", 0)
function manager:LOK_unregister_train(train) freed[train:ToString()] = true end
local turnback = placed("Rint_obrat_manager_C", 0, {obratID = FName("80"), ready_for_next_train = true})
function signal:remote_trigger(train) occupied[train:ToString()] = self.ID; self.passed = (self.passed or 0) + 1; self.State = 5 end
signal.obratove_navestidlo = true
actors.lokalizator_manager_C, actors.BP_navest_manager_C = {sections}, {manager}
actors.Rint_obrat_manager_C = {turnback}
local function room(state, authority, traffic, steps)
    state.world_id = "Metromap"
    local peers = traffic and {{player_id = "a-1", world_id = "Metromap", train = {traffic = traffic}}} or {}
    for _ = 1, steps or 20 do
        sync.tick(world, {world_authority = authority, world = state, peers = peers}, now, now)
        now = now + 50
    end
end
signal.State = 3
room({}, true, {section = 8503, busy = {}}, 120)
assert(occupied["MP.a1"] == 8503 and signal.passed == 1 and signal.State == 5, "the train passes the signal once")
assert(occupied["MP.left"] == nil and occupied["45456669"] == 8004, "only trains of a previous run are removed")
assert(exported:find('"sections":{"45456669":8004},"routing":[]', 1, true), exported)
occupied["MP.a1"] = nil
room({}, true, {section = 8503, busy = {"80"}}, 60)
assert(occupied["MP.a1"] == 8503 and signal.passed == 1, "a forgotten section is reported again")
assert(turnback.ready_for_next_train == false, "one route at a time in a track layout")
assert(exported:find('"routing":[]', 1, true), "a route of another player is not echoed")
room({}, true, {section = 8503, busy = {}})
assert(turnback.ready_for_next_train == true)
room({}, true, nil, 140)
assert(occupied["MP.a1"] == nil and freed["MP.a1"], "a player who left frees the section")

-- The dispatcher of a guest clears the signal; the administrator shows it.
signal.State = 5
room({signals = {["8503"] = 5}}, false)
turnback.ready_for_next_train, signal.State = false, 3
room({signals = {["8503"] = 5}}, false)
assert(signal.State == 3, "the answer of the dispatcher stays")
assert(exported:match('"signal_changes":{"8503":%[%d+,3%]}'), exported)
turnback.ready_for_next_train = true
-- The game of the administrator has no route of its own and may be paused or
-- just returning: its Stop must not take the route from the driver.
local asked = tonumber(exported:match('"8503":%[(%d+),3%]'))
room({signals = {["8503"] = 5}}, false, nil, 400)
assert(signal.State == 3, "an administrator without the route does not close it")
assert(tonumber(exported:match('"8503":%[(%d+),3%]')) > asked, "the route is asked for again until the room shows it")
room({signals = {["8503"] = 3}}, false, nil, 200)
assert(exported:find('"signal_changes":{}', 1, true), "a route the room shows is not asked for any more")
room({signals = {["8503"] = 5}}, false, nil, 200)
assert(signal.State == 3 and exported:match('"8503":%[%d+,3%]'), "also not when the founder of the room returns")
-- The own game cancels the route, or a train passes: from then on the room decides.
signal.State = 5
room({signals = {["8503"] = 3}}, false)
assert(signal.State == 5 and exported:match('"8503":%[%d+,5%]'), "the end of the route is told to the room")
asked = tonumber(exported:match('"8503":%[(%d+),5%]'))
room({signals = {["8503"] = 3}}, false, nil, 400)
assert(signal.State == 5 and tonumber(exported:match('"8503":%[(%d+),5%]')) > asked, "and again until the room shows it")
room({signals = {["8503"] = 5}}, false, nil, 200)
room({signals = {["8503"] = 3}}, false)
assert(signal.State == 3, "the route of somebody else")
room({signals = {["8503"] = 5}}, false)
assert(signal.State == 5 and signal.lamps == 5, "a passenger follows the room")
-- A route from the time when this game was the administrator outlives a change of administrator.
room({}, true)
turnback.ready_for_next_train, signal.State = false, 3
room({}, true)
turnback.ready_for_next_train = true
room({signals = {["8503"] = 5}}, false, nil, 200)
assert(signal.State == 3 and exported:match('"8503":%[%d+,3%]'), "the driver keeps the route")
signal.State = 5
room({signals = {["8503"] = 5}}, false, nil, 200)
room({}, true)
room({signals = {}, signal_requests = {["8503"] = {7, 3}}}, true)
assert(signal.State == 3 and signal.lamps == 3, "the administrator shows the route of a guest")
signal.State = 5
room({signals = {}, signal_requests = {["8503"] = {7, 3}}}, true)
assert(signal.State == 5, "a request is used once")

-- The route of a player who left goes back, but not in front of a moving train.
local coming = {{player_id = "b", world_id = "Metromap", train = {speed_cm_s = 900, world_position = {x = -20000, y = 20, z = 30}}}}
local function given_back(peers, steps)
    for _ = 1, steps or 20 do
        sync.tick(world, {world_authority = true, world = {world_id = "Metromap", signals = {}, signal_requests = {["8503"] = {9, 5, 1}}}, peers = peers}, now, now)
        now = now + 50
    end
end
signal.State = 3
given_back(coming)
assert(signal.State == 3, "the driver on the way keeps the signal")
coming[1].train.speed_cm_s = 0
given_back(coming)
assert(signal.State == 5 and signal.lamps == 5)

-- Two drivers: the dispatcher here answered while the other train was entering the same section.
local function refused(own_id, revision)
    for _ = 1, 20 do
        sync.tick(world, {world_authority = false, player_id = own_id, peers = {}, world = {world_id = "Metromap", signals = {["8503"] = 5},
            signal_refusals = {["8503"] = {revision, "me"}}}}, now, now)
        now = now + 50
    end
end
room({signals = {["8503"] = 5}}, false)
turnback.ready_for_next_train, signal.State = false, 3
room({signals = {["8503"] = 5}}, false)
turnback.ready_for_next_train = true
refused("somebody", 11)
assert(signal.State == 3, "no answer, or an answer to another player, takes nothing")
refused("me", 12)
assert(signal.State == 5 and signal.lamps == 5 and exported:find('"signal_changes":{}', 1, true), "the later one gets Stop and does not ask again")
turnback.ready_for_next_train, signal.State = false, 3
refused("me", 12)
turnback.ready_for_next_train = true
assert(signal.State == 3, "an old refusal does not count for a new route")
signal.State = 5
room({signals = {["8503"] = 5}}, false, nil, 200)
room({}, true)

-- A long train: its front closes the signal long before the game notes the
-- section, which happens only behind its end.
local loco = placed("Train", 0, {evidencni_cislo = FName("45456669")})
loco.Loco, loco.train = loco, object("Body", {x = signal:K2_GetActorLocation().X + 900})
function loco.train:K2_GetComponentLocation() return {X = self.x, Y = 20, Z = 30} end
function loco.train:K2_GetComponentRotation() return {Pitch = 0, Yaw = 0, Roll = 0} end
actors.BP_train_master_BASE_C = {loco}
local seat = {Pawn = object("Pawn", {Loco = loco})}
local function drive(state, steps)
    state.world_id = "Metromap"
    for _ = 1, steps do
        sync.tick(world, {world_authority = false, world = state, peers = {}}, now, now, seat)
        now = now + 50
    end
end
signal.State, signal.locked_to_EVC = 1, FName("nezamceno")
drive({signals = {["8503"] = 1}}, 20)
signal.State, signal.locked_to_EVC = 6, FName("45456669")
drive({signals = {["8503"] = 1}}, 400)
assert(signal.State == 6, "the signal stays closed over a slow or standing train")
assert(exported:find('"head":8503,"sections":{"45456669":8004}', 1, true), exported)
assert(occupied["MP.own.front"] == 8503, "the own game must not open it either")
signal.State, signal.locked_to_EVC = 4, FName("nezamceno")
drive({signals = {["8503"] = 6}}, 100)
assert(signal.State == 6 and exported:find('"head":8503', 1, true), "the game's time limit does not open it")
loco.train.x = loco.train.x - 5000
drive({signals = {["8503"] = 6}}, 60)
assert(not exported:find('"head"', 1, true) and occupied["MP.own.front"] == nil, "a train that went back leaves it")
loco.train.x = loco.train.x + 5000
signal.State = 1
drive({signals = {["8503"] = 1}}, 40)
signal.State, signal.locked_to_EVC = 6, FName("45456669")
drive({signals = {["8503"] = 1}}, 40)
assert(exported:find('"head":8503', 1, true), exported)
occupied["45456669"] = 8503
drive({signals = {["8503"] = 6}}, 20)
assert(not exported:find('"head"', 1, true) and exported:find('"45456669":8503', 1, true), exported)
drive({signals = {["8503"] = 1}}, 60)
assert(signal.State == 1, "then the room decides again")

-- The way back to the depot (ghost_depot.lua) is opened by the driver's game: while it
-- holds the dispatcher, the room is told that the signal opens, and later that it closes.
signal.State, signal.locked_to_EVC, loco.train.x = 5, FName("nezamceno"), 90000
drive({signals = {["8503"] = 5}}, 80)
turnback.ready_for_next_train = false
drive({signals = {["8503"] = 5}}, 10)
assert(exported:find('"routing":["80"]', 1, true), exported)
signal.State = 3
drive({signals = {["8503"] = 5}}, 10)
assert(signal.State == 3 and exported:find('"signal_changes":{"8503":%[%d+,3%]}'), exported)
drive({signals = {["8503"] = 3}}, 100)
signal.State, turnback.ready_for_next_train = 5, true
drive({signals = {["8503"] = 3}}, 10)
assert(signal.State == 5 and exported:find('"signal_changes":{"8503":%[%d+,5%]}'), exported)
drive({signals = {["8503"] = 5}}, 100)
-- What that driver's game exports is what holds the dispatcher in the games of the others.
turnback.ready_for_next_train = true
room({}, true, {section = 1505, busy = {"80"}}, 200)
assert(turnback.ready_for_next_train == false, "no route against the way back")
room({}, true, {section = 1505, busy = {}})
assert(turnback.ready_for_next_train == true)
room({}, true, nil, 140)
drive({signals = {["8503"] = 5}}, 100)
-- Of two signals with one number the nearer one.
local twin = placed("BP_svetelna_navestidlo_A_Navestidlo_C", 9000, {ID = 8503, State = 5})
function twin:set_state_to_lights() end
actors.BP_svetelna_navestidlo_A_Navestidlo_C = {twin, signal}
drive({signals = {}}, 100)
local near, near_key = sync.signal_at(8503, 310, 20)
local far, far_key = sync.signal_at(8503, 8000, 20)
assert(near == signal and far == twin and near_key ~= far_key and sync.signal_at(1, 0, 0) == nil)
assert(sync.signals()[far_key] == 5, "the key of the room")
actors.BP_svetelna_navestidlo_A_Navestidlo_C = {signal}
drive({signals = {}}, 100)
loco.train.x = 1200

-- The other games: the front and the end of such a train.
signal.State, signal.passed = 1, 0
room({}, true, {section = 1505, head = 8503, busy = {}}, 60)
assert(occupied["MP.a1"] == 1505 and occupied["MP.a1.front"] == 8503 and signal.passed == 1, "both sections are taken")
room({}, true, {section = 8503, busy = {}})
assert(occupied["MP.a1"] == 8503 and occupied["MP.a1.front"] == nil)
room({}, true, nil, 140)
assert(occupied["MP.a1"] == nil)

-- A train whose place its own game does not know for a moment is still where it was. Another
-- train of the same player, or none, is not.
do
    local function there(class, evc, traffic, steps)
for _ = 1, steps or 40 do
            sync.tick(world, {world_authority = true, world = {world_id = "Metromap"}, peers = {{player_id = "a-1", world_id = "Metromap",
                train = {class_name = class, evc = evc, traffic = traffic}}}}, now, now)
            now = now + 50
        end
    end
    there("T", "7", {section = 8501, head = 8520})
    assert(occupied["MP.a1"] == 8501 and occupied["MP.a1.front"] == 8520)
    there("T", "7", {}, 400)
    assert(occupied["MP.a1"] == 8501 and occupied["MP.a1.front"] == 8520, "a lost place means occupied")
    there("T", nil, {})
    assert(occupied["MP.a1"] == 8501)
    there("T", "7", {section = 8503})
    assert(occupied["MP.a1"] == 8503 and occupied["MP.a1.front"] == nil)
    there("T", "8", {})
    assert(occupied["MP.a1"] == nil, "a new train")
    there("T", "8", {section = 8502})
    there("T", "8", {section = 0})
    assert(occupied["MP.a1"] == nil, "it stands in the hall of the depot, on no section")
    there("T", "8", {section = 8503})
    there(nil, nil, {})
    assert(occupied["MP.a1"] == nil, "no train any more")
end

-- Looking for signals again must not make the known ones vanish.
local many = {}
for index = 1, 60 do
    many[index] = placed("BP_svetelna_navestidlo_A_Navestidlo_C", index * 100, {ID = 100 + index, State = 1})
end
actors.BP_svetelna_navestidlo_A_Navestidlo_C = many
room({}, true, nil, 100)
for _ = 1, 200 do
    room({}, true, nil, 1)
    local _, count = exported:match('"signals":({.-})'):gsub('":1', "")
    assert(count == 60, "all signals are always reported: " .. count)
end

-- One route at a time in the depot, see ghost_lease.lua. Only the player the room has
-- lent the layout to gets a route, the dispatchers of the others are not ready.
actors.BP_svetelna_navestidlo_A_Navestidlo_C = {}
local first = placed("BP_svetelna_navestidlo_A_Navestidlo_C", 100, {ID = 8501, State = 5, obratove_navestidlo = true})
local last = placed("BP_svetelna_navestidlo_A_Navestidlo_C", 200, {ID = 8521, State = 5, obratove_navestidlo = true})
for _, item in ipairs({first, last}) do function item:set_state_to_lights() end end
actors.BP_svetelna_navestidlo_A_Navestidlo_C = {first, last}
local desk = placed("Rint_obrat_manager_C", 0, {obratID = FName("85"), ready_for_next_train = true, player_waiting = false,
    switches = {ForEach = function(_, each) each(1, {get = function() return placed("Rint_SWITCH_C", 5000, {}) end}) end}})
actors.Rint_obrat_manager_C = {desk}
occupied["45456669"], loco.train.x = 8551, 1200
local function depot_room(routes, shown, steps, authority)
    for _ = 1, steps or 1 do
        sync.tick(world, {world_authority = authority == true, player_id = "me", routes = routes, peers = {}, room = {},
            world = {world_id = "Metromap", signals = {["8501"] = shown[1], ["8521"] = shown[2]}}}, now, now, seat)
        now = now + 50
    end
end
local function warnings() return (exported:match('"claims":(%b[])') or ""):match('"(%^%d+)"') end
local function claims()   -- without the signals the routes have opened, see opened(), and the warnings
    local list = exported:match('"claims":(%b[])')
    return list and list:gsub('"%d+@%d+",?', ""):gsub('"%^%d+",?', ""):gsub(",]", "]") or nil
end
local function opened() return (exported:match('"claims":(%b[])') or ""):match('"(%d+@%d+)"') end
depot_room({}, {5, 5}, 200)
assert(claims() == "[]" and desk.ready_for_next_train == false, "nobody has the depot, so nobody gets a route")
desk.player_waiting = true
depot_room({}, {5, 5}, 20)
assert(claims() == '["85"]', claims())
depot_room({["85"] = "other"}, {5, 5}, 20)
assert(desk.ready_for_next_train == false and claims() == '["85"]', "still waiting")
-- The game gives the flag back by itself; it must not last a single frame.
desk.ready_for_next_train = true
depot_room({["85"] = "other"}, {3, 3}, 1)
assert(desk.ready_for_next_train == false)
depot_room({["85"] = "other"}, {3, 3}, 40)
assert(first.State == 3 and last.State == 3, "the route of the other is seen here")
depot_room({["85"] = "other"}, {5, 5}, 60)
-- The connection drops out, or the room is just getting another administrator: what the room
-- has lent still holds, and the train of the other is still where it was.
local function dropout(steps, modes)
    for _ = 1, steps do
        sync.tick(world, {peers = {}, modes = modes}, now, now, seat)
        now = now + 50
    end
end
for _ = 1, 40 do
    sync.tick(world, {player_id = "me", routes = {["85"] = "other"}, room = {}, world = {world_id = "Metromap"},
        peers = {{player_id = "other", world_id = "Metromap", train = {class_name = "T", evc = "7", traffic = {section = 8520}}}}}, now, now, seat)
    now = now + 50
end
desk.ready_for_next_train = true
dropout(1, {multiplayer = true})
assert(desk.ready_for_next_train == false, "nobody gets a route meanwhile")
dropout(180, {multiplayer = true})
assert(desk.ready_for_next_train == false and claims() == '["85"]' and occupied["MP.other"] == 8520, tostring(claims()))
dropout(10)
assert(desk.ready_for_next_train == false, "nor when the SDK itself says nothing")
dropout(200, {multiplayer = true})
assert(desk.ready_for_next_train == true and occupied["MP.other"] == nil, "but not for ever")
desk.player_waiting = true
depot_room({["85"] = "other"}, {5, 5}, 60)
dropout(5, {multiplayer = false})
assert(desk.ready_for_next_train == true, "and not when he plays alone again")
depot_room({["85"] = "other"}, {5, 5}, 60)
-- It is this one's turn, but somebody has just dropped out with a train: nothing new meanwhile.
desk.ready_for_next_train = true
depot_room({["85"] = "me", ["~"] = ""}, {5, 5}, 20)
assert(desk.ready_for_next_train == false and claims() == '["85"]', tostring(claims()))
-- Now it is this one's turn, and the game sets the route at its next try.
depot_room({["85"] = "me"}, {5, 5}, 10)
assert(desk.ready_for_next_train == true)
desk.ready_for_next_train, desk.player_waiting, first.State, last.State = false, false, 3, 3
depot_room({["85"] = "me"}, {5, 5}, 10)
assert(exported:find('"8501":%[%d+,3%]') and exported:find('"8521":%[%d+,3%]') and claims() == '["85!"]', exported)
desk.ready_for_next_train = true
depot_room({["85"] = "me"}, {3, 3}, 200)
assert(claims() == '["85!"]' and first.State == 3 and last.State == 3, "until the train goes")
depot_room({["85"] = "me", ["~"] = ""}, {3, 3}, 200)
assert(claims() == '["85!"]' and first.State == 3 and last.State == 3, "what is set stays, whoever drops out")
-- On its way to the signal it counts as a train inside, so that a game that freezes now
-- does not lose the route.
for step = 1, 30 do
    loco.train.x = -30000 + step * 100
    depot_room({["85"] = "me"}, {3, 3}, 4)
end
assert(claims() == '["85#"]', claims())
depot_room({["85"] = "me"}, {3, 3}, 100)
assert(claims() == '["85!"]', "it stands again")
loco.train.x = 1200
depot_room({["85"] = "me"}, {3, 3}, 100)
-- The train passes the first signal: the rest of its route stays, however long it takes.
occupied["45456669"], first.State = 8501, 5
depot_room({["85"] = "me"}, {5, 3}, 400)
assert(claims() == '["85#"]' and last.State == 3, "nothing closes in front of the train")
occupied["45456669"] = 8520
depot_room({["85"] = "me"}, {5, 3}, 100)
assert(claims() == '["85#"]')
occupied["45456669"], last.State = 8521, 5
depot_room({["85"] = "me"}, {5, 5}, 200)
assert(claims() == "[]", "the whole train is out: the next one can go")
-- Back in the hall through a signal the game does not count, so for the game it still stands
-- where it was before. Only when it all stands in the hall the depot is free, and it takes its
-- route again when it leaves.
do
    local hall = require("ghost_own")
    local real, inside = hall.in_hall, false
    hall.in_hall = function() return inside end
    occupied["45456669"] = 8501
    depot_room({["85"] = "me"}, {5, 5}, 200)
    assert(claims() == '["85#"]' and exported:find('"45456669":8501'), "its end is still on the switches")
    inside = true
    depot_room({["85"] = "me"}, {5, 5}, 200)
    assert(claims() == "[]" and exported:find('"45456669":0'), exported)
    desk.player_waiting = true
    depot_room({}, {5, 5}, 20)
    assert(claims() == '["85"]')
    depot_room({["85"] = "me"}, {5, 5}, 10)
    desk.ready_for_next_train, desk.player_waiting, first.State, last.State = false, false, 3, 3
    depot_room({["85"] = "me"}, {5, 5}, 10)
    desk.ready_for_next_train = true
    depot_room({["85"] = "me"}, {3, 3}, 100)
    assert(claims() == '["85!"]')
    first.State, inside = 5, false
    depot_room({["85"] = "me"}, {5, 3}, 400)
    assert(claims() == '["85#"]' and last.State == 3 and exported:find('"45456669":8501'), "on its way out")
    occupied["45456669"], last.State = 8521, 5
    depot_room({["85"] = "me"}, {5, 5}, 200)
    assert(claims() == "[]")
    hall.in_hall = real
end
-- A train driven by the computer is not left without its route either.
occupied["ai"], last.State = 8520, 3
depot_room({["85"] = "me"}, {5, 3}, 200)
assert(claims() == '["85#"]' and last.State == 3)
occupied["ai"], last.State = nil, 5
depot_room({["85"] = "me"}, {5, 5}, 200)
assert(claims() == "[]")
-- It passes the first signal and stops right behind it. The game counts it to the hall until all
-- of it is out, but it is on its way: nothing closes in front of it.
occupied["45456669"], loco.train.x, desk.ready_for_next_train = 8551, -1000, false
depot_room({["85"] = "me"}, {5, 5}, 10)
first.State, last.State = 3, 3
depot_room({["85"] = "me"}, {5, 5}, 10)
desk.ready_for_next_train = true
depot_room({["85"] = "me"}, {3, 3}, 40)
loco.train.x, first.State = -760, 5
depot_room({["85"] = "me"}, {5, 3}, 400)
assert(last.State == 3 and claims() == '["85#"]', "it stands with its front behind the first signal: " .. last.State .. claims())
-- Then it is out and far along the line, and holds up nobody.
occupied["45456669"], loco.train.x = 8501, 30000
depot_room({["85"] = "me"}, {5, 3}, 100)
occupied["45456669"], last.State = 8521, 5
depot_room({["85"] = "me"}, {5, 5}, 200)
assert(claims() == "[]", claims())
-- The time to go runs out: what is left of the route closes too, and only then the depot is free.
occupied["45456669"], loco.train.x, desk.ready_for_next_train = 8551, -1200, false
depot_room({["85"] = "me"}, {5, 5}, 10)
first.State, last.State = 3, 3
depot_room({["85"] = "me"}, {5, 5}, 10)
desk.ready_for_next_train = true
depot_room({["85"] = "me"}, {3, 3}, 40)
first.State = 5
depot_room({["85"] = "me"}, {5, 3}, 40)
assert(last.State == 3 and claims() == '["85!"]')
depot_room({["85"] = "me"}, {5, 3}, 40)
assert(last.State == 5 and exported:find('"8521":%[%d+,5%]') and claims() ~= "[]", exported)
depot_room({["85"] = "me"}, {5, 5}, 120)
assert(claims() == "[]")
loco.train.x = 1200
-- Back after a dropout, the depot belongs to somebody else: the old route is over here, and
-- the room hears nothing that could close the route of the other one.
desk.ready_for_next_train = false
depot_room({["85"] = "me"}, {5, 5}, 10)
first.State, last.State = 3, 3
depot_room({["85"] = "me"}, {3, 3}, 40)
depot_room({["85"] = "other"}, {5, 5}, 10)
assert(first.State == 5 and last.State == 5 and exported:find('"signal_changes":{}', 1, true), exported)
depot_room({["85"] = "other"}, {3, 3}, 60)
assert(first.State == 3 and last.State == 3 and exported:find('"signal_changes":{}', 1, true), exported)
depot_room({["85"] = "other"}, {5, 5}, 60)
-- The game closes such a signal after its time, even right in front of a train that is coming.
do
    local function timed(item)
        item.Obrat_navest_allow_delay, item.calls = 20, 0
        function item:new_state_to_navest(state, evc)
            assert(state == 3 and evc:ToString() == "obrat")
            self.calls, self.lands = self.calls + 1, now + 500
        end
    end
    local function drive(routes, steps, move)
        for _ = 1, steps do
            loco.train.x = loco.train.x + move
            for _, item in ipairs({first, last}) do
                if item.lands and now >= item.lands then item.State, item.lands, item.closes = 3, nil, now + 20000 end
                if item.closes and now >= item.closes then item.State, item.closes = 5, nil end
            end
            depot_room(routes, {first.State, last.State}, 1)
        end
    end
    local function grant_depot()
        desk.ready_for_next_train = false
        for _, item in ipairs({first, last}) do item.State, item.closes, item.lands, item.calls = 3, now + 20000, nil, 0 end
        drive({["85"] = "me"}, 10, 0)
        desk.ready_for_next_train = true
    end
    timed(first) timed(last)
    occupied["45456669"], loco.train.x = 8551, -20000
    depot_room({["85"] = "me"}, {5, 5}, 100)
    grant_depot()
    drive({["85"] = "me"}, 440, 0)
    assert(first.State == 5 and first.calls == 0, "nobody is coming: in its usual time")
    drive({["85"] = "me"}, 200, 0)
    loco.train.x = -20000
    grant_depot()
    drive({["85"] = "me"}, 300, 0)
    drive({["85"] = "me"}, 180, 100)
    assert(first.State == 3 and last.State == 3 and first.calls == 1 and last.calls == 1, "not in front of the train")
    drive({["85"] = "me"}, 500, 0)
    assert(first.State == 5 and last.State == 5 and first.calls == 1, "it has stopped, so not for ever")
    -- The train passes in the moment before the game opens the signal again: it is closed at once.
    loco.train.x = -20000
    drive({["85"] = "me"}, 200, 0)
    grant_depot()
    drive({["85"] = "me"}, 200, 0)
    while first.calls == 0 do drive({["85"] = "me"}, 1, 50) end
    first.State, first.closes = 5, nil
    drive({["85"] = "me"}, 40, 50)
    assert(first.lands == nil and first.State == 5, "closed behind the train")
    for _, item in ipairs({first, last}) do item.State, item.Obrat_navest_allow_delay, item.new_state_to_navest = 5, nil, nil end
    occupied["45456669"], loco.train.x = 8551, 1200
    depot_room({["85"] = "other"}, {5, 5}, 200)
end
-- What the last administrator has left belongs to nobody here, and the first thing the room
-- asks the new one for is to close it.
desk.player_waiting = false
depot_room({}, {3, 3}, 60)
assert(first.State == 3 and claims() == "[]")
desk.player_waiting = true
depot_room({}, {3, 3}, 60, true)
assert(claims() == '["85"]' and first.State == 3 and last.State == 3, claims())
desk.player_waiting = false
for _ = 1, 3 do
    sync.tick(world, {world_authority = true, player_id = "me", routes = {}, peers = {}, room = {}, world = {world_id = "Metromap",
        signals = {["8501"] = 3, ["8521"] = 3}, signal_requests = {["8501"] = {91, 5}, ["8521"] = {91, 5}}}}, now, now, seat)
    now = now + 50
end
assert(first.State == 5 and last.State == 5, "at once")
dropout(5, {multiplayer = false})
-- A route from before the room began belongs to the one who opened the room.
first.State, last.State = 3, 3
depot_room({}, {5, 5}, 60, true)
assert(claims() == '["85!"]' and first.State == 3, claims())
first.State, last.State = 5, 5
-- A room of an older SDK decides nothing, there it stays as it was.
depot_room({}, {5, 5}, 200, true)
desk.ready_for_next_train, desk.player_waiting = true, true
depot_room(nil, {5, 5}, 400, true)
assert(desk.ready_for_next_train == true and not claims())
-- The turnback behind Dejvicka: free only when the last car is off the switches.
do
    local arrival = placed("BP_svetelna_navestidlo_A_Navestidlo_C", 100000, {ID = 1520, State = 5, obratove_navestidlo = true})
    local track = placed("BP_svetelna_navestidlo_A_Navestidlo_C", 90000, {ID = 8001, State = 5, obratove_navestidlo = true})
    for _, item in ipairs({arrival, track}) do function item:set_state_to_lights() end end
    actors.BP_svetelna_navestidlo_A_Navestidlo_C = {arrival, track}
    local turn = placed("Rint_obrat_manager_C", 0, {obratID = FName("80"), ready_for_next_train = true, player_waiting = false})
    local through = placed("Rint_obrat_manager_C", 0, {obratID = FName("81"), ready_for_next_train = true, player_waiting = false})
    actors.Rint_obrat_manager_C = {turn, through}
    occupied["45456669"], loco.train.x = 1519, 101000
    local function turn_room(owner, shown, steps)
        for _ = 1, steps do
            sync.tick(world, {world_authority = false, player_id = "me", routes = {["80"] = owner}, peers = {}, room = {},
                world = {world_id = "Metromap", signals = {["1520"] = shown, ["8001"] = 5}}}, now, now, seat)
            now = now + 50
        end
    end
    turn_room(nil, 5, 200)
    assert(claims() == "[]" and turn.ready_for_next_train == false and through.ready_for_next_train == true, "the others stay as they were")
    turn["Automatic?"] = true
    turn_room("other", 5, 20)
    assert(claims() == '["80"]' and turn.ready_for_next_train == false)
    turn_room("me", 5, 10)
    assert(turn.ready_for_next_train == true)
    turn["Automatic?"], turn.ready_for_next_train, arrival.State = false, false, 3
    turn_room("me", 5, 10)
    assert(claims() == '["80!"]' and exported:find('"1520":%[%d+,3%]'), exported)
    arrival.State, loco.train.x = 5, 97000
    turn_room("me", 5, 200)
    assert(claims() == '["80#"]')
    occupied["45456669"] = 8001
    turn_room("me", 5, 200)
    assert(claims() == '["80#"]', "the front is in, the rest is not")
    loco.train.x = 89000
    turn_room("me", 5, 200)
    assert(claims() == "[]", "a parked train is in nobody's way")
    -- After a call that came by itself the game leaves its flag, which must not wait for ever.
    turn["Automatic?"], turn.ready_for_next_train = true, true
    turn_room("me", 5, 20)
    turn.ready_for_next_train = false
    turn_room("me", 5, 200)
    assert(turn["Automatic?"] == false and claims() == "[]", claims())

    -- The turnbacks where trains also only pass: 4532 is a signal of the line.
    local line = placed("BP_svetelna_navestidlo_A_Navestidlo_C", 50000, {ID = 4532, State = 2})
    function line:set_state_to_lights() end
    local refused = 0
    local back = placed("Rint_obrat_manager_C", 0, {obratID = FName("83"), ready_for_next_train = true, player_waiting = false,
        ["Automatic?"] = false, ["last player navest set"] = 0, ["Player Request Navest ID"] = "4532",
        switches = {ForEach = function(_, each) each(1, {get = function() return placed("Rint_SWITCH_C", 55000, {}) end}) end}})
    back["manual obrat no"] = function() refused = refused + 1 end
    actors.BP_svetelna_navestidlo_A_Navestidlo_C, actors.Rint_obrat_manager_C = {line}, {back}
    occupied["45456669"], loco.train.x = 4531, 48000
    local function line_room(owner, steps, busy, waiting)
        for _ = 1, steps do
            sync.tick(world, {world_authority = false, player_id = "me", routes = {["83"] = owner, ["83?"] = waiting}, room = {},
                peers = {{player_id = "other", world_id = "Metromap", train = {traffic = {section = 1200, busy = busy and {"83"} or {}}}}},
                world = {world_id = "Metromap", signals = {["4532"] = 2}}}, now, now, seat)
            now = now + 50
        end
    end
    local function grant()
        back.player_waiting, back.ready_for_next_train, back["last player navest set"], line.State = false, false, 4532, 3
    end
    -- Nobody here wants a turn, so a passing train is never held up, whatever the others do.
    line_room(nil, 200)
    line_room("other", 100, true)
    assert(back.ready_for_next_train == true and claims() == "[]" and line.State == 2)
    -- A call waits for the room, in front of Stop also when the signal opens by itself.
    back.player_waiting = true
    line_room("other", 20)
    for _ = 1, 40 do
        line.State = 2
        line_room("other", 1)
        assert(line.State == 5)
    end
    assert(back.ready_for_next_train == false and claims() == '["83"]' and refused == 0)
    line_room("me", 10)
    assert(back.ready_for_next_train == true and line.State == 5, "until the route is set")
    grant()
    line_room("me", 10)
    assert(claims() == '["83!"]')
    assert(not opened(), "a signal of the line that opens by itself is not of the route")
    -- Far away, as at 1483, but already on its way: it counts as a train inside.
    for step = 1, 30 do
        loco.train.x = 10000 + step * 100
        line_room("me", 4)
    end
    assert(claims() == '["83#"]', claims())
    for step = 1, 30 do
        loco.train.x = 13000 - step * 100
        line_room("me", 4)
    end
    assert(claims() == '["83!"]', "it goes away")
    loco.train.x = 48000
    line_room("me", 100)
    -- Longer than the 20 s after which the dispatcher of the game is ready again: nothing may
    -- move the switches while the route is set.
    for _ = 1, 40 do
        back.ready_for_next_train, back["last player navest set"] = true, 0
        line_room("me", 50)
        assert(claims() == '["83!"]' and back.ready_for_next_train == false, "until the train goes")
    end
    -- Somebody waits by now, but this one is just starting: his route stays.
    loco.train.x = 48100
    line_room("me", 4, false, "other")
    loco.train.x = 48200
    line_room("me", 4, false, "other")
    assert(refused == 0 and line.State ~= 5)
    occupied["45456669"], loco.train.x = 4532, 52000
    line_room("me", 300)
    assert(claims() == '["83#"]', "not at the switch yet")
    occupied["45456669"], loco.train.x = 8320, 55500
    line_room("me", 300)
    assert(claims() == '["83#"]', "the last car is still on it")
    dropout(60, {multiplayer = true})
    line_room("me", 5)
    assert(claims() == '["83#"]', "also after a short dropout")
    loco.train.x = 60000
    line_room("me", 300)
    assert(claims() == "[]" and refused == 0)
    -- The dispatcher answers a call only when the train has long been past that signal, and a train
    -- of the computer has come there meanwhile. Nobody needs that route, so nobody waits for it.
    function line:K2_GetActorRotation() return {Pitch = 0, Yaw = 90, Roll = 0} end
    occupied["45456669"], occupied["7288"], loco.train.x = 4533, 4532, 120000
    line_room("me", 20)
    grant()
    line_room("me", 20)
    assert(claims() == "[]", claims())
    back.ready_for_next_train, back.player_waiting = true, true
    line_room(nil, 20)
    assert(claims() == "[]" and back.player_waiting == false, "nor does the call wait: " .. claims())
    line.K2_GetActorRotation = nil
    -- Also when this game has not seen it pass: the train of the computer there is not his.
    occupied["45456669"], loco.train.x = 4531, 48000
    line_room("me", 100)
    grant()
    line_room("me", 100)
    assert(claims() == '["83!"]', claims())
    occupied["45456669"], loco.train.x = 4533, 180000
    line_room("me", 200)
    assert(claims() == "[]", "he has gone another way: " .. claims())
    occupied["7288"], back.ready_for_next_train, line.State = nil, true, 2
    -- The game of somebody else is just setting a route here and the dispatcher waits for it. That is
    -- no answer: the call by itself goes on, and only a route really set for it, or the train going away, ends it.
    local function calls()
        occupied["45456669"], loco.train.x = 4531, 48000
        line_room(nil, 100)
        back["Automatic?"], back.ready_for_next_train, back["last player navest set"], line.State = true, true, 0, 2
        line_room("me", 100)
        assert(claims() == '["83"]' and back.ready_for_next_train == true, claims())
    end
    for _, busy in ipairs({false, true}) do
        calls()
        for _ = 1, 3 do
            line_room("me", 20, true)
            assert(back["Automatic?"] == true and back.ready_for_next_train == false and claims() == '["83"]', "the call is lost: " .. claims())
            line_room("me", 20)
            assert(back["Automatic?"] == true and back.ready_for_next_train == true and claims() == '["83"]', claims())
        end
        grant()
        line_room("me", 20, busy)
        assert(back["Automatic?"] == false and claims() == '["83!"]', "the call was answered: " .. claims())
        loco.train.x = 180000
        line_room("me", 100)
        assert(claims() == "[]", claims())
        calls()
        line_room("me", 20, true)
        loco.train.x = 180000
        line_room("me", 100, busy)
        assert(back["Automatic?"] == false and claims() == "[]", "he has gone away: " .. claims())
    end
    -- A train of the computer comes to the turnback and the game sets the switches for it. It forgets every
    -- call there, and the driver would wait for ever. The same when somebody else has just begun a route.
    for _, flag in ipairs({"Automatic?", "player_waiting"}) do
        for _, busy in ipairs({false, true}) do
            calls()
            back["Automatic?"], back.player_waiting = false, false
            back[flag] = true
            line_room("me", 20)
            back["Automatic?"], back.player_waiting = false, false
            line_room("me", 20, busy)
            assert(back[flag] == true and claims() == '["83"]', "the game has forgotten the call: " .. flag .. " " .. claims())
            line_room("me", 20)
            assert(back[flag] == true and back.ready_for_next_train == true, flag)
            back.player_waiting = false
            grant()
            for _ = 1, 3 do line_room("me", 20) end
            assert(back["Automatic?"] == false and back.player_waiting == false and claims() == '["83!"]', "an answered call came back: " .. claims())
            loco.train.x = 180000
            for _ = 1, 3 do line_room("me", 100) end
            assert(back["Automatic?"] == false and back.player_waiting == false and claims() == "[]", claims())
        end
    end
    -- He has gone away: nothing is put back.
    calls()
    loco.train.x = 180000
    for _ = 1, 3 do line_room("me", 100) end
    assert(back["Automatic?"] == false and claims() == "[]", "a call of somebody who has left: " .. claims())
    refused = 0
    back.ready_for_next_train, line.State = true, 2
    -- A call by itself gets its route before anybody can stop it, but the room has not lent
    -- it: Stop in the very next frame, and the dispatcher asks again.
    occupied["45456669"], loco.train.x = 4531, 48000
    line_room(nil, 20)
    back["Automatic?"] = true
    grant()
    line_room("other", 1)
    assert(refused == 1 and back["Automatic?"] == true and back.ready_for_next_train == false and line.State == 5, refused .. " " .. line.State)
    line_room("other", 100)
    assert(refused == 1 and claims() == '["83"]')
    line_room("me", 10)
    assert(back.ready_for_next_train == true)
    grant()
    line_room("me", 20)
    assert(claims() == '["83!"]' and back["Automatic?"] == false)
    -- He stands for a minute and somebody waits: Stop first, the route ends only later.
    line_room("me", 1300)
    assert(claims() == '["83!"]' and refused == 1 and line.State ~= 5, "nobody waits")
    line_room("me", 20, false, "other")
    assert(claims() == '["83!"]' and refused == 1 and line.State == 5, "Stop, but the route still holds")
    -- He started in that moment: the route is his until he stands again.
    for step = 1, 60 do
        loco.train.x = 48000 + step * 20
        line_room("me", 4, false, "other")
    end
    assert(refused == 1 and claims() == '["83#"]' and line.State == 5, claims())
    line_room("me", 120, false, "other")
    assert(refused == 2 and claims() == "[]" and back.ready_for_next_train == false and line.State == 5, claims()) -- his turn is over
    line_room("other", 100)
    assert(claims() == '["83"]' and line.State == 5)
    -- Whoever has already passed the signal keeps the route.
    line_room("me", 10)
    grant()
    line_room("me", 10)
    occupied["45456669"], loco.train.x = 4532, 53000
    line_room("me", 2000, false, "other")
    assert(refused == 2 and claims() == '["83#"]')
    -- He drives straight on: it ends behind the turnback.
    occupied["45456669"], loco.train.x = 4533, 90000
    line_room("me", 300)
    assert(claims() == "[]")
    -- And a call of somebody who has gone away in the meantime ends too.
    occupied["45456669"], loco.train.x = 4531, 48000
    line_room("other", 20)
    back.player_waiting = true
    line_room("other", 40)
    assert(claims() == '["83"]')
    loco.train.x = 200000
    line_room("other", 200)
    assert(claims() == "[]" and back.player_waiting == false)
    -- But who calls 600 m before the first switch, as at 1483, is only coming.
    loco.train.x = -5000
    line_room("other", 100)
    back.player_waiting, back.ready_for_next_train = true, true
    line_room("other", 100)
    assert(claims() == '["83"]' and back.player_waiting == true)
    loco.train.x = 48000
    line_room("me", 100)
    grant()
    line_room("me", 100)
    -- The room has lent it to somebody else during a long pause of this game: Stop at once.
    line_room("other", 3)
    assert(line.State == 5 and claims() == '["83!"]', claims())
    line_room("other", 120)
    assert(refused == 3 and claims() == '["83"]')
    loco.train.x = 200000
    line_room("other", 200)
    assert(claims() == "[]")
    -- The signal of the line was closed here only for the one who waited. The game does not
    -- open such a signal by itself, so it is told to look again when he has given up.
    local function alone(steps, authority, room_too)
        for _ = 1, steps do
            sync.tick(world, {world_authority = authority, player_id = "me", modes = {multiplayer = room_too}, routes = room_too and {} or nil, room = room_too and {} or nil,
                peers = {}, world = room_too and {world_id = "Metromap"} or {}}, now, now, seat)
            now = now + 50
        end
    end
    local looked = 0
    function line:reloadNavest() looked = looked + 1; self.State = 2 end
    occupied["45456669"], loco.train.x, line.State = 4531, 48000, 2
    alone(20, true, true)
    back.player_waiting, back.ready_for_next_train = true, true
    alone(200, true, true)
    assert(line.State == 5 and looked == 0, "closed while he waits")
    loco.train.x = 180000
    alone(10, true, true)
    assert(back.player_waiting == false and line.State == 2 and looked == 1, "open again " .. looked)
    alone(400, true, true)
    assert(looked == 1, "once is enough")
    -- The same when the room ends meanwhile.
    back.player_waiting, back.ready_for_next_train = true, true
    alone(20, true, true)
    assert(line.State == 5)
    alone(1, false, false)
    assert(line.State == 2 and looked == 2, "open again " .. looked)
    back.player_waiting = false
    alone(100, false, false)
    assert(back.player_waiting == false, "a call from the last room came back")
    -- A train that only passes against one that turns: 2in1 at Strasnicka leads from 4532 to the
    -- other track, to the place between 1486 and 1487, where the trains come by 1485.
    local along = placed("BP_svetelna_navestidlo_A_Navestidlo_C", 52000, {ID = 1486, State = 2})
    function along:set_state_to_lights() end
    function along:remote_trigger(train) occupied[train:ToString()] = self.ID self.State = 5 end
    function along:reloadNavest() if occupied["MP.other.cover"] == nil and occupied["MP.own.cover"] == nil then self.State = 2 end end
    actors.BP_svetelna_navestidlo_A_Navestidlo_C = {line, along}
    local function track(owner, code, steps, other, authority, cover)
        for _ = 1, steps do
            sync.tick(world, {world_authority = authority == true, player_id = "me", routes = {["83"] = owner, ["83="] = owner and code}, room = {},
                peers = {{player_id = "other", world_id = "Metromap", train = {class_name = "T", evc = "1", traffic = {section = other, cover = cover}}}},
                world = {world_id = "Metromap"}}, now, now, seat)
            now = now + 50
        end
    end
    occupied["45456669"], loco.train.x, line.State = 1480, -900000, 2
    back.ready_for_next_train = true
    track(nil, nil, 200, 1300, true)
    -- In the game of everybody, also of who only drives by: Stop for as long as it is lent.
    track("other", "2in1", 100, 4531, true)
    assert(along.State == 5 and line.State == 2, "only the signal that leads into the route")
    assert(#sync.closed() == 1 and sync.closed()[1] == along, "and whoever paints the lamps hears of it")
    along.State = 2
    track("other", "2in1", 1, 4531, true)
    assert(along.State == 5, "not even for a frame")
    -- The train is over there and has not passed another signal yet: its track is not free.
    track(nil, nil, 100, 4532, true, 1486)
    assert(occupied["MP.other.cover"] == 1486 and along.State == 5, "a train is behind it")
    track(nil, nil, 200, 1487, true)
    assert(occupied["MP.other.cover"] == nil and along.State == 2, "open again as soon as it is gone")
    -- Never in front of a train that is coming. It passes, and only then it is closed.
    track(nil, nil, 10, 1485, true)
    track("other", "2in1", 100, 1485, true)
    assert(along.State == 2, "somebody else is coming")
    occupied["45456669"] = 1485
    track("other", "2in1", 100, 4531, true)
    assert(along.State == 2, "this one is coming")
    occupied["45456669"] = 1486
    track("other", "2in1", 20, 4531, true)
    assert(along.State == 5)
    -- Whoever got it is gone: the room takes it back, and the line is open.
    track(nil, nil, 100, 1300, true)
    assert(along.State == 2 and #sync.closed() == 0)
    -- The same in a game that does not decide about the signals.
    track("other", "2in1", 100, 4531)
    assert(along.State == 5 and sync.closed()[1] == along)
    track(nil, nil, 100, 1300, true)
    assert(along.State == 2 and #sync.closed() == 0)
    -- The connection is lost: the same after a while.
    track("other", "2in1", 20, 4531, true)
    assert(along.State == 5)
    dropout(400, {multiplayer = true})
    assert(along.State == 2, "not closed for ever")
    -- And with the end of the room at once.
    track("other", "2in1", 20, 4531, true)
    dropout(1, {multiplayer = false})
    assert(along.State == 2)
    -- Closed only because the administrator's game showed it so. The game does not look after such
    -- a signal by itself, so whoever is the administrator next lets it look when the train is gone.
    local seen = 0
    local look = along.reloadNavest
    function along:reloadNavest() seen = seen + 1 look(self) end
    local routes = {}
    local function shown(state, steps, authority, adopting, cover, before)
        for _ = 1, steps do
            sync.tick(world, {world_authority = authority, player_id = "me", routes = routes, room = {}, modes = {multiplayer = true},
                peers = cover and {{player_id = "other", world_id = "Metromap", train = {class_name = "T", evc = "1", traffic = {section = 1300, cover = cover}}}} or {},
                world = {world_id = "Metromap", adopting = adopting, signals = {["1486"] = state, ["1485"] = before}, received_ms = now}}, now, now, seat)
            now = now + 50
        end
    end
    shown(6, 100, false, nil, 1486)
    assert(along.State == 6 and seen == 0, "the others only show it")
    shown(6, 200, true, nil, 1486)
    assert(along.State == 6 and seen > 0, "a train is still behind it")
    -- Whoever has dropped out may come back with the train.
    routes["~"] = ""
    shown(6, 300, true)
    assert(along.State >= 5, "nothing opens while somebody may come back")
    routes["~"] = nil
    shown(6, 300, true)
    assert(along.State == 2, "the train went with the last administrator")
    -- The same for a game that has just begun and takes the signals over from the room.
    shown(6, 40, true, true)
    assert(along.State == 6)
    shown(6, 300, true)
    assert(along.State == 2, "taken over and not closed for ever")
    -- With the warning before it that nobody took back.
    local ahead = placed("BP_svetelna_navestidlo_A_Navestidlo_C", 51000, {ID = 1485, State = 1, default_state = 1})
    function ahead:set_state_to_lights() end
    function ahead:reloadNavest() self.State = 1 end
    actors.BP_svetelna_navestidlo_A_Navestidlo_C = {line, along, ahead}
    shown(2, 100, false)
    routes["^1485"] = ""
    shown(6, 60, false, nil, 1486, 4)
    assert(ahead.State == 4)
    shown(6, 100, true, nil, 1486)
    assert(along.State >= 5 and ahead.State == 4, "the signal behind the train is at Stop")
    shown(6, 300, true)
    assert(along.State == 2 and ahead.State == 1, "both are open again")
    routes["^1485"] = nil
    -- Some signals show it in a map that has just begun, where nobody has driven. The game wants
    -- them so, also when the room gets another administrator or is over.
    for _, authority in ipairs({true, false, true}) do
        ahead.State = 4
        shown(2, 300, authority, nil, nil, 4)
        assert(ahead.State == 4 and not warnings(), "nobody has set it here")
    end
    alone(1, false, false)
    assert(ahead.State == 4)
    ahead.State = 1
    shown(2, 100, true)
    -- A train the game has made on the track of the turnback: the game closes the signal behind it,
    -- but only a train that came by that signal gets the warning before it.
    occupied["45456669"], along.State = 1486, 6
    shown(6, 20, true)
    assert(ahead.State == 4 and warnings() == "^1485", "a train stands there")
    occupied["45456669"], along.State = 1300, 2
    shown(6, 20, true)
    assert(ahead.State == 1)
    -- The game's own warning is left alone.
    ahead.State, along.State = 4, 5
    shown(6, 100, true)
    assert(ahead.State == 4 and along.State == 5)
    ahead.State, along.State = 1, 2
    actors.BP_svetelna_navestidlo_A_Navestidlo_C = {line, along}
    shown(2, 100, true)
    -- Who leaves such a room plays on alone, without the train of the other one.
    shown(6, 100, false, nil, 1486)
    alone(1, false, false)
    assert(along.State == 2, "open for who plays on alone")
    along.reloadNavest = look
    -- The one who wants to turn. Nothing is set before the line is closed and empty.
    occupied["45456669"], loco.train.x = 4531, 48000
    track(nil, nil, 100, 1485)
    back.player_waiting, back.player_requested_obrat_ID, back.ready_for_next_train = true, "2in1", true
    track(nil, nil, 20, 1485)
    assert(claims() == '["832in1"]', claims())
    track("me", "2in1", 200, 1485)
    assert(back.ready_for_next_train == false and along.State == 2, "a train is coming")
    track("me", "2in1", 35, 1487)
    assert(back.ready_for_next_train == false and along.State == 5, "the others have to close it first")
    track("me", "2in1", 60, 1487)
    assert(back.ready_for_next_train == true)
    -- The dispatcher does not set the route and somebody who only passes waits for it: after a
    -- while the line has priority, and only then it is this one's turn again.
    track("me", "2in1", 500, 1485)
    assert(claims() == '["832in1"]' and along.State == 5, claims())
    track("me", "2in1", 250, 1485)
    assert(claims() == "[]" and back.ready_for_next_train == false, claims())
    track(nil, nil, 20, 1485, true)
    assert(along.State == 2 and line.State == 5, "the line is open, this one waits at Stop")
    track(nil, nil, 600, 1487)
    assert(claims() == '["832in1"]', claims())
    track("me", "2in1", 80, 1487)
    assert(back.ready_for_next_train == true)
    grant()
    track("me", "2in1", 20, 1487)
    assert(claims() == '["83!2in1"]', claims())
    -- The same with a route that nobody uses.
    track("me", "2in1", 1000, 1485)
    assert(claims() == '["83!2in1"]', "a minute to go")
    track("me", "2in1", 600, 1485)
    assert(claims() == "[]" and line.State == 5 and back.ready_for_next_train == false, claims())
    track(nil, nil, 20, 1485, true)
    assert(along.State == 2)
    track(nil, nil, 600, 1487)
    track("me", "2in1", 80, 1487)
    grant()
    track("me", "2in1", 20, 1487)
    assert(claims() == '["83!2in1"]', claims())
    occupied["45456669"], loco.train.x = 4532, 55000
    track("me", "2in1", 100, 1487)
    loco.train.x = 70000
    track("me", "2in1", 200, 1487)
    assert(claims() == '["=1486"]' and occupied["MP.own.cover"] == 1486, claims())
    track(nil, nil, 100, 1487, true)
    assert(along.State == 5, "still behind the signal")
    occupied["45456669"] = 1487
    track(nil, nil, 200, 1487, true)
    assert(claims() == "[]" and occupied["MP.own.cover"] == nil and along.State == 2)
    back.player_requested_obrat_ID = nil

    actors.BP_svetelna_navestidlo_A_Navestidlo_C, actors.Rint_obrat_manager_C = {first, last}, {desk}
    occupied["45456669"], loco.train.x, desk.ready_for_next_train = 8551, 1200, true
    depot_room({}, {5, 5}, 200)
end
-- And without a room the dispatcher is given back.
-- Which signals of the line are at Stop for a route, checked against the track. The order of the
-- signals along each track, the usual direction of its trains and where the trains stand are read
-- off the map of the game, away from the platforms (at Skalka towards them). ``points`` is where
-- the track is joined to the others. Nothing here comes from the table in ghost_lease.lua.
do
    local PLACES = {
        {name = "Namesti Miru", id = "81", out = "platform",
            [1] = {"against", 1501, "platform", 1500, "points", "behind", 1499, 1498},
            [2] = {"along", 4517, 4518, "platform", 4519, "points", "behind", 4521},
            routes = {"2in1", "2in2", "1out1", "1out2", "1out2_a"}},
        {name = "Zelivskeho", id = "82", out = "platform", beside = {[3] = 8201},
            [1] = {"against", 1492, "platform", "points", 1491, "behind", 1490, 1489},
            [2] = {"along", 4526, 4527, "platform", 4528, "points", "behind", 4529},
            routes = {"2in2", "2in3", "1in3", "3out1", "3out2"}},
        {name = "Strasnicka", id = "83", out = "platform", beside = {[3] = 8340, [0] = 8370},
            [1] = {"against", 1488, "platform", "points", 1487, "behind", 1486, 1485},
            [2] = {"along", 4530, 4531, "platform", 4532, "points", "behind", 4533},
            routes = {"2in1", "2in2", "2in3", "1in0", "1in1", "1in2", "0out1", "1out1", "2out1", "3out2"}},
        -- The points are before the station: "in" leads to a platform and "out" back to the line.
        {name = "Skalka", id = "84", out = "away",
            [1] = {"against", "away", 1484, "points", "platform", 1483, "depot", 1482},
            [2] = {"along", 4534, "away", 4535, "points", "platform"},
            routes = {"2in1", "2in2", "1in1", "1out1"}},
    }
    -- The dispatcher of the game itself wants this one empty as well.
    local ALSO = {["84 1in1"] = {[4535] = true}}

    local function index(track, what)
        for at, item in ipairs(track) do if item == what then return at end end
    end
    -- The signal that is at Stop while a train is at this place of the track.
    local function behind_it(track, at)
        local step = track[1] == "along" and -1 or 1
        repeat at = at + step until type(track[at]) == "number"
        return track[at]
    end
    local function derive(place, route)
        local from, way, to = route:match("^(%d)(%a+)(%d)")
        from, to = tonumber(from), tonumber(to)
        local near, far = "platform", "behind"
        if place.out == "away" then near, far = from == 1 and "depot" or "away", "platform" end
        local starts, ends = way == "in" and near or far, way == "in" and far or near
        if place.out == "away" and way == "out" then starts, ends = "platform", "away" end
        local held, cover, why = {}, nil, {}
        local function usual(track, a, b) return (track[1] == "along") == (b > a) end
        local function touch(number, a, b, starting)
            local track = place[number]
            if not track then why[#why + 1] = "track " .. number .. " is no track of the line" return end
            a, b = index(track, a), index(track, b)
            if usual(track, a, b) and starting then
                why[#why + 1] = "track " .. number .. " in its usual direction, counted there itself"
                return
            end
            local first = track[1] == "along" and math.min(a, b) or math.max(a, b)
            local signal = behind_it(track, first)
            held[signal] = true
            why[#why + 1] = "track " .. number .. ": trains come by " .. signal
        end
        if from == to then touch(from, starts, ends, true)
        else touch(from, starts, "points", true) touch(to, "points", ends) end
        local track = place[to]
        if track and not (from == to and usual(track, index(track, starts), index(track, ends))) then
            cover = behind_it(track, index(track, ends))
        end
        -- The track the route leads to: on the line by the signal before it, beside the line by
        -- the one that leads out. Whoever goes away from the platform at Skalka is on the open line.
        local target
        if track then if ends ~= "away" then target = behind_it(track, index(track, ends)) end
        else target = place.beside[to] cover = target end
        return held, cover, table.concat(why, "; "), target
    end
    local function numbers(set)
        local list = {}
        for id in pairs(set) do list[#list + 1] = id end
        table.sort(list)
        return #list > 0 and table.concat(list, " ") or "-"
    end

    local line, here, manager = {}, nil, nil
    for _, place in ipairs(PLACES) do
        for number = 1, 2 do
            for _, id in ipairs(place[number]) do
                if type(id) == "number" and not line[id] then
                    local item = placed("BP_svetelna_navestidlo_A_Navestidlo_C", 900000, {ID = id, State = 2})
                    function item:set_state_to_lights() end
                    function item:reloadNavest() self.State = 2 end
                    function item:remote_trigger(train) occupied[train:ToString()] = id self.State = 5 end
                    line[id] = item
                end
            end
        end
    end
    local all = {}
    for _, item in pairs(line) do all[#all + 1] = item end
    actors.BP_svetelna_navestidlo_A_Navestidlo_C = all
    local other
    local function go(owner, code, steps)
        for _ = 1, steps do
            sync.tick(world, {world_authority = true, player_id = "me", room = {}, world = {world_id = "Metromap"}, peers = other and {other} or {},
                routes = {[here.id] = owner, [here.id .. "="] = owner and code}}, now, now, seat)
            now = now + 50
        end
    end
    for _, place in ipairs(PLACES) do
        here = place
        manager = placed("Rint_obrat_manager_C", 0, {obratID = FName(place.id), ready_for_next_train = true, player_waiting = false,
            ["Automatic?"] = false, ["last player navest set"] = 0, ["Player Request Navest ID"] = "1111",
            switches = {ForEach = function(_, each) each(1, {get = function() return placed("Rint_SWITCH_C", 55000, {}) end}) end}})
        manager["manual obrat no"] = function() end
        actors.Rint_obrat_manager_C = {manager}
        for _, route in ipairs(place.routes) do
            local expected, stands, why, target = derive(place, route)
            occupied["45456669"], loco.train.x = 1200, 48000
            manager.player_requested_obrat_ID = nil
            go(nil, nil, 200)
            for id, item in pairs(line) do assert(item.State == 2, place.name .. ": " .. id .. " is not open before " .. route) end
            -- In the game of who only passes.
            go("other", route, 60)
            local held = {}
            for id, item in pairs(line) do if item.State == 5 then held[id] = true end end
            for id in pairs(expected) do assert(held[id], place.name .. " " .. route .. ": " .. id .. " is open, " .. why) end
            for id in pairs(held) do
                assert(expected[id] or (ALSO[place.id .. " " .. route] or {})[id], place.name .. " " .. route .. ": " .. id .. " is closed for nothing")
            end
            -- A driver learns of it at the signal before, as with a train ahead, and no other changes.
            for id, item in pairs(line) do
                if not held[id] then
                    assert(item.State == (held[id + 1] and 4 or 2), place.name .. " " .. route .. ": " .. id .. " shows " .. item.State)
                end
            end
            -- In the game of who turns, after the train has got there and stands for long.
            go(nil, nil, 200)
            manager.player_requested_obrat_ID, manager.player_waiting, manager.ready_for_next_train = route, true, true
            if target then
                -- Somebody stands there: no route, and nobody is held up by who waits for it.
                for _, traffic in ipairs({{section = target}, {section = 1111, cover = target}}) do
                    other = {player_id = "other", world_id = "Metromap", train = {class_name = "T", evc = "1", traffic = traffic}}
                    go("me", route, 100)
                    assert(manager.ready_for_next_train == false and claims() == "[]", place.name .. " " .. route .. ": " .. target .. " is taken " .. claims())
                end
                -- He has gone on to another track, still counted to the signal he came by.
                other.train.traffic = {section = target, cover = 1112}
                go("me", route, 100)
                assert(manager.ready_for_next_train == true, place.name .. " " .. route .. ": he is not there")
                other = nil
                if line[target] then line[target].State = 2 end -- the game opens it again itself
                -- The own train is no obstacle.
                occupied["45456669"], manager.ready_for_next_train = target, true
            end
            go("me", route, 100)
            assert(manager.ready_for_next_train == true, place.name .. " " .. route .. ": no route")
            occupied["45456669"] = 1200
            manager.player_waiting, manager.ready_for_next_train, manager["last player navest set"] = false, false, 1111
            go("me", route, 20)
            occupied["45456669"], loco.train.x = 1111, 55000
            go("me", route, 60)
            loco.train.x = 80000
            go("me", route, 200)
            go(nil, nil, 1600)
            local beside = place.beside and stands == target and not place[tonumber(route:match("(%d)$"))]
            assert(occupied["MP.own.cover"] == (not beside and stands or nil) and claims() == (stands and '["=' .. stands .. '"]' or "[]"),
                place.name .. " " .. route .. ": counted at " .. tostring(occupied["MP.own.cover"]) .. " and not at " .. tostring(stands))
            occupied["45456669"] = 1200
            if os.getenv("BIS_TURNBACKS") then
                io.write(string.format("%-13s %-8s held %-10s target %-5s %s\n", place.name, route, numbers(held), target or "-", why))
            end
        end
    end
    -- Strasnicka, distances as in the map: the middle track begins at the switch 57 m behind the
    -- signal 4532 and is clear of the line behind its own signal 8340, 108 m away. The switches
    -- of the other tracks at 103 and 170 m are beside a train that stands there.
    here = PLACES[3]
    local by = placed("BP_svetelna_navestidlo_A_Navestidlo_C", 200000, {ID = 4532, State = 2})
    local out = placed("BP_svetelna_navestidlo_A_Navestidlo_C", 210800, {ID = 8340, State = 5, obratove_navestidlo = true})
    for _, item in ipairs({by, out}) do function item:set_state_to_lights() end function item:reloadNavest() self.State = 2 end end
    actors.BP_svetelna_navestidlo_A_Navestidlo_C = {by, out}
    manager = placed("Rint_obrat_manager_C", 0, {obratID = FName("83"), ready_for_next_train = true, player_waiting = false,
        ["Automatic?"] = false, ["last player navest set"] = 0, ["Player Request Navest ID"] = "4532",
        switches = {ForEach = function(_, each) for _, x in ipairs({205700, 210300, 217000}) do each(1, {get = function() return placed("Rint_SWITCH_C", x, {}) end}) end end}})
    manager["manual obrat no"] = function() end
    actors.Rint_obrat_manager_C = {manager}
    occupied["45456669"], loco.train.x = 4531, 195000
    go(nil, nil, 200)
    manager.player_requested_obrat_ID, manager.player_waiting, manager.ready_for_next_train = "2in3", true, true
    go("me", "2in3", 100)
    manager.player_waiting, manager.ready_for_next_train, manager["last player navest set"] = false, false, 4532
    go("me", "2in3", 20)
    occupied["45456669"], loco.train.x = 4532, 205700
    go("me", "2in3", 40)
    loco.train.x = 211700
    go("me", "2in3", 400)
    assert(claims() == '["83#2in3"]', "the end of its last car is still before the signal: " .. claims())
    loco.train.x = 212000
    go("me", "2in3", 200)
    assert(claims() == '["=8340"]', "it stands clear: " .. claims())
    go(nil, nil, 2400)
    assert(claims() == '["=8340"]', "also after two minutes")
    -- The game counts it elsewhere after the change of the cab: it still stands there.
    occupied["45456669"] = 8320
    go(nil, nil, 100)
    assert(claims() == '["=8340"]')
    loco.train.x = 211000
    go(nil, nil, 100)
    assert(claims() == "[]", "it leaves " .. claims())

    -- A train that the game has made on the turnback track is counted behind the signal in front of
    -- which it stands, 8370. It has not passed it, so what holds for the others holds for it too.
    local exit = placed("BP_svetelna_navestidlo_A_Navestidlo_C", 200000, {ID = 8370, State = 5, obratove_navestidlo = true})
    function exit:K2_GetActorRotation() return {Pitch = 0, Yaw = 90, Roll = 0} end
    function exit:set_state_to_lights() end
    local before_line = line[1487]
    before_line.State = 2
    actors.BP_svetelna_navestidlo_A_Navestidlo_C = {exit, before_line}
    local again = 0
    manager = placed("Rint_obrat_manager_C", 0, {obratID = FName("83"), ready_for_next_train = true, player_waiting = false,
        ["Automatic?"] = false, ["last player navest set"] = 0, ["Player Request Navest ID"] = "8370",
        switches = {ForEach = function(_, each) for _, x in ipairs({197500, 203000}) do each(1, {get = function() return placed("Rint_SWITCH_C", x, {}) end}) end end}})
    manager["manual obrat no"] = function() again = again + 1 end
    actors.Rint_obrat_manager_C = {manager}
    local function call_out()
        occupied["45456669"], loco.train.x = 8370, 197000
        manager.player_requested_obrat_ID, manager.player_waiting, manager.ready_for_next_train = "0out1", true, true
        go("me", "0out1", 100)
        manager.player_waiting, manager.ready_for_next_train, manager["last player navest set"] = false, false, 8370
        go("me", "0out1", 10)
        exit.State = 3          -- half a second after the route
        go("me", "0out1", 20)
    end
    go(nil, nil, 200)
    call_out()
    assert(claims():find('"83[!#]0out1"') and exit.State == 3, claims())
    -- Nobody waits, so it stays his. Then a train comes along the line.
    go("me", "0out1", 1300)
    assert(claims():find('"83[!#]0out1"') and before_line.State == 5, claims())
    other = {player_id = "other", world_id = "Metromap", train = {class_name = "T", evc = "1", traffic = {section = 1486}}}
    go("me", "0out1", 200)
    assert(exit.State == 5 and again == 1 and claims() == "[]", "he does not go: " .. claims() .. " " .. exit.State)
    go(nil, nil, 20)
    assert(before_line.State == 2, "the line is open")
    -- And while he waits, his signal stays at Stop, whatever opens it.
    exit.State = 3
    go(nil, nil, 2)
    assert(exit.State == 5, "two routes at once")
    other = nil
    go(nil, nil, 600)
    -- He goes: from the signal on the route is his until the last car is off the switches.
    call_out()
    for x = 197000, 199800, 100 do loco.train.x = x go("me", "0out1", 2) end
    exit.State = 5
    other = {player_id = "other", world_id = "Metromap", train = {class_name = "T", evc = "1", traffic = {section = 1486}}}
    go("me", "0out1", 2000)
    assert(claims() == '["83#0out1"]' and again == 1, "he is on the switches " .. claims())
    loco.train.x = 210000
    go("me", "0out1", 200)
    assert(claims() == '["=1487"]', claims())
    other = nil
    occupied["45456669"] = 1200
    go(nil, nil, 200)

    -- Zelivskeho from the platform to the middle track: its signal 8201 is just as far behind the
    -- signal 8250 as the train is long. So the game never counts the train behind 8250.
    here = PLACES[2]
    local into = placed("BP_svetelna_navestidlo_A_Navestidlo_C", 200000, {ID = 8250, State = 5, obratove_navestidlo = true})
    local beside = placed("BP_svetelna_navestidlo_A_Navestidlo_C", 210000, {ID = 8201, State = 5, obratove_navestidlo = true})
    for _, item in ipairs({into, beside}) do
        function item:K2_GetActorRotation() return {Pitch = 0, Yaw = 90, Roll = 0} end
        function item:set_state_to_lights() end
    end
    actors.BP_svetelna_navestidlo_A_Navestidlo_C = {into, beside}
    manager = placed("Rint_obrat_manager_C", 0, {obratID = FName("82"), ready_for_next_train = true, player_waiting = false,
        ["Automatic?"] = false, ["last player navest set"] = 0, ["Player Request Navest ID"] = "8250",
        switches = {ForEach = function(_, each) for _, x in ipairs({203000, 209000}) do each(1, {get = function() return placed("Rint_SWITCH_C", x, {}) end}) end end}})
    manager["manual obrat no"] = function() end
    actors.Rint_obrat_manager_C = {manager}
    occupied["45456669"], loco.train.x = 1491, 195000
    go(nil, nil, 200)
    manager.player_requested_obrat_ID, manager.player_waiting, manager.ready_for_next_train = "1in3", true, true
    go("me", "1in3", 100)
    manager.player_waiting, manager.ready_for_next_train, manager["last player navest set"] = false, false, 8250
    go("me", "1in3", 10)
    into.State = 3
    go("me", "1in3", 20)
    for x = 195000, 215000, 100 do
        loco.train.x = x
        if x == 199500 then into.State = 5 end
        if x == 208500 then occupied["45456669"] = 8201 end
        go("me", "1in3", 4)
        if x < 210000 then assert(claims() == '["82#1in3"]' or x < 199500, x .. " " .. claims()) end
    end
    go("me", "1in3", 400)
    assert(claims() == "[]", "it has arrived: " .. claims())
    -- The map has a second signal 8551 in the depot that always shows a free track and belongs to
    -- no route. The administrator's game must not take it for one.
    local leftover = placed("BP_svetelna_navestidlo_A_Navestidlo_C", 900000, {ID = 8551, State = 1, default_state = 1, obratove_navestidlo = false})
    function leftover:set_state_to_lights() end
    actors.BP_svetelna_navestidlo_A_Navestidlo_C = {into, beside, leftover}
    here = {id = "85"}
    manager.obratID = FName("85")
    -- A new room, in which this player has been the administrator from the start.
    for _ = 1, 10 do sync.tick(world, {modes = {multiplayer = false}, peers = {}}, now, now, seat) now = now + 50 end
    for _ = 1, 400 do
        go(nil, nil, 1)
        assert(claims() == "[]" and leftover.State == 1, "nobody has a route in the depot: " .. claims())
    end
    manager.obratID, here = FName("82"), PLACES[2]
    occupied["45456669"] = 1200
    go(nil, nil, 200)

    -- The game closes the signals of these turnbacks after their time too, but not in front of a
    -- train that has this route and is coming.
    for place, id in pairs({[2] = 8201, [3] = 8340, [4] = 1483}) do
        here = PLACES[place]
        local route = ({"", "3out1", "3out2", "1in1"})[place]
        local calls, lands, closes = 0, nil, nil
        local signal = placed("BP_svetelna_navestidlo_A_Navestidlo_C", 300000, {ID = id, State = 5, obratove_navestidlo = true, Obrat_navest_allow_delay = 20})
        function signal:set_state_to_lights() end
        function signal:remote_trigger(train) occupied[train:ToString()] = id self.State = 5 end
        function signal:new_state_to_navest(state, evc)
            assert(state == 3 and evc:ToString() == "obrat")
            calls, lands = calls + 1, now + 500
        end
        actors.BP_svetelna_navestidlo_A_Navestidlo_C = {signal}
        manager = placed("Rint_obrat_manager_C", 0, {obratID = FName(here.id), ready_for_next_train = true, player_waiting = false,
            ["Automatic?"] = false, ["last player navest set"] = 0, ["Player Request Navest ID"] = tostring(id),
            switches = {ForEach = function(_, each) each(1, {get = function() return placed("Rint_SWITCH_C", 301000, {}) end}) end}})
        manager["manual obrat no"] = function() end
        actors.Rint_obrat_manager_C = {manager}
        local function drive(owner, code, steps, move)
            for _ = 1, steps do
                loco.train.x = loco.train.x + move
                if lands and now >= lands then signal.State, lands, closes = 3, nil, now + 20000 end
                if closes and now >= closes then signal.State, closes = 5, nil end
                go(owner, code, 1)
            end
        end
        local function set_route()
            loco.train.x, occupied["45456669"] = 270000, 1200
            manager.player_requested_obrat_ID, manager.player_waiting, manager.ready_for_next_train = nil, false, true
            drive(nil, nil, 200, 0)
            manager.player_requested_obrat_ID, manager.player_waiting = route, true
            drive("me", route, 100, 0)
            assert(manager.ready_for_next_train == true, id .. ": no route")
            manager.player_waiting, manager.ready_for_next_train, manager["last player navest set"] = false, false, id
            signal.State, calls, lands, closes = 3, 0, nil, now + 20000
        end
        set_route()
        -- As the game does it: the signal opens half a second after the route is given.
        signal.State, closes, lands = 5, nil, now + 500
        drive("me", route, 40, 0)
        assert(opened() == here.id .. "@" .. id, "the room closes it when this player is gone " .. exported)
        drive("me", route, 400, 0)
        assert(signal.State == 5 and calls == 0, id .. ": nobody is coming")
        assert(not opened(), "closed already")
        set_route()
        drive("me", route, 300, 0)
        drive("me", route, 180, 100)
        assert(signal.State == 3 and calls == 1, id .. ": not in front of the train")
        -- The room gives the turnback to somebody else in the moment before the game opens the
        -- signal again: it stays at Stop. At 1483 because it covers a train that turns there.
        set_route()
        drive("me", route, 230, 0)
        for _ = 1, 100 do if calls == 0 then drive("me", route, 1, 50) end end
        assert(calls == 1 and lands, id)
        drive("other", "2in1", 1, 0)
        local shown = 0
        for _ = 1, 100 do
            drive("other", "2in1", 1, 0)
            if signal.State ~= 5 then shown = shown + 1 end
        end
        assert(signal.State == 5 and shown <= 2, id .. ": open for somebody else " .. shown)
        assert(calls == 1, "not again")
        occupied["MP.other"] = nil
    end

    go(nil, nil, 200)
    actors.BP_svetelna_navestidlo_A_Navestidlo_C, actors.Rint_obrat_manager_C = {first, last}, {desk}
    occupied["45456669"], loco.train.x, desk.ready_for_next_train = 8551, 1200, true
    depot_room({}, {5, 5}, 200)
end
depot_room({}, {5, 5}, 10)
assert(desk.ready_for_next_train == false)
sync.tick(world, {world = {}, peers = {}, modes = {multiplayer = false}}, now, now, seat)
assert(desk.ready_for_next_train == true, "alone nothing changes")
io.write("BisGhost world harness passed\n")
