-- Runs BisTelemetry with a fake walking player and checks the torch it tells.
local path = assert(arg[1])
local function name(text) return { ToString = function() return text end } end
local function actor(class, fields)
    fields.IsValid = function() return true end
    fields.GetFName = function() return name(class .. "_1") end
    fields.GetClass = function() return { GetFName = function() return name(class) end } end
    fields.GetFullName = function() return class .. " " .. class .. "_1" end
    fields.GetAddress = function() return class end
    return fields
end
local aim = { Pitch = 348.04, Yaw = -170, Roll = 0 }
local lamp = { Intensity = 100.0, IsValid = function() return true end, K2_GetComponentRotation = function() return aim end }
local item = actor("FLASHLIGHT_IITEM_BP_C", { SpotLight = lamp })
local holder = { ChildActor = item, IsValid = function() return true end }
local pawn = actor("BP_FirstPersonCharacter_C", { Equip = holder, equipped = true })
function pawn:K2_GetActorLocation() return { X = 100, Y = 200, Z = 300 } end
function pawn:K2_GetActorRotation() return { Pitch = 0, Yaw = 170, Roll = 0 } end
local controller = { Pawn = pawn }
function controller:IsValid() return true end
function FindAllOf() return nil end
function FindFirstOf(class) return class == "playerController_C" and controller or nil end

local tick, written
function LoopInGameThreadWithDelay(_, fn) tick = fn end
io.open = function() return { write = function(_, text) written = text end, close = function() end } end
dofile(path)
local function sent()
    tick()
    assert(written:find("BP_FirstPersonCharacter_C", 1, true), written)
    local torch = written:match('"torch":(%b{})')
    if not torch then return nil end
    return tonumber(torch:match('"light":([%-%d%.]+)')), tonumber(torch:match('"pitch":([%-%d%.]+)')), tonumber(torch:match('"yaw":([%-%d%.]+)'))
end
local light, pitch, yaw = sent()
assert(light == 50 and pitch == -12 and yaw == 20, written)
lamp.Intensity = 0.0
assert(sent() == 0, "a dark torch is still in the hand")
pawn.equipped = false
assert(sent() == nil, "a torch that is being put away")
pawn.equipped, item.GetClass = true, function() return { GetFName = function() return name("Radio_C") end } end
assert(sent() == nil, "another item is not a torch")
holder.ChildActor = nil
assert(sent() == nil)
-- A crouched player is told at the place where he would stand.
function pawn:K2_GetActorLocation() return { X = 5000, Y = 200, Z = 300 } end
local function height() tick() return tonumber(written:match('"position":%b{}'):match('"z":([%-%d%.]+)')) end
assert(height() == 300 and written:find('"is_crouching":false', 1, true) == nil)
pawn.bIsCrouched, pawn.CapsuleComponent = true, { CapsuleHalfHeight = 50.0, IsValid = function() return true end }
assert(height() == 334 and written:find('"is_crouching":true', 1, true), written)
print("BisTelemetry torch harness passed")
