local motion = require("ghost_motion")
local ue = require("ghost_unreal")
local lang = require("ghost_lang")
local widget = require("ghost_widget")
local avatars = require("ghost_avatar")
local mushroom = require("ghost_mushroom")
local voice = require("ghost_forager_voice")
local brno = require("ghost_brno")
local chore = require("brno_chore")
local talk = require("brno_talk")
local house = require("ghost_dispatch_house")
local forager = {}

-- Hóstibař picks mushrooms in the grass around the Hostivař depot and offers
-- one to whoever comes near. He is no player: each game draws him by itself, and
-- the time of the room puts him in the same place for everybody.
local NAME = "Hóstibař"
local LEVEL = "Metromap_03_23"
local WALK_CM_S = 95
local STEP_CM = 50
local DRAW_CM, KEEP_CM = 30000, 32000
local OFFER_CM, FORGET_CM, AGAIN_CM = 300, 480, 1200
local GREET_CM = 700        -- standing still, he turns to a player this near
local TURN_DEG_S = 150
local NEWS_MS, BYE_MS = 11000, 5000
local NO_BUCKET = 2          -- the pardon that does not speak of the bucket
local TALE_MS = 9000         -- between two tales in Brno
local CONFIRM_MS, ABSENT_MS = 4000, 30000
-- So long a player in Brno waits for a lost room. The SDK itself gives up 30 s after it
-- has said that the connection is lost (SEARCH_S - CUT_S in peer_room.py), a server is
-- tried again every 4 s, and a launcher that is busy goes on in a few seconds.
local HOLD_MS = 30000
local ACCEPT, REFUSE = "E", "Q"
-- How to get home again he has to find out himself.
local SOON = "game.forager.soon"
local TALK = require("ghost_forager_talk")
-- The way around, measured on the ground in the game: x, y, z and how long he
-- stops there to look around, in seconds.
local ROUTE = require("ghost_forager_route")
-- The basket on his back, relative to the bone it hangs on.
local BASKET = {bone = "spine_03", point = {x = 0.97, y = 20.81, z = -16.49}, rotation = {pitch = -76.58, yaw = -76.09, roll = -14.35}}

local figure, basket, label, retry, shown_yaw, shift, last_generated, shown_seconds
local in_place              -- true for the figure that sits in Brno
local offer, refused, news, news_ends, tale_at, scolded
local pardon, reply             -- the offer after the washing, and what he says once the player has answered it
local body, body_pawn, body_retry
-- The eaten mushroom lasts through a change of the map, until the room is left.
local meal, meal_at, room_seen, digested
local known, missed, late, why  -- the last message with a room, for how long there has been none, whether that one still counts, and why nothing is known
local KEYS = {}

local function key(name)
    KEYS[name] = KEYS[name] or {KeyName = FName(name)}
    return KEYS[name]
end

