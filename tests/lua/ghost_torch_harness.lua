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
local grips = require("ghost_grip")
local function near(a, b, limit)
    return math.abs(a.x - b.x) < limit and math.abs(a.y - b.y) < limit and math.abs(a.z - b.z) < limit
end
for letter, mirror in pairs({r = 1, l = -1}) do
    local side, grip = torch.SIDES[letter], grips.torch.axis
    local in_hand = {x = mirror * grip.x, y = grip.y, z = grip.z}
    for _, case in ipairs({{0, 0}, {45, 0}, {-60, 30}, {10, -70}}) do
        local bones, hand = torch.arm(side, case[1], case[2], 1)
        local pitch, yaw = math.rad(case[1]), math.rad(90 + case[2])
        local view = {x = math.cos(pitch) * math.cos(yaw), y = math.cos(pitch) * math.sin(yaw), z = math.sin(pitch)}
        assert(#bones == 3 and near(ue.rotate(hand, in_hand), view, 1e-3), letter .. case[1] .. "/" .. case[2])
        assert(near(ue.rotate(ue.quaternion(bones[3]), in_hand), view, 1e-3))
    end
    local _, rest = torch.arm(side, 30, 0, 0)
    assert(near(ue.rotate(rest, in_hand), side.stick.torch, 1e-3), "without lift the arm keeps hanging")
    -- The can stands upright in the hand and leans with the view.
    grip = grips.can.axis
    local _, hand = torch.can_arm(side, 0, 0, 1, 0)
    assert(near(ue.rotate(hand, {x = mirror * grip.x, y = grip.y, z = grip.z}), {x = 0, y = 0, z = 1}, 1e-3))
    for _, what in ipairs({"torch", "can", "marker", "handset"}) do
        assert(#side.fingers[what] == #grips[what].bones and side.fingers[what][1][1]:match("_" .. letter .. "$"))
    end
end

local item = {actor = figure, component = component, pose = {point = {x = 0, y = 0, z = 0}, rotation = {pitch = 0, yaw = 0, roll = 0}}}
local now, can_state, look, phone, phone_state = 0, nil, {}, nil, 0
local function step(value, distance, count, budget, sprayed)
    for _ = 1, count or 1 do
        now = now + 16
        local pose, shine = torch.read(value)
        budget = torch.update(world, item, {torch = pose, light = shine, can = torch.read(sprayed), can_state = can_state, look = look,
            phone = torch.read(phone), phone_state = phone_state, phone_look = phone and {base = "radio.png"} or nil},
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
assert(item.torch.lift == 1 and bones.upperarm_r and bones.lowerarm_r and bones.hand_r and bones.index_03_r and not bones.hand_l)
step({50, 0, 0}, 2000)
assert(bones.hand_r and not bones.index_03_r, "fingers are not seen from afar")
step({50, 0, 0}, 500)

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
-- The can takes the right hand and the torch moves to the left one: shaken,
-- spraying, and gone without the torch.
local can, hiss, sounds = require("ghost_can"), require("ghost_hiss"), {}
local tin, looks = nil, {}
function can.create(_, look) looks[#looks + 1] = look tin = object("can", {RootComponent = spawned.RootComponent, K2_AttachToComponent = spawned.K2_AttachToComponent,
    K2_DestroyActor = spawned.K2_DestroyActor}) return tin, tin end
function hiss.rattle(_, _, distance) sounds.shaken = distance end
function hiss.hand() return 0.5 end
function hiss.still() end
function hiss.write() sounds.written = (sounds.written or 0) + 1 end
function hiss.start() sounds.hiss = "on"; return "hiss" end
function hiss.stop(playing) if playing then sounds.hiss = "off" end end
step({100, 0, 0}, 500, 40)
can_state = 2
step({100, 0, 0}, 500, 1, 2, {0, 0, 0})
assert(not item.can and spawned.socket == "hand_r", "the right hand is still full")
step({100, 0, 0}, 500, 80, 2, {0, 0, 0})
assert(item.can and item.torch and spawned.socket == "hand_l" and tin.socket == "hand_r" and bones.upperarm_l and bones.hand_l and bones.hand_r)
assert(bones.index_03_l and bones.index_03_r and item.can.what == "can" and item.torch.lift == 1)
assert(sounds.shaken == 500 ^ 2 and not sounds.hiss and item.can.arm.shake == 0.5)
can_state = 1
step({100, 0, 0}, 500, 1, 2, {0, 0, 0})
assert(sounds.hiss == "on" and not item.can.shake)
step({100, 0, 0}, 500, 1)
assert(sounds.hiss == "off", "a can that is put away is silent at once")
-- The marker instead of the can: another thing in the same hand, at once.
local before = tin
look, can_state, sounds.shaken = {marker = "marker.png"}, 6, nil
step({100, 0, 0}, 500, 2, 2, {0, 0, 0})
assert(before.dead and not tin.dead and item.can.what == "marker" and looks[#looks].marker and tin.socket == "hand_r" and spawned.socket == "hand_l")
assert(item.can.shake == 0.5 and not sounds.shaken, "the marker is shaken silently")
can_state = 5
step({100, 0, 0}, 500, 3, 2, {0, 0, 0})
assert(sounds.written == 3 and sounds.hiss == "off")
look, before = {}, tin
step({100, 0, 0}, 500, 1, 2, {0, 0, 0})
assert(before.dead and item.can.what == "can", "the thing in the hand is the one that paints")
-- A short gap does not send the torch back, an empty hand does.
step({100, 0, 0}, 500, 40)
assert(not item.can and tin.dead and item.torch and spawned.socket == "hand_l" and component.calls.SetVisibility[1] == false)
step({100, 0, 0}, 500, 120)
assert(item.torch.lift == 1 and spawned.socket == "hand_r" and bones.hand_r and not bones.hand_l)
-- The radio has the place of the torch: one goes down before the other comes up.
local radio, speaking = nil, nil
local shape = require("ghost_handset_shape")
function shape.create(_, pictures) radio = object("radio", {pictures = pictures, RootComponent = spawned.RootComponent, K2_AttachToComponent = spawned.K2_AttachToComponent,
    K2_SetActorRelativeLocation = function() end, K2_SetActorRelativeRotation = function() end, K2_DestroyActor = spawned.K2_DestroyActor}) return radio, radio end
function shape.speak(_, on) speaking = on end
phone = {0, 0, 0}
step(nil, 500, 2)
assert(not radio and item.torch.what == "torch", "the torch is still going down")
step(nil, 500, 80)
assert(spawned.dead and radio.pictures.base == "radio.png" and item.torch.what == "handset" and item.torch.lift == 1 and radio.socket == "hand_r" and speaking == false)
local calm = item.torch.speak
phone_state = 1
step(nil, 500, 40)
assert(calm == 0 and item.torch.speak == 1 and speaking == true)
for letter, mirror in pairs({r = 1, l = -1}) do
    local side = torch.SIDES[letter]
    for speak = 0, 1 do
        local _, hand = torch.handset_arm(side, 0, 0, 1, speak)
        local body = ue.multiply(hand, ue.inverse(side.radio))
        local front, up = ue.rotate(body, {x = 1, y = 0, z = 0}), ue.rotate(body, {x = 0, y = 0, z = 1})
        assert(front.y < -0.75 and front.x * mirror * (speak == 0 and 1 or -1) > 0 and up.z > 0.7, "the display looks at its player")
    end
end
phone, phone_state = nil, 0
step({100, 0, 0}, 500, 80)
assert(radio.dead and item.torch.what == "torch" and not spawned.dead and spawned.socket == "hand_r")
torch.drop(item)
assert(not item.torch and spawned.dead and component.calls.SetVisibility[1] == true)
torch.drop(item)
torch.drop(nil)
io.write("BisGhost torch harness passed\n")
