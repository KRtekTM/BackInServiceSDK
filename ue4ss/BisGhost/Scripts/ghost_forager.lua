local motion = require("ghost_motion")
local ue = require("ghost_unreal")
local widget = require("ghost_widget")
local avatars = require("ghost_avatar")
local mushroom = require("ghost_mushroom")
local voice = require("ghost_forager_voice")
local forager = {}

-- Hóstibař picks mushrooms in the grass around the Hostivař depot and offers
-- one to whoever comes near. He is no player: each game draws him by itself, and
-- the time of the room puts him in the same place for everybody.
local NAME = "Hóstibař"
local LEVEL = "Metromap_03_23"
local WALK_CM_S = 95
local STEP_CM = 50
local DRAW_CM, KEEP_CM = 30000, 32000
local LABEL_CM = 12000
local OFFER_CM, FORGET_CM, AGAIN_CM = 300, 480, 1200
local GREET_CM = 700        -- standing still, he turns to a player this near
local TURN_DEG_S = 150
local NEWS_MS, BYE_MS = 11000, 5000
local CONFIRM_MS, ABSENT_MS = 4000, 30000
local ACCEPT, REFUSE = "E", "Q"
local OFFER = "Hóstibař ti nabízí čerstvý hříbek.\n[E]  přijmout a sníst        [Q]  odmítnout"
local NEWS = "Hříbek tě proměnil v houbu!\nPostavou budeš zase, až se odpojíš z multiplayeru a znovu připojíš."
local TALK = require("ghost_forager_talk")
-- The way around, measured on the ground in the game: x, y, z and how long he
-- stops there to look around, in seconds.
local ROUTE = require("ghost_forager_route")
-- The basket on his back, relative to the bone it hangs on.
local BASKET = {bone = "spine_03", point = {x = 0.97, y = 20.81, z = -16.49}, rotation = {pitch = -76.58, yaw = -76.09, roll = -14.35}}

local figure, basket, label, retry, shown_yaw, shift, last_generated, shown_seconds
local offer, refused, news, news_ends
local body, body_pawn, body_retry
-- The eaten mushroom lasts through a change of the map, until the room is left.
local meal, meal_at, room_seen, digested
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
    offer, refused, news, news_ends = nil, false, nil, nil
    shown_seconds = nil
    body, body_pawn, body_retry = nil, nil, 0
    mushroom.reset()
    voice.reset()
end

-- For the SDK, which tells the others and answers in ``room.mushroom``.
function forager.export()
    return meal and string.format(',"mushroom":%d', meal) or ""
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

-- The basket is dressed one part in a frame, so that no frame gets long.
local PARTS = {"basket", "harvest1", "harvest2"}
local function show(world, camera, look, pose, standing, viewer, player, now, dt)
    local distance = motion.distance_squared(viewer, pose.point)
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
    avatars.animate(figure, drawn.point, false, false, dt, now)
    if not basket and now >= (figure.basket_retry or 0) then
        figure.basket_retry = now + 1000
        basket = hang_basket(world, look, drawn, now)
    elseif basket and basket.parts < #PARTS and now >= (basket.retry or 0) and mushroom.ready(PARTS[basket.parts + 1]) then
        if mushroom.add(world, look, basket.actor, basket.component, basket.parts, PARTS[basket.parts + 1], now) then
            basket.parts = basket.parts + 1
        else
            basket.retry = now + 1000
        end
    end
    if label and not widget.valid(label) then label = nil end
    if distance > LABEL_CM ^ 2 then
        if label then widget.show(label, false) end
    else
        label = label or widget.create(world, NAME, {size = 18, order = -5, alignment = {X = 0.5, Y = 1}})
        if label then
            local far = math.max(0, math.min(1, (math.sqrt(distance) - 1500) / (LABEL_CM - 1500)))
            widget.place(label, camera, {x = pose.point.x, y = pose.point.y, z = pose.point.z + 204}, 1 - 0.45 * far, 1 - 0.5 * far)
        end
    end
end

