-- KRtekTM plays Vlak: how he leans over the laptop on his thighs, where his hands lie
-- and which arrow he presses. Everything here is only counted; brno_krtek.lua turns the
-- bones. Centimetres and the axes of the game: x ahead, y to the right, z up.
local typing = {}

-- In the axes of the laptop: x from him to the lid, y to the right, z up, beginning at the
-- middle of its bottom. The model is 36.6 cm wide.
typing.KEYS = {L = {-1.96, 5.21, 1.43}, R = {-1.96, 8.88, 1.43}, U = {-0.99, 7.04, 1.43}, D = {-1.96, 7.04, 1.43}}
typing.WRIST = {r = {-15.6, 7.0, 5.2}, l = {-14.5, -11.0, 5.2}}
-- The left hand rests on the letters by the left edge.
typing.REST = {index = {0.2, -7.6, 1.43}, middle = {0.9, -9.8, 1.43}, ring = {0.3, -11.9, 1.43}, pinky = {-1.4, -13.8, 1.43}}
typing.PINKY = {-3.2, 10.9, 1.27}                -- the little finger of the right hand, beside the arrows
typing.PAD, typing.HOVER, typing.TRAVEL = 0.75, 0.55, 0.25   -- half a finger; how high it waits; how deep a key goes
-- Along the thighs from the hip and from the bones up to the cloth. The cloth goes down to the
-- knees more steeply than the bones and the left thigh is higher. Measured in the game with a
-- camera of depth from above: the bottom touches both thighs and is nowhere more than 0.7 cm
-- above their ridges.
typing.ALONG, typing.LIFT, typing.TILT, typing.ROLL = 29, 9.05, 7.3, -2.15
typing.LEAN = {spine_01 = 11, spine_03 = 9}      -- without it his arms are too short
typing.LOOK = 6                                  -- the head goes down to the screen a little more
-- When somebody asks him: how far the head turns after that person (degrees) and how far his back rises.
typing.ASIDE, typing.RISE = {side = 62, up = 20, down = 15}, 0.35
typing.BREATH_DEG, typing.BREATH_S = 0.5, 4.3
typing.PRESS_S, typing.MOVE_S, typing.EARLY_S = 0.15, 0.2, 0.04
typing.TIPS = {index = 2.3, middle = 2.5, ring = 2.3, pinky = 1.9}

-- Vectors {x, y, z} and turns {x, y, z, w}.
local function add(a, b, k) k = k or 1 return {a[1] + b[1] * k, a[2] + b[2] * k, a[3] + b[3] * k} end
local function sub(a, b) return add(a, b, -1) end
local function dot(a, b) return a[1] * b[1] + a[2] * b[2] + a[3] * b[3] end
local function cross(a, b) return {a[2] * b[3] - a[3] * b[2], a[3] * b[1] - a[1] * b[3], a[1] * b[2] - a[2] * b[1]} end
local function long(a) return math.sqrt(dot(a, a)) end
local function unit(a) local l = long(a) return {a[1] / l, a[2] / l, a[3] / l} end
local function times(a, b)
    return {a[4] * b[1] + a[1] * b[4] + a[2] * b[3] - a[3] * b[2], a[4] * b[2] - a[1] * b[3] + a[2] * b[4] + a[3] * b[1],
        a[4] * b[3] + a[1] * b[2] - a[2] * b[1] + a[3] * b[4], a[4] * b[4] - a[1] * b[1] - a[2] * b[2] - a[3] * b[3]}
end
local function back(q) return {-q[1], -q[2], -q[3], q[4]} end
local function turn(q, v)
    local t = cross(q, v)
    t = {2 * t[1], 2 * t[2], 2 * t[3]}
    return add(add(v, t, q[4]), cross(q, t))
end
local function around(axis, degrees)
    local half = math.rad(degrees) / 2
    local s = math.sin(half)
    return {axis[1] * s, axis[2] * s, axis[3] * s, math.cos(half)}
