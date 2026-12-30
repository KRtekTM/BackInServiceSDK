local ue = require("ghost_unreal")
local can = require("ghost_can")
local hiss = require("ghost_hiss")
local grips = require("ghost_grip")
local crouch = require("ghost_crouch")
local handset = require("ghost_handset_shape")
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
local CHANGE_MS = 900
local FINGERS_CM = 1500     -- farther away the fingers stay as they are
local SPEAK_MS = 300        -- the radio goes to the mouth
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
local turn = ue.turn
local HANDLE = {x = -5, y = 0, z = 3.7} -- the place of the torch that is held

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

local AHEAD, UP = ue.quaternion({pitch = 0, yaw = 90, roll = 0}), {x = 0, y = 0, z = 1}

-- The turn of a thing that stands along ``axis`` with its front to ``front``.
local function facing(front, axis)
    local dot = front.x * axis.x + front.y * axis.y + front.z * axis.z
    front = toward(front.x - dot * axis.x, front.y - dot * axis.y, front.z - dot * axis.z)
    local upright = turn(UP, axis)
    return ue.multiply(turn(ue.rotate(upright, {x = 1, y = 0, z = 0}), front), upright)
end

-- Both hands hold every thing the same way: ``out`` is the way from the body in
-- the space of the mesh. The places of things and the turns of the fingers are
-- relative to the bone of the hand, and the left hand is a mirror image.
local SIDES = {}
for letter, out in pairs({r = -1, l = 1}) do
    local side = {out = out, bones = {"upperarm_" .. letter, "lowerarm_" .. letter, "hand_" .. letter}, rest = {}, place = {}, stick = {}, fingers = {}}
    for number, name in ipairs(side.bones) do side.rest[number] = ARM[name].turn or ue.quaternion(ARM[name].rotation) end
    side.upper = between(ARM[side.bones[1]].point, ARM[side.bones[2]].point)
    side.forearm = between(ARM[side.bones[2]].point, ARM[side.bones[3]].point)
    for what, grip in pairs(grips) do
        local axis = {x = -out * grip.axis.x, y = grip.axis.y, z = grip.axis.z}
        local stick = ue.rotate(side.rest[3], axis)
        local way, handle
        if what == "torch" then
            handle = HANDLE
            way = ue.multiply(ue.inverse(side.rest[3]), ue.quaternion({pitch = math.deg(math.asin(stick.z)), yaw = math.deg(math.atan(stick.y, stick.x)), roll = 0}))
        elseif what == "handset" then
            -- Its display has to look out of the hand.
            local front = {x = -out * grip.front.x, y = grip.front.y, z = grip.front.z}
            handle, way = {x = 0, y = 0, z = grip.zero}, facing(front, axis)
            side.radio = ue.inverse(way)
        else
            -- The can stands upright and the hand is turned for it.
            local hand = what == "can" and ue.multiply(turn(stick, UP), side.rest[3])
            if hand then side.upright = hand end
            handle, way = {x = 0, y = 0, z = grip.zero}, hand and ue.multiply(ue.inverse(hand), AHEAD) or turn(UP, axis)
        end
        local place = ue.rotate(way, handle)
        side.stick[what] = stick
        side.place[what] = {point = {x = -out * grip.point.x - place.x, y = grip.point.y - place.y, z = grip.point.z - place.z}, rotation = ue.rotator(way)}
        side.fingers[what] = {}
        for index, bone in ipairs(grip.bones) do
            local q = bone[2]
            side.fingers[what][index] = {bone[1] .. "_" .. letter, {x = q.x, y = -out * q.y, z = -out * q.z, w = q.w}}
        end
    end
    SIDES[letter] = side
end
torch.SIDES = SIDES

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

-- The rotations of the three bones of an arm: the upper arm and the forearm
-- point the given ways, and ``hand`` turns the hand that just goes on straight.
-- The turn of the hand is also returned for its fingers.
local function pose_arm(side, upper, forearm, hand)
    local forearm_turn = turn(side.forearm, forearm)
    local held = hand(forearm_turn, ue.multiply(forearm_turn, side.rest[3]))
    return {
        ue.rotator(ue.multiply(turn(side.upper, upper), side.rest[1])),
        ue.rotator(ue.multiply(forearm_turn, side.rest[2])),
        ue.rotator(held),
    }, held
