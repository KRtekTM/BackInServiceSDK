-- Who scrawls on Brno washes it off. Hóstibař has no mushroom for him; he owns up to the
-- police, pays the fine, and in an orange vest, with a bucket and a brush, scrubs off all
-- he has painted there. Every player answers only for his own paintings.
--
-- He never gets stuck: only paintings that are really there count, so when the room is
-- washed he is forgiven, and whoever has no money for the fine washes the police car.
local motion = require("ghost_motion")
local ue = require("ghost_unreal")
local lang = require("ghost_lang")
local widget = require("ghost_widget")
local place = require("brno_place")
local graffiti = require("ghost_graffiti")
local talk = require("brno_talk")
local kit = require("brno_chore_kit")
local blink = require("ghost_blink")
local brno = require("ghost_brno")
local chore = {}

chore.FINE = 500
local BRNO_CM = 60000               -- paintings this near to the middle of the square are in Brno
local POLICE_CM, FORGET_CM = 320, 520
local PIECE_CM = 230                -- from the eyes, so a painting made with the can needs a step nearer
local CAR_CM = 420
local AWAY = 0.5                    -- cosine of the angle at which he looks away from it
local SCRUB_MS, TAG_MS, CAR_MS = 4500, 2000, 12000
local TELL_MS = 4000                -- how long the SDK can pick up what is left
local TURN_MS = 250                 -- each of more paintings is told for so long, the SDK reads twice meanwhile
local LOST_MS = 10000               -- without the list for so long it is another room
local BACK_MS = 30000               -- what the room has not taken off for so long is to be washed again
local GONE_MS = 1500                -- a list that is empty for so long is really empty
local NAG_MS, DONE_MS = 45000, 5000
local PRAISE_MS, WAIT_MS = 15000, 8000   -- the praise lasts no longer, and so long he waits for it at the police

-- ``stage``: nil, "asked" (he owned up), "car" (washes the car instead of paying),
-- "work" (paid, in the vest), "done" (nothing is left, but he still has the bucket) and
-- "praised" (the police are praising him; then he blinks again and all of it is gone).
-- ``washed`` has all that is gone here but maybe still in the list of the SDK: number -> key.
local stage, again, hint, shown, message, message_ends, left, washed, washed_at, told, told_until, scrubbing, empty_since, nag_at, praise_ends, waited, pardoned, mine, car_part, worn
local telling, turn_ends, listed_at
local KEY = {}

function chore.reset()
    widget.remove(hint)
    widget.remove(message)
    stage, again, hint, shown, message, message_ends = nil, false, nil, nil, nil, 0
    left, washed, washed_at, told, told_until, scrubbing = {}, {}, {}, nil, 0, false
    empty_since, nag_at, praise_ends, waited, pardoned, mine, car_part, worn = nil, 0, 0, 0, false, {}, 1, false
    telling, turn_ends, listed_at = nil, 0, nil
    blink.reset()
end

local function key(name)
    KEY[name] = KEY[name] or {KeyName = FName(name)}
    return KEY[name]
end
local function pressed(context, name) return ue.result(context, "WasInputKeyJustPressed", key(name)) == true end
local function down(context, name) return ue.result(context, "IsInputKeyDown", key(name)) == true end

-- The money of the game; true when the fine was paid.
function chore.pay(context)
    local money = ue.get(context, "money")
    if type(money) ~= "number" or money < chore.FINE then return false end
    -- The way of the game itself, which shows it as any other expense.
    local library = ue.object("/Game/Blueprints/MetroFunkce.Default__MetroFunkce_C")
    if library then ue.call(library, "lose money", chore.FINE, FText(lang.text("brno.chore.fine")), false, FName("None"), context) end
    if (ue.get(context, "money") or money) < money then return true end
    local ok = pcall(function() context.money = money - chore.FINE end)
    return ok and ue.get(context, "money") == money - chore.FINE
end

-- For Hóstibař: "guilty", "working", "done" (washed, with the bucket still in his hand),
-- "forgiven" (the police have it, but Hóstibař has not seen him yet), or nil for a player with a clean conscience.
function chore.state()
    if stage == "done" or stage == "praised" then return "done" end
    if #mine == 0 and not next(washed) then return pardoned and "forgiven" or nil end
    return (stage == "work" or stage == "car") and "working" or "guilty"
end
-- He has the bucket, so his hands are full; 2 while he scrubs.
function chore.busy() return (stage == "work" or stage == "car" or stage == "done" or stage == "praised") and (scrubbing and 2 or 1) or nil end
function chore.message() return shown end

-- Whether he really has the bucket: from the blink in which he got it to the one in which it
-- goes away, or to the way out of Brno. Then his hands hold nothing else, see ghost_hands.lua.
-- Outside of Brno never, whatever was left here by mistake.
function chore.holds() return worn and brno.here() end