end
-- Three axes as a turn.
local function axes(x, y, z)
    local trace = x[1] + y[2] + z[3]
    local q
    if trace > 0 then
        local s = math.sqrt(trace + 1) * 2
        q = {(y[3] - z[2]) / s, (z[1] - x[3]) / s, (x[2] - y[1]) / s, s / 4}
    elseif x[1] > y[2] and x[1] > z[3] then
        local s = math.sqrt(1 + x[1] - y[2] - z[3]) * 2
        q = {s / 4, (y[1] + x[2]) / s, (z[1] + x[3]) / s, (y[3] - z[2]) / s}
    elseif y[2] > z[3] then
        local s = math.sqrt(1 + y[2] - x[1] - z[3]) * 2
        q = {(y[1] + x[2]) / s, s / 4, (z[2] + y[3]) / s, (z[1] - x[3]) / s}
    else
        local s = math.sqrt(1 + z[3] - x[1] - y[2]) * 2
        q = {(z[1] + x[3]) / s, (z[2] + y[3]) / s, s / 4, (x[2] - y[1]) / s}
    end
    return q
end
-- ``ahead`` exactly and ``side`` as near as it goes.
local function frame(ahead, side)
    local x = unit(ahead)
    local z = unit(cross(x, side))
    return axes(x, cross(z, x), z)
end
local function between(a, b)
    a, b = unit(a), unit(b)
    local c = cross(a, b)
    local w = 1 + dot(a, b)
    if w < 1e-6 then return {0, 0, 1, 0} end
    local l = math.sqrt(dot(c, c) + w * w)
    return {c[1] / l, c[2] / l, c[3] / l, w / l}
end

-- The turn in degrees of the game: pitch, yaw, roll.
function typing.rotator(q)
    local x, y, z, w = q[1], q[2], q[3], q[4]
    local s = z * x - w * y
    local yaw = math.deg(math.atan(2 * (w * z + x * y), 1 - 2 * (y * y + z * z)))
    if math.abs(s) > 0.4999995 then
        local sign = s > 0 and 1 or -1
        return {Pitch = 90 * sign, Yaw = yaw, Roll = (sign * yaw - math.deg(2 * math.atan(x, w)) + 180) % 360 - 180}
    end
    return {Pitch = math.deg(math.asin(2 * s)), Yaw = yaw, Roll = math.deg(math.atan(-2 * (w * x + y * z), 1 - 2 * (x * x + y * y)))}
end

-- When something is pressed: only where the train turns, just before it does.
local function pressed(solution, move)
    return move >= 1 and move <= #solution and solution:sub(move, move) ~= solution:sub(move - 1, move - 1) and solution:sub(move, move) or nil
end
local function smooth(k) k = math.max(0, math.min(1, k)) return k * k * (3 - 2 * k) end

