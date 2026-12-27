local ue = require("ghost_unreal")
local torch = {}

-- The game's own item: the model with both of its lights. It has no logic
-- running by itself, the lights only follow what its owner's game reports.
local CLASS = "/Game/GEN3/ITEMS/FLASHLIGHT/FLASHLIGHT_IITEM_BP.FLASHLIGHT_IITEM_BP_C"
local MAIN_INTENSITY, FILL_INTENSITY = 200, 600
-- The model has a dark glass, since its owner never sees it from the front.
local LENS_MESH = "/Engine/BasicShapes/Sphere.Sphere"
local LENS_MATERIAL = "/Game/GEN3/STANICE/MALO/props/SVETLO/M_SVETLO_EMISSIVE.M_SVETLO_EMISSIVE"
local LENS_GLOW = 60
local LENS_PLACE = {Rotation = {X = 0, Y = 0, Z = 0, W = 1}, Translation = {X = 9.6, Y = 0, Z = 3.6},
    Scale3D = {X = 0.012, Y = 0.058, Z = 0.058}}
local DRAW_CM, KEEP_CM = 25000, 27000
local SHADOW_CM = 6000
local LIFT_MS = 350         -- the arm goes up or down
local REACH_DEG = 70        -- how far to a side the arm follows a turned head

-- The right arm of the driver figure while he stands, in the space of his
-- mesh: +Y is ahead, -X to his right. All his animations keep the bones' own
-- axes, so the arm can be turned from here in any of them.
local ARM = {
    upperarm_r = {point = {x = -20.5, y = -1.9, z = 146.0}, rotation = {pitch = 15.0, yaw = -174.6, roll = -87.2}},
    lowerarm_r = {point = {x = -27.3, y = -1.2, z = 120.9}, rotation = {pitch = 13.8, yaw = -173.7, roll = -72.2}},
    hand_r = {point = {x = -34.0, y = 5.9, z = 97.2}, rotation = {pitch = 35.5, yaw = 121.1, roll = -78.4}},
}
-- His fingers are half closed; a stick held in them would point this way.
local GRIP = {point = {x = -33.2, y = 10.5, z = 85.5}, rotation = {pitch = 28.9, yaw = 64.6, roll = 0}}
local HANDLE = {x = -5, y = 0, z = 3.2} -- the place of the item that is held
local FORWARD = {x = 1, y = 0, z = 0}
local IDENTITY = {Rotation = {X = 0, Y = 0, Z = 0, W = 1}, Translation = {X = 0, Y = 0, Z = 0}, Scale3D = {X = 1, Y = 1, Z = 1}}

local function mix(a, b, amount)
    local x, y, z = a.x + (b.x - a.x) * amount, a.y + (b.y - a.y) * amount, a.z + (b.z - a.z) * amount
    local length = math.sqrt(x * x + y * y + z * z)
    if length < 1e-6 then return b end
    return {x = x / length, y = y / length, z = z / length}
end

local function toward(x, y, z)
    return mix({x = 0, y = 0, z = 0}, {x = x, y = y, z = z}, 1)
end

local function between(from, to)
    return toward(to.x - from.x, to.y - from.y, to.z - from.z)
end

-- The shortest turn from one direction to another.
local function turn(a, b)
    local w = 1 + a.x * b.x + a.y * b.y + a.z * b.z
    if w < 1e-4 then return {x = 0, y = 0, z = 1, w = 0} end
    local x, y, z = a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x
    local length = math.sqrt(x * x + y * y + z * z + w * w)
    return {x = x / length, y = y / length, z = z / length, w = w / length}
end

local REST = {}
for name, bone in pairs(ARM) do REST[name] = ue.quaternion(bone.rotation) end
local UPPER = between(ARM.upperarm_r.point, ARM.lowerarm_r.point)
local FOREARM = between(ARM.lowerarm_r.point, ARM.hand_r.point)
local GRIP_TURN = ue.quaternion(GRIP.rotation)
local GRIP_AXIS = ue.rotate(GRIP_TURN, FORWARD)
-- Where the item belongs relative to the bone of the hand.
local IN_HAND = (function()
    local to_hand, held = ue.inverse(REST.hand_r), ue.rotate(GRIP_TURN, HANDLE)
    local hand = ARM.hand_r.point
    return {
        point = ue.rotate(to_hand, {x = GRIP.point.x - held.x - hand.x, y = GRIP.point.y - held.y - hand.y,
            z = GRIP.point.z - held.z - hand.z}),
        rotation = ue.rotator(ue.multiply(to_hand, GRIP_TURN)),
    }
end)()

