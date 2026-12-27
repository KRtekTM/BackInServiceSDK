-- The torch in the hand of a remote player: arm, light, shadows and clean-up.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path
FName = function(text) return text end

local function object(name, fields)
    local item = fields or {}
    item.name, item.calls = name, {}
    function item:IsValid() return not self.dead end
    function item:GetAddress() return tostring(self) end
    return setmetatable(item, {__index = function(self, key)
        if type(key) ~= "string" or not key:match("^Set") then return nil end
        return function(_, ...) self.calls[key] = {...} end
    end})
end
local loaded, assets, requested, spawned = false, {}, 0, nil
StaticFindObject = function(path)
    if path:find("FLASHLIGHT", 1, true) and not loaded then return object(path, {dead = true}) end
    assets[path] = assets[path] or object(path)
    return assets[path]
end
LoadAsset = function() requested = requested + 1 end

local posed, bones = object("posed"), {}
function posed:SetSkinnedAssetAndUpdate(mesh) self.mesh = mesh end
function posed:CopyPoseFromSkeletalComponent() bones = {} end
function posed:SetBoneRotationByName(name, rotation) bones[name] = rotation end
function posed:GetBoneScaleByName() return {X = 100, Y = 100, Z = 100} end
local mesh = object("mesh")
local component = object("component")
function component:GetSkinnedAsset() return mesh end
local bodies = 0
local figure = object("figure")
function figure:AddComponentByClass() bodies = bodies + 1; return posed end
local world = object("world")
function world:SpawnActor()
    local material = object("material")
    local lens = object("lens", {CreateDynamicMaterialInstance = function() return material end})
    spawned = object("torch", {RootComponent = object("root"), SpotLight = object("main"), gakeGI = object("fill"), material = material})
    function spawned.RootComponent:K2_SetRelativeLocationAndRotation() end
    function spawned:K2_SetActorRelativeLocation() end
    function spawned:K2_SetActorRelativeRotation() end
    function spawned:AddComponentByClass() return lens end
    function spawned:K2_AttachToComponent(parent, socket, _, _, scale) self.parent, self.socket, self.scale = parent, socket, scale; return true end
    function spawned:K2_DestroyActor() self.dead = true end
    return spawned
end

local ue, torch = require("ghost_unreal"), require("ghost_torch")

-- Values from another computer.
assert(not torch.read(nil) and not torch.read({}) and not torch.read({50, 10}) and not torch.read({50, 0 / 0, 0}))
local told, light = torch.read({150, -100, 270})
assert(light == 100 and told.rotation.pitch == -89 and told.rotation.yaw == -90)
assert(select(2, torch.read({light = 50, pitch = 1, yaw = 2})) == 50)

-- A raised hand holds the torch exactly along the view, also up and aside.
local GRIP = ue.rotate(ue.quaternion({pitch = 28.9, yaw = 64.6, roll = 0}), {x = 1, y = 0, z = 0})
local HAND = ue.quaternion({pitch = 35.5, yaw = 121.1, roll = -78.4})
local in_hand = ue.rotate(ue.inverse(HAND), GRIP)
for _, case in ipairs({{0, 0}, {45, 0}, {-60, 30}, {10, -70}}) do
    local axis = ue.rotate(ue.quaternion(torch.arm(case[1], case[2], 1).hand_r), in_hand)
    local pitch, yaw = math.rad(case[1]), math.rad(90 + case[2])
    assert(math.abs(axis.x - math.cos(pitch) * math.cos(yaw)) < 1e-3 and math.abs(axis.y - math.cos(pitch) * math.sin(yaw)) < 1e-3
        and math.abs(axis.z - math.sin(pitch)) < 1e-3, case[1] .. "/" .. case[2])
end
local rest = ue.rotate(ue.quaternion(torch.arm(30, 0, 0).hand_r), in_hand)
assert(math.abs(rest.x - GRIP.x) < 1e-3 and math.abs(rest.z - GRIP.z) < 1e-3, "without lift the arm keeps hanging")

