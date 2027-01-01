-- The train the game puts ready for the player goes away in a room, all others stay.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path

local world = {IsValid = function() return true end, GetAddress = function() return "world" end}
local level = {IsValid = function() return true end, OwningWorld = world}
local function object(name, fields, class)
    local item = fields or {}
    function item:GetClass() return {IsValid = function() return true end, GetFName = function() return {ToString = function() return class or "Class" end} end} end
    function item:IsValid() return not self.dead end
    function item:GetAddress() return tostring(self) end
    function item:GetFName() return {ToString = function() return name end} end
    function item:GetOuter() return level end
    function item:GetWorld() return world end
    return item
end
FName = function(name) return {ToString = function() return name end} end
StaticFindObject = function() return nil end
local cars = {}
FindAllOf = function(name)
    if name ~= "BP_train_master_BASE_C" then return {} end
    local out = {}
    for _, car in ipairs(cars) do if not car.dead then out[#out + 1] = car end end
    return out
end
FindFirstOf = function() return nil end
print = function() end

local ECS, OTHER, WAGON = "BP_Train_Master_TM_NewOVRDRW_V2_C", "BP_Train_8171_C", "BP_Train_8171_vagon_C"
local deleted
local function train(x, fields, class, linked)
    local made = {}
    for index = 1, 3 do
        local car = object("car" .. #cars, {["isNAI?"] = false}, index == 2 and WAGON or class or ECS)
        for key, value in pairs(fields or {}) do car[key] = value end
        car.train = object("body")
        function car.train:K2_GetComponentLocation() return {X = x + index * 2000, Y = 0, Z = 0} end
        function car.train:K2_GetComponentRotation() return {Pitch = 0, Yaw = 0, Roll = 0} end
        function car:deleteTrain() deleted = deleted + 1 for _, one in ipairs(made) do one.dead = true end end
        made[index], cars[#cars + 1] = car, car
        if linked ~= false or index == 2 then car.Loco = made[1] end
    end
    return made[1]
end
local first, own = require("ghost_first"), require("ghost_own")
local walker = object("walker", {at = {X = -90000, Y = 0, Z = 90}})
function walker:K2_GetActorLocation() return self.at end
local context = object("controller", {Pawn = walker})
local now, in_room, busy = 0, true, false
local function run(seconds) for _ = 1, seconds * 10 do now = now + 100 first.tick(world, context, in_room, busy, now) end end
local function fresh()
    cars, deleted, in_room, busy = {}, 0, true, false
    context.Pawn, walker.at = walker, {X = -90000, Y = 0, Z = 90}
    own.reset() first.reset()
end

-- Alone nothing happens.
fresh()
local ready = train(0)
in_room = false
run(60)
assert(not ready.dead)

-- In a room it goes, whatever the game says of who called it; the trains of the game and other kinds stay.
for _, called in ipairs({false, true}) do
    for _, linked in ipairs({true, false}) do
        fresh()
        ready = train(0, {isSpawnedByPlayer = called}, ECS, linked)
        local computer, other = train(50000, {["isNAI?"] = true}), train(90000, nil, OTHER)
        busy = true
        run(5)
        assert(deleted == 0, "not while the map is loading")
        busy = false
        run(5)
        assert(ready.dead and not computer.dead and not other.dead and deleted == 1)
        -- The one the player calls later stays.
        run(15)
        local called_later = train(0, {isSpawnedByPlayer = called})
        run(60)
        assert(not called_later.dead, "the player's new train")
    end
end

-- The game says only a moment later that a train is its own.
fresh()
ready = train(0)
run(1)
for _, car in ipairs(cars) do car["isNAI?"] = true end
run(30)
assert(not ready.dead)

-- Nobody loses the train they stand in or drive.
fresh()
ready = train(0)
walker.at = {X = 2000, Y = 0, Z = 200}
run(30)
assert(not ready.dead, "he stands inside")
walker.at = {X = -90000, Y = 0, Z = 90}
run(2)
assert(ready.dead)
fresh()
ready = train(0)
context.Pawn = ready
run(5)
context.Pawn = walker
run(60)
assert(not ready.dead, "it is his now")

-- Who enters a room in the middle of a game keeps the train he has called.
fresh()
in_room = false
run(60)
local called = train(0, {isSpawnedByPlayer = true})
ready = train(40000)
in_room = true
run(10)
assert(not called.dead and ready.dead)
-- A dropout later does not begin it again.
run(20)
local another = train(80000)
in_room = false run(5) in_room = true
run(30)
assert(not another.dead)

io.write("BisGhost first train harness passed\n")
