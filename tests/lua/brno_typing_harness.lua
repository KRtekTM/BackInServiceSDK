-- The hands of KRtekTM on the laptop: when which arrow is pressed and whether the turned
-- bones really end on the keys. Run from the tests as the other harnesses.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path
local typing = require("brno_typing")
local solutions = require("brno_vlak_solutions")
local M = typing.math

-- 1. Only a change of the way is a press, and the key is deepest just before the move.
local STEP = 0.498
local function deepest(solution, k)
    return typing.keys(solution, k * STEP - typing.EARLY_S, STEP)
end
local s = deepest("RRUUL", 1)
assert(s.key == "R" and s.R == 1 and s.L == 0 and s.V == 0, "the first way is pressed")
s = deepest("RRUUL", 2)
assert(s.key == nil and s.R == 0, "straight on nothing is pressed")
s = deepest("RRUUL", 3)
assert(s.key == "U" and s.V == 1 and s.up == 1, "the finger is on the upper key before it presses")
assert(deepest("RRUUL", 5).key == "L" and deepest("DRU", 1).up == 0 and deepest("DRU", 3).up == 1)
for _, t in ipairs({-2.5, -0.2, 5.3 * STEP, 100}) do
    s = typing.keys("RRUUL", t, STEP)
    assert(s.key == nil and s.L + s.R + s.V == 0, "before and after the level the hand rests")
end
assert(typing.keys("", 1, STEP).key == nil)

-- Over a real solution: every press is one change, and nothing jumps.
for _, solution in ipairs({solutions[1], solutions[3], "UDUDLRLR"}) do
    local presses, last, before = 0, nil, nil
    for t = -1, #solution * STEP + 1, 0.01 do
        local now = typing.keys(solution, t, STEP)
        if now.key and now.key ~= last then presses = presses + 1 end
        last = now.key
        if before then
            for _, part in ipairs({"L", "R", "V", "up"}) do assert(math.abs(now[part] - before[part]) < 0.25, part .. " jumps at " .. t) end
        end
        before = now
    end
    local turns = 0
    for k = 1, #solution do if solution:sub(k, k) ~= solution:sub(k - 1, k - 1) then turns = turns + 1 end end
    assert(presses == turns, presses .. " presses for " .. turns .. " turns")
end

