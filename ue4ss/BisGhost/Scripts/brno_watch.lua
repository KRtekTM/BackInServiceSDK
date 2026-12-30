-- The people of the square stop when the fireworks begin and look up at them, and when it is
-- over they slowly walk on. Each has a little delay of his own. Where a walker stops follows
-- only from the clock and from the number of his way, so everybody in a room sees the same,
-- also who comes in the middle. Where one can stand is in brno_watch_places.lua.
local ue = require("ghost_unreal")
local motion = require("ghost_motion")
local assets = require("brno_asset")
local typing = require("brno_typing")
local show = require("brno_show")
local m = typing.math
local watch = {}

watch.NOTICE, watch.STAY = {1, 8}, {1, 10}       -- s, from the first and from the last shot
watch.APART_CM = 120                              -- between two who stand
watch.UP = {34, 46}                               -- degrees; more no neck can do, the rest is up to the eyes
local PASS_CM, PASS_S, TRIES = 75, 0.5, 12        -- who walks by does not walk through who stands
local TURN_DEG_S, UP_DEG_S, BACK_S = 70, 24, 3    -- both slowly; so long before he leaves he turns back
local NECK = 0.45                                 -- how much of it the neck does
local NEAR_CM, FAR_CM = 1000, 4000
local EVERY, MOST = 3, 4                          -- a breathing man near by, and how many heads in one frame
local EIGHT_S = 20 * 3600
local MESH_TURN = -90
local BONES = {"neck_01", "head"}
local names, clock, plans, frame

function watch.reset() clock, plans, frame = nil, nil, 0 end

-- Always the same for one number, spread evenly from ``range[1]`` to ``range[2]``.
local function drawn(range, number, key) return range[1] + (range[2] - range[1]) * (number * key % 1) end

-- When the first and the last shot are, in seconds of the day. ``shots`` is evening.shots.
function watch.begin(shots, sounds)
    local key = tostring(sounds.bells and sounds.bells.seconds) .. "/" .. tostring(sounds.fanfare and sounds.fanfare.seconds)
    if clock and clock.key == key then return end
    for at = EIGHT_S, EIGHT_S + 3600, 20 do
        local since, over = shots(at, sounds)
        if since then
            clock, plans = {key = key, first = at - since, last = at - over}, nil
            return
        end
    end
end

function watch.times(number)
    if not clock then return nil end
    return clock.first + drawn(watch.NOTICE, number, 0.618034), clock.last + drawn(watch.STAY, number, 0.754878)
end

