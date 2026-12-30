-- The songs after the fireworks. Fanóš and Lojzek walk to the stage while the rockets still
-- fly; on his way over it Lojzek turns the microphone to the guitarist. During the
-- last bells both take out their own ones, right after them all three sing (one recording, lidovky.ogg), and
-- the two walk home again. When, says evening.sing from the clock of the game, so everybody in
-- a room sees and hears the same. Without the recording nothing of this happens.
local ue = require("ghost_unreal")
local widget = require("ghost_widget")
local motion = require("ghost_motion")
local plan = require("brno_act_plan")
local bend = require("brno_bend")
local typing = require("brno_typing")
local m = typing.math
local sing = {}

plan.S = require("brno_sing_plan")       -- a third thing for the stage beside the sketches A and B
sing.AFTER_S = 0                         -- from the end of the evening to the songs, so his own song does not come between
sing.EARLY_S = 25                        -- so long before the end of the fireworks Fanóš is up the steps
sing.LAG_S = {F = 0, L = 1.9}            -- who goes behind whom
sing.STAY_S = {F = 4.6, L = 5.4}         -- after the last tone, before each goes home
sing.STOP_CM, sing.STOP_S = 110, 3       -- where before his place Lojzek stops at the microphone, and for how long
sing.APPLAUSE_S = 8.4                    -- after the last tone the people clap so long, see brno_clap.lua
sing.QUIET_S = 4                         -- so long before the first tone the guitarist ends his own song
-- What each does with his microphone, in seconds before the first and after the last tone.
local FACE_S = 11
local TAKE = {F = {reach = 7.2, hold = 6.1, out = 5.7, up = 4.4}, L = {reach = 6.4, hold = 5.3, out = 4.9, up = 3.6}}
local AWAY = {down = 0.6, pocket = 1.9, let = 2.3, free = 3.4}
local HAND_CM, GRIP_CM = 8, {F = 10.5, L = 11.5}        -- from the wrist to the palm; from the head of the microphone to the hand
local RAISE_S, KEEP_S = 0.8, 0.5
local HEAR_CM = 4500
-- The arm on the stand: where he holds its back end and how the head goes to the mouth of the guitarist.
local TAIL, CLAMP, HEAD = {-20, 0, -12}, {0, 0, -9.5}, {59, 0, 6}
local MOUTH = {x = -2526, y = -3380, z = 243}           -- of the guitarist, when his head cannot be asked
local ASIDE_CM, MOST_DOWN = 12, 38                      -- the microphone is not right in front of his lips
local HEAD_SWAY, SWAY_S = 5, 3.75

local caption, said, aim

local function clamp(k) return math.max(0, math.min(1, k)) end
local function smooth(k) k = clamp(k) return k * k * (3 - 2 * k) end
local function unit(a) local l = math.max(1e-6, m.long(a)) return {a[1] / l, a[2] / l, a[3] / l} end

function sing.reset()
    widget.remove(caption)
    caption, said, aim = nil, nil, nil
end

-- When the first of them is up the steps, in seconds since the first tone; set by evening.sing.
sing.up = -300

-- From when to when somebody is not at home.
function sing.span(pace) return sing.up - plan.ways.fanos.top / pace - 2, plan.S.ends + sing.STAY_S.L + sing.STOP_S + plan.ways.lojzek.long / pace + 2 end

-- How far on his way a man is and how fast he goes, as act.along; Lojzek stops both ways at the microphone.
function sing.along(man, pace, since)
    local way = plan.ways[man.way]
    local stops = man.who == "L" and way.long - sing.STOP_CM or nil
    local home = since - plan.S.ends - sing.STAY_S[man.who]
    if home > 0 then
        local at = way.long - home * pace
        if stops and at < stops then
            at = math.min(stops, at + sing.STOP_S * pace)
            if at == stops then return at, 0 end
        end
        return math.max(0, at), at > 0 and -pace or 0
    end
    local at = way.top + (since - sing.up - sing.LAG_S[man.who]) * pace
    if stops and at > stops then
        at = math.max(stops, at - sing.STOP_S * pace)
        if at == stops then return at, 0 end
    end
    if at <= 0 then return 0, 0 end
    if at >= way.long then return way.long, 0 end
    return at, pace
end

-- The seconds since Lojzek has stopped at the microphone, on the way there and on the way home.
local function stops(pace)
    local way = plan.ways.lojzek
    return sing.up + sing.LAG_S.L + (way.long - sing.STOP_CM - way.top) / pace, plan.S.ends + sing.STAY_S.L + sing.STOP_CM / pace