-- The rotations of the three bones for a torch pointing ``yaw`` degrees aside
-- from where the figure looks. ``lift`` goes from a hanging arm (0) to 1.
function torch.arm(pitch, yaw, lift)
    yaw = math.max(-REACH_DEG, math.min(REACH_DEG, yaw))
    local p, y = math.rad(pitch), math.rad(90 + yaw)
    local aim = {x = math.cos(p) * math.cos(y), y = math.cos(p) * math.sin(y), z = math.sin(p)}
    local upper = mix(UPPER, toward(aim.x * 0.35 - 0.18, aim.y * 0.35 + 0.1, aim.z * 0.35 - 1), lift)
    local forearm = mix(FOREARM, toward(aim.x + 0.12, aim.y, aim.z - 0.55), lift)
    local forearm_turn = turn(FOREARM, forearm)
    local axis = ue.rotate(forearm_turn, GRIP_AXIS)
    return {
        upperarm_r = ue.rotator(ue.multiply(turn(UPPER, upper), REST.upperarm_r)),
        lowerarm_r = ue.rotator(ue.multiply(forearm_turn, REST.lowerarm_r)),
        hand_r = ue.rotator(ue.multiply(turn(axis, mix(axis, aim, lift)), ue.multiply(forearm_turn, REST.hand_r))),
    }
end

-- What a player told about the torch: light in percent, pitch, and yaw from
-- the direction the player faces. Returns a pose, to be smoothed together with
-- the player's steps, and the light, which would only lose its blinks by that.
function torch.read(value)
    if type(value) ~= "table" then return nil end
    local light, pitch, yaw = value.light or value[1], value.pitch or value[2], value.yaw or value[3]
    for _, number in ipairs({light or false, pitch or false, yaw or false}) do
        if type(number) ~= "number" or number ~= number or math.abs(number) > 360 then return nil end
    end
    return {point = {x = 0, y = 0, z = 0}, rotation = {
        pitch = math.max(-89, math.min(89, pitch)), yaw = (yaw + 180) % 360 - 180, roll = 0,
    }}, math.max(0, math.min(100, light))
end

local function class(now)
    local found = ue.object(CLASS)
    if found or now < (torch.retry or 0) then return found end
    torch.retry = now + 5000
    if LoadAsset then pcall(LoadAsset, (CLASS:match("^[^.]+"))) end
    return ue.object(CLASS)
end

-- The figure plays plain animations, which cannot move one arm on their own.
-- A second body copies them and its arm is then turned; only it is seen.
local function body_of(item)
    if ue.valid(item.posed) then return item.posed end
    local kind = ue.object("/Script/Engine.PoseableMeshComponent")
    local posed = kind and ue.result(item.actor, "AddComponentByClass", kind, false, IDENTITY, false)
    if not ue.valid(posed) then return nil end
    ue.call(posed, "SetCollisionEnabled", 0)
    ue.call(posed, "SetVisibility", false, false)
    local mesh = ue.result(item.component, "GetSkinnedAsset")
    if not ue.valid(mesh) or not ue.call(posed, "SetSkinnedAssetAndUpdate", mesh, true) then
        ue.call(posed, "K2_DestroyComponent", posed)
        return nil
    end
    item.posed = posed
    return posed
end

local function show_posed(item, posed)
    -- A hidden mesh would stop its animation, and the copy with it.
    pcall(function() item.component.VisibilityBasedAnimTickOption = posed and 0 or 3 end)
    ue.call(item.component, "SetVisibility", not posed, false)
    ue.call(item.posed, "SetVisibility", posed, false)
end

local function add_lens(actor)
    local kind, mesh, material = ue.object("/Script/Engine.StaticMeshComponent"), ue.object(LENS_MESH), ue.object(LENS_MATERIAL)
    if not kind or not mesh or not material then return nil end
    local lens = ue.result(actor, "AddComponentByClass", kind, false, LENS_PLACE, false)
    if not ue.valid(lens) then return nil end
    ue.call(lens, "SetCollisionEnabled", 0)
    ue.call(lens, "SetCastShadow", false)
    ue.call(lens, "SetStaticMesh", mesh)
    return ue.result(lens, "CreateDynamicMaterialInstance", 0, material, FName("None"))