local function walking(context)
    local pawn = ue.get(context, "Pawn")
    if ue.class_name(pawn) ~= "BP_FirstPersonCharacter_C" then return nil end
    return pawn, motion.point(ue.result(pawn, "K2_GetActorLocation"))
end

-- What he says, another line every time, and the plain words below it.
local said = {}
local function middle_text(world, kind, text, distance)
    said[kind] = (said[kind] or os.time()) + 1
    local number = said[kind] % #TALK[kind] + 1
    local spoken_ms = 1000 * voice.say(kind, number, distance) + 500
    text = "„" .. TALK[kind][number] .. "“" .. (text and "\n\n" .. text or "")
    return widget.create(world, text, {size = 24, order = 100, centered = true,
        anchor = {X = 0.5, Y = 0.5}, alignment = {X = 0.5, Y = 0.5}}), spoken_ms
end

local function offer_mushroom(world, context, pose, player, may_eat, now)
    local distance = player and math.sqrt(motion.distance_squared(player, {x = pose.point.x, y = pose.point.y, z = pose.point.z + 84}))
    if not distance or distance > AGAIN_CM then refused = false end
    local near = distance and distance < (offer and FORGET_CM or OFFER_CM)
    if not near or refused or not may_eat or ue.get(context, "bShowMouseCursor") == true then
        if offer and distance and not near and distance < AGAIN_CM and may_eat then
            -- Whoever leaves without an answer hears something too, and is offered one again.
            widget.remove(news)
            news, news_ends = middle_text(world, "refused", nil, distance)
            news_ends = now + math.max(BYE_MS, news_ends)
        end
        widget.remove(offer)
        offer = nil
        return
    end
    if not offer and news then return end
    if not offer or not widget.valid(offer) then
        offer = middle_text(world, "offer", OFFER, distance)
        if not offer then return end
    end
    if ue.result(context, "WasInputKeyJustPressed", key(REFUSE)) == true then
        refused = true
        widget.remove(news)
        news, news_ends = middle_text(world, "refused", nil, distance)
        news_ends = now + math.max(BYE_MS, news_ends)
    elseif ue.result(context, "WasInputKeyJustPressed", key(ACCEPT)) == true then
        meal, meal_at = os.time() * 1000 + math.floor(now) % 1000, os.clock()
        widget.remove(news)
        news, news_ends = middle_text(world, "eaten", NEWS, distance)
        news_ends = now + math.max(NEWS_MS, news_ends)
    else
        return
    end
    widget.remove(offer)
    offer = nil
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
    if type(room) == "table" and room.mushroom == true then meal_at = time end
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

function forager.tick(world, context, camera, payload, level, viewer, now, dt)
    digest(payload.room)
    local look = type(payload.forager) == "table" and payload.forager or nil
    if news and now >= news_ends then
        widget.remove(news)
        news = nil
    end
    local pawn, player = walking(context)
    if look or body then wear(world, look, look and pawn, now, dt) end
    if look then mushroom.work(world) end
    local seconds = look and places and level == LEVEL and room_seconds(payload, now)
    shown_seconds = seconds or nil
    if not seconds then
        if figure then put_away() end
        widget.remove(offer)
        offer = nil
        voice.release()
        return
    end
    local pose, standing = forager.at(places, seconds)
    show(world, camera, look, pose, standing, viewer, player, now, dt)
    -- He is heard as long as his words can be read.
    if not offer and not news then voice.stop() end
    if figure then voice.tick(world, look.voices, pose.point, math.sqrt(motion.distance_squared(viewer, pose.point)), now) else voice.release() end
    -- Only a player of the room can be seen as a mushroom by the others.
    offer_mushroom(world, context, pose, player, figure ~= nil and not meal and type(payload.player_id) == "string", now)
end

-- Whether his question is in the middle of the screen.
function forager.offering() return offer ~= nil end

function forager.release()
    put_away()
    voice.release()
    if body then ue.destroy(body.actor) end
    forager.reset()
end

forager.reset()
return forager