end

-- How far the arm is turned to the guitarist and how far the hand of Lojzek has gone to its end.
function sing.arm(pace, since)
    local there, home = stops(pace)
    local function hand(t) return clamp(math.min(t / 0.7, (sing.STOP_S - 0.1 - t) / 0.6)) end
    if since < home then return smooth((since - there - 0.7) / 1.5), hand(since - there) end
    return 1 - smooth((since - home - 0.7) / 1.5), hand(since - home)
end

-- Where the microphone on the stand points when it is at his mouth: yaw and pitch in degrees.
local function solve(mouth)
    local boom = plan.boom
    local dx, dy = mouth.x - boom.x, mouth.y - boom.y
    local away = math.sqrt(dx * dx + dy * dy)
    local yaw = math.deg(math.atan(dy, dx)) + math.deg(math.atan(ASIDE_CM * 0.6, away))
    local low, high = -MOST_DOWN, 0
    for _ = 1, 16 do
        local middle = (low + high) / 2
        if sing.boom_point(yaw, middle, HEAD)[3] > mouth.z + 3 then high = middle else low = middle end
    end
    return yaw, low
end

local function turned(yaw, pitch, p)
    local a, b = math.rad(yaw), math.rad(pitch)
    local x, z = p[1] * math.cos(b) - p[3] * math.sin(b), p[1] * math.sin(b) + p[3] * math.cos(b)
    return {x * math.cos(a) - p[2] * math.sin(a), x * math.sin(a) + p[2] * math.cos(a), z}
end

-- The arm turns in its clamp: where its middle goes, and where a point of it is, from the middle of the square.
function sing.boom_place(yaw, pitch)
    local boom, c = plan.boom, turned(yaw, pitch, CLAMP)
    return {boom.x + CLAMP[1] - c[1], boom.y + CLAMP[2] - c[2], boom.z + CLAMP[3] - c[3]}
end
function sing.boom_point(yaw, pitch, p) return m.add(sing.boom_place(yaw, pitch), turned(yaw, pitch, p)) end

-- ``face`` is the bone of the head of the guitarist from the middle of the square, or nil.
function sing.boom(pace, since, face)
    if not aim then
        local r = math.rad(66)
        aim = {solve(face and {x = face.x + bend.MOUTH.ahead * math.cos(r), y = face.y + bend.MOUTH.ahead * math.sin(r), z = face.z + bend.MOUTH.up} or MOUTH)}
        aim.sure = face ~= nil
    end
    local share = sing.arm(pace, since)
    return plan.boom.rest + motion.angle_delta(aim[1], plan.boom.rest) * share, aim[2] * share
end
function sing.asks() return not (aim and aim.sure) end

-- How high his microphone is: 0 in front of the chest, 1 at the mouth. Down only in a longer rest.
function sing.raised(who, since)
    local most = 0
    for _, line in ipairs(plan.S.lines) do
        if line[3]:find(who, 1, true) then most = math.max(most, math.min(clamp((since - line[1]) / RAISE_S + 1.3), clamp((line[2] + KEEP_S - since) / RAISE_S + 1))) end
    end
    return smooth(most)
end

-- What his right hand does: how far it has left the side of his body, how far the microphone
-- is out of the pocket, how high it is, and whether it is seen.
function sing.hand(who, since)
    local take, after = TAKE[who], since - plan.S.ends
    if after > 0 then
        return smooth((AWAY.free - after) / (AWAY.free - AWAY.let)), smooth((AWAY.pocket - after) / (AWAY.pocket - AWAY.down)),
            sing.raised(who, since), after < (AWAY.pocket + AWAY.let) / 2
    end
    return smooth((since + take.reach) / (take.reach - take.hold)), smooth((since + take.out) / (take.out - take.up)),
        sing.raised(who, since), since > -(take.hold + take.out) / 2
end

-- While the guitarist does not play his own song.
function sing.sounds(since) return since > -sing.QUIET_S and since < plan.S.ends + 1 end
function sing.near(since) return since > -TAKE.F.reach - 3 and since < plan.S.ends + AWAY.free + 1 end

-- Where he looks while he stands: at the rockets, at the arm he turns, at the people.
function sing.look(man, pace, point, since)
    if man.who == "L" then
        local there, home = stops(pace)
        for _, from in ipairs({there, home}) do
            if since >= from - 0.1 and since < from + sing.STOP_S then return plan.boom end
        end
    end
    return since > -FACE_S and plan.crowd or plan.launch