-- Hóstibař is not cross any more. Who comes to him with the bucket leaves it there.
function chore.forgive()
    if stage == "done" or stage == "praised" then stage = nil end
    pardoned = false
end

local function tell(world, text)
    if shown == text and (not text or widget.valid(hint)) then return end
    widget.remove(hint)
    hint, shown = nil, text
    if text then
        hint = widget.create(world, text, {size = 20, order = 80, centered = true, anchor = {X = 0.5, Y = 0.7}, alignment = {X = 0.5, Y = 0.5}})
    end
end

local function nearest(points, from)
    local best, distance
    for _, point in ipairs(points) do
        local d = motion.distance_squared(point, from)
        if not distance or d < distance then best, distance = point, d end
    end
    return best, distance and math.sqrt(distance) or math.huge
end

-- The painting he stands at and looks at.
local function in_front(eye, ahead)
    local best, distance
    for _, piece in ipairs(mine) do
        local p = piece.place.point
        local x, y, z = p.x - eye.x, p.y - eye.y, p.z - eye.z
        local d = math.sqrt(x * x + y * y + z * z)
        local facing = d < 1 or not ahead or x * ahead.x + y * ahead.y + z * ahead.z > AWAY * d
        if d < PIECE_CM and facing and (not distance or d < distance) then best, distance = piece, d end
    end
    return best
end

