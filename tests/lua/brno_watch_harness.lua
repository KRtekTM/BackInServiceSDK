-- At the fireworks the walkers stop one after another at places where one can stand, look up,
-- and after the end walk on; everything only by the clock.
local scripts = assert(arg[1]):match("^(.*[/\\])")
package.path = scripts .. "?.lua;" .. package.path
FName = function(name) return name end
StaticFindObject = function() return nil end
local ue = require("ghost_unreal")
local calls, raised = {}, {}
ue.valid = function(one) return one ~= nil and not one.gone end
ue.object = function(path) return path end
ue.get = function(one, name) return one and one[name] end
ue.move = function(figure, pose) figure.pose, calls.move = pose, (calls.move or 0) + 1 end
ue.call = function(one, name, a, b)
    calls[name] = (calls[name] or 0) + 1
    if name == "SetVisibility" then one.seen = a elseif name == "K2_DestroyComponent" then one.gone = true
    elseif name == "SetBoneRotationByName" then raised[one] = raised[one] or {} raised[one][a] = b end
    return true
end
ue.result = function(_, name)
    if name == "AddComponentByClass" then return {} end
    if name == "GetSocketQuaternion" then return {X = 0, Y = 0, Z = 0, W = 1} end
end
require("brno_asset").get = function(path) return path end
local people, evening, watch, show, routes = require("brno_people"), require("brno_evening"), require("brno_watch"), require("brno_show"), require("brno_routes")
local police = require("brno_police")
people.figure = function(_, base, model, point, yaw)
    return {actor = {}, component = {}, model = model, pose = {point = {x = base.x + point.x, y = base.y + point.y, z = base.z + point.z}, rotation = {pitch = 0, yaw = yaw - 90, roll = 0}}}
end
people.field = function(figure, name, value) figure[name] = value end
people.guitarist.figure, people.hurry = nil, true
for _, one in ipairs(police.WALKERS) do people.fixed[one.walk] = police.shapes[one.who] end
local base, sounds = {x = 100000, y = -50000, z = 300}, {bells = {seconds = 20}, fanfare = {seconds = 10}}
local far_eye = {x = 1e6, y = 1e6, z = 0}
local now = 0
watch.begin(evening.shots, sounds)
local first, last = watch.times(1)
do
    local since, over = evening.shots(first, sounds)
    assert(since >= 1 and since <= 8, "he notices them after the first shot")
    since, over = evening.shots(last, sounds)
    assert(over >= 1 and over <= 10, "and leaves after the last one")
end
local function live(from, to, dt, eye)
    for seconds = from, to, dt do
        now = now + dt * 1000
        people.tick({}, base, eye or far_eye, seconds, true, nil, now, dt)
    end