-- 2. The way he sits, as measured in the game: places from the middle of the square and turns.
local source = {
    spine_01={p={-1012.02,-4750.08,216.46},q={-0.44315,-0.56704,-0.60380,0.34280}},
    spine_03={p={-1013.48,-4748.87,236.59},q={-0.53931,-0.49347,-0.51313,0.44980}},
    Head={p={-1010.21,-4746.74,269.54},q={-0.61504,-0.46410,-0.37252,0.51727}},
    upperarm_r={p={-1019.15,-4726.71,255.84},q={-0.32764,0.73642,-0.27166,-0.52587}},
    lowerarm_r={p={-1013.19,-4721.64,231.36},q={0.04116,0.79448,-0.46992,-0.38246}},
    hand_r={p={-995.42,-4732.37,217.00},q={-0.09525,0.59601,-0.76407,-0.22780}},
    upperarm_l={p={-1023.04,-4766.22,257.31},q={0.28577,0.44569,-0.42773,0.73263}},
    lowerarm_l={p={-1017.11,-4775.53,234.87},q={0.44577,0.30273,-0.10544,0.83578}},
    hand_l={p={-997.94,-4773.27,220.39},q={0.76012,0.18688,-0.14851,0.60435}},
    thigh_l={p={-1009.64,-4762.68,203.22},q={-0.18080,-0.71903,-0.66967,-0.04294}},
    calf_l={p={-970.76,-4775.93,195.68},q={-0.65092,-0.30384,-0.49250,0.49135}},
    thigh_r={p={-1006.19,-4740.39,202.74},q={-0.66594,0.04973,0.04244,0.74313}},
    calf_r={p={-964.97,-4740.52,197.31},q={-0.41989,0.54569,0.57059,0.44760}},
    index_01_r={p={-989.60,-4738.52,214.84},q={-0.37709,0.46982,-0.53812,-0.58949}},
    index_02_r={p={-989.54,-4739.44,211.68},q={-0.56333,0.19138,-0.13400,-0.79252}},
    index_03_r={p={-992.18,-4739.43,210.34},q={-0.59974,-0.02960,0.13647,-0.78792}},
    middle_01_r={p={-988.62,-4736.29,214.22},q={-0.40041,0.44161,-0.50322,-0.62563}},
    middle_02_r={p={-989.04,-4737.42,210.30},q={-0.58394,0.12267,-0.03786,-0.80158}},
    middle_03_r={p={-992.01,-4737.17,209.56},q={-0.58720,-0.13634,0.28986,-0.74336}},
    ring_01_r={p={-988.07,-4734.33,213.51},q={-0.39886,0.44941,-0.50280,-0.62140}},
    ring_02_r={p={-988.37,-4735.21,210.34},q={-0.58647,0.12329,-0.01433,-0.80041}},
    ring_03_r={p={-991.03,-4734.88,209.75},q={-0.57943,-0.11532,0.30044,-0.74880}},
    pinky_01_r={p={-988.05,-4732.44,212.72},q={-0.40021,0.44898,-0.50101,-0.62228}},
    pinky_02_r={p={-988.22,-4732.93,210.95},q={-0.58731,0.13036,-0.02418,-0.79843}},
    pinky_03_r={p={-990.41,-4732.67,210.42},q={-0.58297,-0.10159,0.28001,-0.75593}},
    index_01_l={p={-990.29,-4767.99,217.42},q={0.56974,0.53861,-0.41622,0.46049}},
    index_02_l={p={-990.04,-4767.18,214.03},q={0.20750,0.76210,-0.58696,0.17780}},
    index_03_l={p={-992.60,-4766.86,212.48},q={-0.03704,0.78612,-0.61595,-0.03528}},
    middle_01_l={p={-989.89,-4770.39,216.67},q={0.53823,0.57677,-0.43871,0.43032}},
    middle_02_l={p={-990.10,-4769.38,212.63},q={0.11444,0.78018,-0.60577,0.10618}},
    middle_03_l={p={-992.72,-4769.24,211.79},q={-0.19210,0.76056,-0.60283,-0.14572}},
    ring_01_l={p={-989.88,-4772.31,216.29},q={0.53734,0.57254,-0.43760,0.43815}},
    ring_02_l={p={-990.00,-4771.60,213.27},q={0.09098,0.78069,-0.60910,0.10609}},
    ring_03_l={p={-992.87,-4771.56,212.45},q={-0.20300,0.76576,-0.59751,-0.12405}},
    pinky_01_l={p={-990.26,-4774.61,215.87},q={0.53564,0.57351,-0.43895,0.43760}},
    pinky_02_l={p={-990.35,-4774.16,214.01},q={0.10053,0.77773,-0.61009,0.11322}},
    pinky_03_l={p={-992.43,-4774.13,213.36},q={-0.18214,0.77035,-0.60109,-0.10991}},
}
local set = typing.prepare(source, -8.5)

-- The places of the bones follow from their turns alone, as in the engine.
local function where(keys, seconds, aside)
    local list, about = typing.pose(set, keys, seconds, aside)
    local turned, placed = {}, {spine_01 = source.spine_01.p}
    for _, item in ipairs(list) do turned[item[1]] = item[2] end
    local function hang(bone, on)
        local offset = M.turn(M.back(source[on].q), M.sub(source[bone].p, source[on].p))
        local v = M.turn(turned[on], offset)
        placed[bone] = {placed[on][1] + v[1], placed[on][2] + v[2], placed[on][3] + v[3]}
    end
    hang("spine_03", "spine_01")
    for _, side in ipairs({"l", "r"}) do
        hang("upperarm_" .. side, "spine_03")
        hang("lowerarm_" .. side, "upperarm_" .. side)
        hang("hand_" .. side, "lowerarm_" .. side)
        for _, finger in ipairs({"index", "middle", "ring", "pinky"}) do
            hang(finger .. "_01_" .. side, "hand_" .. side)
            hang(finger .. "_02_" .. side, finger .. "_01_" .. side)
            hang(finger .. "_03_" .. side, finger .. "_02_" .. side)
        end
    end
    local laptop = {}
    for bone, p in pairs(placed) do laptop[bone] = M.turn(M.back(set.desk.q), M.sub(p, set.desk.p)) end
    -- The end of a finger goes on from its last joint the way the bone lies.
    for finger, long in pairs(typing.TIPS) do
        for _, side in ipairs({"l", "r"}) do
            local two, three = finger .. "_02_" .. side, finger .. "_03_" .. side
            local way = M.turn(M.back(source[two].q), M.sub(source[three].p, source[two].p))
            local v = M.turn(M.times(M.back(set.desk.q), turned[three]), way)
            local l = M.long(way)
            laptop[finger .. "_" .. side] = {laptop[three][1] + v[1] / l * long, laptop[three][2] + v[2] / l * long, laptop[three][3] + v[3] / l * long}
        end
    end
    return laptop, about, turned
