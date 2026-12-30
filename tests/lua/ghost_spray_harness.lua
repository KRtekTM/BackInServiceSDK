-- The player's own marker and can: the keys, the shaking, the torch in the
-- other hand and what the SDK is told.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path
FName = function(text) return text end

local function object(name, fields)
    local item = fields or {}
    item.name = name
    function item:IsValid() return not self.dead end
    function item:GetAddress() return tostring(self) end
    function item:GetFName() return {ToString = function() return name end} end
    function item:GetClass() return object(name) end
    return item
end
StaticFindObject = function(path) return object(path) end

local can, hiss, spray = require("ghost_can"), require("ghost_hiss"), require("ghost_spray")
local made, sounds = {}, {hiss = 0, write = 0, shake = 0}
function can.create(_, look)
    local item = object("tool", {RootComponent = object("root"), look = look})
    function item.RootComponent:SetMobility() end
    function item.RootComponent:K2_SetRelativeLocationAndRotation() end
    function item:K2_AttachToComponent() return true end
    function item:K2_SetActorRelativeLocation(at) self.at = at end
    function item:K2_SetActorRelativeRotation() end
    function item:K2_DestroyActor() self.dead = true end
    made[#made + 1] = item
    return item
end
function hiss.rattle() sounds.shake = sounds.shake + 1 end
function hiss.still() end
function hiss.write() sounds.write = sounds.write + 1 end
function hiss.start() sounds.hiss = sounds.hiss + 1; return "playing" end
function hiss.stop() end
local asked
function spray.aim(_, _, _, _, _, _, _, _, tool)
    asked = tool
    return {place = {point = {x = 50, y = 0, z = 0}, rotation = {pitch = 0, yaw = 0, roll = 90}}}
end

local lamp = object("FLASHLIGHT_IITEM_BP_C")
function lamp:K2_SetActorRelativeLocation(at) self.at = at end
local camera = object("camera")
function camera:K2_GetComponentLocation() return {X = 0, Y = 0, Z = 0} end
function camera:K2_GetComponentRotation() return {Pitch = 0, Yaw = 0, Roll = 0} end
local pawn = object("pawn", {equip_busy = false, equipped = true, FirstPersonCamera = camera, Equip = object("equip", {ChildActor = lamp})})
function pawn:GetVelocity() return {X = self.speed or 0, Y = 0, Z = 0} end
function pawn:K2_GetActorRotation() return {Pitch = 0, Yaw = 0, Roll = 0} end
local held, struck = {}, {}
local context = object("context", {Pawn = pawn, bShowMouseCursor = false})
function context:IsInputKeyDown(key) return held[key.KeyName] == true end
function context:WasInputKeyJustPressed(key) return struck[key.KeyName] == true end

local payload = {player_id = "me", spray = {base = "can", marker = "marker", paint = "paint"}}
local now = 1000
local function run(ms)
    for _ = 1, math.ceil(ms / 16) do
        now = now + 16
        spray.tick(object("world"), context, payload, {}, true, now, 16)
        struck = {}
    end
end
local function cycle()
    held.LeftShift, struck.F = true, true
    run(16)
    held.LeftShift = nil
end
local function state() return tonumber(spray.export():match('"spray":%[[^,]+,[^,]+,(%d)%]')) end
local function current() return made[#made] end

struck.F = true
run(100)
assert(#made == 0 and not state(), "F alone is the torch")
held.LeftShift, struck.F, pawn.speed = true, true, 360
run(16)
assert(#made == 0 and pawn.equip_busy == false, "a runner wants the torch")
pawn.speed, held.LeftShift = 0, nil

-- First the marker, with the torch passed to the left hand before.
cycle()
assert(pawn.equip_busy == true, "the game does not take the torch out meanwhile")
run(200)
assert(#made == 0 and lamp.at.Y < 0 and pawn.equip_busy == false)
run(1000)
assert(#made == 1 and current().look.marker == "marker" and not current().look.base and lamp.at.Y == -25 and math.abs(lamp.at.Z) < 1e-6)
assert(state() == 6 and sounds.shake == 0, "the marker is shaken silently")
held.RightMouseButton, struck.RightMouseButton = true, true
run(16)
assert(not asked and state() == 6, "it has to be shaken before")
held.RightMouseButton = nil
run(3000)
assert(state() == 4)
held.RightMouseButton, struck.RightMouseButton = true, true
run(400)
assert(asked == "marker" and state() == 5 and sounds.write > 0 and sounds.hiss == 0)
assert(spray.export():find('"marker":true', 1, true))
run(3000)
assert(state() == 4 and spray.export():find('"part":1.000', 1, true), "the tag is complete")
held.RightMouseButton = nil

-- Then the can, and nothing. What is held is always what paints.
cycle()
run(5000)
assert(sounds.shake > 0 and #made == 2 and made[1].dead and current().look.base == "can" and not current().look.marker and state() == 0 and lamp.at.Y == -25)
held.RightMouseButton, struck.RightMouseButton = true, true
run(400)
assert(asked == "can" and state() == 1 and sounds.hiss == 1 and not spray.export():find('"marker"', 1, true))
held.RightMouseButton = nil
cycle()
run(2000)
assert(current().dead and not state() and lamp.at.Y == 0, "the torch is back in the right hand")

-- From the wall on to where nothing is seen: the tag ends there as it is, and goes on when he comes back.
local real_nothing, void, written = spray.nothing, false, sounds.write
spray.nothing = function(_, _, _, _, tool) assert(tool == "marker") return void end
run(6000)
cycle()
run(5000)
held.RightMouseButton, struck.RightMouseButton = true, true
run(600)
local part = tonumber(spray.export():match('"part":([%d.]+)'))
assert(state() == 5 and part > 0.1 and part < 0.5)
void = true
run(200)
local ended = tonumber(spray.export():match('"part":([%d.]+)'))
written = sounds.write
run(1500)
assert(state() == 4 and ended < part + 0.1 and tonumber(spray.export():match('"part":([%d.]+)')) == ended and sounds.write == written, "it only ends")
void, held.RightMouseButton = false, nil
run(100)
held.RightMouseButton, struck.RightMouseButton = true, true
run(3000)
assert(spray.export():find('"part":1.000', 1, true))
held.RightMouseButton = nil
spray.nothing = real_nothing
cycle() cycle()
run(5000)
assert(not state())

-- Quick presses end with the thing that was asked for last.
cycle() cycle() cycle() cycle()
run(5000)
assert(not current().dead and current().look.marker and state() == 4)
cycle() cycle() cycle() cycle()
run(5000)
assert(not current().dead and current().look.base and state() == 0)
local alive = 0
for _, item in ipairs(made) do alive = alive + (item.dead and 0 or 1) end
assert(alive == 1)

-- In a room where things have to be bought only those are taken.
local owned = {}
local shop = require("ghost_shop")
pawn.AC_Inventory = object("inventory")
function pawn.AC_Inventory:InventoryContainsItem(id, _, found) found.ContainsNumber = owned[id] == true end
local missed = 0
shop.missing = function() missed = missed + 1 end
payload.config = {buy_equipment = true}
run(5000)
assert(not state() and current().dead, "the free one is taken away")
cycle()
run(2000)
assert(not state() and missed == 1)
owned.BisSpray = true
run(1100)
cycle()
run(5000)
assert(state() == 0 and current().look.base and missed == 1, "the can comes without the marker")
cycle()
run(2000)
assert(not state() and missed == 1)
payload.config = nil
cycle()
run(5000)
assert(state() == 4)

-- Without the room everything is as the game had it.
payload.spray = nil
run(16)
assert(current().dead and lamp.at.Y == 0 and pawn.equip_busy == false and spray.export():find('"spray"', 1, true) == nil)
io.write("BisGhost spray harness passed\n")