end

-- An arm with a torch pointing ``yaw`` degrees aside from where the figure
-- looks. ``lift`` goes from a hanging arm (0) to 1.
function torch.arm(side, pitch, yaw, lift)
    local aim = ahead(pitch, yaw)
    return pose_arm(side, mix(side.upper, toward(aim.x * 0.35 + 0.18 * side.out, aim.y * 0.35 + 0.1, aim.z * 0.35 - 1), lift),
        mix(side.forearm, toward(aim.x - 0.12 * side.out, aim.y, aim.z - 0.9), lift), function(forearm_turn, straight)
            local axis = ue.rotate(forearm_turn, side.stick.torch)
            return ue.multiply(turn(axis, mix(axis, aim, lift)), straight)
        end)
end

-- An arm with a can or a marker, which is held higher. ``shake`` is the place of
-- a shaken hand from -1 to 1.
function torch.can_arm(side, pitch, yaw, lift, shake, marker)
    local aim, aside = ahead(pitch, yaw)
    shake = shake or 0
    return pose_arm(side, mix(side.upper, toward(aim.x * 0.5 + 0.18 * side.out, aim.y * 0.5 + 0.1, aim.z * 0.4 - 0.9), lift),
        mix(side.forearm, toward(aim.x - 0.1 * side.out, aim.y, aim.z + (marker and 0.45 or 0.15) + 0.22 * shake), lift),
        function(_, straight)
            if marker then return straight end
            local follow = ue.multiply(ue.quaternion({pitch = pitch, yaw = 90 + aside, roll = 20 * shake}), ue.inverse(AHEAD))
            return mix_turn(straight, ue.multiply(follow, side.upright), lift)
        end)
end

-- An arm with the radio before the chest, where its player can read the display;
-- ``speak`` from 0 to 1 brings it to the mouth.
function torch.handset_arm(side, pitch, yaw, lift, speak)
    local aim, out = ahead(pitch * 0.4, yaw * 0.6), side.out
    local x, z = aim.x * 0.3, aim.z * 0.3
    -- Found by a search for the least bent wrist.
    local upper = mix(toward(0.48 * out + x, 0.48, z - 0.73), toward(0.48 * out + x, 0.80, z - 0.36), speak)
    local forearm = mix(toward(x - 0.61 * out, 0.77, z - 0.18), toward(x - 0.77 * out, 0.22, z + 0.60), speak)
    local front = mix(toward(-0.29 * out - x, -0.81, 0.51 - z), toward(0.07 * out - x, -1, -z), speak)
    local wanted = ue.multiply(facing(front, mix(toward(0.30 * out, 0.43, 0.85), toward(0.63 * out, 0.03, 0.78), speak)), side.radio)
    return pose_arm(side, mix(side.upper, upper, lift), mix(side.forearm, forearm, lift), function(_, straight) return mix_turn(straight, wanted, lift) end)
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

-- Puts a thing into the hand of a side. Bones can be scaled, and places in them are.
local function give(item, held, side)
    local shape = SIDES[side]
    local scale = ue.get(ue.result(item.posed, "GetBoneScaleByName", FName(shape.bones[3]), 0), "X")
    if type(scale) ~= "number" or scale < 1e-6 then scale = 1 end
    local place = shape.place[held.what]
    local p = place.point
    held.side = side
    return ue.attach(held.actor, item.posed, {point = {x = p.x / scale, y = p.y / scale, z = p.z / scale}, rotation = place.rotation},
        true, shape.bones[3])
end

