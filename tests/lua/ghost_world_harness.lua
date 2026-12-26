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
local depot = placed("BP_vrata_C", 100, {IsOpen = false, DoorTimeline = timeline})
local function finish() depot.IsOpen, timeline.playing = not timeline.reversing, false end

local flood = placed("BP_hermetic_gate_Blueprint1_C", 200, {gate_closed = false})
function flood:open_gate_1() self.gate_closed = false end
function flood:close_gate_1() self.gate_closed = true end

local signal = placed("BP_svetelna_navestidlo_A_Navestidlo_C", 300, {ID = 8503, State = 5, lamps = 5})
function signal:set_state_to_lights() self.lamps = self.State end

local actors = {BP_vrata_C = {depot}, BP_hermetic_gate_Blueprint1_C = {flood}, BP_svetelna_navestidlo_A_Navestidlo_C = {signal}}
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
local DEPOT, FLOOD = "depot:10:2:3", "gate:20:2:3"

-- While the administrator is in the menu a guest still reports itself.
run(nil, false)
assert(exported == "", "outside a room nothing is shared")
for _ = 1, 20 do
    sync.tick(world, {world_authority = false, room = {admin = false}}, now, now)
    now = now + 50
end
assert(exported:find('"world_id":"Metromap"', 1, true), exported)

-- A guest takes over every state of the room.
run({world_id = "Metromap", signals = {["8503"] = 1}, gates = {[DEPOT] = true, [FLOOD] = false}}, false)
assert(timeline.playing and not timeline.reversing, "remote depot gate should be opening")
assert(flood.gate_closed and signal.State == 1 and signal.lamps == 1)
finish()
run({world_id = "Metromap", signals = {}, gates = {[DEPOT] = true, [FLOOD] = false}}, false)
assert(exported:find('"gate_changes":{}', 1, true), "applied remote states must not echo: " .. exported)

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
io.write("BisGhost world harness passed\n")