-- The way as places a step apart, each with the time he gets there.
function forager.schedule(route)
    local places, time, count = {}, 0, #route
    for index = 1, count do
        local a, b = route[(index - 2) % count + 1], route[index]
        local c, d = route[index % count + 1], route[(index + 1) % count + 1]
        local steps = math.max(1, math.floor(math.sqrt((c[1] - b[1]) ^ 2 + (c[2] - b[2]) ^ 2) / STEP_CM + 0.5))
        for step = 0, steps - 1 do
            local t, p = step / steps, {}
            for axis = 1, 3 do
                p[axis] = 0.5 * (2 * b[axis] + (c[axis] - a[axis]) * t + (2 * a[axis] - 5 * b[axis] + 4 * c[axis] - d[axis]) * t * t
                    + (3 * b[axis] - a[axis] - 3 * c[axis] + d[axis]) * t * t * t)
            end
            places[#places + 1] = {x = p[1], y = p[2], z = p[3], wait = step == 0 and b[4] or 0}
        end
    end
    for index, place in ipairs(places) do
        local following = places[index % #places + 1]
        place.at, place.leave = time, time + place.wait
        place.yaw = math.deg(math.atan(following.y - place.y, following.x - place.x))
        time = place.leave + math.sqrt((following.x - place.x) ^ 2 + (following.y - place.y) ^ 2) / WALK_CM_S
        place.arrive = time
    end
    places.total = time
    return places
end

-- Where he is at a time of the room in seconds, and whether he stands there.
function forager.at(places, seconds)
    local time = seconds % places.total
    local low, high = 1, #places
    while low < high do
        local middle = (low + high + 1) // 2
        if places[middle].at <= time then low = middle else high = middle - 1 end
    end
    local place, following = places[low], places[low % #places + 1]
    local part = time <= place.leave and 0 or math.min(1, (time - place.leave) / math.max(1e-6, place.arrive - place.leave))
    return {point = {x = place.x + (following.x - place.x) * part, y = place.y + (following.y - place.y) * part,
        z = place.z + (following.z - place.z) * part},
        rotation = {pitch = 0, yaw = (place.yaw + motion.angle_delta(following.yaw, place.yaw) * part + 180) % 360 - 180, roll = 0}},
        time < place.leave
end

local places = #ROUTE >= 3 and forager.schedule(ROUTE) or nil

local function put_away()
    if basket then ue.destroy(basket.actor) end
    if figure then ue.destroy(figure.actor) end
    widget.remove(label)
    figure, basket, label, shown_yaw = nil, nil, nil, nil
end

function forager.reset()
    -- The world goes away with everything in it, only the texts do not.
    widget.remove(label)
    widget.remove(offer)
    widget.remove(news)
    figure, basket, label, retry, shown_yaw, shift, last_generated = nil, nil, nil, 0, nil, nil, nil
    offer, refused, news, news_ends, tale_at, scolded = nil, false, nil, nil, nil, nil
    pardon, reply = nil, nil
    shown_seconds = nil
    known, missed, late = nil, 0, false
    body, body_pawn, body_retry = nil, nil, 0
    mushroom.reset()
    voice.reset()
    brno.reset()
end

-- For the SDK, which tells the others and answers in ``room.mushroom``. Where the player
-- is they hear another way, so before he comes to Brno he is no mushroom for them.
function forager.export()
    return meal and not brno.leaving() and string.format(',"mushroom":%d', meal) or ""
end

-- The clock of the world runs smoothly; only its distance from the clock of the
-- relay has to be found, and that comes with the messages from the SDK.
local function room_seconds(payload, now)
    if type(payload.generated_ms) == "number" and payload.generated_ms ~= last_generated then
        last_generated = payload.generated_ms
        local fresh = payload.generated_ms + (tonumber(payload.forager.clock_offset_ms) or 0) - now
        if not shift or math.abs(fresh - shift) > 1500 then shift = fresh else shift = shift + (fresh - shift) * 0.05 end
    end
    return shift and (now + shift) / 1000
end

-- For the fireworks: the same time, and whether his offer is on the screen.
function forager.room_seconds() return shown_seconds end
function forager.offering() return offer ~= nil end
function forager.talking() return offer ~= nil or news ~= nil end

local function turn_to(yaw, dt)
    if not shown_yaw then shown_yaw = yaw end
    local delta = motion.angle_delta(yaw, shown_yaw)
    local most = TURN_DEG_S * dt / 1000
    shown_yaw = shown_yaw + math.max(-most, math.min(most, delta))
    return shown_yaw
end

local function hang_basket(world, look, pose, now)
    -- The bones are scaled, so the basket is put in its place in the world first
    -- and only then hung on the bone as it is.
    local bone = FName(BASKET.bone)
    local at = ue.result(figure.component, "GetSocketLocation", bone)
    local turn = ue.result(figure.component, "GetSocketRotation", bone)
    if not at or not turn then return nil end
    local anchor = {
        point = {x = at.X, y = at.Y, z = at.Z},
        rotation = {pitch = turn.Pitch, yaw = turn.Yaw, roll = turn.Roll},
        scale = {x = 1, y = 1, z = 1},
    }
    local actor, component = mushroom.empty(world, ue.compose_pose(anchor, BASKET.point, BASKET.rotation, anchor.scale))
    if not actor then return nil end
    local ok, attached = ue.call(actor, "K2_AttachToComponent", figure.component, bone, 1, 1, 1, false)
    if not ok or attached ~= true then
        ue.destroy(actor)
        return nil
    end
    return {actor = actor, component = component, parts = 0}
end

-- In Brno he sits at the wheel and his basket stands on the floor.
local function put_basket(world, pose)
    local actor, component = mushroom.empty(world, pose)
    return actor and {actor = actor, component = component, parts = 0} or nil
end

-- The basket is dressed one part in a frame, so that no frame gets long.
local PARTS = {"basket", "harvest1", "harvest2"}
local function show(world, camera, look, pose, standing, viewer, player, now, dt)
    local distance = motion.distance_squared(viewer, pose.point)
    if figure and in_place ~= (pose.basket ~= nil) then put_away() end
    in_place = pose.basket ~= nil
    if distance > (figure and KEEP_CM or DRAW_CM) ^ 2 then
        if figure then put_away() end
        return
    end
    local yaw = pose.rotation.yaw
    if standing and player and motion.distance_squared(player, pose.point) < GREET_CM ^ 2 then
        yaw = math.deg(math.atan(player.y - pose.point.y, player.x - pose.point.x))
    end
    -- The front of the model of the driver is aside, see update_player in main.lua.
    local drawn = {point = pose.point, rotation = {pitch = 0, yaw = (turn_to(yaw, dt) - 90 + 180) % 360 - 180, roll = 0}}
    if figure and not ue.valid(figure.actor) then put_away() end
    if not figure then
        if now < retry then return end
        retry = now + 1000
        figure = avatars.create(world, drawn, nil, nil, now)
        if not figure then return end
    else
        ue.move(figure, drawn)
    end
    avatars.animate(figure, drawn.point, pose.basket ~= nil, false, dt, now)
    if not basket and now >= (figure.basket_retry or 0) then
        figure.basket_retry = now + 1000
        basket = pose.basket and put_basket(world, pose.basket) or hang_basket(world, look, drawn, now)
    elseif basket and basket.parts < #PARTS and now >= (basket.retry or 0) and mushroom.ready(PARTS[basket.parts + 1]) then
        if mushroom.add(world, look, basket.actor, basket.component, basket.parts, PARTS[basket.parts + 1], now) then
            basket.parts = basket.parts + 1
        else
            basket.retry = now + 1000
        end
    end
    -- In Brno the name would tell from afar and through the houses where to look for him, and
    -- in the dispatcher's hall by the depot it would hang on the wall.
    label = widget.name_over(label, world, camera, NAME, {x = pose.point.x, y = pose.point.y, z = pose.point.z + (pose.basket and 150 or 204)},
        distance, house.where() ~= "out" and 0 or pose.basket and widget.IN_BRNO_CM)
end

local function walking(context)
    local pawn = ue.get(context, "Pawn")
    if ue.class_name(pawn) ~= "BP_FirstPersonCharacter_C" then return nil end
    return pawn, motion.point(ue.result(pawn, "K2_GetActorLocation"))
end

-- What he says, another line every time, and the plain words below it.
local said = {}
local function middle_text(world, kind, text, distance, in_brno, number)
    if in_brno == nil then in_brno = brno.here() end
    if in_brno then kind = "brno_" .. kind end
    if not number then
        said[kind] = (said[kind] or os.time()) + 1
        number = said[kind] % #TALK[kind] + 1
    end
    local spoken_ms = 1000 * voice.say(kind, number, distance) + 500
    text = lang.text("game.said", {text = lang.text(TALK[kind][number])}) .. (text and "\n\n" .. text or "")
    return widget.create(world, text, {size = 24, order = 100, centered = true, wrap = true,
        anchor = {X = 0.5, Y = 0.5}, alignment = {X = 0.5, Y = 0.5}}), spoken_ms
end

-- He answers what the player chose. After a pardon the player says it aloud, so he waits.
local function respond(world, kind, text, distance, in_brno, least_ms, now)
    widget.remove(news)
    news = nil
    local seconds = pardon and talk.answer(world, kind == "eaten" and "hrac_gampl" or "hrac_nechci", now) or 0
    pardon = nil
    if seconds > 0 then voice.stop() end
    reply = {kind = kind, text = text, distance = distance, in_brno = in_brno, least = least_ms, at = now + seconds * 1000}
end
local function reply_now(world, now)
    if not reply or now < reply.at then return end
    widget.remove(news)
    news, news_ends = middle_text(world, reply.kind, reply.text, reply.distance, reply.in_brno)
    news_ends = now + math.max(reply.least, news_ends)
    reply = nil
end

local function offer_mushroom(world, context, pawn, look, pose, player, may_eat, now)
    local distance = player and math.sqrt(motion.distance_squared(player, {x = pose.point.x, y = pose.point.y, z = pose.point.z + 84}))
    if not distance or distance > AGAIN_CM then refused, scolded = false, nil end
    -- Who has scrawled on Brno gets no mushroom until he has washed it off himself.
    local guilt = brno.here() and chore.state() or nil
    if guilt == "guilty" or guilt == "working" then
        widget.remove(offer)
        offer, refused, tale_at = nil, false, nil
        if distance and distance < OFFER_CM and scolded ~= guilt and not brno.waiting() then
            scolded = guilt
            widget.remove(news)
            news, news_ends = middle_text(world, guilt, nil, distance)
            news_ends = now + math.max(BYE_MS, news_ends)
        end
        return
    end
    -- Washed: he takes the bucket himself, or the police already have it.
    local clean = guilt == "done" or guilt == "forgiven"
    if clean then refused = false end
    if brno.here() and refused and not news and distance and distance < FORGET_CM then
        tale_at = tale_at or now + TALE_MS
        if now >= tale_at then
            tale_at = nil
            news, news_ends = middle_text(world, "tale", nil, distance)
            news_ends = now + math.max(BYE_MS, news_ends)
        end
    else
        tale_at = nil
    end
    local near = distance and distance < (offer and FORGET_CM or OFFER_CM)
    if not near or refused or not may_eat or brno.waiting() or ue.get(context, "bShowMouseCursor") == true then
        if offer and distance and not near and distance < AGAIN_CM and may_eat then
            -- Whoever leaves without an answer hears something too, and is offered one again.
            widget.remove(news)
            news, news_ends = middle_text(world, "refused", nil, distance)
            news_ends = now + math.max(BYE_MS, news_ends)
        end
        widget.remove(offer)
        offer, pardon = nil, nil
        return
    end
    if not offer and news then return end
    if not offer or not widget.valid(offer) then
        offer = middle_text(world, clean and "forgiven" or "offer", lang.text("game.forager.offer"), distance, nil, guilt == "forgiven" and NO_BUCKET or nil)
        if not offer then return end
        pardon = pardon or clean
        chore.forgive()
    end
    if ue.result(context, "WasInputKeyJustPressed", key(REFUSE)) == true then
        refused = true
        respond(world, "refused", nil, distance, nil, BYE_MS, now)
    elseif ue.result(context, "WasInputKeyJustPressed", key(ACCEPT)) == true then
        local text, in_brno = "game.forager.turned", brno.here()
        if brno.here() then
            if not brno.back(now, false, "a mushroom") then return end
            text = SOON
        elseif brno.eat(now, look.brno, meal ~= nil) then
            text = SOON
        elseif meal then
            return
        else
            meal, meal_at = os.time() * 1000 + math.floor(now) % 1000, os.clock()
        end
        respond(world, "eaten", lang.text(text), distance, in_brno, NEWS_MS, now)
    else
        return
    end
    widget.remove(offer)
    offer = nil
    reply_now(world, now)
end

-- Joining the room again turns the player back; the SDK then does not confirm
-- the old meal any more.
local function digest(room)
    local time = os.clock()
    -- Loading a map takes long, and nobody could answer meanwhile.
    local pause = digested and time - digested > 1 and time - digested or 0
    digested = time
    if type(room) == "table" then room_seen = time end
    if not meal then return end
    meal_at, room_seen = meal_at + pause, room_seen and math.min(time, room_seen + pause)
    if type(room) == "table" and room.mushroom == true or brno.leaving() then meal_at = time end
    if time - meal_at > CONFIRM_MS / 1000 and type(room) == "table" or time - (room_seen or meal_at) > ABSENT_MS / 1000 then
        meal = nil
    end
end

-- The player sees only the shadow of the own mushroom: the camera is inside.
local function wear(world, look, pawn, now, dt)
    if body and (not meal or not pawn or body_pawn ~= ue.key(pawn) or not ue.valid(body.actor)) then
        ue.destroy(body.actor)
        body, body_pawn = nil, nil
    end
    if body then
        -- A crouched player is held lower above the ground.
        local half = ue.get(ue.get(pawn, "CapsuleComponent"), "CapsuleHalfHeight")
        if type(half) == "number" and half ~= body.half then
            body.half = half
            ue.move_inside(body, {point = {x = 0, y = 0, z = -half - 2}, rotation = {pitch = 0, yaw = 0, roll = 0}})
        end
        mushroom.squat(body, false, ue.get(pawn, "bIsCrouched") == true, dt)
        return
    end
    if not meal or not pawn or now < body_retry then return end
    body_retry = now + 1000
    local place = motion.point(ue.result(pawn, "K2_GetActorLocation"))
    local root = ue.get(pawn, "RootComponent")
    if not place or not ue.valid(root) then return end
    body = mushroom.create(world, look, {point = place, rotation = {pitch = 0, yaw = 0, roll = 0}}, root,
        {point = {x = 0, y = 0, z = -86}, rotation = {pitch = 0, yaw = 0, roll = 0}}, now, true)
    if not body then return end
    body_pawn = ue.key(pawn)
    ue.call(body.actor, "SetOwner", pawn)
    ue.call(body.component, "SetOwnerNoSee", true)
    ue.call(body.component, "SetCastHiddenShadow", true)
end

-- What is known about the room. In Brno, and on the way there and back, the last message
-- counts for a while when none comes or when the SDK is just looking for the room again.
-- Without multiplayer the room has surely ended: the player has left, was sent away or has
-- closed the SDK. A game that stood still itself has not waited, hence the frames and no clock.
local function current(payload, dt)
    local before = late
    late = false
    if type(payload.forager) == "table" then
        if before then print(string.format("[BisGhost] Brno: the room is known again after %.1f s", missed / 1000)) end
        known, missed = payload, 0
        return payload
    end
    local modes = type(payload.modes) == "table" and payload.modes or {}
    local silent = next(payload) == nil
    local over = not silent and modes.multiplayer ~= true
    missed = missed + dt
    if brno.here() then
        why = over and (modes.telemetry == true and "the SDK is in no room any more (left or sent away)" or "the SDK has ended")
            or string.format("%s for %.1f s", silent and "no message from the SDK" or "the SDK is looking for the room", missed / 1000)
    end
    if over or missed >= HOLD_MS or not (brno.here() or brno.waiting()) then known = nil end
    late = known ~= nil
    if late and not before then print("[BisGhost] Brno: " .. (silent and "no message from the SDK" or "the SDK is looking for the room") .. ", the player stays") end
    return known or payload
end

function forager.tick(world, context, camera, payload, level, viewer, now, dt)
    payload = current(payload, dt)
    digest(payload.room)
    local look = type(payload.forager) == "table" and payload.forager or nil
    if news and now >= news_ends then
        widget.remove(news)
        news = nil
    end
    reply_now(world, now)
    local pawn, player = walking(context)
    if not (look and places and level == LEVEL and room_seconds(payload, now)) then brno.cancel() end
    local trip = brno.travel(world, context, pawn, now, payload)
    -- Under the loading screen a mushroom comes to Brno as the player again.
    if brno.here() then meal = nil end
    if look or body then wear(world, look, look and pawn, now, dt) end
    if look then mushroom.work(world) end
    local seconds = look and places and level == LEVEL and room_seconds(payload, now)
    shown_seconds = seconds or nil
    -- Without him nobody could give the player the mushroom that leads back.
    if not seconds and brno.here() and pawn then brno.back(now, true, level == LEVEL and why or "another map") end
    if not seconds then
        if figure then put_away() end
        widget.remove(offer)
        offer = nil
        voice.release()
        return
    end
    if trip == "there" then
        widget.remove(news)
        news, news_ends = widget.create(world, lang.text("game.forager.to_brno"), {size = 24, order = 100, centered = true, wrap = true,
            anchor = {X = 0.5, Y = 0.5}, alignment = {X = 0.5, Y = 0.5}}), now + NEWS_MS
    elseif trip then
        widget.remove(news)
        news, news_ends = widget.create(world, trip == "back" and lang.text("game.forager.to_prague") or lang.text("game.forager.nothing"), {size = 24, order = 100, centered = true, wrap = true,
            anchor = {X = 0.5, Y = 0.5}, alignment = {X = 0.5, Y = 0.5}}), now + BYE_MS
    end
    local pose, standing = forager.at(places, seconds)
    if brno.forager() then pose, standing = brno.forager(), false
    end
    show(world, camera, look, pose, standing, viewer, player, now, dt)
    -- He is heard as long as his words can be read.
    if not offer and not news then voice.stop() end
    if figure then voice.tick(world, look.voices, pose.point, math.sqrt(motion.distance_squared(viewer, pose.point)), now) else voice.release() end
    -- Only a player of the room can be seen as a mushroom by the others. For a mushroom only the way to Brno is left.
    offer_mushroom(world, context, pawn, look, pose, player, figure ~= nil and (not meal or type(look.brno) == "table") and type(payload.player_id) == "string", now)
end

-- Whether his question is in the middle of the screen.
function forager.offering() return offer ~= nil end

-- Whether the player is kept in Brno although nothing is heard of his room.
function forager.late() return late end

function forager.release()
    brno.release()
    put_away()
    voice.release()
    if body then ue.destroy(body.actor) end
    forager.reset()
end

forager.reset()
return forager