local function collect(at)
    mine = {}
    local known = {}
    for _, piece in ipairs(graffiti.of(at.payload.player_id)) do
        local p = piece.place.point
        local part = type(at.payload.painting) == "table" and tonumber(at.payload.painting[piece.key]) or 1
        if not piece.car and math.abs(p.x - at.base.x) < BRNO_CM and math.abs(p.y - at.base.y) < BRNO_CM then
            known[piece.id] = true
            if washed[piece.id] and at.now - washed_at[piece.id] >= BACK_MS then washed[piece.id], left[piece.id] = nil, nil end
            if washed[piece.id] then       -- it waits for the room
            elseif part * (piece.stages or 16) >= 1 then mine[#mine + 1] = piece
            -- Hardly begun, it cannot be seen yet. But with the brush in his hand it is the dust left
            -- from washing: the room hears of the last bit sooner than he scrubs it off.
            elseif stage == "work" or stage == "done" then washed[piece.id], washed_at[piece.id] = piece.key, at.now end
        end
    end
    for id in pairs(washed) do if not known[id] then washed[id], left[id] = nil, nil end end
end

local function scrub(piece, at, dt)
    local painting = type(at.payload.painting) == "table" and tonumber(at.payload.painting[piece.key]) or 1
    local part = math.min(left[piece.id] or 1, painting)
    part = math.max(0, part - dt * 1000 / (piece.height < 40 and TAG_MS or SCRUB_MS))
    left[piece.id] = part
    told, told_until = {id = piece.key, part = part}, at.now + TELL_MS
    -- It is gone here at once, whatever the relay still says.
    if part <= 0 then washed[piece.id], washed_at[piece.id] = piece.key, at.now end
end

-- What the SDK is told now. One painting at a time fits into the report, and when more of them
-- lie on each other, the next one is begun in the very next frame. So all that is washed takes
-- turns with the one being scrubbed until it is really gone from the list.
local function tell_sdk(now)
    if told and now >= told_until then told = nil end
    local waiting = {}
    for id, name in pairs(washed) do waiting[#waiting + 1] = {id = name, part = 0, number = id} end
    if told and told.part > 0 then waiting[#waiting + 1] = {id = told.id, part = told.part, number = math.huge} end
    table.sort(waiting, function(a, b) return a.number < b.number end)
    local current
    for _, item in ipairs(waiting) do if telling and item.number == telling.number then current = item end end
    if not current or now >= turn_ends then
        local after = telling and telling.number or -1
        current = waiting[1]
        for _, item in ipairs(waiting) do if item.number > after then current = item break end end
        turn_ends = now + TURN_MS
    end
    telling = current
end

-- What he has on him: it comes and goes while his eyes are shut.
local function gear() return worn and (chore.busy() or 1) or nil end
local function wear(at)
    blink.tick(at.now)
    if (chore.busy() ~= nil) ~= worn then
        if not blink.on() then blink.start(at.context, at.now) end
        if blink.dark(at.now) then worn = not worn end
    end
    kit.hold(at.world, at.context, at.eye, gear(), at.now)
end

-- Washed and back at the police. When they cannot speak for long, he gets rid of it without a word.
local function return_it(at, distance, free, dt)
    if stage ~= "done" or not empty_since or distance >= POLICE_CM then waited = 0 return end
    if free then
        stage, praise_ends = "praised", at.now + PRAISE_MS
        pcall(talk.perform, at.world, {"policajt6"}, distance, at.now)
    elseif ue.get(at.context, "bShowMouseCursor") ~= true then
        waited = waited + dt * 1000
        if waited >= WAIT_MS then stage, praise_ends = "praised", at.now end
    end
end

-- ``at`` is that of brno_life, ``police`` {standing = points, car = point} in the world.
function chore.tick(at, police, dt)
    talk.places.policajt = nearest(police.standing, at.player) or at.player
    talk.places.policajtka = talk.places.policajt
    scrubbing = false
    if message and at.now >= message_ends then widget.remove(message) message = nil end
    -- Once praised it goes on by itself, wherever he is and whatever is heard of the room.
    if stage == "praised" and (not talk.busy() or at.now >= praise_ends) then stage, pardoned = nil, true end
    -- Without the list from the SDK nothing is known, so nothing changes either.
    if type(at.payload.graffiti) ~= "number" or type(at.payload.player_id) ~= "string" then
        tell(at.world, nil)
        telling = nil
        if listed_at and at.now - listed_at >= LOST_MS then left, washed, told, listed_at = {}, {}, nil, nil end
        wear(at)
        return
    end
    listed_at = at.now
    collect(at)
    -- He is free only when the room has really taken off all he washed.
    if #mine > 0 or next(washed) then empty_since = nil else empty_since = empty_since or at.now end
    -- What he has scrawled before he gave the bucket back is only washed off as well.
    if (stage == "done" or stage == "praised") and #mine > 0 then stage = "work" end
    if empty_since and at.now - empty_since >= GONE_MS then
        if stage == "work" or stage == "car" then
            stage, again = "done", true
            widget.remove(message)
            message, message_ends = widget.create(at.world, lang.text("brno.chore.done"), {size = 24, order = 100, centered = true,
                anchor = {X = 0.5, Y = 0.4}, alignment = {X = 0.5, Y = 0.5}}), at.now + DONE_MS
        elseif stage == "asked" then stage = nil end
    end
    local free = not at.quiet and not talk.busy() and ue.get(at.context, "bShowMouseCursor") ~= true
    local _, distance = nearest(police.standing, at.player)
    if stage == "asked" and distance > FORGET_CM then stage = nil end
    if stage == nil and #mine > 0 and distance < POLICE_CM and free then
        tell(at.world, lang.text("brno.chore.own_up"))
        if pressed(at.context, "E") then
            stage, pardoned = "asked", false
            talk.perform(at.world, again and {"hrac_znovu", "policajt7", "policajt1"} or {"hrac_priznani", "policajtka1", "policajt1"}, distance, at.now)
        end
    elseif stage == "asked" and free then
        tell(at.world, lang.text("brno.chore.pay", {price = chore.FINE}))
        kit.prepare(at.now)
        if pressed(at.context, "Q") then
            stage = nil
            talk.perform(at.world, {"hrac_rozmyslim", "policajt3"}, distance, at.now)
        elseif pressed(at.context, "E") then
            if chore.pay(at.context) then
                stage = "work"
                talk.perform(at.world, {"hrac_platim", "policajt2"}, distance, at.now)
            else
                stage, car_part = "car", 1
                talk.perform(at.world, {"hrac_nemam", "policajtka2", "policajt4"}, distance, at.now)
            end
            nag_at = at.now + NAG_MS
        end
    elseif stage == "car" and motion.distance_squared(police.car, at.player) < CAR_CM ^ 2 and not at.quiet then
        tell(at.world, lang.text("brno.chore.scrub_car"))
        if not talk.busy() and down(at.context, "E") then
            scrubbing, car_part = true, car_part - dt * 1000 / CAR_MS
            if car_part <= 0 then
                stage, nag_at = "work", at.now + NAG_MS
                talk.perform(at.world, {"policajtka3"}, distance, at.now)
            end
        end
    elseif stage == "work" and #mine > 0 then
        local piece = not at.quiet and in_front(at.eye, at.ahead)
        tell(at.world, piece and lang.text("brno.chore.scrub", {left = #mine}) or nil)
        if piece and down(at.context, "E") then
            scrubbing = true
            scrub(piece, at, dt)
        elseif free and distance < POLICE_CM and at.now >= nag_at then
            nag_at = at.now + NAG_MS
            chore.nagged = not chore.nagged
            talk.perform(at.world, {chore.nagged and "policajt5" or "policajtka4"}, distance, at.now)
        end
    else
        tell(at.world, nil)
        return_it(at, distance, free, dt)
    end
    tell_sdk(at.now)
    wear(at)
end

-- For the SDK: what is left of the painting, and what the others see on him.
function chore.export()
    if not brno.there() then return "" end
    local busy = gear()
    return (telling and string.format(',"scrub":{"id":%s,"part":%.3f}', telling.id, telling.part) or "") .. (busy and ',"chore":' .. busy or "")
end

-- He leaves Brno, however it happens: nothing of the punishment may go with him, not even when
-- something of it cannot be cleared away.
function chore.release()
    pcall(kit.release)
    kit.reset()
    pcall(blink.release)
    chore.reset()
end

chore.reset()
return chore
