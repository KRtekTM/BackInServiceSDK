-- How somebody bends down to a microphone, his hands on his knees when it is low, and how
-- he turns his head to whoever speaks. The animation of the game keeps moving him; here is
-- only counted what is added to it. Centimetres, the axes of the game.
local typing = require("brno_typing")
local m = typing.math
local bend = {}

bend.BONES = {"pelvis", "spine_01", "spine_03", "head", "thigh_l", "calf_l", "foot_l", "thigh_r", "calf_r", "foot_r",
    "upperarm_l", "lowerarm_l", "hand_l", "upperarm_r", "lowerarm_r", "hand_r"}
bend.MOUTH = {ahead = 11, up = 4}        -- from the bone of the head
bend.NEAR = 6                            -- so far from the microphone he stops
bend.MOST = 88                           -- degrees; further down nobody speaks
bend.SQUAT, bend.BACK, bend.FORTH = 40, 22, 14      -- how far the hips go down, back and ahead
bend.HAND, bend.LIFT = 15, 7            -- from the wrist to the tips of the fingers; how high they go between two taps
bend.KNEES = 40                          -- from this lean on he leans on his knees
local HIPS, WAIST = 0.45, 0.75           -- how much of the lean is already there
local LOOK = 0.55                        -- and how much of it the head takes back

local function smooth(k) k = math.max(0, math.min(1, k)) return k * k * (3 - 2 * k) end

-- The body leaned by ``lean`` degrees with the hips moved: turns and places of the bones.
local function body(source, set, lean, down, back)
    local at = {}
    at.pelvis = m.add(m.add(source.pelvis.p, set.ahead, -back), {0, 0, -1}, down)
    at.hips, at.waist, at.chest = m.around(set.right, lean * HIPS), m.around(set.right, lean * WAIST), m.around(set.right, lean)
    at.spine_01 = m.add(at.pelvis, m.turn(at.hips, m.sub(source.spine_01.p, source.pelvis.p)))
    at.spine_03 = m.add(at.spine_01, m.turn(at.waist, m.sub(source.spine_03.p, source.spine_01.p)))
    at.head = m.add(at.spine_03, m.turn(at.chest, m.sub(source.head.p, source.spine_03.p)))
    at.face = m.around(set.right, lean * (1 - LOOK))
    at.mouth = m.add(m.add(at.head, m.turn(at.face, set.ahead), bend.MOUTH.ahead), m.turn(at.face, {0, 0, 1}), bend.MOUTH.up)
    return at
end

local function squat(lean) return bend.SQUAT * smooth(lean / bend.MOST) end

local function axes(yaw)
    local r = math.rad(yaw)
    return {ahead = {math.cos(r), math.sin(r), 0}, right = {-math.sin(r), math.cos(r), 0}}
end

-- How he has to stand so that his mouth is at ``mic``: ``source`` is how the animation has
-- the bones (name = {p = place, q = turn}). ``missing`` tells how far away he still is.
function bend.solve(source, yaw, mic)
    local set = axes(yaw)
    local low, high = 0, bend.MOST
    for _ = 1, 18 do
        local middle = (low + high) / 2
        if body(source, set, middle, squat(middle), 0).mouth[3] > mic[3] + 2 then low = middle else high = middle end
    end
    set.lean, set.down = low, squat(low)
    local away = m.sub(mic, body(source, set, set.lean, set.down, 0).mouth)
    local ahead = away[1] * set.ahead[1] + away[2] * set.ahead[2] - bend.NEAR
    set.back = math.max(-bend.FORTH, math.min(bend.BACK, -ahead))
    set.missing = math.max(0, m.long(m.sub(mic, body(source, set, set.lean, set.down, set.back).mouth)) - bend.NEAR)
    return set
end