local item = {actor = figure, component = component, pose = {point = {x = 0, y = 0, z = 0}, rotation = {pitch = 0, yaw = 0, roll = 0}}}
local now, can_state = 0, nil
local function step(value, distance, count, budget, sprayed)
    for _ = 1, count or 1 do
        now = now + 16
        local pose, shine = torch.read(value)
        budget = torch.update(world, item, {torch = pose, light = shine, can = torch.read(sprayed), can_state = can_state, look = {}},
            (distance or 500) ^ 2, now, 16, budget or 2)
    end
    return budget
end
assert(step(nil) == 2 and bodies == 0, "nobody without a torch pays for one")
step({100, 0, 0}, 30000)
assert(bodies == 0, "too far to see")
step({100, 0, 0})
assert(not item.torch and requested == 1, "waits for the model")
loaded, now = true, now + 6000
assert(step({100, 0, 0}, 500, 1, 0) == 0 and not item.torch, "waits for its turn")
assert(step({100, 0, 0}) == 1)
local first = spawned
assert(item.torch and first.parent == posed and first.socket == "hand_r" and first.scale == 1)
assert(component.calls.SetVisibility[1] == false and posed.calls.SetVisibility[1] == true and component.VisibilityBasedAnimTickOption == 0)
assert(first.SpotLight.calls.SetIntensity[1] == 200 and first.gakeGI.calls.SetIntensity[1] == 600)
assert(first.material.calls.SetScalarParameterValue[2] == 60)
step({0, 0, 0})
assert(first.SpotLight.calls.SetIntensity[1] == 0 and first.gakeGI.calls.SetIntensity[1] == 0
    and first.material.calls.SetScalarParameterValue[2] == 0, "a blink shows in the same frame")
assert(first.SpotLight.calls.SetCastShadows[1] == true)
step({50, 0, 0}, 10000)
assert(first.SpotLight.calls.SetIntensity[1] == 100 and first.SpotLight.calls.SetCastShadows[1] == false)
step({50, 0, 0}, 500, 40)
assert(item.torch.lift == 1 and bones.upperarm_r and bones.lowerarm_r and bones.hand_r)

-- Put away: dark at once, then the arm goes down and the ordinary body is back.
step(nil)
assert(item.torch and first.SpotLight.calls.SetIntensity[1] == 0)
step(nil, 500, 40)
assert(not item.torch and first.dead and component.calls.SetVisibility[1] == true and posed.calls.SetVisibility[1] == false
    and component.VisibilityBasedAnimTickOption == 3)
step({100, 0, 0})
assert(item.torch and spawned ~= first and bodies == 1, "the second body is used again")
step({100, 0, 0}, 30000)
assert(not item.torch and spawned.dead)
step({100, 0, 0})
spawned.dead = true -- destroyed by the game
step({100, 0, 0})
step({100, 0, 0})
assert(item.torch and not spawned.dead)
-- The can in the other hand: shaken, spraying, and gone without the torch.
local can, hiss, sounds = require("ghost_can"), require("ghost_hiss"), {}
local tin
function can.create() tin = object("can", {RootComponent = spawned.RootComponent, K2_AttachToComponent = spawned.K2_AttachToComponent,
    K2_DestroyActor = spawned.K2_DestroyActor}) return tin, tin end
function hiss.shake(_, _, _, distance) sounds.shaken = distance; return 0.5 end
function hiss.start() sounds.hiss = "on"; return "hiss" end
function hiss.stop(playing) if playing then sounds.hiss = "off" end end
can_state = 2
step({100, 0, 0}, 500, 40, 2, {0, 0, 0})
assert(item.can and item.torch and tin.socket == "hand_l" and bones.upperarm_l and bones.hand_l and bones.hand_r)
assert(sounds.shaken == 500 ^ 2 and not sounds.hiss and item.can.arm.shake == 0.5)
can_state = 1
step({100, 0, 0}, 500, 1, 2, {0, 0, 0})
assert(sounds.hiss == "on" and not item.can.shake)
step({100, 0, 0}, 500, 1)
assert(sounds.hiss == "off", "a can that is put away is silent at once")
step({100, 0, 0}, 500, 40)
assert(not item.can and tin.dead and item.torch and component.calls.SetVisibility[1] == false)
torch.drop(item)
assert(not item.torch and spawned.dead and component.calls.SetVisibility[1] == true)
torch.drop(item)
torch.drop(nil)
io.write("BisGhost torch harness passed\n")
