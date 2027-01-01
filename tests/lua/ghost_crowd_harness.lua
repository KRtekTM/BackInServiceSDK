-- Everybody in a station sees the people made by one of the players.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path
FName = function(text) return text end

local function object(fields)
    local item = fields or {}
    item.name = item.name or "object"
    function item:IsValid() return not self.dead end
    function item:GetAddress() return tostring(self) end
    function item:GetFName() return {ToString = function() return self.name end} end
    function item:GetFullName() return "Class " .. self.name end
    return item
end
local function vector(x, y, z) return {X = x, Y = y, Z = z} end

local npcs, spawners = {}, {}
local function person(x, y, look)
    local npc = object({name = "npc", x = x, y = y, z = 0, yaw = 0, myName = look or "f090", ["isCalled?"] = false,
        ["isAttached?"] = false, ["Vystupuje?"] = false, ["vykazan?"] = false, tickets_inspection = false, running = false,
        optimization_disabled = false, fall_killer_enabled = true, log = {}})
    npc.CharacterMovement = object({Velocity = vector(0, 0, 0), BrakingFrictionFactor = 2, mode = 1, ticks = true,
        SetMovementMode = function(self, mode) self.mode = mode end,
        SetComponentTickEnabled = function(self, value) self.ticks = value end,
        IsComponentTickEnabled = function(self) return self.ticks end})
    function npc:K2_GetActorLocation() return vector(self.x, self.y, self.z) end
    function npc:K2_GetActorRotation() return {Pitch = 0, Yaw = self.yaw, Roll = 0} end
    function npc:K2_SetActorRotation(rotation) self.yaw = rotation.Yaw end
    function npc:K2_SetActorLocation(p) self.x, self.y, self.z = p.X, p.Y, p.Z end
    function npc:UserConstructionScript() self.dressed = self.myName end
    function npc:kill() self.dead = true end
    function npc:NPC1_event() self.log[#self.log + 1] = "roams" end
    function npc:vystupovat_interface() self.log[#self.log + 1] = "leaves" end
    npc["disable optimization"] = function(self) self.optimization_disabled = true end
    npcs[#npcs + 1] = npc
    return npc
end
local function living()
    local list = {}
    for _, npc in ipairs(npcs) do if not npc.dead then list[#list + 1] = npc end end
    return list
end
local function spawner(x, entrance)
    local item = object({name = "spawner", x = x, ["Station ID"] = "12", prubezny_spawner = entrance, station_closed = false,
        spawner_disabled = false, ["player_in_station?"] = false, starts = 0})
    function item:K2_GetActorLocation() return vector(self.x, 0, 0) end
    function item:playerEntered() if not self.station_closed then self.starts = self.starts + 1 end end
    function item:playerLeft() self["player_in_station?"], self.cleared = false, true end
    function item:zahajeni_provozu()
        assert(self.cleared and self["player_in_station?"], "the count of the entrance starts again")
        self.cleared = false
        if not self.station_closed then self.starts = self.starts + 1 end
    end
    spawners[#spawners + 1] = item
    return item
end
local platform, entrance, elsewhere = spawner(100, false), spawner(-3000, true), spawner(900000, false)
local function activator(x)
    return object({name = "activator", Box = object({
        K2_GetComponentLocation = function() return vector(x, 0, 0) end,
        K2_GetComponentRotation = function() return {Pitch = 0, Yaw = 90, Roll = 0} end,
        GetScaledBoxExtent = function() return vector(8000, 20000, 1500) end})})
end
local activators = {activator(0), activator(900000)}
FindAllOf = function(class)
    return class == "BASE_NPC_C" and npcs or class == "npc_spawner_C" and spawners or class == "station_activator_C" and activators or {}
end

local ue = require("ghost_unreal")
ue.object = function(path) return object({name = path}) end
require("ghost_events").read = function() return {} end
local crowd = require("ghost_crowd")
local arrivals = require("ghost_arrivals")
local world = object({name = "world"})
function world:SpawnActor(_, location, rotation)
    local npc = person(location.X, location.Y, "nobody")
    npc.z, npc.yaw, npc.CharacterMovement.ticks = location.Z, rotation.Yaw, true
    return npc
end

local HERE = "0:0"
local viewer, now, payload = {x = 0, y = 0, z = 100}, 0, nil
local function room(host, peers)
    payload = {modes = {}, config = {shared_passengers = true}, room = {}, player_id = "me", peers = peers or {},
        crowd = host and {station = HERE, host = host} or nil}
end
local function run(ms)
    for _ = 1, ms / 20 do
        now = now + 20
        crowd.tick(world, payload, viewer, now, 20)
        arrivals.tick(now)
        for _, npc in ipairs(living()) do -- the engine moves whoever has a velocity
            local v = npc.CharacterMovement.Velocity
            npc.x, npc.y = npc.x + v.X * 0.02, npc.y + v.Y * 0.02
        end
    end
end
local function rows()
    local list = {}
    for value in (crowd.export():match('"people":%[([^%]]*)%]') or ""):gmatch("[^,]+") do list[#list + 1] = assert(math.tointeger(tonumber(value))) end
    return list
end
local function peer(id, people, station)
    return {player_id = id, crowd = {station = station or HERE, looks = {"m012"}}, people = people}
end

-- Without the option nothing in the game is touched.
payload = {modes = {}, config = {shared_passengers = false}, room = {}, player_id = "me"}
run(2000)
assert(crowd.export() == "" and not platform.station_closed)

-- In a station the game waits for the relay to say who makes the people.
room(nil)
run(1500)
assert(crowd.export() == ',"crowd":{"station":"0:0","looks":[]},"people":[]', crowd.export())
assert(platform.station_closed and entrance.spawner_disabled and elsewhere.station_closed and platform.starts == 0)

-- Who joins in a full station does not tell about people who are to go in a moment:
-- the one who makes them would count everybody twice and send his own away.
person(10, 10)
run(1200)
assert(#living() == 1 and #rows() == 0, "nobody is told before the relay says who makes the people")
npcs = {}
run(600)

-- The first one there makes them, at most 50.
room("me")
run(1500)
assert(platform.starts == 1 and entrance.starts == 1 and elsewhere.starts == 0 and elsewhere.station_closed)
for index = 1, 60 do person(index * 10, 50) end
run(1200)
assert(#living() == 50 and #rows() == 50 * 8 and entrance.spawner_disabled, "at most 50: " .. #living())
for index = 1, 47 do living()[1].dead = true end
run(1200)
assert(#rows() == 3 * 8 and not entrance.spawner_disabled, "there is room again")
local id, first = rows()[1], nil
assert(crowd.tells(living()[1]) and not living()[1].optimization_disabled)
room("me", {peer("eva", {})})
run(1000)
assert(rows()[1] == id and living()[1].optimization_disabled, "people walk for the others, too")

-- Somebody boards the train of this game: the others hear that he is gone.
living()[1]["isAttached?"] = true
run(600)
local states = {}
for index = 8, #rows(), 8 do states[#states + 1] = rows()[index] end
table.sort(states)
assert(#states == 3 and states[3] == 2 and states[2] == 0)
run(6000)
assert(#rows() == 16)

-- Another train takes one of the people: its driver tells a newer revision.
local taken = rows()
room("me", {peer("eva", {taken[1], 2, 1, 300, 60, 0, 90, 0})})
run(1000)
assert(#rows() == 8 and rows()[1] == taken[9], "nobody is there twice")
assert(#living() == 3, "one waits here, one is in the train and one is a copy")
living()[1].dead = true

-- Leaving the station empties it.
viewer.x = 50000
run(1500)
assert(crowd.export() == ',"crowd":{"station":"","looks":[]},"people":[]' and #living() == 0 and platform.station_closed)

-- Coming to a station of somebody else: their people, not ours.
viewer.x, npcs = 0, {}
person(10, 10)
room("eva", {peer("eva", {7, 1, 1, 500, 0, 90, 45, 0, 8, 1, 1, 900, 0, 90, 0, 0})})
run(1500)
assert(#living() == 2 and platform.starts == 1 and platform.station_closed, #living())
local copy = living()[1].x < 700 and living()[1] or living()[2]
assert(copy.dressed == "m012" and copy["isCalled?"] == true and copy.CharacterMovement.mode == 5 and copy.yaw == 45)
assert(#rows() == 0 and crowd.tells(copy))

-- It walks to every new place without a jump.
room("eva", {peer("eva", {7, 1, 1, 560, 0, 90, 45, 0, 8, 1, 1, 900, 0, 90, 0, 0})})
run(200)
assert(copy.x > 510 and copy.x < 550, copy.x)
run(600)
assert(math.abs(copy.x - 560) < 5 and copy.CharacterMovement.Velocity.X == 0, copy.x)
assert(crowd.export():find('"people":[]', 1, true))

-- A train of this game calls the copy: it belongs to this game from then on.
copy.optimization_disabled = true
run(700)
assert(copy.CharacterMovement.mode == 1 and not copy.fall_killer_enabled)
local mine = rows()
assert(#mine == 8 and mine[1] == 7 and mine[2] == 2, crowd.export())
assert(crowd.export():find('"looks":["m012"]', 1, true))
run(2000)
assert(#living() == 2, "the old row of the other game does not bring him back")
assert(not copy.fall_killer_enabled, "a step down into the car is not a fall")
copy["isCalled?"] = false
run(600)
assert(copy.fall_killer_enabled, "who stays on the platform is guarded again")
copy["isCalled?"] = true

-- The other player goes away: his people stay and this game takes them over.
local other = living()[1] == copy and living()[2] or living()[1]
room("me", {})
run(300)
assert(not other.dead and other["isCalled?"] == false and other.log[1] == "roams" and other.CharacterMovement.mode == 1)
run(1200)
assert(#rows() == 16 and platform.starts == 1 and entrance.starts == 2, "only those who come in later are new")

-- The entrance goes on also when one player stays for long.
run(300000)
assert(entrance.starts == 3 and platform.starts == 1, entrance.starts)

-- A break of the feed changes nothing for a while.
payload = {}
run(3000)
assert(#living() == 2 and #rows() == 16)

-- Nonsense from the network makes nobody.
room("me", {peer("eva", {1, 1, 9, 0, 0, 0, 0, 0, 2, 1, 1, 0 / 0, 0, 0, 0, 0, 3, 1}), {player_id = "x", crowd = {station = HERE}}, {player_id = "y"}})
run(1000)
assert(#living() == 2)

-- Those who come in spread over the platform only in the game that makes them; the copies
-- go where that game leads them, until this game takes them over.
local function comes_in(npc)
    npc.prichazi_na_nastupiste, npc.peron_spawner = true, platform
    return npc
end
local incoming, before = comes_in(person(200, 0)), #living()
room("me", {peer("eva", {99, 1, 1, 150, 0, 0, 0, 0})})
run(2500)
assert(incoming.peron_spawner == incoming, "has arrived on the platform")
assert(#living() == before + 1 and #rows() == before * 8, "the others are told about him like before")
local theirs = comes_in(living()[#living()])
assert(theirs.dressed == "m012" and theirs["isCalled?"] == true)
run(4500)
assert(theirs.peron_spawner == platform and math.abs(theirs.x - 150) < 5, "a copy is left alone")
room("me", {})
run(4500)
assert(theirs["isCalled?"] == false and theirs.peron_spawner == theirs, "now he is of this game")
assert(#rows() == (before + 1) * 8)
incoming.dead, theirs.dead = true, true
run(600)

-- The option ends: the game has its station back with the people in it.
payload = {modes = {}, config = {shared_passengers = false}, room = {}, player_id = "me"}
run(40)
assert(crowd.export() == "" and #living() == 2 and not platform.station_closed and not elsewhere.station_closed)
assert(not entrance.spawner_disabled and entrance.starts == 4 and platform.starts == 1)

-- Back from the street above the station it is a new visit for the entrance near the hall, only for that one.
local far = spawner(-90000, true)
crowd.visit(world, {x = -2500, y = 500, z = 0}, 0)
assert(entrance.starts == 5 and far.starts == 0 and platform.starts == 1, "the entrance lets people in again")
require("ghost_events").read = function() return {"12"} end
crowd.visit(world, {x = -2500, y = 500, z = 0}, 0)
assert(entrance.starts == 5, "a closed station stays closed")
print("BisGhost crowd harness passed")
