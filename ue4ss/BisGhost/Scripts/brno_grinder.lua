-- The organ grinder: a passenger of the game in a straw hat with a red ribbon and a bow
-- tie. He turns the crank of the barrel organ, steps aside for whoever comes and watches.
-- His body moves by the animation of the game; a second figure copies it in every frame
-- and its right arm goes to the handle of the crank.
local ue = require("ghost_unreal")
local assets = require("brno_asset")
local people = require("brno_people")
local motion = require("ghost_motion")
local typing = require("brno_typing")
local organ = require("brno_organ")
local space = require("brno_space")
local grinder = {}

-- Set in the game by the look of him: which passenger he is, and where on the bones the hat
-- and the tie sit (cm; x up, y ahead, z to his right hand) and how they are leaned (degrees).
grinder.shape = "casual_m_059/casual-m-0059"
grinder.hat = {bone = "head", x = 13.5, y = 1.5, z = 0, lean = -6}
grinder.tie = {bone = "neck_01", x = 1.5, y = 8.5, z = 0, lean = 0}
grinder.GRIP = {ahead = 8.5, up = 2.5}   -- from the wrist to the middle of the handle
grinder.CURL = {32, 62, 38}              -- how the fingers bend around it (degrees)
grinder.HANDLE = 10                      -- cm from the crank to the middle of its handle
local MESH_TURN = -90
local CLIMB_CM_S = 2
local PACE, TURN_DEG_S, ARM_S = 85, 170, 0.45
local SEEN_CM, FAR_MS, RETRY_MS = 2500, 120, 3000
local KEEP_CM, ORGAN_CM = 80, 75         -- from the player, from the middle of the organ
local FINGERS = {"index", "middle", "ring", "pinky"}
local BONES = {"upperarm_r", "lowerarm_r", "hand_r"}
for _, finger in ipairs(FINGERS) do for i = 1, 3 do BONES[#BONES + 1] = finger .. "_0" .. i .. "_r" end end
local body, double, names, place, yaw, hold, retry, due, going, parts, worn

function grinder.reset() body, double, names, place, yaw, hold, retry, due, going, parts, worn = nil, nil, nil, nil, nil, 0, 0, 0, nil, {}, 0 end

local m = typing.math

-- Where the middle of the handle is when the crank is turned by ``angle`` degrees, and the
-- direction from the organ along the handle.
function grinder.handle(plan, angle)
    local r, y = math.rad(angle), math.rad(plan.yaw)
    local along, side, up = grinder.HANDLE, -plan.arm * math.sin(r), -plan.arm * math.cos(r)
    return {plan.axle.x + along * math.cos(y) - side * math.sin(y), plan.axle.y + along * math.sin(y) + side * math.cos(y), plan.axle.z + up},
        {math.cos(y), math.sin(y), 0}
end

-- The turns of the bones of the right arm that holds the handle; ``source`` is how the
-- animation has them: name = {p = place, q = turn}. ``share`` 0 to 1 leads the hand there.
function grinder.arm(source, handle, out, share)
    local list = {}
    local upper, lower, hand = source.upperarm_r, source.lowerarm_r, source.hand_r
    -- He faces the handle across: the fingers go over it, the little one is nearer to the organ.
    local side = {-out[1], -out[2], -out[3]}
    local ahead = m.sub(handle, upper.p)
    ahead = {ahead[1], ahead[2], 0}
    local along = ahead[1] * out[1] + ahead[2] * out[2]
    ahead = m.add(ahead, out, -along)
    local l = math.max(0.01, m.long(ahead))
    ahead = {ahead[1] / l, ahead[2] / l, -0.35}
    local to = m.frame(ahead, side)
    local from = m.frame(m.sub(source.middle_01_r.p, hand.p), m.sub(source.pinky_01_r.p, source.index_01_r.p))
    local delta = m.times(to, m.back(from))
    local forward, above = m.turn(to, {1, 0, 0}), m.turn(to, {0, 0, 1})
    if above[3] < 0 then above = {-above[1], -above[2], -above[3]} end
    local wrist = m.add(m.add(handle, forward, -grinder.GRIP.ahead), above, grinder.GRIP.up)
    wrist = m.mix(hand.p, wrist, share)
    local a, b = m.long(m.sub(lower.p, upper.p)), m.long(m.sub(hand.p, lower.p))
    local pole = {-0.4 * side[1] - 0.3 * ahead[1], -0.4 * side[2] - 0.3 * ahead[2], -1}
    local elbow, reached, missing = m.arm(upper.p, a, b, wrist, pole)
    local n0, n1 = m.cross(m.sub(lower.p, upper.p), m.sub(hand.p, lower.p)), m.cross(m.sub(elbow, upper.p), m.sub(reached, elbow))
    list[1] = {"upperarm_r", m.times(m.times(m.frame(m.sub(elbow, upper.p), n1), m.back(m.frame(m.sub(lower.p, upper.p), n0))), upper.q)}
    list[2] = {"lowerarm_r", m.times(m.times(m.frame(m.sub(reached, elbow), n1), m.back(m.frame(m.sub(hand.p, lower.p), n0))), lower.q)}
    if share > 0.5 then
        list[3] = {"hand_r", m.times(delta, hand.q)}
        local right = m.turn(to, {0, 1, 0})
        for _, finger in ipairs(FINGERS) do
            local bend = 0
            for i = 1, 3 do
                bend = bend + grinder.CURL[i] * (share * 2 - 1)
                local bone = finger .. "_0" .. i .. "_r"
                list[#list + 1] = {bone, m.times(m.around(right, bend), m.times(delta, source[bone].q))}
            end
        end
    end
    return list, {elbow = elbow, wrist = reached, missing = missing, forward = forward}
end

local function field(name, value)
    local instance = ue.result(body.component, "GetAnimInstance")
    if ue.valid(instance) then pcall(function() instance[name] = value end) end
end

local function dress(model, plan, base)
    for index, kind in ipairs({"hat", "tie"}) do
        if not parts[index] then
            local spec, actor = grinder[kind], model("flasinet", plan[kind])
            if not actor then return end
            parts[index] = actor
            ue.call(actor, "K2_AttachToComponent", double, FName(spec.bone), 0, 0, 0, false)
            ue.call(actor, "K2_SetActorRelativeLocation", {X = spec.x, Y = spec.y, Z = spec.z}, false, {}, true)
            -- Around the axis from ear to ear: a little into the forehead.
            ue.call(actor, "K2_SetActorRelativeRotation", {Pitch = 0, Yaw = spec.lean, Roll = 0}, false, {}, true)
            return
        end
    end
end

local function make(world, base, plan, now)
    if now < retry then return false end
    retry = now + RETRY_MS
    local move = people.moves[grinder.shape]
    local folder = "/Game/GEN3/NPC_models/"
    local mesh = assets.get(folder .. grinder.shape .. "." .. grinder.shape:match("[^/]+$"), now)
    local class = assets.get(folder .. move .. "." .. move:match("[^/]+$") .. "_C", now)
    if not mesh or not class then return false end
    place, yaw = {x = plan.grinder.x, y = plan.grinder.y, z = plan.grinder.z}, nil
    local pose = {point = {x = base.x + place.x, y = base.y + place.y, z = base.z + plan.grinder.z}, rotation = {pitch = 0, yaw = 0, roll = 0}}
    local actor = ue.spawn(world, "SkeletalMeshActor", pose)
    if not actor then return false end
    ue.call(ue.get(actor, "RootComponent"), "SetMobility", 2)
    local component = ue.get(actor, "SkeletalMeshComponent")
    if not (ue.valid(component) and ue.call(component, "SetSkeletalMeshAsset", mesh)) then ue.destroy(actor) return false end
    ue.call(component, "SetCollisionEnabled", 0)
    ue.call(component, "SetAnimInstanceClass", class)
    -- He is never drawn himself, so he must be told to move all the same.
    pcall(function() component.VisibilityBasedAnimTickOption = 0 end)
    body = {actor = actor, component = component, pose = pose}
    names = {}
    for _, bone in ipairs(BONES) do names[bone] = FName(bone) end
    local one = ue.result(actor, "AddComponentByClass", ue.object("/Script/Engine.PoseableMeshComponent"), false, ue.IDENTITY, false)
    if ue.valid(one) and ue.call(one, "SetSkinnedAssetAndUpdate", mesh, true) then
        double = one
        ue.call(double, "SetCollisionEnabled", 0)
        ue.call(component, "SetVisibility", false, false)
    end
    return true
end

-- He walks to where he is to be, around a player in his way or waits until there is a way,
-- and turns where he is to look.
local function walk(base, plan, wanted, look, player, dt)
    local dx, dy = wanted.x - place.x, wanted.y - place.y
    local left = math.sqrt(dx * dx + dy * dy)
    local moving, there = left > 4, left <= 4
    if moving then
        local x, y = space.around(place, wanted, player, math.min(left, PACE * dt), KEEP_CM, plan.middle, ORGAN_CM)
        moving = x ~= nil
        if moving then
            look = {x = place.x + (x - place.x) * 1000, y = place.y + (y - place.y) * 1000}
            place.x, place.y = x, y
        end
    end
    if going ~= moving then
        going = moving
        field("Speed", moving and 150.0 or 0.0)
    end
    -- The pavement slopes a little between the two places.
    place.z = place.z + math.max(-CLIMB_CM_S * dt, math.min(CLIMB_CM_S * dt, wanted.z - place.z))
    local to = math.deg(math.atan(look.y - place.y, look.x - place.x))
    yaw = yaw or to
    yaw = yaw + math.max(-TURN_DEG_S * dt, math.min(TURN_DEG_S * dt, motion.angle_delta(to, yaw)))
    ue.move(body, {point = {x = base.x + place.x, y = base.y + place.y, z = base.z + place.z}, rotation = {pitch = 0, yaw = yaw + MESH_TURN, roll = 0}})
    return there
end

local function copy(base, plan, angle)
    ue.call(double, "CopyPoseFromSkeletalComponent", body.component)
    if hold <= 0 then return end
    local source = {}
    for _, bone in ipairs(BONES) do
        local p, q = ue.result(body.component, "GetSocketLocation", names[bone]), ue.result(body.component, "GetSocketQuaternion", names[bone])
        if not p or not q then return end
        source[bone] = {p = {p.X - base.x, p.Y - base.y, p.Z - base.z}, q = {q.X, q.Y, q.Z, q.W}}
    end
    local handle, out = grinder.handle(plan, angle)
    for _, item in ipairs((grinder.arm(source, handle, out, hold * hold * (3 - 2 * hold)))) do
        ue.call(double, "SetBoneRotationByName", names[item[1]], typing.rotator(item[2]), 0)
    end
end

-- ``plan`` is that of the organ, ``turning`` whether he is to play, ``busy`` whether a
-- player holds the crank.
function grinder.tick(world, base, model, plan, eye, player, turning, now, dt)
    if not plan then return end
    if body and not ue.valid(body.actor) then grinder.reset() end
    if not body then make(world, base, plan, now) return end
    local dx, dy = eye.x - base.x - place.x, eye.y - base.y - place.y
    if dx * dx + dy * dy > SEEN_CM * SEEN_CM then
        if now < due then worn = worn + dt return end
        due = now + FAR_MS
    end
    dt, worn = dt + worn, 0
    local out = math.rad(plan.yaw)
    -- At the crank he looks over the organ into the street, aside at the one who turns.
    local front = {x = place.x + math.sin(out) * -100, y = place.y + math.cos(out) * 100}
    local there = walk(base, plan, turning and plan.grinder or plan.aside, turning and front or plan.turner, {x = player.x - base.x, y = player.y - base.y}, dt)
    hold = math.max(0, math.min(1, hold + (turning and there and dt or -dt) / ARM_S))
    if double and ue.valid(double) then
        copy(base, plan, (organ.crank()))
        dress(model, plan, base)
    end
end

-- Whether his hand is on the crank, so that it may turn.
function grinder.holds() return hold >= 1 or not body end

-- For brno_space.lua.
function grinder.crowd(list)
    if body and ue.valid(body.actor) then
        local p = body.pose.point
        list[#list + 1] = {actor = body.actor, x = p.x, y = p.y, z = p.z, worn = parts}
    end
end

function grinder.state() return string.format("grinder %s hand %.1f", tostring(body ~= nil), hold) end

function grinder.release()
    for _, part in pairs(parts) do ue.destroy(part) end
    if body then ue.destroy(body.actor) end
    grinder.reset()
end

grinder.reset()
return grinder