end

-- The right arm so that the palm is at ``grip``; returns the turns and where the palm really is.
local function arm(source, axes, grip, share)
    local shoulder, lower, hand = source.upperarm_r.p, source.lowerarm_r.p, source.hand_r.p
    local pole = m.add(m.add({0, 0, -0.9}, axes.right, 0.8), axes.ahead, -0.25)
    local one, two = m.long(m.sub(lower, shoulder)), m.long(m.sub(hand, lower))
    local from, wrist = m.add(shoulder, {0, 0, -1}, one), nil
    for _ = 1, 8 do
        wrist = m.add(grip, unit(m.sub(grip, from)), -HAND_CM)
        from = m.arm(shoulder, one, two, wrist, pole)
    end
    local list = {}
    local elbow, tip = bend.limb(list, source, {"upperarm_r", "lowerarm_r", "hand_r"}, shoulder, m.mix(hand, wrist, share), pole)
    return list, m.add(tip, unit(m.sub(tip, elbow)), HAND_CM), elbow
end

-- ``source`` are his bones as the animation has them. Returns the bones to turn and, once he
-- has it, the microphone: {head = its place, along = the way from its end to its head}.
function sing.pose(who, yaw, source, since, pace)
    local r = math.rad(yaw)
    local axes = {ahead = {math.cos(r), math.sin(r), 0}, right = {-math.sin(r), math.cos(r), 0}}
    local function at(p, ahead, right, up) return m.add(m.add(m.add(p, axes.ahead, ahead), axes.right, right), {0, 0, 1}, up) end
    local function way(ahead, right, up) return unit(at({0, 0, 0}, ahead, right, up)) end
    local share, out, high, seen = sing.hand(who, since)
    if share <= 0 then
        local _, holds = sing.arm(pace, since)
        if who ~= "L" or holds <= 0 then return nil end
        local turn, pitch = sing.boom(pace, since)
        return (arm(source, axes, sing.boom_point(turn, pitch, TAIL), smooth(holds)))
    end
    local mouth = at(source.head.p, bend.MOUTH.ahead, 0, bend.MOUTH.up)
    local ready, lips = {p = at(source.spine_03.p, 25, 7, 10), along = way(-0.25, -0.2, 0.95)}, {p = at(mouth, 6.5, 1, -2), along = way(-0.6, -0.35, 0.62)}
    local held = {p = m.mix(ready.p, lips.p, high), along = unit(m.mix(ready.along, lips.along, high))}
    -- Fanóš has it in the pocket of his trousers, the thick one of Lojzek is behind his belt.
    local thigh = source.thigh_r.p
    local pocket = who == "F" and at(thigh, 7, 9, -1) or at(thigh, -8, 11, 7)
    local along = unit(m.mix(way(0.25, 0, 0.95), held.along, out))
    local grip = m.mix(pocket, m.add(held.p, held.along, -GRIP_CM[who]), out)
    grip = at(grip, 13 * math.sin(math.pi * out), 5 * math.sin(math.pi * out), 0)
    local list, palm, elbow = arm(source, axes, grip, share)
    local sway = HEAD_SWAY * math.sin(2 * math.pi * since / SWAY_S + (who == "L" and 0.7 or 0)) * high
    table.insert(list, 1, {"head", m.times(m.around({0, 0, 1}, sway), source.head.q)})
    return list, seen and {head = m.add(palm, along, GRIP_CM[who]), along = along} or nil, {elbow = elbow, palm = palm, grip = grip, mouth = mouth}
end

function sing.turn(along)
    return {pitch = math.deg(math.asin(math.max(-1, math.min(1, along[3])))), yaw = math.deg(math.atan(along[2], along[1])), roll = 0}
end

-- The words, without a name because more of them sing.
function sing.subtitle(world, base, name, since, eye)
    local line
    local g = plan.guitarist
    if name == "S" and (eye.x - base.x - g.x) ^ 2 + (eye.y - base.y - g.y) ^ 2 < HEAR_CM * HEAR_CM then
        for _, one in ipairs(plan.S.lines) do if since >= one[1] - 0.1 and since < one[2] + 0.4 then line = one end end
    end
    if line == said then return end
    said = line
    widget.remove(caption)
    caption = line and widget.create(world, "„" .. line[4] .. "“", {size = 24, order = 90, centered = true, front = true, wrap = true,
        anchor = {X = 0.5, Y = 0.78}, alignment = {X = 0.5, Y = 0.5}}) or nil
end

sing.reset()
return sing
