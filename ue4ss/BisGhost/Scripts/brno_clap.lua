-- After the songs those who stand below the stage clap. Who claps when and how fast follows only
-- from his number and from the seconds since the first tone, and the clapping at the end of
-- lidovky.ogg was made from the same numbers (potlesk.py), so it is seen and heard together.
local ue = require("ghost_unreal")
local watch = require("brno_watch")
local bend = require("brno_bend")
local typing = require("brno_typing")
local plan = require("brno_act_plan")
local sing = require("brno_sing")        -- also plan.S
local m = typing.math
local clap = {}

clap.PEOPLE = 11                         -- the listeners of brno_routes.lua, the first of those who stand
clap.FROM, clap.TO, clap.PACE = {0.7, 1.7}, {6.4, 8.4}, {3.3, 4.4}     -- s after the last tone; claps in a second
clap.QUIET = {0.9, sing.APPLAUSE_S}                  -- meanwhile the guitarist does not play
clap.UP_S, clap.DOWN_S = 0.55, 0.7
clap.OPEN, clap.PALM = 9, 2.5            -- cm from the middle to each palm: how far they open, and half a pair of hands
local AHEAD, BELOW, HAND_CM = 31, 13, 8  -- of the shoulders; from the wrist to the palm
local FAR_CM = 6000
local BONES = {"upperarm_l", "lowerarm_l", "hand_l", "upperarm_r", "lowerarm_r", "hand_r"}
local names, clapping

function clap.reset() clapping = {} end

local function smooth(k) k = math.max(0, math.min(1, k)) return k * k * (3 - 2 * k) end
local function drawn(range, number, key) return range[1] + (range[2] - range[1]) * (number * key % 1) end

-- From when to when somebody claps, since the last tone, and how many times in a second.
function clap.times(number) return drawn(clap.FROM, number, 0.618034), drawn(clap.TO, number, 0.754878), drawn(clap.PACE, number, 0.569840) end

-- How far his hands are up, and how far each palm is from the middle; ``after`` the last tone.
function clap.hands(number, after)
    local from, to, pace = clap.times(number)
    local share = math.min(smooth((after - from + clap.UP_S) / clap.UP_S), smooth((to + clap.DOWN_S - after) / clap.DOWN_S))
    return share, clap.PALM + clap.OPEN * math.abs(math.sin(math.pi * pace * (after - from)))
end

function clap.on(name, since)
    local after = name == "S" and since - plan.S.ends
    return after and after > clap.QUIET[1] and after < clap.QUIET[2] or false
end

-- The turns of both arms, and where the palms are. nil when these are not the bones of a person.
function clap.pose(source, yaw, share, gap)
    local r = math.rad(yaw)
    local ahead, right = {math.cos(r), math.sin(r), 0}, {-math.sin(r), math.cos(r), 0}
    local middle = m.mix(source.upperarm_l.p, source.upperarm_r.p, 0.5)
    middle = m.add(m.add(middle, ahead, AHEAD), {0, 0, -1}, BELOW)
    local list, palms = {}, {}
    for side, out in pairs({l = -1, r = 1}) do
        local shoulder, lower, hand = source["upperarm_" .. side].p, source["lowerarm_" .. side].p, source["hand_" .. side].p
        local one, two = m.long(m.sub(lower, shoulder)), m.long(m.sub(hand, lower))
        if one < 12 or one > 50 or two < 12 or two > 50 then return nil end
        local pole = m.add(m.add({0, 0, -0.9}, right, 0.5 * out), ahead, -0.25)
        local palm = m.add(middle, right, gap * out)
        local from, wrist = m.add(shoulder, {0, 0, -1}, one), nil
        for _ = 1, 8 do
            local way = m.sub(palm, from)
            wrist = m.add(palm, way, -HAND_CM / math.max(1, m.long(way)))
            from = m.arm(shoulder, one, two, wrist, pole)
        end
        local goal = m.add(m.mix(hand, wrist, share), ahead, 10 * math.sin(math.pi * share))
        local elbow, tip = bend.limb(list, source, {"upperarm_" .. side, "lowerarm_" .. side, "hand_" .. side}, shoulder, goal, pole)
        local way = m.sub(tip, elbow)
        palms[side] = m.add(tip, way, HAND_CM / math.max(1, m.long(way)))
    end
    return list, palms
end

local function bones(figure)
    names = names or {}
    local source = {}
    for _, bone in ipairs(BONES) do
        names[bone] = names[bone] or FName(bone)
        local p, q = ue.result(figure.component, "GetSocketLocation", names[bone]), ue.result(figure.component, "GetSocketQuaternion", names[bone])
        if not p or not q then return nil end
        source[bone] = {p = {p.X, p.Y, p.Z}, q = {q.X, q.Y, q.Z, q.W}}
    end
    return source
end

local function stop(figure)
    clapping[figure], figure.claps = nil, nil
    if ue.valid(figure.actor) then watch.untwin(figure) end
end

-- ``standing`` are those of brno_people.lua; ``name`` and ``since`` as in act.tick.
function clap.tick(standing, eye, name, since, now)
    local after = name == "S" and since - plan.S.ends
    local made = false
    for number = 1, math.min(clap.PEOPLE, #standing) do
        local one = standing[number]
        local figure = one.figure
        if figure and ue.valid(figure.actor) then
            local share, gap = 0, 0
            local p = figure.pose.point
            if after and (p.x - eye.x) ^ 2 + (p.y - eye.y) ^ 2 < FAR_CM ^ 2 then share, gap = clap.hands(number, after) end
            if share <= 0 then
                if figure.claps then stop(figure) end
            else
                -- The second figure of who looks up is not taken from him; one new in a frame.
                if not figure.claps and not figure.double and not made then
                    made = true
                    watch.twin(figure, now)
                    if figure.double then
                        figure.claps, clapping[figure] = true, true
                        pcall(function() figure.component.VisibilityBasedAnimTickOption = 0 end)
                    end
                end
                if figure.claps and ue.valid(figure.double) then
                    ue.call(figure.double, "CopyPoseFromSkeletalComponent", figure.component)
                    local source = bones(figure)
                    local list = source and clap.pose(source, figure.yaw or one.yaw, share, gap)
                    for _, turn in ipairs(list or {}) do ue.call(figure.double, "SetBoneRotationByName", names[turn[1]], typing.rotator(turn[2]), 0) end
                end
            end
        end
    end
end

function clap.state()
    local count = 0
    for _ in pairs(clapping) do count = count + 1 end
    return "clapping " .. count
end

function clap.release()
    for figure in pairs(clapping) do pcall(stop, figure) end
    clap.reset()
end

clap.reset()
return clap