-- ``item`` is the figure and keeps each held thing by its kind, torch or can. The
-- radio (its ``look`` is known then) has the place of the torch.
local function take(world, item, kind, side, now, look)
    local model = look or kind == "torch" and class(now)
    local posed = model and body_of(item)
    if not posed then return nil end
    local spawn = item.pose.inside and {point = {x = 0, y = 0, z = -100000}, rotation = item.pose.rotation} or item.pose
    local actor, body
    if kind == "can" and look.brush then actor = look.brush()
    elseif kind == "can" then actor = can.create(world, look, spawn, now)
    elseif look then actor, body = handset.create(world, look, spawn, now)
    else actor = ue.result(world, "SpawnActor", model, ue.xyz(spawn.point), ue.pyr(spawn.rotation)) end
    if not ue.valid(actor) then return nil end
    ue.call(actor, "SetActorEnableCollision", false)
    ue.call(posed, "CopyPoseFromSkeletalComponent", item.component)
    local held = {actor = actor, lift = 0, what = kind == "can" and look.marker and "marker" or body and "handset" or kind, body = body, brush = look and look.brush}
    if not give(item, held, side) then
        ue.destroy(actor)
        return nil
    end
    show_posed(item, true)
    if held.what == "torch" then held.main, held.fill, held.lens = ue.get(actor, "SpotLight"), ue.get(actor, "gakeGI"), add_lens(actor) end
    return held
end

local function put_away(item, kind)
    local held = item[kind]
    if not held then return end
    item[kind] = nil
    hiss.stop(held.hiss)
    hiss.still(held.shaken)
    ue.destroy(held.actor)
    if not item.torch and not item.can and not item.low and ue.valid(item.actor) then show_posed(item, false) end
end

-- A figure that crouches needs the second body too. ``item.low`` is how low it is.
local function lower(item, on, distance, dt)
    if not item.low and (not on or distance > DRAW_CM ^ 2 or not body_of(item)) then return end
    if not item.low and not item.torch and not item.can then show_posed(item, true) end
    item.low = crouch.lower(item.low, on, dt)
    if item.low == 0 or distance > KEEP_CM ^ 2 then
        item.low = nil
        if not item.torch and not item.can then show_posed(item, false) end
    end
end

-- Takes everything from the hands of a figure.
function torch.drop(item)
    if not item then return end
    if item.low then
        item.low = nil
        if not item.torch and not item.can and ue.valid(item.actor) then show_posed(item, false) end
    end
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

-- The can sprays (1) or is shaken (2), the marker writes (5) or is shaken (6),
-- with the sounds of it.
local function spray(world, held, state, distance, now)
    local spraying = state == 1
    if state ~= 2 then hiss.still(held.shaken) end
    if state == 5 then
        held.writing = held.writing or {}
        hiss.write(world, held.writing, ue.xyz_of(held.actor), distance, now)
        held.shake, held.shaken = 0.12 * math.sin(now * 0.021), nil
        return
    end
    if state == 2 or state == 6 then
        held.shaken = held.shaken or {since = now}
        local age = now - held.shaken.since
        if state == 2 then hiss.rattle(held.shaken, ue.xyz_of(held.actor), distance, age) end
        held.shake = hiss.hand(age)
    else
        held.shaken, held.shake = nil, nil
    end
    if spraying and not held.spraying then
        hiss.stop(held.hiss)
        held.hiss = hiss.start(ue.xyz_of(held.actor), distance)
    elseif not spraying and held.hiss then
        hiss.stop(held.hiss)
        held.hiss = nil
    end
    held.spraying = spraying
end