-- ``elapsed`` seconds since the gate opened, ``step`` seconds of one move. Returns how deep
-- (0 to 1) the left, the right and the upper or lower key are and where between the lower (0)
-- and the upper key (1) the middle finger is.
function typing.keys(solution, elapsed, step)
    local state = {L = 0, R = 0, V = 0, up = 0, key = nil}
    local move = math.floor(elapsed / step)
    for k = move, move + 1 do
        local key = pressed(solution, k)
        local depth = key and 1 - math.abs(elapsed - (k * step - typing.EARLY_S)) / (typing.PRESS_S / 2) or 0
        if depth > 0 then
            state.key = key
            state[(key == "U" or key == "D") and "V" or key] = smooth(depth)
        end
    end
    -- The middle finger goes over before it presses.
    local last
    for k = math.min(move + 1, #solution), 1, -1 do
        local key = pressed(solution, k)
        if key == "U" or key == "D" then
            local where = key == "U" and 1 or 0
            if last then return state, typing.over(state, last, where) end
            local since = elapsed - (k * step - typing.EARLY_S - typing.PRESS_S / 2 - typing.MOVE_S)
            if since >= typing.MOVE_S then state.up = where return state end
            if since > 0 then last = {to = where, share = smooth(since / typing.MOVE_S)} end
        end
    end
    if last then typing.over(state, last, 0) end
    return state
end
function typing.over(state, last, from) state.up = from + (last.to - from) * last.share end

-- How the head turns from ``head`` to ``eye``, {x, y, z}; ``yaw`` is the way he sits.
function typing.toward(head, eye, yaw)
    local x, y, z = eye.x - head.x, eye.y - head.y, eye.z - head.z
    local side = (math.deg(math.atan(y, x)) - yaw + 180) % 360 - 180
    local up, most = math.deg(math.atan(z, math.sqrt(x * x + y * y))), typing.ASIDE
    return math.max(-most.side, math.min(most.side, side)), math.max(-most.down, math.min(most.up, up))
end

-- ``source``: name of a bone = {p = place, q = turn} of the sitting animation.
function typing.desk(source)
    local hips = add(source.thigh_l.p, sub(source.thigh_r.p, source.thigh_l.p), 0.5)
    local knees = add(source.calf_l.p, sub(source.calf_r.p, source.calf_l.p), 0.5)
    local across = unit(add(sub(source.thigh_r.p, source.thigh_l.p), sub(source.calf_r.p, source.calf_l.p)))
    local q = frame(sub(knees, hips), across)
    local ahead, up = turn(q, {1, 0, 0}), turn(q, {0, 0, 1})
    q = times(around(turn(q, {0, 1, 0}), typing.TILT), q)
    q = times(around(turn(q, {1, 0, 0}), typing.ROLL), q)
    return {p = add(add(hips, ahead, typing.ALONG), up, typing.LIFT), q = q}
end
local function on(desk, point) return add(desk.p, turn(desk.q, point)) end

-- Shoulder, elbow and wrist: how the arm lies when the wrist is to be at ``goal``.
local function arm(shoulder, a, b, goal, pole)
    local way = sub(goal, shoulder)
    local d = math.max(math.abs(a - b) + 0.1, math.min(a + b - 0.05, long(way)))
    way = unit(way)
    local along = (a * a + d * d - b * b) / (2 * d)
    local off = unit(add(pole, way, -dot(pole, way)))
    local elbow = add(add(shoulder, way, along), off, math.sqrt(math.max(0, a * a - along * along)))
    return elbow, add(shoulder, way, d), long(sub(goal, shoulder)) - d
end

-- A finger from its knuckle to ``goal``; bends up over the hand. Three directions.
local function finger(knuckle, lengths, goal, up)
    local way = sub(goal, knuckle)
    local d = long(way)
    local function chain(bend)
        local a, b = -bend, -1.6 * bend
        return lengths[1] + lengths[2] * math.cos(a) + lengths[3] * math.cos(b), lengths[2] * math.sin(a) + lengths[3] * math.sin(b)
    end
    local low, high = 0, math.rad(100)
    for _ = 1, 18 do
        local middle = (low + high) / 2
        local x, z = chain(middle)
        if x * x + z * z > d * d then low = middle else high = middle end
    end
    local x, z = chain(low)
    local lift = -math.atan(z, x)
    local ahead = unit(way)
    local n = unit(add(up, ahead, -dot(up, ahead)))
    local list = {}
    for index, angle in ipairs({lift, lift - low, lift - 1.6 * low}) do
        list[index] = {ahead[1] * math.cos(angle) + n[1] * math.sin(angle), ahead[2] * math.cos(angle) + n[2] * math.sin(angle), ahead[3] * math.cos(angle) + n[3] * math.sin(angle)}
    end
    return list, d - math.sqrt(x * x + z * z)
end

-- What does not change: the hands, once for the whole time he sits there.
function typing.prepare(source, yaw)
    local r = math.rad(yaw)
    local set = {source = source, desk = typing.desk(source), right = {-math.sin(r), math.cos(r), 0}, ahead = {math.cos(r), math.sin(r), 0}, hands = {}}
    for _, s in ipairs({"r", "l"}) do
        local hand = source["hand_" .. s]
        local side = sub(source["pinky_01_" .. s].p, source["index_01_" .. s].p)
        if s == "l" then side = {-side[1], -side[2], -side[3]} end
        local from = frame(sub(source["middle_01_" .. s].p, hand.p), side)
        local wrist = on(set.desk, typing.WRIST[s])
        -- The knuckles are over the keys and a little higher than the wrist.
        local to = frame(turn(set.desk.q, {1, s == "l" and 0.08 or 0, 0.10}), turn(set.desk.q, {0, 1, 0}))
        local delta = times(to, back(from))
        set.hands[s] = {wrist = wrist, q = times(delta, hand.q), delta = delta}
    end
    return set
end

local FINGERS = {"index", "middle", "ring", "pinky"}
local function mix(a, b, k) return {a[1] + (b[1] - a[1]) * k, a[2] + (b[2] - a[2]) * k, a[3] + (b[3] - a[3]) * k} end

-- The turns of all bones that differ from the animation, parents first: {bone, turn}. ``tips``
-- and ``short`` tell where the fingers end and what is missing to the goals.
-- ``aside`` says to whom he talks: {side = degrees to his right, up = degrees, share = 0 to 1}.
function typing.pose(set, keys, seconds, aside)
    local source, list, short, tips = set.source, {}, {}, {}
    local function put(bone, q) list[#list + 1] = {bone, q} end
    local breath = typing.BREATH_DEG * math.sin(seconds / typing.BREATH_S * 2 * math.pi)
    local share = aside and aside.share or 0
    local lean = 1 - typing.RISE * share
    local low = around(set.right, typing.LEAN.spine_01 * lean + breath)
    local all = around(set.right, (typing.LEAN.spine_01 + typing.LEAN.spine_03) * lean + breath)
    put("spine_01", times(low, source.spine_01.q))
    put("spine_03", times(all, source.spine_03.q))
    -- At the screen the head hangs down; aside it is upright and turned.
    local down = (typing.LEAN.spine_01 + typing.LEAN.spine_03 + typing.LOOK) * (1 - share)
    local head = around(set.right, down - (share > 0 and aside.up * share or 0))
    if share > 0 then head = times(around({0, 0, 1}, aside.side * share), head) end
    put("Head", times(head, source.Head.q))
    local chest = add(source.spine_01.p, turn(low, sub(source.spine_03.p, source.spine_01.p)))
    local function carried(bone) return add(chest, turn(all, sub(source[bone].p, source.spine_03.p))) end
    for _, s in ipairs({"r", "l"}) do
        local hand, out = set.hands[s], s == "r" and 1 or -1
        local upper, lower, wrist0 = source["upperarm_" .. s], source["lowerarm_" .. s], source["hand_" .. s]
        local shoulder = carried("upperarm_" .. s)
        local a, b = long(sub(lower.p, upper.p)), long(sub(wrist0.p, lower.p))
        local pole = add(add({0, 0, -1}, set.right, 0.7 * out), set.ahead, -0.5)
        local elbow, wrist, missing = arm(shoulder, a, b, hand.wrist, pole)
        short["arm_" .. s] = missing
        local n0 = cross(sub(lower.p, upper.p), sub(wrist0.p, lower.p))
        local n1 = cross(sub(elbow, shoulder), sub(wrist, elbow))
        put("upperarm_" .. s, times(times(frame(sub(elbow, shoulder), n1), back(frame(sub(lower.p, upper.p), n0))), upper.q))
        put("lowerarm_" .. s, times(times(frame(sub(wrist, elbow), n1), back(frame(sub(wrist0.p, lower.p), n0))), lower.q))
        put("hand_" .. s, hand.q)
        local up = turn(set.desk.q, {0, 0, 1})
        for _, name in ipairs(FINGERS) do
            local bones = {}
            for i = 1, 3 do bones[i] = source[name .. "_0" .. i .. "_" .. s] end
            local goal, raised = nil, 0
            if s == "l" then
                goal = typing.REST[name]
            else
                goal = name == "index" and typing.KEYS.L or name == "ring" and typing.KEYS.R or name == "pinky" and typing.PINKY
                    or mix(typing.KEYS.D, typing.KEYS.U, keys.up)
                local deep = name == "index" and keys.L or name == "ring" and keys.R or name == "middle" and keys.V
                if deep then raised = typing.HOVER - (typing.HOVER + typing.TRAVEL) * deep end
            end
            goal = on(set.desk, {goal[1], goal[2], goal[3] + typing.PAD + raised})
            local knuckle = add(wrist, turn(hand.delta, sub(bones[1].p, wrist0.p)))
            local lengths = {long(sub(bones[2].p, bones[1].p)), long(sub(bones[3].p, bones[2].p)), typing.TIPS[name]}
            local ways, far = finger(knuckle, lengths, goal, up)
            short[name .. "_" .. s] = far
            local tip = knuckle
            for i = 1, 3 do
                local old = i < 3 and sub(bones[i + 1].p, bones[i].p) or turn(times(bones[3].q, back(bones[2].q)), sub(bones[3].p, bones[2].p))
                local first = turn(hand.delta, old)
                put(name .. "_0" .. i .. "_" .. s, times(times(between(first, ways[i]), hand.delta), bones[i].q))
                tip = add(tip, ways[i], lengths[i])
            end
            tips[name .. "_" .. s] = turn(back(set.desk.q), sub(tip, set.desk.p))
        end
    end
    return list, {short = short, tips = tips, head = carried("Head")}
end

typing.math = {turn = turn, times = times, around = around, sub = sub, long = long, back = back, frame = frame, add = add, cross = cross, arm = arm, mix = mix}
return typing
