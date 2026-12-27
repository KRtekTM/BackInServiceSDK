local ue = require("ghost_unreal")
local can = require("ghost_can")
local hiss = require("ghost_hiss")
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

-- The arms of the driver figure while he stands, in the space of his mesh: +Y
-- is ahead, -X to his right. All his animations keep the bones' own axes, so
-- an arm can be turned from here in any of them.
local ARM = {
    upperarm_r = {point = {x = -20.5, y = -1.9, z = 146.0}, rotation = {pitch = 15.0, yaw = -174.6, roll = -87.2}},
    lowerarm_r = {point = {x = -27.3, y = -1.2, z = 120.9}, rotation = {pitch = 13.8, yaw = -173.7, roll = -72.2}},
    hand_r = {point = {x = -34.0, y = 5.9, z = 97.2}, rotation = {pitch = 35.5, yaw = 121.1, roll = -78.4}},
    upperarm_l = {point = {x = 20.41, y = -4.75, z = 144.05}, turn = {x = -0.1611, y = 0.6935, z = 0.7018, w = 0.0252}},
    lowerarm_l = {point = {x = 27.14, y = -3.79, z = 118.95}, turn = {x = -0.1556, y = 0.6367, z = 0.7552, w = 0.0120}},
    hand_l = {point = {x = 32.70, y = 1.07, z = 94.34}, turn = {x = -0.4580, y = 0.5157, z = 0.6654, w = -0.2857}},
}
-- His fingers are half closed; a stick held in them would point this way.
local GRIP = {point = {x = -33.2, y = 10.5, z = 85.5}, rotation = {pitch = 28.9, yaw = 64.6, roll = 0}}
local HANDLE = {x = -5, y = 0, z = 3.2} -- the place of the item that is held
local FORWARD = {x = 1, y = 0, z = 0}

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
for name, bone in pairs(ARM) do REST[name] = bone.turn or ue.quaternion(bone.rotation) end
local UPPER = between(ARM.upperarm_r.point, ARM.lowerarm_r.point)
local FOREARM = between(ARM.lowerarm_r.point, ARM.hand_r.point)
local LEFT_UPPER = between(ARM.upperarm_l.point, ARM.lowerarm_l.point)
local LEFT_FOREARM = between(ARM.lowerarm_l.point, ARM.hand_l.point)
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

-- The can is in the left hand, so that the right one can light the wall. That
-- hand is a mirror image of the right one, and so is the place of its fist.
-- The hand is turned until the can stands upright, and then follows the view.
local AHEAD = ue.quaternion({pitch = 0, yaw = 90, roll = 0})
local CAN_HAND, CAN_IN_HAND = (function()
    local to_hand, hand = ue.inverse(REST.hand_r), ARM.hand_r.point
    local function mirrored(v)
        v = ue.rotate(to_hand, v)
        return {x = -v.x, y = v.y, z = v.z}
    end
    local axis = ue.rotate(REST.hand_l, mirrored(GRIP_AXIS))
    local fist = mirrored({x = GRIP.point.x - hand.x, y = GRIP.point.y - hand.y, z = GRIP.point.z - hand.z})
    local upright = ue.multiply(turn(axis, {x = 0, y = 0, z = 1}), REST.hand_l)
    local rotation = ue.multiply(ue.inverse(upright), AHEAD)
    local middle = ue.rotate(rotation, {x = 0, y = 0, z = can.HEIGHT / 2})
    return upright, {point = {x = fist.x - middle.x, y = fist.y - middle.y, z = fist.z - middle.z}, rotation = ue.rotator(rotation)}
end)()

local function mix_turn(a, b, amount)
    local sign = a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w < 0 and -1 or 1
    local q, sum = {}, 0
    for _, axis in ipairs({"x", "y", "z", "w"}) do
        q[axis] = a[axis] + (b[axis] * sign - a[axis]) * amount
        sum = sum + q[axis] ^ 2
    end
    for axis, value in pairs(q) do q[axis] = value / math.sqrt(sum) end
    return q