local function toward(point) return math.deg(math.atan(show.PYRO.y - point.y, show.PYRO.x - point.x)) end
local function apart(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end

-- Where he is on his way at ``seconds``. What he missed he does not catch up.
local function at(walker, plan, seconds)
    local free = seconds * walker.pace + walker.offset
    if not plan or seconds < plan.arrive then return free end
    return seconds < plan.leave and plan.stop or free - (plan.leave - plan.arrive) * walker.pace
end

-- True when ``walker`` goes through ``other`` while that one stands and looks.
local function through(along, walker, plan, other)
    local function hits(from, to)
        for seconds = from, to, PASS_S do
            if apart(along(walker.route, at(walker, plan, seconds)), other.point) < PASS_CM then return true end
        end
    end
    return hits(other.arrive, math.min(plan.arrive, other.leave)) or hits(math.max(plan.leave, other.arrive), other.leave)
end

-- One after another finds the nearest free place ahead of him.
local function settle(walkers, along)
    local places = require("brno_watch_places")
    local list = {}
    for number, walker in ipairs(walkers) do
        local route = walker.route
        local count = #route.p // 3
        local long = route.long / count
        local good = {}
        for index = 1, #places[number], 2 do for i = places[number][index], places[number][index + 1] do good[i] = true end end
        local notice, leave = watch.times(number)
        local from = math.ceil((notice * walker.pace + walker.offset) / long)
        local chosen, spare, tries = nil, nil, 0
        for step = from, from + count - 1 do
            if good[step % count] then
                local plan = {stop = step * long, arrive = (step * long - walker.offset) / walker.pace, leave = leave}
                if plan.arrive > leave - 2 * BACK_S then break end
                plan.point = along(route, plan.stop)
                local free = true
                for _, other in pairs(list) do free = free and apart(plan.point, other.point) >= watch.APART_CM end
                if free then
                    spare, tries = spare or plan, tries + 1
                    for other, theirs in pairs(list) do
                        free = free and not through(along, walker, plan, theirs) and not through(along, walkers[other], theirs, plan)
                    end
                    if free then chosen = plan break end
                    if tries >= TRIES then break end
                end
            end
        end
        chosen = chosen or spare
        if chosen then
            local _, yaw = along(route, chosen.stop + 75)
            chosen.yaw, chosen.back = toward(chosen.point), yaw
        end
        list[number] = chosen
    end
    return list
end

-- Where on his way walker ``number`` is to be at ``seconds`` and, while he stands, where to he
-- turns. ``along`` is people.along.
function watch.where(walkers, number, seconds, along)
    local walker = walkers[number]
    if not clock or seconds < clock.first then return at(walker, nil, seconds) end
    -- Their paces are known only when all of them have been dressed.
    local paces = 0
    for index, one in ipairs(walkers) do paces = paces + one.pace * index end
    if not plans or plans.paces ~= paces then
        plans = settle(walkers, along)
        plans.paces = paces
    end
    local plan = plans[number]
    local place = at(walker, plan, seconds)
    if not plan or seconds < plan.arrive or seconds >= plan.leave then return place end
    return place, seconds < plan.leave - BACK_S and plan.yaw or plan.back
end

-- Where to he turns before he goes on.
function watch.back(number) return plans and plans[number] and plans[number].back end

local function ease(yaw, wanted, dt)
    local turn = motion.angle_delta(wanted, yaw)
    if math.abs(turn) < 0.3 then return wanted end
    return yaw + math.max(-TURN_DEG_S * dt, math.min(TURN_DEG_S * dt, turn * math.min(1, dt * 3)))
end

-- Turns a figure that stands; one that is turned already costs nothing.
function watch.turn(figure, yaw, wanted, dt)
    if yaw == wanted then return yaw end
    yaw = ease(yaw, wanted, dt)
    ue.move(figure, {point = figure.pose.point, rotation = {pitch = 0, yaw = yaw + MESH_TURN, roll = 0}})
    return yaw
end

-- The head ------------------------------------------------------------------

-- The animations of the game have no way to raise a head, so a second figure copies the first
-- and only its bones are turned. It is there only while he looks up.
local function twin(figure, now)
    local mesh = assets.get(figure.model[1], now)
    local double = mesh and ue.result(figure.actor, "AddComponentByClass", ue.object("/Script/Engine.PoseableMeshComponent"), false, ue.IDENTITY, false)
    if not ue.valid(double) then return end
    if not ue.call(double, "SetSkinnedAssetAndUpdate", mesh, true) then ue.call(double, "K2_DestroyComponent", double) return end
    ue.call(double, "SetCollisionEnabled", 0)
    ue.call(double, "CopyPoseFromSkeletalComponent", figure.component)
    ue.call(figure.component, "SetVisibility", false, false)
    figure.double = double
end

local function untwin(figure)
    if not figure.double then return end
    pcall(function() figure.component.VisibilityBasedAnimTickOption = 3 end)
    ue.call(figure.component, "SetVisibility", true, false)
    ue.call(figure.double, "K2_DestroyComponent", figure.double)
    figure.double, figure.breathes = nil, nil
end
watch.twin, watch.untwin = twin, untwin           -- also for brno_clap.lua

-- The turn of a bone raised by ``up`` degrees by somebody who faces ``yaw``.
function watch.raised(q, yaw, up)
    local r = math.rad(yaw)
    return m.times(m.around({-math.sin(r), math.cos(r), 0}, -up), q)
end

local function raise(figure, yaw, up)
    names = names or {neck_01 = FName("neck_01"), head = FName("head")}
    -- Who is never drawn is moved by the game only when told so.
    if not figure.breathes then
        figure.breathes = true
        pcall(function() figure.component.VisibilityBasedAnimTickOption = 0 end)
    end
    ue.call(figure.double, "CopyPoseFromSkeletalComponent", figure.component)
    for index, bone in ipairs(BONES) do
        local q = ue.result(figure.component, "GetSocketQuaternion", names[bone])
        if q then
            local turned = watch.raised({q.X, q.Y, q.Z, q.W}, yaw, up * (index == 1 and NECK or 1))
            ue.call(figure.double, "SetBoneRotationByName", names[bone], typing.rotator(turned), 0)
        end
    end
end

local function rest(figure)
    if not figure.breathes then return end
    figure.breathes = false
    pcall(function() figure.component.VisibilityBasedAnimTickOption = 3 end)
end

-- ``one`` = {figure, yaw, looks, number}. True when it cost something.
local function head(one, eye, now, dt)
    local figure = one.figure
    if figure.double and not ue.valid(figure.double) then figure.double = nil end
    local up, wanted = figure.up or 0, one.looks and drawn(watch.UP, one.number, 0.569840) or 0
    if up == 0 and wanted == 0 then
        if figure.double then untwin(figure) return true end
        return false
    end
    local p = figure.pose.point
    local far = (p.x - eye.x) ^ 2 + (p.y - eye.y) ^ 2
    figure.waited = (figure.waited or 0) + dt
    if up == wanted and (far > NEAR_CM ^ 2 or (frame + one.number) % EVERY > 0) then
        if far > NEAR_CM ^ 2 then rest(figure) end
        return false
    end
    if far > FAR_CM ^ 2 and up ~= wanted and (frame + one.number) % (4 * EVERY) > 0 then return false end
    if not figure.double then
        twin(figure, now)
        if not figure.double then return false end
    end
    -- Slower at both ends.
    local most = wanted == 0 and figure.top or wanted
    figure.top = most
    local slow = 0.25 + 0.75 * math.sin(math.pi * math.max(0, math.min(1, up / most)))
    local step = UP_DEG_S * slow * math.min(0.5, figure.waited)
    figure.waited = 0
    figure.up = up + math.max(-step, math.min(step, wanted - up))
    raise(figure, one.yaw, figure.up)
    return true
end

-- Once in a frame: ``walkers`` and ``standing`` of brno_people.lua, ``fixed`` are those who
-- wear something on their heads, they only stop and turn.
function watch.tick(walkers, standing, fixed, eye, seconds, now, dt)
    if not clock then return end
    frame = frame + 1
    local list = {}
    for number, walker in ipairs(walkers) do
        if walker.figure and not fixed[number] then
            list[#list + 1] = {figure = walker.figure, yaw = walker.yaw or 0, number = number, looks = walker.still and walker.looks}
        end
    end
    for index, one in ipairs(standing) do
        local figure = one.figure
        if figure and not figure.claps then
            local number = #walkers + index
            local notice, leave = watch.times(number)
            local looks = seconds >= notice and seconds < leave
            figure.yaw = watch.turn(figure, figure.yaw or one.yaw, looks and toward(one.point) or one.yaw, dt)
            list[#list + 1] = {figure = figure, yaw = figure.yaw, number = number, looks = looks}
        end
    end
    local done = 0
    for index = 1, #list do
        if done >= MOST then break end
        if head(list[(index + frame) % #list + 1], eye, now, dt) then done = done + 1 end
    end
end

function watch.state()
    return clock and string.format("watch %.0f to %.0f", clock.first, clock.last) or "watch nothing"
end
function watch.release() watch.reset() end

watch.reset()
return watch
