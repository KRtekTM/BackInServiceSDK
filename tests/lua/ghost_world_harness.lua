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
StaticFindObject = function()
    return object("GameplayStatics", {GetCurrentLevelName = function() return "Metromap" end})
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
io.write("BisGhost world harness passed\n")