end
local function gap(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end
local function places()
    local list = {}
    for index, one in ipairs((people.all())) do local p = one.figure.pose.point list[index] = {x = p.x - base.x, y = p.y - base.y, z = p.z - base.z} end
    return list
end

-- They walk, then they stop within a while and stand on.
local start = first - 30
live(start, start + 10, 0.1)
local walkers = people.all()
assert(#walkers == 16)
for _, one in ipairs(walkers) do assert(one.figure and one.figure.Speed > 0 and not one.still) end
local began = {}
for seconds = start + 10, first + 75, 0.1 do
    live(seconds, seconds, 0.1)
    for index, one in ipairs(walkers) do if one.still and not began[index] then began[index] = seconds end end
end
local early, late = math.huge, 0
for index, one in ipairs(walkers) do
    assert(began[index], "walker " .. index .. " did not stop")
    assert(began[index] >= watch.times(index) - 0.5, "nobody stops too soon")
    assert(one.figure.Speed == 0)
    early, late = math.min(early, began[index]), math.max(late, began[index])
end
assert(late - early > 5, "not all at once")
local stood = places()
for a = 1, #stood do
    for b = a + 1, #stood do assert(gap(stood[a], stood[b]) >= 90, a .. " and " .. b .. " are in one another: " .. gap(stood[a], stood[b])) end
    for _, kind in ipairs({"listeners", "shoppers"}) do
        for at = 1, #routes[kind], 4 do assert(gap(stood[a], {x = routes[kind][at], y = routes[kind][at + 1]}) >= 100) end
    end
    local yaw = math.deg(math.atan(show.PYRO.y - stood[a].y, show.PYRO.x - stood[a].x))
    assert(math.abs((walkers[a].yaw - yaw + 180) % 360 - 180) < 1, "he faces the fireworks")
end
-- The two who go to the stage meanwhile do not stop and do not walk through who stands.
do
    local act = require("brno_act")
    for _, man in ipairs(act.MEN) do
        local way, least = require("brno_act_plan").ways[man.way], math.huge
        for at = 0, way.long, 10 do
            local p = act.place(way, at)
            for _, one in ipairs(stood) do least = math.min(least, gap(p, one)) end
        end
        if os.getenv("SHOW") then print(man.way, least) end
        assert(least > 60, man.way .. " walks through who stands, " .. least)
    end
end
-- No wall, pole or bench within 80 cm of them, by the collisions of the square.
for _, part in ipairs(dofile(scripts .. "../../../src/bis_telemetry/static/brno/kolize.lua")) do
    if part.jm ~= "zem" then
        for at = 1, #part.p, 3 do
            for index, one in ipairs(stood) do
                local up = part.p[at + 2] - one.z
                assert(not (up > 18 and up < 185) or gap(one, {x = part.p[at], y = part.p[at + 1]}) > 80, "walker " .. index .. " stands in " .. part.jm)
            end
        end
    end
end
-- Who stands costs nothing: nobody is moved and no head is touched.
live(first + 80, first + 82, 0.05)
calls = {}
live(first + 82, first + 90, 0.05)
assert(not calls.move and not calls.CopyPoseFromSkeletalComponent, "standing is cheap")
-- The heads are up, only policemen with caps keep theirs.
for index, one in ipairs(walkers) do
    local figure = one.figure
    if people.fixed[index] then assert(not figure.double and figure.component.seen ~= false)
    else
        assert(figure.double and figure.component.seen == false, "walker " .. index .. " looks up")
        assert(figure.up >= watch.UP[1] and figure.up <= watch.UP[2])
        assert(raised[figure.double].head and raised[figure.double].neck_01)
    end
end
local q = watch.raised({0, 0, 0, 1}, 90, 40)
local ahead = require("brno_typing").math.turn(q, {0, 1, 0})
assert(math.abs(ahead[3] - math.sin(math.rad(40))) < 1e-6 and ahead[2] > 0, "up and not down")
-- Near the player they breathe, but never more than a few heads in one frame.
do
    local p, most = walkers[1].figure.pose.point, 0
    for step = 1, 30 do
        calls = {}
        live(first + 90 + step * 0.02, first + 90 + step * 0.02, 0.02, {x = p.x + 300, y = p.y, z = p.z + 160})
        most = math.max(most, calls.CopyPoseFromSkeletalComponent or 0)
    end
    assert(most >= 1 and most <= 4, "heads in one frame: " .. most)
end

-- (Far from the player and with ten frames a second a walker is some cm ahead of the clock.)
-- Whoever comes in the middle, and whoever's clock jumps there and back, sees them at the same places.
local function same(what)
    for index, p in ipairs(places()) do assert(gap(p, stood[index]) < 45, what .. ": walker " .. index .. " is " .. gap(p, stood[index]) .. " away") end
end
live(first - 7200, first - 7198, 0.1)
live(first + 120, first + 125, 0.1)
same("a jump there and back")
people.release() watch.release()
watch.begin(evening.shots, sounds)
live(first + 120, first + 125, 0.1)
walkers = people.all()
same("arrival in the middle")

-- (Whoever is far away is moved in every sixth frame, here in every 0.6 s.)
-- After the end they turn and go on, each in his own time, and never jump.
local left, before = {}, places()
for seconds = last - 5, last + 30, 0.1 do
    live(seconds, seconds, 0.1)
    local here = places()
    for index, one in ipairs(walkers) do
        assert(gap(here[index], before[index]) < 105, "walker " .. index .. " jumped " .. gap(here[index], before[index]))
        if not one.still and not left[index] then left[index] = seconds end
    end
    before = here
end
early, late = math.huge, 0
for index, one in ipairs(walkers) do
    assert(left[index] and one.figure.Speed > 0 and not one.figure.double and one.figure.component.seen ~= false, "walker " .. index .. " walks on with his own head")
    early, late = math.min(early, left[index]), math.max(late, left[index])
end
assert(late - early > 4, "they leave one after another")
local after = places()
people.release() watch.release()
watch.begin(evening.shots, sounds)
live(last + 30, last + 31, 0.1)
for index, p in ipairs(places()) do assert(gap(p, after[index]) < 250, "who comes later sees them there too: " .. index .. " " .. gap(p, after[index])) end
-- By day and without the evening they walk as ever.
watch.release()
live(first + 120, first + 121, 0.1)
for _, one in ipairs((people.all())) do assert(not one.still) end
print("BisGhost Brno watch harness passed")