-- Takes a thing into the hand of a side or puts it away, and moves the arm by it.
-- What is in the other hand is put down from there first.
local function hold(world, item, kind, side, told, distance, now, dt, budget, look)
    local held = item[kind]
    -- The torch goes down before the radio comes up, and the other way round.
    if held and kind == "torch" and (held.what == "handset") ~= (look ~= nil) then told = nil end
    if held and look and kind == "can" and ((held.what == "marker") ~= (look.marker ~= nil) or held.brush ~= look.brush) then
        -- The other thing was taken instead: the arm stays where it is.
        local lift = held.lift
        put_away(item, kind)
        held = take(world, item, kind, side, now, look)
        if not held then return budget end
        item[kind], held.lift = held, lift
    end
    if distance > (held and KEEP_CM or DRAW_CM) ^ 2 or (held and not ue.valid(held.actor)) then
        put_away(item, kind)
        return budget
    end
    if not held then
        local retry = kind .. "_retry"
        if not told or budget < 1 or now < (item[retry] or 0) then return budget end
        item[retry], budget = now + 1000, budget - 1
        held = take(world, item, kind, side, now, look)
        if not held then return budget end
        item[kind], item[retry] = held, nil
    end
    if told then held.aim = told.rotation end
    held.lift = math.max(0, math.min(1, held.lift + (told and held.side == side and dt or -dt) / LIFT_MS))
    if not told and held.lift == 0 then
        put_away(item, kind)
        return budget
    end
    if held.side ~= side and held.lift == 0 then give(item, held, side) end
    local aim, last = held.aim, held.arm
    if held.what == "handset" then
        local speak = held.speak or 0
        held.speak = math.max(0, math.min(1, speak + (told and item.speaking and dt or -dt) / SPEAK_MS))
        if held.speak ~= speak then last = nil end
        if held.lamp ~= item.speaking then
            held.lamp = item.speaking
            handset.speak(held.body, held.lamp)
        end
    end
    if not last or held.shake or last.shake or last.lift ~= held.lift or last.side ~= held.side or math.abs(last.pitch - aim.pitch) > 0.1 or math.abs(last.yaw - aim.yaw) > 0.1 then
        local eased = held.lift * held.lift * (3 - 2 * held.lift)
        local side = SIDES[held.side]
        local bones, hand
        if held.speak then
            bones, hand = torch.handset_arm(side, aim.pitch, aim.yaw, eased, held.speak * held.speak * (3 - 2 * held.speak))
        else
            bones, hand = (kind == "can" and torch.can_arm or torch.arm)(side, aim.pitch, aim.yaw, eased, held.shake, held.what == "marker")
        end
        held.arm = {lift = held.lift, side = held.side, pitch = aim.pitch, yaw = aim.yaw, shake = held.shake, bones = bones, hand = hand}
    end
    return budget
end

-- ``hands`` says what the player holds: ``torch`` and ``can`` are smoothed poses
-- from torch.read or nil, ``light`` the newest known light, ``can_state``
-- 1 for a can that sprays and 2 for a shaken one, 5 and 6 the same for a marker,
-- and ``look`` its pictures. ``phone`` is the pose of the radio, ``phone_state``
-- 1 while the player speaks into it and ``phone_look`` its pictures. The right hand is the one that paints: a torch is
-- there only when it is alone. ``crouch`` says that the player crouches.
-- ``distance`` is squared. Call after the figure has moved.
function torch.update(world, item, hands, distance, now, dt, budget)
    lower(item, hands.crouch, distance, dt)
    local painting = hands.look and hands.can
    -- A change of the marker for the can is too short to give the torch back.
    if painting or item.can then item.painted = now end
    local busy = item.painted and now - item.painted < CHANGE_MS
    local phone = hands.phone and hands.phone_look
    item.speaking = hands.phone_state == 1
    budget = hold(world, item, "torch", busy and "l" or "r", phone and hands.phone or hands.torch, distance, now, dt, budget, phone or nil)
    if not item.torch or item.torch.side == "l" then
        budget = hold(world, item, "can", "r", painting, distance, now, dt, budget, hands.look)
    end
    if item.torch and item.torch.what == "torch" then shine(item.torch, hands.torch and hands.light or 0, distance) end
    if item.can then spray(world, item.can, hands.can and hands.can_state or 0, distance, now) end
    if not item.torch and not item.can and not item.low then return budget end
    ue.call(item.posed, "CopyPoseFromSkeletalComponent", item.component)
    if item.low then crouch.bend(item.posed, item.low) end
    for _, held in ipairs({item.torch or item.can, item.torch and item.can}) do
        for index, name in ipairs(SIDES[held.side].bones) do
            ue.call(item.posed, "SetBoneRotationByName", FName(name), ue.pyr(held.arm.bones[index]), 1)
        end
        if distance < FINGERS_CM ^ 2 then
            local arm = held.arm
            arm.fingers = arm.fingers or {}
            for index, finger in ipairs(SIDES[held.side].fingers[held.what]) do
                arm.fingers[index] = arm.fingers[index] or ue.pyr(ue.rotator(ue.multiply(arm.hand, finger[2])))
                ue.call(item.posed, "SetBoneRotationByName", FName(finger[1]), arm.fingers[index], 1)
            end
        end
    end
    return budget
end

function torch.reset()
    torch.retry = nil
    handset.reset()
    can.reset()
    hiss.reset()
end

return torch