end
local function near(a, b, within) return M.long(M.sub(a, b)) <= within end
local function goal(key, up) return {key[1], key[2], key[3] + typing.PAD + up} end

for _, case in ipairs({{L = 0, R = 0, V = 0, up = 0}, {L = 1, R = 0, V = 0, up = 0}, {L = 0, R = 1, V = 0, up = 1}, {L = 0, R = 0, V = 1, up = 0}, {L = 0, R = 0, V = 1, up = 1}}) do
    for seconds = 0, 4, 0.5 do
        local at, about = where(case, seconds)
        local function height(depth) return typing.HOVER - (typing.HOVER + typing.TRAVEL) * depth end
        assert(near(at.index_r, goal(typing.KEYS.L, height(case.L)), 0.05), "index finger on the left arrow")
        assert(near(at.ring_r, goal(typing.KEYS.R, height(case.R)), 0.05), "ring finger on the right arrow")
        assert(near(at.middle_r, goal(case.up == 1 and typing.KEYS.U or typing.KEYS.D, height(case.V)), 0.05), "middle finger on up or down")
        for _, side in ipairs({"r", "l"}) do
            assert(near(at["hand_" .. side], typing.WRIST[side], 0.05), "the wrist stays while he breathes")
            assert(about.short["arm_" .. side] < 0.01, "the arm is long enough")
        end
        for bone, p in pairs(at) do
            if bone:find("^index") or bone:find("^middle") or bone:find("^ring") or bone:find("^pinky") then
                assert(p[3] > 1.43 + 0.45, bone .. " sinks into the laptop")
            end
        end
    end
end

-- 3. It lies along his thighs, lower at the knees, and the turn for the engine is the same turn.
local r = typing.rotator(set.desk.q)
assert(r.Pitch < -14 and r.Pitch > -19 and math.abs(r.Yaw + 9.3) < 1 and math.abs(r.Roll) < 2)
for _, q in ipairs({{0, 0, 0, 1}, set.desk.q, source.hand_r.q, source.thigh_l.q}) do
    local a = typing.rotator(q)
    local function rad(v) return math.rad(v) end
    local cp, sp, cy, sy = math.cos(rad(a.Pitch)), math.sin(rad(a.Pitch)), math.cos(rad(a.Yaw)), math.sin(rad(a.Yaw))
    assert(near(M.turn(q, {1, 0, 0}), {cp * cy, cp * sy, sp}, 1e-3), "forward")
    local cr, sr = math.cos(rad(a.Roll)), math.sin(rad(a.Roll))
    assert(near(M.turn(q, {0, 1, 0}), {sr * sp * cy - cr * sy, sr * sp * sy + cr * cy, -sr * cp}, 1e-3), "right")
end

-- 4. Asked, he turns the head to who asked: to the side of that person, up from the screen, only as far
-- as a neck goes. The hands stay where they were and the arms are still long enough.
do
    local rest, head = {L = 0, R = 0, V = 0, up = 0}, source.Head.p
    local seat = {x = head[1], y = head[2], z = head[3]}
    local function look(q) return M.turn(M.times(q, M.back(source.Head.q)), set.ahead) end
    for _, place in ipairs({{-60, 90, 20}, {60, -90, 20}, {100, 0, 0}, {20, 95, 30}, {-150, 20, 0}}) do
        local eye = {x = seat.x + place[1], y = seat.y + place[2], z = seat.z + place[3]}
        local side, up = typing.toward(seat, eye, -8.5)
        assert(math.abs(side) <= typing.ASIDE.side and up <= typing.ASIDE.up and up >= -typing.ASIDE.down)
        local before
        for step = 0, 20 do
            local at, about, turned = where(rest, 1, {side = side, up = up, share = step / 20})
            local way = look(turned.Head)
            if before then assert(M.long(M.sub(way, before)) < 0.12, "the head jumps") end
            before = way
            for _, hand in ipairs({"r", "l"}) do
                assert(near(at["hand_" .. hand], typing.WRIST[hand], 0.05) and about.short["arm_" .. hand] < 0.01, "the hands lie on the laptop")
            end
        end
        local r = math.rad(-8.5 + side)
        local wanted = {math.cos(r) * math.cos(math.rad(up)), math.sin(r) * math.cos(math.rad(up)), math.sin(math.rad(up))}
        assert(near(before, wanted, 0.02), string.format("he looks elsewhere %.2f %.2f %.2f, %.2f %.2f %.2f", before[1], before[2], before[3], table.unpack(wanted)))
        assert(look(select(3, where(rest, 1)).Head)[3] < -0.35, "without it he looks at the screen")
    end
end
print("BisGhost Brno typing harness passed")
