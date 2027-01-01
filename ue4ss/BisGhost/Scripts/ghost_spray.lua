local motion = require("ghost_motion")
local ue = require("ghost_unreal")
local own = require("ghost_own")
local ride = require("ghost_ride")
local can = require("ghost_can")
local hiss = require("ghost_hiss")
local graffiti = require("ghost_graffiti")
local handset = require("ghost_handset")
local shop = require("ghost_shop")
local chore = require("brno_chore")
local wall = require("brno_wall")
local spray = {}

-- The player's own marker and spray can. Shift+F takes the marker into the right
-- hand, then the can, then nothing; what has to be bought first is left out. The torch (F) goes to the left one meanwhile.
-- The right mouse button (the left one is the torch's) writes or sprays the
-- nickname on what is in front as long as it is held.
local NEXT = {none = "marker", marker = "can", can = "none"}
-- How far from the eyes: with a can one stands back, a nib has to touch the wall.
local REACH_CM = {can = 330, marker = 85}
local LEAVE_CM = {can = 60, marker = 20}
local SPRINT_CM_S = 280     -- Shift is also for running, and a runner wants the torch
local RAISE_MS = 380
local HEIGHT_CM = {can = 70, marker = 24}  -- of the picture, as in graffiti_room.py
local LOOK_MS = 150          -- how often it is checked that there still is something to paint on
local AGAIN_CM = {can = 90, marker = 40}   -- an unfinished painting this near goes on
local AWAY = 0.7            -- cosine of the angle at which the player looks away from it
local TELL_MS = 4000        -- how long the SDK can pick a painting up
local HANDS = {
    can = {point = {x = 27, y = 13, z = -22}, rotation = {pitch = -4, yaw = 0, roll = 6}},
    marker = {point = {x = 20, y = 11, z = -13}, rotation = {pitch = -62, yaw = -9, roll = 0}},
}
local DOWN_CM = 24
-- The game holds its torch 12.5 cm to the right.
local TORCH_CLASS = "FLASHLIGHT_IITEM_BP_C"
local TORCH_SIDE_CM, TORCH_DOWN_CM, PASS_MS = -25, -26, 700
local KEYS = {}
-- ``out`` is the thing the player wants to hold, ``shown`` the one in the hand.
local out, shown, item, raised, since, blocked, playing, spraying, piece, piece_until, view, strokes, told, lamp, passed, look_at
local counter = os.time() * 1000

function spray.reset()
    -- Nothing is destroyed here: the world is going away with everything in it.
    out, shown, item, raised, since, blocked, playing, spraying, piece, piece_until, view, strokes, told, lamp, passed, look_at = "none", nil, nil, 0, 0, nil, nil, false, nil, 0, nil, {}, false, nil, 0, 0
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
    hiss.still(strokes)
    ue.destroy(item)
    item, playing, raised, spraying = nil, nil, 0, false
end

local function place_torch(actor, y, z)
    ue.call(actor, "K2_SetActorRelativeLocation", {X = 0, Y = y, Z = z}, false, {}, true)
end

-- The game's torch goes below the view from hand to hand: it is in the left one
-- as long as the right one has something else. The radio does the same by itself.
local function pass_torch(pawn, dt)
    local wanted = (out ~= "none" or item) and 1 or 0
    local actor = ue.get(ue.get(pawn, "Equip"), "ChildActor")
    if not ue.valid(actor) or ue.class_name(actor) ~= TORCH_CLASS or ue.get(pawn, "equipped") == false then
        actor = nil
    end
    if lamp and (not actor or ue.key(lamp) ~= ue.key(actor)) then
        if ue.valid(lamp) then place_torch(lamp, 0, 0) end
        lamp = nil
    end
    if not actor then
        -- An empty hand needs no time.
        if handset.held() and passed ~= wanted then
            passed = wanted > passed and math.min(1, passed + dt / PASS_MS) or math.max(wanted, passed - dt / PASS_MS)
        elseif not handset.held() then
            passed = wanted
        end
        return handset.held() or nil
    end
    if passed == wanted and (lamp or wanted == 0) then return actor end
    passed = wanted > passed and math.min(1, passed + dt / PASS_MS) or math.max(wanted, passed - dt / PASS_MS)
    lamp = passed > 0 and actor or nil
    place_torch(actor, TORCH_SIDE_CM * passed * passed * (3 - 2 * passed), TORCH_DOWN_CM * math.sin(math.pi * passed))
    return actor
end

-- How far the thing of the other hand is on its way to the left one, 0 to 1.
function spray.passed() return passed end

function spray.release()
    block(nil)
    put_away()
    if ue.valid(lamp) then place_torch(lamp, 0, 0) end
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

local function trace(world, pawn, from, rotation, reach)
    local system = ue.object("/Script/Engine.Default__KismetSystemLibrary")
    local ahead = ue.rotate(ue.quaternion(rotation), {x = reach, y = 0, z = 0})
    local hit = {}
    local none = {R = 0, G = 0, B = 0, A = 0}
    local ok = ue.result(system, "LineTraceSingle", world, ue.xyz(from), {X = from.x + ahead.x, Y = from.y + ahead.y, Z = from.z + ahead.z},
        0, true, {pawn}, 0, hit, true, none, none, 0)
    local point, normal = motion.point(hit.ImpactPoint), hit.ImpactNormal
    if ok ~= true or not point or not normal then return nil end
    local component = ue.result(hit.Component, "Get")
    return point, {x = normal.X, y = normal.Y, z = normal.Z}, ue.valid(component) and ue.result(component, "GetOwner") or nil, component
end

local function facing(point, normal, rotation)
    local heading = math.rad(rotation.yaw)
    -- On the ground and on a ceiling the letters are turned to their painter.
    local up = math.abs(normal.z) < 0.8 and {x = 0, y = 0, z = 1}
        or {x = math.cos(heading) * (normal.z > 0 and 1 or -1), y = math.sin(heading) * (normal.z > 0 and 1 or -1), z = 0}
    local turned = graffiti.rotation(normal, up)
    return turned and {point = point, rotation = turned} or nil
end

-- In Brno: the player went on from the wall to where nothing is seen behind what stops him.
function spray.nothing(world, pawn, from, rotation, tool)
    if not wall.here(from) then return false end
    local point, normal = trace(world, pawn, from, rotation, REACH_CM[tool])
    local place = point and facing(point, normal, rotation)
    return place ~= nil and wall.empty(place, HEIGHT_CM[tool])
end

-- What the right mouse button would paint with the tool, or nil where paint does
-- not hold.
function spray.aim(world, pawn, from, rotation, ghosts, player_id, collisions, now, tool)
    local point, normal, owner, component = trace(world, pawn, from, rotation, REACH_CM[tool])
    if not point then return nil end
    local kind = ue.class_name(component)
    if kind and kind:find("Skeletal", 1, true) then return nil end -- people
    local place = facing(point, normal, rotation)
    if not place or wall.empty(place, HEIGHT_CM[tool]) then return nil end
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
    return string.format('{"id":%d,"part":%.3f,"at":[%.1f,%.1f,%.1f,%.2f,%.2f,%.2f]%s%s}', work.id, work.part, p.x, p.y, p.z,
        r.pitch, r.yaw, r.roll, work.car and string.format(',"with":"%s","car":"%s"', work.with, work.car) or "",
        work.tool == "marker" and ',"marker":true' or "")
end

-- The unfinished painting goes on when the player aims at it again.
local function begin(target, tool)
    if not target then return nil end
    if piece and piece.part < 1 and piece.tool == tool and piece.with == target.with and piece.car == target.car
        and motion.distance_squared(piece.place.point, target.place.point) < AGAIN_CM[tool] ^ 2 then return piece end
    counter = math.max(counter + 1, os.time() * 1000)
    target.id, target.part, target.tool = counter, 0, tool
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
    return distance < REACH_CM[work.tool] + LEAVE_CM[work.tool] and (x * ahead.x + y * ahead.y + z * ahead.z) > AWAY * distance
end

-- Both have to be shaken before they paint; only the ball in the can is heard.
local function shaking(now) return raised >= 1 and out == shown and now - since < hiss.SHAKE_MS end

local function swing(camera, now)
    -- First the shaking, then calm strokes of the arm while painting.
    local roll, side, lift = 0, 0, 0
    local age = now - since
    if shaking(now) then
        local point = shown == "can" and motion.point(ue.result(camera, "K2_GetComponentLocation"))
        if point then hiss.rattle(strokes, point, nil, age) end
        -- Gets going, and calms down at the end.
        local hand = hiss.hand(age) * math.min(1, age / 200, (hiss.SHAKE_MS - age) / 250)
        lift, roll, side = 4 * hand + 2 * math.min(1, age / 200, (hiss.SHAKE_MS - age) / 250), 14 * hand, 1.2 * hand
    elseif spraying and shown == "marker" then
        -- Letters go up and down, the hand along the wall.
        side, lift = spraying ~= true and -4 + 8 * spraying.part or 0, 1.3 * math.sin(now * 0.021)
    elseif spraying then
        side, lift = spraying ~= true and -5 + 10 * spraying.part or 0, 2.2 * math.sin(now * 0.006)
    end
    return roll, side, lift
end

local function hold(world, camera, look, now, dt)
    if item and not ue.valid(item) then item = nil end
    if not item and out ~= "none" then
        local tool = out
        local hand = HANDS[tool]
        look = can.look(look, tool == "marker")
        if now < (spray.retry or 0) then return end
        spray.retry = now + 1000
        local arm = ue.valid(camera) and motion.point(ue.result(camera, "K2_GetComponentLocation"))
        if not arm then return end
        local made = can.create(world, look, {point = {x = arm.x, y = arm.y, z = arm.z - 500}, rotation = hand.rotation}, now)
        if not made then return end
        if not ue.attach(made, camera, {point = {x = hand.point.x, y = hand.point.y, z = hand.point.z - DOWN_CM}, rotation = hand.rotation}, true) then
            ue.destroy(made)
            return
        end
        item, shown, raised, spray.retry = made, tool, 0, 0
    end
    if not item then return end
    local before = raised
    raised = math.max(0, math.min(1, raised + (out == shown and dt or -dt) / RAISE_MS))
    if raised >= 1 and before < 1 then since = now end
    if raised == 0 and out ~= shown then
        put_away()
        return
    end
    local eased = raised * raised * (3 - 2 * raised)
    local roll, side, lift = swing(camera, now)
    local p, r = HANDS[shown].point, HANDS[shown].rotation
    ue.call(item, "K2_SetActorRelativeLocation", {X = p.x, Y = p.y + side, Z = p.z + lift - (1 - eased) * DOWN_CM}, false, {}, true)
    ue.call(item, "K2_SetActorRelativeRotation", {Pitch = r.pitch - (1 - eased) * 25, Yaw = r.yaw, Roll = r.roll + roll}, false, {}, true)
end

-- The next thing this player has.
local function after(what, pawn, payload, now)
    repeat what = NEXT[what] until what == "none" or shop.owns(pawn, what, payload, now)
    return what
end

function spray.tick(world, context, payload, ghosts, collisions, now, dt)
    view = nil
    -- With the bucket and the brush the hands are full.
    local full = chore.holds()
    local look = type(payload.spray) == "table" and not full and payload.spray or nil
    local pawn = ue.get(context, "Pawn")
    local on_foot = ue.valid(pawn) and not ue.valid(ue.get(pawn, "Loco")) and type(ue.get(pawn, "equip_busy")) == "boolean"
    if not look or not on_foot then
        if out ~= "none" or item or blocked or full and lamp then spray.release() end
        return
    end
    local velocity = ue.result(pawn, "GetVelocity")
    local running = velocity and velocity.X ^ 2 + velocity.Y ^ 2 > SPRINT_CM_S ^ 2
    local shift = not running and (down(context, "LeftShift") or down(context, "RightShift"))
    local free = ue.get(context, "bShowMouseCursor") ~= true
    if pressed(context, "F") and free then
        if shift then
            local before = out
            out = after(out, pawn, payload, now)
            if before == "none" and out == "none" then shop.missing(now) end
        end
    end
    if out ~= "none" and not shop.owns(pawn, out, payload, now) then out = "none" end
    block(shift and pawn or nil)
    local camera = ue.get(pawn, "FirstPersonCamera")
    local torch = pass_torch(pawn, dt)
    if item or not torch or passed >= 0.5 then hold(world, camera, look, now, dt) end
    if item and raised >= 1 and out == shown then
        local rotation = motion.rotation(ue.result(camera, "K2_GetComponentRotation"))
        local from = motion.point(ue.result(camera, "K2_GetComponentLocation"))
        local body = motion.rotation(ue.result(pawn, "K2_GetActorRotation"))
        if rotation and body then
            view = {pitch = rotation.pitch, yaw = motion.angle_delta(rotation.yaw, body.yaw), state = (shown == "marker" and 4 or 0) + (shaking(now) and 2 or spraying and 1 or 0)}
        end
        if not (free and from and rotation and not shaking(now) and down(context, "RightMouseButton")) then
            spraying = false
        elseif not spraying and pressed(context, "RightMouseButton") then
            -- Without a wall in reach the can only hisses and the marker does nothing.
            local work = begin(spray.aim(world, pawn, from, rotation, ghosts, payload.player_id, collisions, now, shown), shown)
            piece, spraying = work or piece, work or true
            hiss.stop(playing)
            playing = shown == "can" and hiss.start(from, nil) or nil
        elseif spraying and spraying ~= true then
            local gone = not reachable(spraying, from, rotation, ghosts, payload.player_id, context, now)
            if not gone and now >= look_at then
                look_at = now + LOOK_MS
                gone = spray.nothing(world, pawn, from, rotation, shown)
            end
            if gone then
                spraying = false
            else
                spraying.part = math.min(1, spraying.part + dt / (shown == "marker" and graffiti.WRITE_MS or graffiti.SPRAY_MS))
                piece_until = now + TELL_MS
                if shown == "marker" then hiss.write(world, strokes, from, nil, now) end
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
