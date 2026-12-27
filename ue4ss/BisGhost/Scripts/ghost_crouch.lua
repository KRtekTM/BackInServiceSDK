local ue = require("ghost_unreal")
local motion = require("ghost_motion")
local crouch = {}

-- The player crouches while the left Ctrl is held. The engine can do it, only the
-- game does not use it: a crouched character is shorter, slower, and does not
-- stand up where there is no room. The camera of the game does not know about it
-- and has to be moved here.
local KEY_NAME = "LeftControl"
local key
local HALF_CM = 50          -- half of the height of the crouched player
local EYE_CM = 96           -- above the floor
local SPEED_CM_S = 150
local MOVE_MS = 240
local WALKING = {[1] = true, [2] = true}
-- The place of a walking player is told for his full height, 84 cm above his feet.
local STAND_CM = 84
local own, low, camera_z = nil, 0, nil

local function eased(value) return value * value * (3 - 2 * value) end

local function toward(value, on, dt)
    return math.max(0, math.min(1, value + (on and dt or -dt) / MOVE_MS))
end

function crouch.reset()
    own, low, camera_z = nil, 0, nil
end

-- Where the middle of a crouched character would be if he stood.
function crouch.standing(pawn, point)
    if not point or ue.get(pawn, "bIsCrouched") ~= true then return point end
    local half = ue.get(ue.get(pawn, "CapsuleComponent"), "CapsuleHalfHeight")
    if type(half) ~= "number" then return point end
    return {x = point.x, y = point.y, z = point.z - half + STAND_CM}
end

local function prepare(pawn)
    local movement, capsule, camera = ue.get(pawn, "CharacterMovement"), ue.get(pawn, "CapsuleComponent"), ue.get(pawn, "FirstPersonCamera")
    if not ue.valid(movement) or not ue.valid(capsule) or not ue.valid(camera) then return nil end
    local place, half = motion.point(ue.get(camera, "RelativeLocation")), ue.get(capsule, "CapsuleHalfHeight")
    if not place or type(half) ~= "number" then return nil end
    local ok = pcall(function()
        movement.NavAgentProps.bCanCrouch = true
        movement.CrouchedHalfHeight = HALF_CM
        movement.MaxWalkSpeedCrouched = SPEED_CM_S
        movement.bCanWalkOffLedgesWhenCrouching = true
    end)
    return ok and {pawn = pawn, movement = movement, capsule = capsule, camera = camera, place = place, half = half,
        radius = ue.get(capsule, "CapsuleRadius") or 25} or nil
end

local function place_camera(z)
    if camera_z == z then return end
    camera_z = z
    ue.call(own.camera, "K2_SetRelativeLocation", {X = own.place.x, Y = own.place.y, Z = z}, false, {}, true)
end

-- Whether there is room to stand up. The engine checks it too, but only after
-- the camera would have moved.
local function room(world)
    local point = motion.point(ue.result(own.pawn, "K2_GetActorLocation"))
    if not point then return false end
    local none, radius = {R = 0, G = 0, B = 0, A = 0}, own.radius - 1
    local top = point.z - HALF_CM + 2 * own.half - radius
    return ue.result(ue.object("/Script/Engine.Default__KismetSystemLibrary"), "SphereTraceSingle", world,
        {X = point.x, Y = point.y, Z = point.z}, {X = point.x, Y = point.y, Z = top}, radius, 0, false, {own.pawn}, 0, {}, true, none, none, 0) ~= true
end

function crouch.release()
    if own and ue.valid(own.pawn) then
        ue.call(own.pawn, "UnCrouch", false)
        place_camera(own.place.z)
    end
    crouch.reset()
end

-- Call before the characters move in this frame.
function crouch.tick(world, context, dt)
    local pawn = ue.get(context, "Pawn")
    local able = ue.valid(pawn) and not ue.valid(ue.get(pawn, "Loco")) and type(ue.get(pawn, "equip_busy")) == "boolean"
        and ue.get(pawn, "IsSitting") ~= true
    if own and (not able or ue.key(own.pawn) ~= ue.key(pawn) or not ue.valid(own.camera)) then crouch.release() end
    if not able then return end
    key = key or {KeyName = FName(KEY_NAME)}
    local wanted = ue.result(context, "IsInputKeyDown", key) == true and ue.get(context, "bShowMouseCursor") ~= true
    if not own then
        own = wanted and prepare(pawn) or nil
        if not own then return end
    end
    local down = ue.get(pawn, "bIsCrouched") == true
    -- In the air the engine would keep the head where it is and not the feet.
    if down ~= wanted and WALKING[ue.get(own.movement, "MovementMode")] and (wanted or room(world)) then
        ue.call(pawn, wanted and "Crouch" or "UnCrouch", false)
        down = wanted
    end
    low = toward(low, down, dt)
    local standing = own.place.z + own.half
    place_camera(standing + (EYE_CM - standing) * eased(low) - (down and HALF_CM or own.half))
