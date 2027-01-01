local motion = require("ghost_motion")
local ue = require("ghost_unreal")
local shape = require("ghost_handset_shape")
local shop = require("ghost_shop")
local chore = require("brno_chore")
local time = require("ghost_clock")
local handset = {}

-- The player's own hand-held radio. F of the game takes the torch out; the next F
-- changes it for the radio and another one puts the radio away. It is held where
-- the torch would be, so in the left hand while the right one has the marker or
-- the can. Who has not bought it has only the torch. The chat itself is in ghost_radio.
local TORCH_CLASS = "FLASHLIGHT_IITEM_BP_C"
local SPRINT_CM_S = 280            -- like in ghost_spray: a runner holds Shift
local LOWER_MS, WAIT_MS = 500, 250 -- the torch goes down first
local RAISE_MS, TURN_MS = 320, 220
local FREE_MS = 150                -- the F that puts it away is not one for the torch
local SPEAK_MS = 1200              -- it stays at the mouth after a message
local HINT_MS = 8000
local CLOCK_MS = 500
local TORCH_ID, ASK_MS = "1", 1000 -- the torch in the player's inventory
local DOWN_CM = 26
local HELD = {point = {x = 24, y = 10.5, z = -14}, rotation = {pitch = 0, yaw = 170, roll = 0}}
local SPEAKING = {point = {x = 19, y = 7.5, z = -11.5}, rotation = {pitch = -10, yaw = 172, roll = 8}}
local key
local out, item, raised, near, wait, blocked, free_at, speak_until, view, last, taken, retry, side
local owned, next_ask, item_id

function handset.reset()
    -- Nothing is destroyed here: the world is going away with everything in it.
    out, item, raised, near, wait, blocked, free_at, speak_until, view, last, taken, retry, side = false, nil, 0, 0, 0, nil, 0, 0, nil, nil, 0, 0, 0
    owned, next_ask = true, 0
    shape.reset()
    time.reset()
end

-- The game ignores its torch key while it is "busy" with an item.
local function block(pawn)
    if pawn and ue.get(pawn, "equip_busy") == false then
        pcall(function() pawn.equip_busy = true end)
        blocked = pawn
    elseif not pawn and blocked then
        if ue.valid(blocked) then pcall(function() blocked.equip_busy = false end) end
        blocked = nil
    end
end

-- Without a torch the game answers its key by telling where to buy one. That is not
-- what somebody who wants the radio needs to read.
local function has_torch(pawn, now)
    if now < next_ask then return owned end
    next_ask = now + ASK_MS
    item_id = item_id or FName(TORCH_ID)
    local found = {}
    local inventory = ue.get(pawn, "AC_Inventory")
    local ok = ue.valid(inventory) and ue.call(inventory, "InventoryContainsItem", item_id, 1, found, {}, {}, {})
    owned = not ok or found.ContainsNumber ~= false
    return owned
end

local function put_away()
    if item then ue.destroy(item.actor) end
    item, raised, near, view = nil, 0, 0, nil
end

function handset.release()
    block(nil)
    put_away()
    handset.reset()
end

-- Whether that hand is not free for anything else.
function handset.held() return out or item ~= nil end
-- Whether the player can speak into it.
function handset.ready() return out and item ~= nil and raised >= 1 end
-- Whether it is new in the hand, so the player should be told how to use it.
function handset.fresh(now) return handset.ready() and now - taken < HINT_MS end

local function keys(context, pawn, velocity, now)
    local actor = ue.get(ue.get(pawn, "Equip"), "ChildActor")
    local equipped, busy = ue.get(pawn, "equipped") == true, ue.get(pawn, "equip_busy") == true and blocked == nil
    local torch = equipped and ue.class_name(actor) == TORCH_CLASS
    local before = last or {equipped = equipped, busy = busy, torch = torch}
    last = {equipped = equipped, busy = busy, torch = torch}
    key = key or {f = {KeyName = FName("F")}, left = {KeyName = FName("LeftShift")}, right = {KeyName = FName("RightShift")}}
    local running = velocity and velocity.X ^ 2 + velocity.Y ^ 2 > SPRINT_CM_S ^ 2
    local shift = not running and (ue.result(context, "IsInputKeyDown", key.left) == true or ue.result(context, "IsInputKeyDown", key.right) == true)
    if not shift and ue.result(context, "WasInputKeyJustPressed", key.f) == true and ue.get(context, "bShowMouseCursor") ~= true then
        if out then
            out, free_at = false, now + FREE_MS
        elseif before.torch and not before.busy then
            out, wait = true, now + LOWER_MS
        elseif not before.equipped and not before.busy and not equipped then
            out, wait = true, now + WAIT_MS -- this player has no torch
        end
    elseif out and equipped and (now >= wait or not before.equipped) then
        out = false -- the game gave him something else to hold
    end
