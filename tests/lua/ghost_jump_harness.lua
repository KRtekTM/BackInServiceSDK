-- The way out of the track: a higher jump only in front of the edge of a platform.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path

local function object(name, fields)
    local item = fields or {}
    function item:IsValid() return not self.dead end
    function item:GetAddress() return name end
    return item
end
-- What is ahead of the player along X: {from, to, height above the feet}.
local things, traces = {}, 0
local system = object("system")
function system:LineTraceSingle(_, from, to, _, _, _, _, hit)
    traces = traces + 1
    for _, thing in ipairs(things) do
        if from.X >= thing[1] and from.X <= thing[2] and thing[3] <= from.Z and thing[3] >= to.Z then
            hit.ImpactPoint = {X = from.X, Y = from.Y, Z = thing[3]}
            return true
        end
    end
    return false
end
StaticFindObject = function() return system end

local jump = require("ghost_jump")
local movement = object("movement", {MovementMode = 1, JumpZVelocity = 420, GravityScale = 1})
local pawn = object("pawn", {equip_busy = false, IsSitting = false, bIsCrouched = false, CharacterMovement = movement,
    CapsuleComponent = object("capsule", {CapsuleHalfHeight = 84})})
function pawn:K2_GetActorLocation() return {X = 0, Y = 0, Z = 84} end
local yaw = 0
local context = object("context", {Pawn = pawn})
function context:GetControlRotation() return {Pitch = 0, Yaw = yaw, Roll = 0} end
local now = 1000
local function height()
    now = now + 200
    jump.tick(system, context, now)
    return movement.JumpZVelocity ^ 2 / 2 / 980
end

local usual = 420 ^ 2 / 2 / 980
assert(math.abs(height() - usual) < 1e-6, "the jump of the game on a flat floor")
for _, edge in ipairs({139, 153}) do
    things = {{40, 900, edge}}
    local reached = height()
    assert(reached > edge + 5 and reached < edge + 25, "just over the edge")
end
yaw = 180
assert(math.abs(height() - usual) < 1e-6, "with the back to the platform")
yaw = 0
assert(height() > 139)
things = {{40, 900, 190}}
assert(math.abs(height() - usual) < 1e-6, "too high for anybody")
things = {{40, 900, 45}}
assert(math.abs(height() - usual) < 1e-6, "low enough for the usual jump")
things = {{40, 110, 110}}
assert(math.abs(height() - usual) < 1e-6, "a counter or a turnstile is no platform")
things = {{40, 900, 139}}
for _, state in ipairs({"bIsCrouched", "IsSitting"}) do
    assert(height() > 139)
    pawn[state] = true
    assert(math.abs(height() - usual) < 1e-6, state)
    pawn[state] = false
end

-- In the air nothing changes, and the world is not asked in every frame.
assert(height() > 139)
movement.MovementMode, things = 3, {}
assert(height() > 139)
movement.MovementMode = 1
assert(math.abs(height() - usual) < 1e-6)
traces = 0
for _ = 1, 5 do now = now + 10; jump.tick(system, context, now) end
assert(traces <= 2)

things = {{40, 900, 139}}
assert(height() > 139)
context.Pawn = object("train", {})
assert(math.abs(height() - usual) < 1e-6, "the driver of a train")
context.Pawn = pawn
assert(height() > 139)
jump.release()
assert(movement.JumpZVelocity == 420, "unloading the mod")
print("BisGhost jump harness passed")