end

-- The figure of another player -----------------------------------------------

-- The game has no such animation. The legs keep the steps of the walk and are
-- bent by how low the hips are; places are in the space of the mesh, +Y ahead.
local DROP_CM, BACK_CM = 47, 17
local LEAN = {spine_01 = 16, spine_03 = 32, neck_01 = 14, head = 0, upperarm_l = -12, upperarm_r = -12}
local LEAN_ORDER = {"spine_01", "spine_03", "neck_01", "head", "upperarm_l", "upperarm_r"}
local COMPONENT = 1

-- How low the figure is, 0 to 1, a frame later.
function crouch.lower(value, on, dt) return toward(value or 0, on, dt) end

local function place_of(posed, bone) return motion.point(ue.result(posed, "GetBoneLocationByName", FName(bone), COMPONENT)) end

local function turn_of(posed, bone)
    local rotation = motion.rotation(ue.result(posed, "GetBoneRotationByName", FName(bone), COMPONENT))
    return rotation and ue.quaternion(rotation)
end

local function direction(from, to)
    local x, y, z = to.x - from.x, to.y - from.y, to.z - from.z
    local length = math.sqrt(x * x + y * y + z * z)
    if length < 1e-6 then return {x = 0, y = 0, z = -1}, 0 end
    return {x = x / length, y = y / length, z = z / length}, length
end

-- Where the knee is between a hip and an ankle; it goes ahead and a bit out.
function crouch.knee(hip, foot, thigh, calf, out)
    local axis, length = direction(hip, foot)
    length = math.max(math.abs(thigh - calf) + 0.1, math.min(thigh + calf - 0.1, length))
    local along = (length * length + thigh * thigh - calf * calf) / (2 * length)
    local aside = math.sqrt(math.max(0, thigh * thigh - along * along))
    local pole = {x = 0.3 * out, y = 1, z = 0}
    local dot = pole.x * axis.x + pole.y * axis.y + pole.z * axis.z
    pole = direction({x = 0, y = 0, z = 0}, {x = pole.x - dot * axis.x, y = pole.y - dot * axis.y, z = pole.z - dot * axis.z})
    return {x = hip.x + axis.x * along + pole.x * aside, y = hip.y + axis.y * along + pole.y * aside, z = hip.z + axis.z * along + pole.z * aside}
end

-- Bends a body that has just got the pose of the animation.
function crouch.bend(posed, value)
    local amount = eased(value)
    local pelvis = place_of(posed, "pelvis")
    local legs, upper = {}, {}
    for letter, out in pairs({l = 1, r = -1}) do
        local leg = {out = out}
        for _, bone in ipairs({"thigh", "calf", "foot"}) do
            leg[bone] = {name = bone .. "_" .. letter, point = place_of(posed, bone .. "_" .. letter), turn = turn_of(posed, bone .. "_" .. letter)}
            if not leg[bone].point or not leg[bone].turn then return end
        end
        legs[#legs + 1] = leg
    end
    for _, bone in ipairs(LEAN_ORDER) do upper[bone] = turn_of(posed, bone) end
    if not pelvis then return end
    local drop, back = DROP_CM * amount, BACK_CM * amount
    local function set(bone, turn) ue.call(posed, "SetBoneRotationByName", FName(bone), ue.pyr(ue.rotator(turn)), COMPONENT) end
    ue.call(posed, "SetBoneLocationByName", FName("pelvis"), {X = pelvis.x, Y = pelvis.y - back, Z = pelvis.z - drop}, COMPONENT)
    for _, bone in ipairs(LEAN_ORDER) do
        local half = math.rad(LEAN[bone] * amount) / 2
        if upper[bone] then set(bone, ue.multiply({x = -math.sin(half), y = 0, z = 0, w = math.cos(half)}, upper[bone])) end
    end
    for _, leg in ipairs(legs) do
        local thigh, thigh_length = direction(leg.thigh.point, leg.calf.point)
        local calf, calf_length = direction(leg.calf.point, leg.foot.point)
        local hip = {x = leg.thigh.point.x, y = leg.thigh.point.y - back, z = leg.thigh.point.z - drop}
        local knee = crouch.knee(hip, leg.foot.point, thigh_length, calf_length, leg.out)
        set(leg.thigh.name, ue.multiply(ue.turn(thigh, (direction(hip, knee))), leg.thigh.turn))
        set(leg.calf.name, ue.multiply(ue.turn(calf, (direction(knee, leg.foot.point))), leg.calf.turn))
        set(leg.foot.name, leg.foot.turn)
    end
end

return crouch
