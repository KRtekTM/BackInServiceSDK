-- The player and the people of the square never stay in one another: he is led out slowly,
-- who stands gives way when there is a wall, the organ grinder walks around him or waits.
local scripts = assert(arg[1]):match("^(.*[/\\])")
package.path = scripts .. "?.lua;" .. package.path
StaticFindObject = function() return nil end
FName = function(name) return name end
local ue = require("ghost_unreal")
ue.valid = function(one) return one ~= nil end
ue.get = function(one, name) return one and one[name] end
local pushed, hidden = nil, {}
ue.call = function(one, name, a, b)
    if name == "AddMovementInput" then pushed = {x = a.X * b, y = a.Y * b} elseif name == "SetActorHiddenInGame" then hidden[one] = a or nil end
    return true
end
ue.move = function(figure, pose) figure.pose = pose end
local space = require("brno_space")
local pawn = {CharacterMovement = {MovementMode = 1, MaxWalkSpeed = 300}}
local dt = 0.02
local now = 0
-- ``wall`` is an x behind which he cannot get. Returns his way, the greatest step and the least distance at the end.
local function live(player, crowd, seconds, wall, busy)
    local most = 0
    for _ = 1, seconds / dt do
        now, pushed = now + dt * 1000, nil
        space.tick(pawn, {x = player.x, y = player.y, z = player.z + 65}, player, crowd, busy, now, dt)
        if pushed then
            local x, y = pushed.x * 300 * dt, pushed.y * 300 * dt
            most = math.max(most, math.sqrt(x * x + y * y))
            player.x, player.y = player.x + x, player.y + y
            if wall and player.x > wall then player.x = wall end
        end
    end
    return most
end
local function far(player, one)
    local p = one.figure and one.figure.pose.point or one
    return math.sqrt((player.x - p.x) ^ 2 + (player.y - p.y) ^ 2)
end
local function man(x, y, stands)
    return {actor = {}, x = x, y = y, z = 0, worn = {{}}, figure = stands and {pose = {point = {x = x, y = y, z = 0}, rotation = {pitch = 0, yaw = 30, roll = 0}}} or nil}
end

-- In the middle of somebody, with the eye in his head.
for _, stands in ipairs({true, false}) do
    space.reset()
    local one, player = man(100, 50, stands), {x = 103, y = 50, z = 90}
    live(player, {one}, dt)
    assert(hidden[one.actor] and hidden[one.worn[1]], "his head is not seen from inside")
    local most = live(player, {one}, 3)
    assert(far(player, one) > 50, "led out: " .. far(player, one))
    assert(most <= 3.01, "never faster than 1.5 m/s: " .. most)
    assert(next(hidden) == nil)
end
-- Exactly in the axis there is a way out too.
space.reset()
local one, player = man(0, 0, true), {x = 0, y = 0, z = 90}
live(player, {one}, 3)
assert(far(player, one) > 50)
-- Between somebody and a wall: he does not get through it and the other one makes room and comes back.
space.reset()
one, player = man(0, 0, true), {x = 15, y = 0, z = 90}
live(player, {one}, 3, 20)
assert(player.x <= 20 and far(player, one) > 50, "he gives way: " .. far(player, one))
player.x = -400
live(player, {one}, 4)
assert(far({x = 0, y = 0}, one) < 1, "and comes back")
-- Who holds the crank, sits or drives is left alone.
space.reset()
one, player = man(0, 0, true), {x = 20, y = 0, z = 90}
live(player, {one}, 1, nil, true)
pawn.CharacterMovement.MovementMode = 0
live(player, {one}, 1)
assert(player.x == 20 and far(player, one) == 20)
pawn.CharacterMovement.MovementMode = 1
-- Another floor is no matter.
player.z = 500
live(player, {one}, 1)
assert(player.x == 20)

-- The grinder on his real places.
local plan = dofile(scripts .. "../../../src/bis_telemetry/static/brno/flasinet.lua")
local function go(from, to, who)
    local place, least, seconds = {x = from.x, y = from.y}, math.huge, 0
    while seconds < 12 do
        local left = math.sqrt((to.x - place.x) ^ 2 + (to.y - place.y) ^ 2)
        if left <= 4 then break end
        local x, y = space.around(place, to, who, math.min(left, 85 * dt), 80, plan.middle, 75)
        if x then place.x, place.y = x, y end
        least, seconds = math.min(least, math.sqrt((who.x - place.x) ^ 2 + (who.y - place.y) ^ 2)), seconds + dt
    end
    return math.sqrt((to.x - place.x) ^ 2 + (to.y - place.y) ^ 2), least
