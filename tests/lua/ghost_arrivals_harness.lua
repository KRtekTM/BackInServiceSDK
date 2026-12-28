-- People who come into a station spread over the platform instead of one crowd.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path

local function object(name, fields)
    local item = fields or {}
    function item:IsValid() return not self.dead end
    function item:GetAddress() return name end
    function item:K2_GetActorLocation() return {X = self.x, Y = self.y or 0, Z = self.z or 0} end
    return item
end
local people = {}
FindAllOf = function(class) return class == "BASE_NPC_C" and people or nil end
local arrivals = require("ghost_arrivals")
local spawner, stops = object("spawner", {x = 0, z = 50}), 0
local function person(name, x, fields)
    local npc = object(name, fields)
    npc.x, npc.peron_spawner = x, spawner
    if npc.prichazi_na_nastupiste == nil then npc.prichazi_na_nastupiste = true end
    local controller = object(name .. " controller")
    function controller:StopMovement() stops = stops + 1 end
    function npc:GetController() return controller end
    people[#people + 1] = npc
    return npc
end
local now = 10000
local function tick() now = now + 2000; arrivals.tick(now) end

-- They walk from the stairs 60 m away, 3 m between two looks of the mod.
math.randomseed(1)
for index = 1, 40 do person("p" .. index, 6000) end
for _ = 1, 25 do
    tick()
    for _, npc in ipairs(people) do if npc.peron_spawner == spawner then npc.x = npc.x - 300 end end
end
local closest, farthest, total = 1e9, 0, 0
for _, npc in ipairs(people) do
    assert(npc.peron_spawner == npc, "everybody has arrived")
    closest, farthest, total = math.min(closest, npc.x), math.max(farthest, npc.x), total + 1
end
assert(farthest - closest > 1200 and farthest < 2000, "spread over the platform")
assert(stops == total, "each stopped once")

-- Those who are not on their way to the platform are left alone.
people, stops = {}, 0
local others = {
    person("roaming", 100, {prichazi_na_nastupiste = false}), person("called", 100, {["isCalled?"] = true}),
    person("in a train", 100, {["isAttached?"] = true}), person("ticket", 100, {tickets_inspection = true}),
    person("running", 100, {running = true}), person("upstairs", 100, {z = 700}), person("far", 2500), person("gone", 100, {dead = true}),
}
for _ = 1, 5 do tick() end
for _, npc in ipairs(others) do assert(npc.peron_spawner == spawner, "left alone") end
assert(stops == 0)

-- Those who already push in the crowd get out of it, too; not in every frame.
people = {}
local stuck = person("stuck", 100)
arrivals.tick(now + 10)
assert(stuck.peron_spawner == spawner)
tick()
assert(stuck.peron_spawner == stuck and stops == 1)
print("BisGhost arrivals harness passed")
