-- Who gets under the paving in Brno is put back, and nobody else is.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path
local said = {}
local write = print
print = function(text) said[#said + 1] = text end
FName = function(value) return value end
local function object(name, fields)
    local item = fields or {}
    function item:IsValid() return true end
    function item:GetFName() return {ToString = function() return name end} end
    function item:GetClass() return object(name) end
    return item
end
local at, falling, floor, moves = {x = 0, y = 0, z = 0}, false, true, 0
local system = object("system", {LineTraceSingle = function() return floor end})
StaticFindObject = function(path) return path:find("KismetSystemLibrary", 1, true) and system or nil end
FindAllOf = function() return {} end
FindFirstOf = function() end
local movement = object("movement", {IsFalling = function() return falling end, StopMovementImmediately = function() end,
    DisableMovement = function() end, SetMovementMode = function() end})
local capsule = object("capsule", {CapsuleHalfHeight = 84})
local pawn = object("BP_FirstPersonCharacter_C", {CharacterMovement = movement, CapsuleComponent = capsule, bIsCrouched = false, IsSitting = false,
    K2_GetActorLocation = function() return {X = at.x, Y = at.y, Z = at.z} end,
    K2_TeleportTo = function(_, p) at, moves = {x = p.X, y = p.Y, z = p.Z}, moves + 1 return true end})
local context = object("playerController_C", {Pawn = pawn, GetWorld = function() return object("world") end, GetControlRotation = function() return {Yaw = 0} end})

local landing, ground, place = require("ghost_landing"), require("brno_ground"), require("brno_place")
place.folder = script_path:match("^(.*[/\\])") .. "../../../src/bis_telemetry/static/brno/"
local o, now, safe = place.origin, 1000, {x = 1, y = 2, z = 3}
local level = ground.level
local function step(ms) now = now + (ms or 100) landing.tick(context, level and safe, false, now, false, level) end
local function stand(x, y, z) at = {x = o.x + x, y = o.y + y, z = o.z + z} end
local function begin()
    landing.reset()
    falling, floor, moves, pawn.bIsCrouched, capsule.CapsuleHalfHeight = false, true, 0, false, 84
    for _ = 1, 5 do step() end
    now = now + 10000
end

-- The heights: before the passage, in it, far away and in the wall of a house.
assert(math.abs(ground.level({x = o.x - 6300, y = o.y - 300, z = 0}) - o.z - 119) < 8)
assert(ground.level({x = o.x - 90000, y = o.y, z = 0}) == nil and ground.level({x = o.x, y = o.y + 90000, z = 0}) == nil)
assert(ground.level({x = 0, y = 0, z = 0}) == nil)

-- He walks to the passage, slides into the pit and gets stuck there, with a floor below him.
local function walk()
    stand(-5700, -300, 200)
    begin()
    for x = -5700, -6200, -25 do stand(x, -300, 126 + 84) step() end
    assert(moves == 0)
end
for _, how in ipairs({"stuck", "falling", "crouched"}) do
    walk()
    falling = how == "falling"
    if how == "crouched" then pawn.bIsCrouched, capsule.CapsuleHalfHeight = true, 50 end
    stand(-6320, -300, -18 + (how == "crouched" and 50 or 84))
    local from = now
    while moves == 0 and now - from < 3000 do step() end
    assert(moves == 1 and now - from >= 500 and now - from <= 1100, how .. " " .. (now - from))
    assert(at.x > o.x - 6200 - 1 and at.z == o.z + 126 + 84 + 5, "back on the paving")
    -- The second time at once he goes where he came to the square.
    falling = false
    stand(-6320, -300, -18 + capsule.CapsuleHalfHeight)
    for _ = 1, 12 do step() end
    assert(moves == 2 and at.x == safe.x and at.z == safe.z + 5, how)
end

-- A place in a pit is never kept, not even a shallow one.
walk()
for _ = 1, 20 do stand(-6250, -300, 90 + 84) step() end
stand(-6320, -300, -18 + 84)
for _ = 1, 12 do step() end
assert(moves == 1 and at.z == o.z + 126 + 84 + 5)

-- One moment below the ground is nothing, and neither is a chair.
walk()
stand(-6320, -300, 60)
step(500)
stand(-6200, -300, 210)
for _ = 1, 10 do step() end
assert(moves == 0)
pawn.IsSitting = true
stand(-6320, -300, 60)
for _ = 1, 20 do step() end
assert(moves == 0)
pawn.IsSitting = false

-- The whole square on foot, standing and crouched, on every floor there is to walk on; jumps are only higher.
local text = assert(io.open(place.folder .. "kolize.lua", "rb")):read("a")
local count = 0
begin()
for _, half in ipairs({84, 50}) do
    pawn.bIsCrouched, capsule.CapsuleHalfHeight = half == 50, half
    local points = text:match('jm="zem",p={([^}]*)}')
    for a, b, c in points:gmatch("([^,]+),([^,]+),([^,]+)") do
        local x, y, z = tonumber(a), tonumber(b), tonumber(c)
        local low = ground.level({x = o.x + x, y = o.y + y, z = 0})
        -- Below the houses the ground is sunken; nobody gets there.
        if low and o.z + z > low - 50 then
            stand(x, y, z + half)
            step(500) step(500) step(500)
            count = count + 1
        end
    end
end
assert(moves == 0 and count > 15000, moves .. " of " .. count)

-- In Prague nothing is asked: a deep place there is just a deep place, only the fall into nothing counts.
level = nil
stand(-6200, -300, 210)
begin()
for _ = 1, 10 do step() end
stand(-6320, -300, -400)
for _ = 1, 20 do step() end
assert(moves == 0)
falling, floor = true, false
stand(-6320, -300, -900)
step()
assert(moves == 1 and said[#said]:find("fell out of the world"))
write("BisGhost landing harness passed")