end

local function take(world, item, now)
    local kind, posed = class(now), body_of(item)
    if not kind or not posed then return nil end
    local spawn = item.pose.inside and {point = {x = 0, y = 0, z = -100000}, rotation = item.pose.rotation} or item.pose
    local actor = ue.result(world, "SpawnActor", kind, ue.xyz(spawn.point), ue.pyr(spawn.rotation))
    if not ue.valid(actor) then return nil end
    ue.call(actor, "SetActorEnableCollision", false)
    ue.call(posed, "CopyPoseFromSkeletalComponent", item.component)
    local scale = ue.get(ue.result(posed, "GetBoneScaleByName", FName("hand_r"), 0), "X")
    if type(scale) ~= "number" or scale < 1e-6 then scale = 1 end
    local p = IN_HAND.point
    local place = {point = {x = p.x / scale, y = p.y / scale, z = p.z / scale}, rotation = IN_HAND.rotation}
    if not ue.attach(actor, posed, place, true, "hand_r") then
        ue.destroy(actor)
        return nil
    end
    show_posed(item, true)
    return {actor = actor, main = ue.get(actor, "SpotLight"), fill = ue.get(actor, "gakeGI"), lens = add_lens(actor), lift = 0}
end

-- Gives the actor away; the caller destroys it.
function torch.drop(item)
    local held = item and item.torch
    if not held then return nil end
    item.torch = nil
    if ue.valid(item.actor) then show_posed(item, false) end
    return held.actor
end

local function shine(held, light, distance)
    if held.light ~= light then
        held.light = light
        ue.call(held.main, "SetIntensity", MAIN_INTENSITY * light / 100)
        ue.call(held.fill, "SetIntensity", FILL_INTENSITY * light / 100)
        if held.lens then ue.call(held.lens, "SetScalarParameterValue", FName("svitivost_0_5"), LENS_GLOW * light / 100) end
    end
    local shadows = distance < SHADOW_CM ^ 2
    if held.shadows ~= shadows then
        held.shadows = shadows
        ue.call(held.main, "SetCastShadows", shadows)
    end
end

-- ``told`` is the smoothed pose from torch.read, or nil without a torch, and
-- ``light`` the newest known light.
-- ``distance`` is squared. Call after the figure has moved.
function torch.update(world, item, told, light, distance, now, dt, budget)
    local held = item.torch
    if distance > (held and KEEP_CM or DRAW_CM) ^ 2 or (held and not ue.valid(held.actor)) then
        ue.destroy(torch.drop(item))
        return budget
    end
    if not held then
        if not told or budget < 1 or now < (item.torch_retry or 0) then return budget end
        item.torch_retry, budget = now + 1000, budget - 1
        held = take(world, item, now)
        if not held then return budget end
        item.torch, item.torch_retry = held, nil
    end
    if told then held.aim = told.rotation end
    held.lift = math.max(0, math.min(1, held.lift + (told and dt or -dt) / LIFT_MS))
    if not told and held.lift == 0 then
        ue.destroy(torch.drop(item))
        return budget
    end
    shine(held, told and light or 0, distance)
    local aim, last = held.aim, held.arm
    if not last or last.lift ~= held.lift or math.abs(last.pitch - aim.pitch) > 0.1 or math.abs(last.yaw - aim.yaw) > 0.1 then
        local eased = held.lift * held.lift * (3 - 2 * held.lift)
        last = {lift = held.lift, pitch = aim.pitch, yaw = aim.yaw, bones = torch.arm(aim.pitch, aim.yaw, eased)}
        held.arm = last
    end
    ue.call(item.posed, "CopyPoseFromSkeletalComponent", item.component)
    for _, name in ipairs({"upperarm_r", "lowerarm_r", "hand_r"}) do
        ue.call(item.posed, "SetBoneRotationByName", FName(name), ue.pyr(last.bones[name]), 1)
    end
    return budget
end

function torch.reset()
    torch.retry = nil
end

return torch
