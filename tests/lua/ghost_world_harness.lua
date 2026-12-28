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
room({signals = {["8503"] = 3}}, false)
room({signals = {["8503"] = 5}}, false)
assert(signal.State == 5 and signal.lamps == 5, "the room closes it")
turnback.ready_for_next_train = true
room({}, true)
room({signals = {}, signal_requests = {["8503"] = {7, 3}}}, true)
assert(signal.State == 3 and signal.lamps == 3, "the administrator shows the route of a guest")
signal.State = 5
room({signals = {}, signal_requests = {["8503"] = {7, 3}}}, true)
assert(signal.State == 5, "a request is used once")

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

-- The other games: the front and the end of such a train.
signal.State, signal.passed = 1, 0
room({}, true, {section = 1505, head = 8503, busy = {}}, 60)
assert(occupied["MP.a1"] == 1505 and occupied["MP.a1.front"] == 8503 and signal.passed == 1, "both sections are taken")
room({}, true, {section = 8503, busy = {}})
assert(occupied["MP.a1"] == 8503 and occupied["MP.a1.front"] == nil)
room({}, true, nil, 140)
assert(occupied["MP.a1"] == nil)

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
io.write("BisGhost world harness passed\n")