-- An arm or a leg whose root went elsewhere and whose end is to be at ``goal``.
local function limb(list, source, names, root, goal, pole)
    local upper, lower, last = source[names[1]], source[names[2]], source[names[3]]
    local middle, tip = m.arm(root, m.long(m.sub(lower.p, upper.p)), m.long(m.sub(last.p, lower.p)), goal, pole)
    local n0, n1 = m.cross(m.sub(lower.p, upper.p), m.sub(last.p, lower.p)), m.cross(m.sub(middle, root), m.sub(tip, middle))
    if m.long(n0) < 1 then n0 = m.cross(m.sub(last.p, upper.p), pole) if n0[1] * n1[1] + n0[2] * n1[2] + n0[3] * n1[3] < 0 then n0 = {-n0[1], -n0[2], -n0[3]} end end
    list[#list + 1] = {names[1], m.times(m.times(m.frame(m.sub(middle, root), n1), m.back(m.frame(m.sub(lower.p, upper.p), n0))), upper.q)}
    list[#list + 1] = {names[2], m.times(m.times(m.frame(m.sub(tip, middle), n1), m.back(m.frame(m.sub(last.p, lower.p), n0))), lower.q)}
    return middle, tip
end
bend.limb = limb

-- The turns of the bones, parents first: {bone, turn}, and where the hips are to be. ``share``
-- 0 to 1 is how far down he is, ``aside`` how many degrees the head is turned to the right.
-- ``tap`` = {mic = place, share = how far the right hand has gone there, lift = 0 when it taps}.
function bend.pose(source, set, share, aside, tap)
    local list = {}
    local k = smooth(share)
    local at = body(source, set, set.lean * k, set.down * k, set.back * k)
    local function put(bone, q) list[#list + 1] = {bone, m.times(q, source[bone].q)} end
    if k > 0 then
        put("pelvis", at.hips)
        put("spine_01", at.waist)
        put("spine_03", at.chest)
    end
    put("head", m.times(m.around({0, 0, 1}, aside or 0), at.face))
    if k == 0 then return list, nil, at end
    local rest = smooth((set.lean - bend.KNEES) / 15) * k
    at.knees = {}
    for _, s in ipairs({"l", "r"}) do
        local out = s == "r" and 1 or -1
        local thigh, foot = source["thigh_" .. s], source["foot_" .. s]
        local hip = m.add(at.pelvis, m.turn(at.hips, m.sub(thigh.p, source.pelvis.p)))
        local knee, ankle = limb(list, source, {"thigh_" .. s, "calf_" .. s, "foot_" .. s}, hip, foot.p, m.add(set.ahead, set.right, 0.15 * out))
        put("foot_" .. s, {0, 0, 0, 1})
        at.knees[s], at["foot_" .. s] = knee, ankle
        -- The arms hang down as they did, on a low microphone the hands go to the knees.
        local function carried(bone) return m.add(at.spine_03, m.turn(at.chest, m.sub(source[bone].p, source.spine_03.p))) end
        local shoulder = carried("upperarm_" .. s)
        local hangs = m.add(shoulder, m.sub(source["hand_" .. s].p, source["upperarm_" .. s].p))
        local onto = m.add(m.add(knee, {0, 0, 1}, 9), set.ahead, 1)
        local pole, goal = m.add(m.add({0, 0, 0.2}, set.right, out), set.ahead, -0.5), m.mix(hangs, onto, rest)
        if tap and s == "r" and tap.share > 0 then
            -- The fingers go on along the lower arm.
            local upper, lower, hand = source.upperarm_r.p, source.lowerarm_r.p, source.hand_r.p
            local wanted = m.add(tap.mic, {0, 0, 1}, bend.LIFT * tap.lift)
            local from, wrist = shoulder, nil
            for _ = 1, 6 do
                local way = m.sub(wanted, from)
                wrist = m.add(wanted, way, -bend.HAND / math.max(1, m.long(way)))
                from = m.arm(shoulder, m.long(m.sub(lower, upper)), m.long(m.sub(hand, lower)), wrist, pole)
            end
            goal = m.mix(goal, wrist, smooth(tap.share))
            at.tips = wanted
        end
        local elbow, wrist = limb(list, source, {"upperarm_" .. s, "lowerarm_" .. s, "hand_" .. s}, shoulder, goal, pole)
        at["hand_" .. s], at["elbow_" .. s] = wrist, elbow
    end
    return list, at.pelvis, at
end

return bend