end

local function hold(world, camera, look, now, dt)
    -- In Brno the radio shows another channel, so it is taken out again there.
    if item and (not ue.valid(item.actor) or item.screen ~= look.screen) then put_away() end
    if not item then
        if not out or now < wait or now < retry then return end
        retry = now + 1000
        local arm = motion.point(ue.result(camera, "K2_GetComponentLocation"))
        if not arm then return end
        local actor, component = shape.create(world, look, {point = {x = arm.x, y = arm.y, z = arm.z - 500}, rotation = HELD.rotation}, now)
        if not actor then return end
        if not ue.attach(actor, camera, {point = {x = HELD.point.x, y = HELD.point.y, z = HELD.point.z - DOWN_CM}, rotation = HELD.rotation}, true) then
            ue.destroy(actor)
            return
        end
        item, raised, retry = {actor = actor, component = component, screen = look.screen}, 0, 0
    end
    if now >= (item.next_time or 0) then
        item.next_time = now + CLOCK_MS
        local text = time.text()
        if text ~= item.time and shape.show_time(item.component, text) then item.time = text end
    end
    local before = raised
    raised = math.max(0, math.min(1, raised + (out and dt or -dt) / RAISE_MS))
    if raised >= 1 and before < 1 then taken = now end
    if raised == 0 and not out then
        put_away()
        return
    end
    local speaking = now < speak_until
    near = math.max(0, math.min(1, near + (speaking and dt or -dt) / TURN_MS))
    if item.speaking ~= speaking then
        item.speaking = speaking
        shape.speak(item.component, speaking)
    end
    if item.raised == raised and item.near == near and item.side == side then return end
    item.raised, item.near, item.side = raised, near, side
    local up, closer = raised * raised * (3 - 2 * raised), near * near * (3 - 2 * near)
    local other = 1 - 2 * side * side * (3 - 2 * side) -- 1 is the right hand, -1 the left one
    local p, r = {}, {}
    for axis, value in pairs(HELD.point) do p[axis] = value + (SPEAKING.point[axis] - value) * closer end
    for axis, value in pairs(HELD.rotation) do r[axis] = value + (SPEAKING.rotation[axis] - value) * closer end
    ue.call(item.actor, "K2_SetActorRelativeLocation", {X = p.x, Y = p.y * other,
        Z = p.z - (1 - up) * DOWN_CM - DOWN_CM * math.sin(math.pi * side)}, false, {}, true)
    ue.call(item.actor, "K2_SetActorRelativeRotation", {Pitch = r.pitch - (1 - up) * 25, Yaw = 180 + (r.yaw - 180) * other, Roll = r.roll * other}, false, {}, true)
end

-- ``aside`` goes from 0 to 1 when the thing of this hand moves to the left one,
-- ``writing`` says that the player is choosing or writing a message.
function handset.tick(world, context, payload, aside, writing, now, dt)
    local set = type(payload.room) == "table" and type(payload.room.radio) == "table" and payload.room.radio
    -- With the bucket and the brush the hands are full.
    local look = set and not chore.holds() and type(set.handset) == "table" and set.handset
    local pawn = ue.get(context, "Pawn")
    local on_foot = ue.valid(pawn) and not ue.valid(ue.get(pawn, "Loco")) and type(ue.get(pawn, "equip_busy")) == "boolean"
    if not look or not on_foot or not shop.owns(pawn, "radio", payload, now) then
        if out or item or blocked then handset.release() end
        last = nil
        return
    end
    side = aside
    if writing then speak_until = now + SPEAK_MS end
    keys(context, pawn, ue.result(pawn, "GetVelocity"), now)
    -- With the inventory open the player may take something else. Before the radio
    -- comes the game has the first word, it may still take the torch out.
    local mine = out and now >= wait or now < free_at or ue.get(pawn, "equipped") ~= true and not has_torch(pawn, now)
    block(mine and ue.get(context, "bShowMouseCursor") ~= true and pawn or nil)
    local camera = ue.get(pawn, "FirstPersonCamera")
    if not ue.valid(camera) then return end
    hold(world, camera, look, now, dt)
    view = nil
    if item and out then
        local turned, body = motion.rotation(ue.result(camera, "K2_GetComponentRotation")), motion.rotation(ue.result(pawn, "K2_GetActorRotation"))
        if turned and body then
            view = {pitch = turned.pitch, yaw = motion.angle_delta(turned.yaw, body.yaw), state = now < speak_until and 1 or 0}
        end
    end
end

-- For the SDK: the radio in the hand, and whether the player speaks into it.
function handset.export()
    return view and string.format(',"handset":[%.1f,%.1f,%d]', view.pitch, view.yaw, view.state) or ""
end

handset.reset()
return handset