end
local away = {x = plan.middle.x + 2000, y = plan.middle.y}
local left = go(plan.grinder, plan.aside, away)
assert(left <= 4, "nobody in the way")
assert(go(plan.aside, plan.grinder, away) <= 4)
-- The player where the turner stands: he is close already and must not get closer.
local start = math.sqrt((plan.turner.x - plan.grinder.x) ^ 2 + (plan.turner.y - plan.grinder.y) ^ 2)
local _, least = go(plan.grinder, plan.aside, plan.turner)
assert(least > start - 1, "through the player: " .. least)
-- In his place aside, in the middle of the way and at the crank: he goes around or waits.
for name, who in pairs({aside = plan.aside, middle = {x = (plan.grinder.x + plan.aside.x) / 2 + 3, y = (plan.grinder.y + plan.aside.y) / 2}}) do
    local first = math.sqrt((who.x - plan.grinder.x) ^ 2 + (who.y - plan.grinder.y) ^ 2)
    _, least = go(plan.grinder, plan.aside, who)
    assert(least >= math.min(80, first) - 0.5, name .. ": " .. least)
end
local ends
ends, least = go(plan.aside, plan.grinder, plan.grinder)
assert(ends > 70 and least >= 79, "he waits: " .. ends .. " " .. least)

-- A walker goes around whoever stands on his way, on a real route.
local people, routes = require("brno_people"), require("brno_routes")
people.model = people.model
people.figure = function(_, base, model, point, yaw)
    return {actor = {}, component = {}, model = model, pose = {point = {x = base.x + point.x, y = base.y + point.y, z = base.z + point.z}, rotation = {pitch = 0, yaw = yaw, roll = 0}}}
end
people.field, people.hurry, people.guitarist.figure = function() end, true, nil
local base, route = {x = 0, y = 0, z = 0}, routes.walks[1]
local function where(seconds)
    local list = {}
    people.tick({}, base, {x = 1e6, y = 1e6, z = 0}, seconds, false, nil, seconds * 1000, dt)
    people.crowd(list)
    return list[1]
end
local ahead
for step = 0, 5 do ahead = where(16 * 3600 + step * dt) end
-- Who is far or behind the player is moved less often, who is near always.
do
    local easy, ahead = require("brno_easy"), {x = 1, y = 0, z = 0}
    assert(people.rarely(500, 0, ahead) == 1 and people.rarely(-500, 0, ahead) == 1 and people.rarely(3000, 0, ahead) == 1)
    assert(people.rarely(-3000, 0, ahead) == 6 and people.rarely(100, 3000, ahead) == 6 and people.rarely(3000, 3000, ahead) == 1)
    assert(people.rarely(7000, 0, ahead) == 2 and people.rarely(10000, 0, ahead) == 3)
    assert(people.rarely(-3000, 0, nil) == 1 and people.rarely(-3000, 0, {x = 0.1, y = 0, z = -0.99}) == 1, "who looks down turns quickly")
    easy.save.walkers = false
    assert(people.rarely(-3000, 0, ahead) == 1 and people.rarely(-7000, 0, ahead) == 2 and people.rarely(10000, 0, ahead) == 2)
    easy.save.walkers = true
end
local stand = people.along(route, (16 * 3600 + 5 * dt) * people.all()[1].pace + people.all()[1].offset + 600)
least = math.huge
for step = 6, 700 do
    local seconds, list = 16 * 3600 + step * dt, {}
    people.tick({}, base, {x = stand.x, y = stand.y, z = stand.z + 155}, seconds, false, nil, seconds * 1000, dt)
    people.crowd(list)
    least = math.min(least, math.sqrt((list[1].x - stand.x) ^ 2 + (list[1].y - stand.y) ^ 2))
end
assert(least > space.CLOSE_CM and least < 250, "the walker passed at " .. least)
print("BisGhost Brno space harness passed")
