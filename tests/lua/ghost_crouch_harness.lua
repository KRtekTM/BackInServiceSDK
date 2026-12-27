-- Crouching: the own character with the camera of the game, and the legs of a
-- figure of another player.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path
FName = function(text) return text end

local function object(name, fields)
    local item = fields or {}
    function item:IsValid() return not self.dead end
    function item:GetAddress() return name end
    return item
end
local ceiling = false
local system = object("system")
function system:SphereTraceSingle() return ceiling end
StaticFindObject = function() return system end

local ue, crouch = require("ghost_unreal"), require("ghost_crouch")
local FLOOR, HALF = 100, 83.8
local capsule = object("capsule", {CapsuleHalfHeight = HALF, CapsuleRadius = 24.8})
local camera = object("camera", {RelativeLocation = {X = -1.5, Y = 0, Z = 77.3}})
function camera:K2_SetRelativeLocation(at) self.RelativeLocation = at end
local movement = object("movement", {NavAgentProps = {}, MovementMode = 1})
local pawn = object("pawn", {equip_busy = false, IsSitting = false, bIsCrouched = false, CapsuleComponent = capsule,
    FirstPersonCamera = camera, CharacterMovement = movement})
local asked
function pawn:Crouch() asked = "Crouch" end
function pawn:UnCrouch() asked = "UnCrouch" end
function pawn:K2_GetActorLocation() return {X = 0, Y = 0, Z = FLOOR + capsule.CapsuleHalfHeight} end
local held = false
local context = object("context", {Pawn = pawn, bShowMouseCursor = false})
function context:IsInputKeyDown(key) return key.KeyName == "LeftControl" and held end

-- The mod runs first, then the engine moves the character, then the view is drawn.
local function frame()
    asked = nil
    crouch.tick(system, context, 16)
    if asked then
        assert(movement.NavAgentProps.bCanCrouch)
        pawn.bIsCrouched = asked == "Crouch"
        capsule.CapsuleHalfHeight = pawn.bIsCrouched and movement.CrouchedHalfHeight or HALF
    end
    return capsule.CapsuleHalfHeight + camera.RelativeLocation.Z
end
local function run(count)
    local last = capsule.CapsuleHalfHeight + camera.RelativeLocation.Z
    for _ = 1, count do
        local eye = frame()
        assert(math.abs(eye - last) < 12, "the view never jumps")
        last = eye
    end
    return last
end
local standing = HALF + 77.3
assert(math.abs(run(5) - standing) < 1e-6 and not movement.NavAgentProps.bCanCrouch, "nothing changes before the key")
held = true
local low = run(40)
assert(pawn.bIsCrouched and low < 100 and low > 80 and movement.MaxWalkSpeedCrouched < 200)
local told = crouch.standing(pawn, {x = 1, y = 2, z = FLOOR + 50})
assert(told.z == FLOOR + 84, "others get the place of a standing player")
held, ceiling = false, true
assert(run(40) == low and pawn.bIsCrouched, "no room to stand up")
ceiling, movement.MovementMode = false, 3
assert(run(5) == low, "not in the air")
movement.MovementMode = 1
assert(math.abs(run(40) - standing) < 1e-6 and not pawn.bIsCrouched)
assert(crouch.standing(pawn, told) == told)
context.bShowMouseCursor, held = true, true
run(5)
assert(not pawn.bIsCrouched, "the key belongs to a window")
context.bShowMouseCursor = false
run(40)
pawn.IsSitting = true
frame()
assert(asked == "UnCrouch" and camera.RelativeLocation.Z == 77.3)

-- The knee keeps both lengths and goes ahead.
local function distance(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2) end
local hip, foot = {x = 7, y = -18, z = 48}, {x = 16, y = -8, z = 9}
local knee = crouch.knee(hip, foot, 40, 47, 1)
assert(math.abs(distance(hip, knee) - 40) < 1e-6 and math.abs(distance(knee, foot) - 47) < 1e-6 and knee.y > 10 and knee.x > 7)

-- A bent body: hips down, feet where the animation has them.
local bones = {pelvis = {0, 0, 97}, thigh_l = {7, -1, 95}, calf_l = {12, 2, 56}, foot_l = {16, -8, 9}, thigh_r = {-18, 1, 95}, calf_r = {-21, 5, 55}, foot_r = {-23, -9, 9}}
local turned, moved = {}, nil
local posed = object("posed")
function posed:GetBoneLocationByName(name) local p = bones[name] return p and {X = p[1], Y = p[2], Z = p[3]} end
function posed:GetBoneRotationByName() return {Pitch = 0, Yaw = 0, Roll = 0} end
function posed:SetBoneRotationByName(name, turn) turned[name] = turn end
function posed:SetBoneLocationByName(name, at) moved = {name, at} end
crouch.bend(posed, 1)
assert(moved[1] == "pelvis" and moved[2].Z < 55 and moved[2].Y < 0)
for _, side in ipairs({"l", "r"}) do
    local function bone(name) local p = bones[name .. "_" .. side] return {x = p[1], y = p[2], z = p[3]} end
    local function along(name, from, to)
        local turn = turned[name .. "_" .. side]
        return ue.rotate(ue.quaternion({pitch = turn.Pitch, yaw = turn.Yaw, roll = turn.Roll}), {x = to.x - from.x, y = to.y - from.y, z = to.z - from.z})
    end
    local thigh, calf = along("thigh", bone("thigh"), bone("calf")), along("calf", bone("calf"), bone("foot"))
    local start = bone("thigh")
    local reached = {x = start.x + thigh.x + calf.x, y = start.y + moved[2].Y + thigh.y + calf.y, z = start.z + moved[2].Z - 97 + thigh.z + calf.z}
    assert(distance(reached, bone("foot")) < 0.1, "the foot stays on the floor")
end
bones.calf_l, moved = nil, nil
crouch.bend(posed, 1)
assert(not moved, "an unknown body stays as it is")
io.write("BisGhost crouch harness passed\n")
