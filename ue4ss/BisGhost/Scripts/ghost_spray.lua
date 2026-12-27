local motion = require("ghost_motion")
local ue = require("ghost_unreal")
local own = require("ghost_own")
local ride = require("ghost_ride")
local can = require("ghost_can")
local hiss = require("ghost_hiss")
local graffiti = require("ghost_graffiti")
local spray = {}

-- The player's own spray can. Shift+F takes it into the left hand, so the torch
-- (F) can stay in the right one, and the right mouse button (the left one is
-- the torch's) sprays the nickname on what is in front as long as it is held.
local REACH_CM = 330
local SPRINT_CM_S = 280     -- Shift is also for running, and a runner wants the torch
local RAISE_MS = 380
local AGAIN_CM = 90         -- an unfinished painting this near goes on
local AWAY = 0.7            -- cosine of the angle at which the player looks away from it
local TELL_MS = 4000        -- how long the SDK can pick a painting up
local HAND = {point = {x = 27, y = -13, z = -22}, rotation = {pitch = -4, yaw = 0, roll = -6}}
local DOWN_CM = 24
local KEYS = {}
local out, item, raised, since, blocked, playing, spraying, piece, piece_until, view, strokes, told
local counter = os.time() * 1000

function spray.reset()
    -- Nothing is destroyed here: the world is going away with everything in it.
    out, item, raised, since, blocked, playing, spraying, piece, piece_until, view, strokes, told = false, nil, 0, 0, nil, nil, false, nil, 0, nil, {}, false
end

local function key(name)
    KEYS[name] = KEYS[name] or {KeyName = FName(name)}
    return KEYS[name]
end

local function down(context, name) return ue.result(context, "IsInputKeyDown", key(name)) == true end
local function pressed(context, name) return ue.result(context, "WasInputKeyJustPressed", key(name)) == true end

-- The game ignores its torch key while it is "busy" with an item.
local function block(pawn)
    if pawn and not blocked and ue.get(pawn, "equip_busy") == false then
        pcall(function() pawn.equip_busy = true end)
        blocked = pawn
    elseif not pawn and blocked then
        if ue.valid(blocked) then pcall(function() blocked.equip_busy = false end) end
        blocked = nil
    end
end

local function put_away()
    hiss.stop(playing)
    ue.destroy(item)
    item, playing, raised, spraying = nil, nil, 0, false
end

function spray.release()
    block(nil)
    put_away()
    spray.reset()
end

local function safe(name)
    return type(name) == "string" and name:match("^[%w_%-]+$") ~= nil
end

-- The car that was hit: whose it is, its name and where its body is. Doors and
-- other parts are actors of their own, attached to the car. The last value says
-- that it is a train at all, maybe one of nobody.
local function car_of(actor, ghosts, player_id, now)
    for _ = 1, 6 do
        if not ue.valid(actor) then return end
        local wanted = ue.key(actor)
        for _, car in ipairs(own.cars(now)) do
            if ue.key(car) == wanted then return player_id, ue.name(car), own.pose(car), true end
        end
        for id, ghost in pairs(ghosts) do
            for slot_id, slot in pairs(ghost.slots) do
                if ue.valid(slot.actor) and ue.key(slot.actor) == wanted then
                    return id, ghost.metadata[slot_id] and ghost.metadata[slot_id].name, slot.pose, true
                end
            end
        end
        if (ue.class_name(actor) or ""):find("^BP_[Tt]rain_") then return nil, nil, nil, true end
        actor = ue.result(actor, "GetAttachParentActor")
    end
end

local function trace(world, pawn, from, rotation)
    local system = ue.object("/Script/Engine.Default__KismetSystemLibrary")
    local ahead = ue.rotate(ue.quaternion(rotation), {x = REACH_CM, y = 0, z = 0})
    local hit = {}
    local none = {R = 0, G = 0, B = 0, A = 0}
    local ok = ue.result(system, "LineTraceSingle", world, ue.xyz(from), {X = from.x + ahead.x, Y = from.y + ahead.y, Z = from.z + ahead.z},
        0, true, {pawn}, 0, hit, true, none, none, 0)
    local point, normal = motion.point(hit.ImpactPoint), hit.ImpactNormal
    if ok ~= true or not point or not normal then return nil end
    local component = ue.result(hit.Component, "Get")
    return point, {x = normal.X, y = normal.Y, z = normal.Z}, ue.valid(component) and ue.result(component, "GetOwner") or nil, component
end

-- What the right mouse button would paint, or nil where paint does not hold.
function spray.aim(world, pawn, from, rotation, ghosts, player_id, collisions, now)
    local point, normal, owner, component = trace(world, pawn, from, rotation)
    if not point then return nil end
    local kind = ue.class_name(component)
    if kind and kind:find("Skeletal", 1, true) then return nil end -- people
    local heading = math.rad(rotation.yaw)
    -- On the ground and on a ceiling the letters are turned to their painter.
    local up = math.abs(normal.z) < 0.8 and {x = 0, y = 0, z = 1}
        or {x = math.cos(heading) * (normal.z > 0 and 1 or -1), y = math.sin(heading) * (normal.z > 0 and 1 or -1), z = 0}
    local turned = graffiti.rotation(normal, up)
    if not turned then return nil end
    local place = {point = point, rotation = turned}
    if not ue.valid(owner) then return {place = place} end
    local with, car, frame, train = car_of(owner, ghosts, player_id, now)
    if not with then
        -- A train of nobody drives only in this game.
        return not train and {place = place} or nil
    end
    if not collisions or not frame or not safe(with) or not safe(car) then return nil end
    return {with = with, car = car, place = ue.pose_in_frame(place, frame)}
end

local function describe(work)
    local p, r = work.place.point, work.place.rotation
    return string.format('{"id":%d,"part":%.3f,"at":[%.1f,%.1f,%.1f,%.2f,%.2f,%.2f]%s}', work.id, work.part, p.x, p.y, p.z,
        r.pitch, r.yaw, r.roll, work.car and string.format(',"with":"%s","car":"%s"', work.with, work.car) or "")
end

-- The unfinished painting goes on when the player aims at it again.
local function begin(target)
    if not target then return nil end
    if piece and piece.part < 1 and piece.with == target.with and piece.car == target.car
        and motion.distance_squared(piece.place.point, target.place.point) < AGAIN_CM ^ 2 then return piece end
    counter = math.max(counter + 1, os.time() * 1000)
    target.id, target.part = counter, 0
    return target
end

-- Whether the wall being painted is still in front of the player.
local function reachable(work, from, rotation, ghosts, player_id, context, now)
    local place = work.place
    if work.car then
        local car = ride.car(work, ghosts, player_id, context, now)
        if not car then return false end
        place = ride.compose(car, place)
    end
    local ahead = ue.rotate(ue.quaternion(rotation), {x = 1, y = 0, z = 0})
    local x, y, z = place.point.x - from.x, place.point.y - from.y, place.point.z - from.z
    local distance = math.sqrt(x * x + y * y + z * z)
    return distance < REACH_CM + 60 and (x * ahead.x + y * ahead.y + z * ahead.z) > AWAY * distance
end

-- A new can has to be shaken before it paints.
local function shaking(now) return raised >= 1 and out and now - since < hiss.SHAKE_MS end

local function swing(world, camera, now)
    -- First the shaking, then calm strokes of the arm while painting.
    local roll, side, lift = 0, 0, 0
    local age = now - since
    if shaking(now) then
        local point = motion.point(ue.result(camera, "K2_GetComponentLocation"))
        local hand = point and hiss.shake(world, strokes, point, nil, age, now) or 0
        -- Gets going, and calms down at the end.
        hand = hand * math.min(1, age / 200, (hiss.SHAKE_MS - age) / 250)
        lift, roll, side = 4 * hand + 2 * math.min(1, age / 200, (hiss.SHAKE_MS - age) / 250), 14 * hand, 1.2 * hand
    elseif spraying then
        side, lift = spraying ~= true and -5 + 10 * spraying.part or 0, 2.2 * math.sin(now * 0.006)
    end
    return roll, side, lift
end

local function hold(world, camera, look, now, dt)
    if item and not ue.valid(item) then item = nil end
    if not item and out then
        if now < (spray.retry or 0) then return end
        spray.retry = now + 1000
        local arm = ue.valid(camera) and motion.point(ue.result(camera, "K2_GetComponentLocation"))
        if not arm then return end
        local made = can.create(world, look, {point = {x = arm.x, y = arm.y, z = arm.z - 500}, rotation = HAND.rotation}, now)
        if not made then return end
        if not ue.attach(made, camera, {point = {x = HAND.point.x, y = HAND.point.y, z = HAND.point.z - DOWN_CM}, rotation = HAND.rotation}, true) then
            ue.destroy(made)
            return
        end
        item, raised, spray.retry = made, 0, 0
    end
    if not item then return end
    local before = raised
    raised = math.max(0, math.min(1, raised + (out and dt or -dt) / RAISE_MS))
    if raised >= 1 and before < 1 then since = now end
    if raised == 0 and not out then
        put_away()
        return
    end
    local eased = raised * raised * (3 - 2 * raised)
    local roll, side, lift = swing(world, camera, now)
    local p, r = HAND.point, HAND.rotation
    ue.call(item, "K2_SetActorRelativeLocation", {X = p.x, Y = p.y + side, Z = p.z + lift - (1 - eased) * DOWN_CM}, false, {}, true)
    ue.call(item, "K2_SetActorRelativeRotation", {Pitch = r.pitch - (1 - eased) * 25, Yaw = r.yaw, Roll = r.roll + roll}, false, {}, true)
end

function spray.tick(world, context, payload, ghosts, collisions, now, dt)
    view = nil
    local look = type(payload.spray) == "table" and payload.spray or nil
    local pawn = ue.get(context, "Pawn")
    local on_foot = ue.valid(pawn) and not ue.valid(ue.get(pawn, "Loco")) and type(ue.get(pawn, "equip_busy")) == "boolean"
    if not look or not on_foot then
        if out or item or blocked then spray.release() end
        return
    end
    local velocity = ue.result(pawn, "GetVelocity")
    local running = velocity and velocity.X ^ 2 + velocity.Y ^ 2 > SPRINT_CM_S ^ 2
    local shift = not running and (down(context, "LeftShift") or down(context, "RightShift"))
    local free = ue.get(context, "bShowMouseCursor") ~= true
    if pressed(context, "F") and free then
        if shift then out = not out end
    end
    block(shift and pawn or nil)
    local camera = ue.get(pawn, "FirstPersonCamera")
    hold(world, camera, look, now, dt)
    if item and raised >= 1 and out then
        local rotation = motion.rotation(ue.result(camera, "K2_GetComponentRotation"))
        local from = motion.point(ue.result(camera, "K2_GetComponentLocation"))
        local body = motion.rotation(ue.result(pawn, "K2_GetActorRotation"))
        if rotation and body then
            view = {pitch = rotation.pitch, yaw = motion.angle_delta(rotation.yaw, body.yaw), state = shaking(now) and 2 or spraying and 1 or 0}
        end
        if not (free and from and rotation and not shaking(now) and down(context, "RightMouseButton")) then
            spraying = false
        elseif not spraying and pressed(context, "RightMouseButton") then
            -- Without a wall in reach the can only hisses.
            local work = begin(spray.aim(world, pawn, from, rotation, ghosts, payload.player_id, collisions, now))
            piece, spraying = work or piece, work or true
            hiss.stop(playing)
            playing = hiss.start(world, from, nil, now)
        elseif spraying and spraying ~= true then
            if not reachable(spraying, from, rotation, ghosts, payload.player_id, context, now) then
                spraying = false
            else
                spraying.part = math.min(1, spraying.part + dt / graffiti.SPRAY_MS)
                piece_until = now + TELL_MS
                if spraying.part >= 1 then spraying = false end
            end
        end
    else
        spraying = false
    end
    if playing and not spraying then
        hiss.stop(playing)
        playing = nil
    end
    told = piece ~= nil and now < piece_until
end

-- For the SDK: the can in the hand and the newest painting.
function spray.export()
    return (view and string.format(',"spray":[%.1f,%.1f,%d]', view.pitch, view.yaw, view.state) or "")
        .. (piece and told and ',"paint":' .. describe(piece) or "")
end

spray.reset()
return spray
