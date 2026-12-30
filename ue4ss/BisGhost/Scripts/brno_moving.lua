-- What moves by itself on the square: the lit wheel in the park at the end of Rašínova,
-- whose cabins stay upright, and the hands of the clocks: the golden house by the stop, the
-- three faces on the lamp post by Zámečnická and the tower of St James. All go by the clock of the room, so everybody sees the same.
local ue = require("ghost_unreal")
local moving = {}

moving.TURN_S = 200                 -- one turn of the wheel
local WHEEL_MS, HANDS_MS = 40, 500
local CUBE, BLACK = "/Engine/BasicShapes/Cube", "/Engine/BasicShapes/BasicShapeMaterial"
local plan, rotor, cabins, hands, places, wheel_due, hands_due, failed

function moving.reset() plan, rotor, cabins, hands, places, wheel_due, hands_due, failed = nil, nil, {}, {}, nil, 0, 0, false end

-- The angle of the wheel in degrees, ``seconds`` since midnight of the room.
function moving.angle(seconds) return seconds / moving.TURN_S * 360 % 360 end

-- Where cabin ``index`` hangs, relative to the axle; ``angle`` as above.
function moving.cabin(wheel, index, angle)
    local a = math.rad(angle + (index - 1) * 360 / wheel.count)
    local flat, yaw = math.cos(a) * wheel.radius, math.rad(wheel.yaw)
    return {x = math.cos(yaw) * flat, y = math.sin(yaw) * flat, z = math.sin(a) * wheel.radius}
end

-- Clockwise from twelve, in degrees: the hour hand and the minute hand.
function moving.hands(seconds) return seconds / 43200 * 360 % 360, seconds / 3600 * 360 % 360 end

-- ``model(kind, parts)`` makes one actor from our own pieces, see namesti.lua.
local function wheel(base, folder, model, seconds, now)
    if failed then return end
    if not plan then
        plan = dofile(folder .. "kolo.lua")
        return
    end
    if not rotor then
        rotor = model("kolo", plan.rotor)
        failed = not rotor
        return
    end
    if #cabins < plan.count then
        local actor = model("kolo", plan.cabin)
        failed = not actor
        cabins[#cabins + 1] = actor and {actor = actor}
    end
    if now < wheel_due then return end
    wheel_due = now + WHEEL_MS
    local angle, axle = moving.angle(seconds), {x = base.x + plan.x, y = base.y + plan.y, z = base.z + plan.z}
    if not ue.valid(rotor) then return end
    ue.call(rotor, "K2_SetActorLocationAndRotation", ue.xyz(axle), {Pitch = angle, Yaw = plan.yaw, Roll = 0}, false, {}, true)
    for index, cabin in ipairs(cabins) do
        if ue.valid(cabin.actor) then
            local at = moving.cabin(plan, index, angle)
            ue.move(cabin, {point = {x = axle.x + at.x, y = axle.y + at.y, z = axle.z + at.z}, rotation = {pitch = 0, yaw = plan.yaw, roll = 0}})
        end
    end
end

local function hand(world, spec, pose)
    local cube, black = ue.object(CUBE .. ".Cube"), ue.object(BLACK .. ".BasicShapeMaterial")
    if not cube or not black then
        if LoadAsset then pcall(LoadAsset, CUBE .. ".Cube") pcall(LoadAsset, BLACK .. ".BasicShapeMaterial") end
        return
    end
    local actor = ue.spawn(world, "StaticMeshActor", pose)
    local component = actor and ue.get(actor, "StaticMeshComponent")
    if not ue.valid(component) then return end
    ue.call(component, "SetMobility", 2)
    ue.call(component, "SetStaticMesh", cube)
    local look = ue.result(component, "CreateDynamicMaterialInstance", 0, black, FName("None"))
    if ue.valid(look) then ue.call(look, "SetVectorParameterValue", FName("Color"), {R = 0.01, G = 0.01, B = 0.01, A = 1}) end
    ue.call(component, "SetCastShadow", false)
    ue.call(actor, "SetActorScale3D", {X = 0.008, Y = spec.wide / 100, Z = spec.long / 100})
    return {actor = actor}
end

-- Where a hand is, relative to the square. ``face``: the middle of the clock, ``yaw`` the way
-- somebody looks at it, ``out`` how far the hands stand before it; ``angle`` clockwise.
function moving.hand(face, name, angle)
    local spec, way, a = face[name], math.rad(face.yaw), math.rad(angle)
    -- A tenth of the hand reaches behind the middle; the minute hand is in front.
    local along, up = math.sin(a) * spec.long * 0.4, math.cos(a) * spec.long * 0.4
    local out = face.out + (name == "minute" and 1.2 or 0)
    return {point = {x = face.x - math.cos(way) * out - math.sin(way) * along,
        y = face.y - math.sin(way) * out + math.cos(way) * along,
        z = face.z + up}, rotation = {pitch = 0, yaw = face.yaw, roll = angle}}
end

local function clock(world, base, folder, seconds, now)
    if now < hands_due then return end
    hands_due = now + HANDS_MS
    places = places or dofile(folder .. "mista.lua").hodiny or {}
    local turn = {}
    turn.hour, turn.minute = moving.hands(seconds)
    for index, face in ipairs(places) do
        for name, angle in pairs(turn) do
            local key, pose = name .. index, moving.hand(face, name, angle)
            local at = pose.point
            at.x, at.y, at.z = base.x + at.x, base.y + at.y, base.z + at.z
            if not hands[key] or not ue.valid(hands[key].actor) then hands[key] = hand(world, face[name], pose) end
            if hands[key] then ue.call(hands[key].actor, "K2_SetActorLocationAndRotation", ue.xyz(at), ue.pyr(pose.rotation), false, {}, true) end
        end
    end
end

function moving.tick(world, base, folder, model, seconds, now)
    wheel(base, folder, model, seconds, now)
    clock(world, base, folder, seconds, now)
end

function moving.state()
    local count = 0
    for _ in pairs(hands) do count = count + 1 end
    return string.format("wheel %s cabins %d hands %d", tostring(rotor ~= nil), #cabins, count)
end

-- The pieces of the wheel belong to the square, which clears them itself.
function moving.release()
    for _, item in pairs(hands) do ue.destroy(item.actor) end
    moving.reset()
end

moving.reset()
return moving