end

local function ahead(pitch, yaw)
    yaw = math.max(-REACH_DEG, math.min(REACH_DEG, yaw))
    local p, y = math.rad(pitch), math.rad(90 + yaw)
    return {x = math.cos(p) * math.cos(y), y = math.cos(p) * math.sin(y), z = math.sin(p)}, yaw
end

-- The rotations of the three bones for a torch pointing ``yaw`` degrees aside
-- from where the figure looks. ``lift`` goes from a hanging arm (0) to 1.
function torch.arm(pitch, yaw, lift)
    local aim = ahead(pitch, yaw)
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

-- The same for the left arm with a can, which is held higher. ``shake`` is the
-- place of a shaken hand from -1 to 1.
function torch.can_arm(pitch, yaw, lift, shake)
    local aim, side = ahead(pitch, yaw)
    local upper = mix(LEFT_UPPER, toward(aim.x * 0.5 + 0.18, aim.y * 0.5 + 0.1, aim.z * 0.4 - 0.9), lift)
    local forearm = mix(LEFT_FOREARM, toward(aim.x - 0.1, aim.y, aim.z + 0.15 + 0.22 * (shake or 0)), lift)
    local forearm_turn = turn(LEFT_FOREARM, forearm)
    local follow = ue.multiply(ue.quaternion({pitch = pitch, yaw = 90 + side, roll = 20 * (shake or 0)}), ue.inverse(AHEAD))
    return {
        upperarm_l = ue.rotator(ue.multiply(turn(LEFT_UPPER, upper), REST.upperarm_l)),
        lowerarm_l = ue.rotator(ue.multiply(forearm_turn, REST.lowerarm_l)),
        hand_l = ue.rotator(mix_turn(ue.multiply(forearm_turn, REST.hand_l), ue.multiply(follow, CAN_HAND), lift)),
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
    local posed = kind and ue.result(item.actor, "AddComponentByClass", kind, false, ue.IDENTITY, false)
    if not ue.valid(posed) then return nil end
    ue.call(posed, "SetCollisionEnabled", 0)
    ue.call(posed, "SetReceivesDecals", false)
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

-- What a hand can hold: how to make it, where it is in the hand, and how the
-- arm holds it. ``item`` is the figure and keeps each held thing by its kind.
local KINDS = {
    torch = {hand = "hand_r", bones = {"upperarm_r", "lowerarm_r", "hand_r"}, place = IN_HAND, arm = torch.arm},
    can = {hand = "hand_l", bones = {"upperarm_l", "lowerarm_l", "hand_l"}, place = CAN_IN_HAND, arm = torch.can_arm},
}

local function take(world, item, kind, now, look)
    local shape = KINDS[kind]
    local model = kind == "torch" and class(now) or look
    local posed = model and body_of(item)
    if not posed then return nil end
    local spawn = item.pose.inside and {point = {x = 0, y = 0, z = -100000}, rotation = item.pose.rotation} or item.pose
    local actor
    if kind == "can" then actor = can.create(world, look, spawn, now)
    else actor = ue.result(world, "SpawnActor", model, ue.xyz(spawn.point), ue.pyr(spawn.rotation)) end
    if not ue.valid(actor) then return nil end
    ue.call(actor, "SetActorEnableCollision", false)
    ue.call(posed, "CopyPoseFromSkeletalComponent", item.component)
    local scale = ue.get(ue.result(posed, "GetBoneScaleByName", FName(shape.hand), 0), "X")
    if type(scale) ~= "number" or scale < 1e-6 then scale = 1 end
    local p = shape.place.point
    local place = {point = {x = p.x / scale, y = p.y / scale, z = p.z / scale}, rotation = shape.place.rotation}
    if not ue.attach(actor, posed, place, true, shape.hand) then
        ue.destroy(actor)
        return nil
    end
    show_posed(item, true)
    if kind == "can" then return {actor = actor, lift = 0} end
    return {actor = actor, main = ue.get(actor, "SpotLight"), fill = ue.get(actor, "gakeGI"), lens = add_lens(actor), lift = 0}
end

local function put_away(item, kind)
    local held = item[kind]
    if not held then return end
    item[kind] = nil
    hiss.stop(held.hiss)
    ue.destroy(held.actor)
    if not item.torch and not item.can and ue.valid(item.actor) then show_posed(item, false) end
end

-- Takes everything from the hands of a figure.
function torch.drop(item)
    if not item then return end
    put_away(item, "torch")
    put_away(item, "can")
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

-- The can sprays (1) or is shaken (2), with the sounds of it.
local function spray(world, held, state, distance, now)
    local spraying = state == 1
    if state == 2 then
        held.shaken = held.shaken or {since = now}
        held.shake = hiss.shake(world, held.shaken, ue.xyz_of(held.actor), distance, now - held.shaken.since, now)
    else
        held.shaken, held.shake = nil, nil
    end
    if spraying and not held.spraying then
        hiss.stop(held.hiss)
        held.hiss = hiss.start(world, ue.xyz_of(held.actor), distance, now)
    elseif not spraying and held.hiss then
        hiss.stop(held.hiss)
        held.hiss = nil
    end
    held.spraying = spraying
end

-- Takes a thing into the hand or puts it away, and moves the arm by it.
local function hold(world, item, kind, told, distance, now, dt, budget, look)
    local held = item[kind]
    if distance > (held and KEEP_CM or DRAW_CM) ^ 2 or (held and not ue.valid(held.actor)) then
        put_away(item, kind)
        return budget
    end
    if not held then
        local retry = kind .. "_retry"
        if not told or budget < 1 or now < (item[retry] or 0) then return budget end
        item[retry], budget = now + 1000, budget - 1
        held = take(world, item, kind, now, look)
        if not held then return budget end
        item[kind], item[retry] = held, nil
    end
    if told then held.aim = told.rotation end
    held.lift = math.max(0, math.min(1, held.lift + (told and dt or -dt) / LIFT_MS))
    if not told and held.lift == 0 then
        put_away(item, kind)
        return budget
    end
    local aim, last = held.aim, held.arm
    if not last or held.shake or last.shake or last.lift ~= held.lift or math.abs(last.pitch - aim.pitch) > 0.1 or math.abs(last.yaw - aim.yaw) > 0.1 then
        local eased = held.lift * held.lift * (3 - 2 * held.lift)
        held.arm = {lift = held.lift, pitch = aim.pitch, yaw = aim.yaw, shake = held.shake,
            bones = KINDS[kind].arm(aim.pitch, aim.yaw, eased, held.shake)}
    end
    return budget
end

-- ``hands`` says what the player holds: ``torch`` and ``can`` are smoothed poses
-- from torch.read or nil, ``light`` the newest known light, ``can_state``
-- 1 for a can that sprays and 2 for a shaken one, and ``look`` its pictures.
-- ``distance`` is squared. Call after the figure has moved.
function torch.update(world, item, hands, distance, now, dt, budget)
    budget = hold(world, item, "torch", hands.torch, distance, now, dt, budget)
    budget = hold(world, item, "can", hands.look and hands.can, distance, now, dt, budget, hands.look)
    if item.torch then shine(item.torch, hands.torch and hands.light or 0, distance) end
    if item.can then spray(world, item.can, hands.can and hands.can_state or 0, distance, now) end
    if not item.torch and not item.can then return budget end
    ue.call(item.posed, "CopyPoseFromSkeletalComponent", item.component)
    for kind, shape in pairs(KINDS) do
        if item[kind] then
            for _, name in ipairs(shape.bones) do
                ue.call(item.posed, "SetBoneRotationByName", FName(name), ue.pyr(item[kind].arm.bones[name]), 1)
            end
        end
    end
    return budget
end

function torch.reset()
    torch.retry = nil
    can.reset()
    hiss.reset()
end

return torch
