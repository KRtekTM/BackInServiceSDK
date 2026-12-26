-- The driver figure of a remote player: idle, walk, run and sitting.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path

local loaded = false
local function object(name, fields)
    local item = fields or {}
    item.name = name
    function item:IsValid() return not self.dead end
    function item:GetAddress() return tostring(self) end
    return item
end
local assets = {}
StaticFindObject = function(path)
    local name = path:match("%.([^%.]+)$")
    if path:find("/Game/", 1, true) == 1 and not loaded then return object(name, {dead = true}) end
    assets[name] = assets[name] or object(name)
    return assets[name]
end
local requested = {}
LoadAsset = function(path) requested[#requested + 1] = path end

local instance = object("instance")
function instance:SetBlendSpacePosition(point) self.speed = point.X end
local component = object("component")
function component:SetSkeletalMeshAsset(mesh) self.mesh = mesh.name end
function component:SetCollisionEnabled(value) self.collision = value end
function component:PlayAnimation(animation, loop) assert(loop); self.animation = animation.name end
function component:SetPosition() end
function component:SetMobility() end
function component:GetAnimInstance() return instance end
local world = object("world")
function world:SpawnActor()
    return object("actor", {SkeletalMeshComponent = component, RootComponent = component,
        SetActorEnableCollision = function() end, SetActorTickEnabled = function() end,
        K2_DestroyActor = function(self) self.dead = true end})
end

local avatars = require("ghost_avatar")
local pose = {point = {x = 0, y = 0, z = 0}, rotation = {pitch = 0, yaw = 0, roll = 0}}
assert(not avatars.create(world, pose, nil, nil, 0), "no figure before its model is loaded")
assert(requested[1] == "/Game/GEN2/characters/ridic/ridic__2_" and #requested == 1)
avatars.create(world, pose, nil, nil, 100)
assert(#requested == 1, "a missing model is not requested in every frame")
loaded = true
local item = assert(avatars.create(world, pose, nil, nil, 200))
assert(component.mesh == "ridic__2_" and component.collision == 0)

local now, x = 200, 0
local function run(speed, sitting, still)
    for _ = 1, 60 do
        now, x = now + 16, x + speed * 0.016
        avatars.animate(item, {x = x, y = 0, z = 0}, sitting or false, still or false, 16, now)
    end
end
run(0)
assert(component.animation == "UE_Pose_ThirdPerson_IdleRun_2D" and instance.speed == 0, "a standing player is idle, not in a T-pose")
run(150)
assert(math.abs(instance.speed - 150) < 5)
run(360)
assert(math.abs(instance.speed - 360) < 5)
run(0)
assert(instance.speed == 0, "the legs stop with the player")
run(1500)
assert(instance.speed == 0, "a ride is not a run")
run(300, false, true)
assert(instance.speed == 0, "a passenger does not walk when the train moves")
run(0, true)
assert(component.animation == "Sitting_Idle")
run(0)
assert(component.animation == "UE_Pose_ThirdPerson_IdleRun_2D" and instance.speed == 0)
io.write("BisGhost avatar harness passed\n")
