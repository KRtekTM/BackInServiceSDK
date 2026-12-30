-- Pigeons and fireworks: those of the game in the depot, and our own on the square.
package.path = assert(arg[1]):match("^(.*[/\\])") .. "?.lua;" .. package.path
math.randomseed(7)
StaticFindObject = function() return nil end
FName = function(name) return name end
local ue, assets = require("ghost_unreal"), require("brno_asset")
local made, serial, broken, loaded, flapped = {}, 0, false, true, 0
local function thing(kind) serial = serial + 1 return {kind = kind, id = serial} end
ue.valid = function(one) return type(one) == "table" and not one.gone end
ue.key = function(one) return one.id end
ue.name = function(one) return one and one.name end
ue.object = function(path) return {path = path} end
ue.destroy = function(one) if one then assert(not one.game, "the game's own bird stays") one.gone = true end end
ue.get = function(one, name)
    if one == nil then return nil end
    if one[name] == nil and not one.game then one[name] = thing(name) end
    return one[name]
end
ue.spawn = function(_, class, pose) local one = thing(class) one.pose = pose made[#made + 1] = one return one end
ue.move = function(slot, pose) slot.pose, slot.actor.pose = pose, pose end
ue.result = function(one, name)
    if name == "K2_GetComponentLocation" then return {X = one.at.x, Y = one.at.y, Z = one.at.z} end
    if name == "K2_GetComponentRotation" then return {Pitch = 0, Yaw = 30, Roll = 0} end
    if name == "K2_GetComponentScale" then return {X = 1.2, Y = 1.2, Z = 1.2} end
    if name == "GetCollisionEnabled" then return one.touch end
    if name == "AddComponentByClass" then return thing("sound") end
end
ue.call = function(one, name, a)
    if broken then error("broken") end
    if name == "SetActorHiddenInGame" then one.hidden = a end
    if name == "SetCollisionEnabled" then one.touch = a end
    if name == "PlayAnimation" then one.move = a.path end
    if name == "Play" then flapped = flapped + 1 end
    return true
end
assets.get = function(path) return loaded and {path = path} or nil end

local LAUNCH, LEVEL = {x = -312110, y = 881500, z = 9535}, "Metromap_03_23"
local walking, sitting = {}, {}
local function bird(list, x, y, z)
    local mesh = thing("mesh")
    mesh.game, mesh.at, mesh.SkeletalMeshAsset = true, {x = LAUNCH.x + x, y = LAUNCH.y + y, z = z}, {name = "SK_Pigeon"}
    local one = thing("pigeon")
    one.game, one.scared, one.Mesh, one.SkeletalMeshComponent, one.Sphere = true, false, mesh, mesh, list == walking and {game = true, touch = 1} or nil
    list[#list + 1] = one
    return one
end
local function people() local one = bird(sitting, 0, 0, 9536) one.Mesh.SkeletalMeshAsset = {name = "SK_Man"} return one end
local passenger
local function nature()
    walking, sitting = {}, {}
    for n = 1, 10 do bird(walking, 800 * n, 500, 9536) end
    for n = 1, 4 do bird(sitting, 900 * n, -3000, 10250) end
    bird(walking, 90000, 0, 9536).far = true
    passenger = people()
end
ue.find_all = function(class) return class == "BP_Pigeon_C" and walking or class == "SkeletalMeshActor" and sitting or {} end
local birds = require("ghost_birds")
local now, viewer = 0, {x = LAUNCH.x, y = LAUNCH.y - 500, z = 9700}
local function count()
    local seen, flying = 0, 0
    for _, list in ipairs({walking, sitting}) do for _, one in ipairs(list) do
        if one ~= passenger and not one.far and not one.hidden and not one.gone then seen = seen + 1 end
    end end
    for _, one in ipairs(made) do if not one.gone then flying = flying + 1 end end
    return seen, flying
end
local LAST = 20
-- ``t`` is seconds from the first shot; the SDK tells about the show for 77 of them.
local function run(from, to, each)
    for step = math.floor(from * 50), math.floor(to * 50) - 1 do
        local t = step / 50
        now = now + 20
        local told = t < 77
        birds.tick({}, LEVEL, viewer, LAUNCH, told and t or nil, told and t - LAST or nil, now)
        if each then each(t, count()) end
    end
end

-- Without a show nothing is touched.
nature()
for _ = 1, 100 do now = now + 20 birds.tick({}, LEVEL, viewer, LAUNCH, nil, nil, now) end
assert(#made == 0 and count() == 14)
run(-3, 0, function(_, seen, flying) assert(seen == 14 and flying == 0, "not before the first shot") end)
local first_off, last_off
run(0, birds.WAIT_S + 0.7, function(t, seen)
    if seen < 14 then first_off = first_off or t end
    if seen > 0 then last_off = t end
end)
assert(first_off < 0.7 and last_off > 0.6, "one after another")
local seen, flying = count()
assert(seen == 0 and flying == 14 and flapped >= 1 and flapped <= 5)
for _, one in ipairs(walking) do assert(one.far or one.Sphere.touch == 0, "nobody makes it fly unseen") end
assert(not passenger.hidden and not walking[11].hidden, "only the birds around the depot")
run(birds.WAIT_S + 0.7, 6)
for _, one in ipairs(made) do
    assert(one.pose.point.z > 9536 + 2000, "up")
    assert(math.sqrt((one.pose.point.x - LAUNCH.x) ^ 2 + (one.pose.point.y - LAUNCH.y) ^ 2) > 2000 and one.SkeletalMeshComponent.move:find("Fly_loop"), "and away")
end
run(6, 12)
run(12, LAST + birds.BACK_S, function(_, a, b) assert(a == 0 and b == 0, "nobody on the ground and nothing that costs") end)
local together, before = 0, 0
run(LAST + birds.BACK_S, LAST + birds.LAST_BACK_S + 12, function(_, a, b)
    together = math.max(together, b)
    assert(a >= before and a - before <= 2) before = a
end)
seen, flying = count()
assert(seen == 14 and flying == 0 and together >= 1 and together <= 6, "back by one or two " .. seen .. " " .. flying .. " " .. together)
for _, one in ipairs(walking) do assert(one.Sphere.touch == 1, "as it was") end
run(150, 151)
assert(birds.state() == "birds as in the game")

-- Who comes in the middle, or just after it, sees no bird until they come back.
for _, moment in ipairs({10, LAST + 5}) do
    birds.reset() made = {} nature()
    run(moment, moment + 0.2)
    run(moment + 0.2, LAST + birds.BACK_S - 1, function(_, a, b) assert(a == 0 and b == 0) end)
    run(LAST + birds.BACK_S - 1, LAST + birds.LAST_BACK_S + 12)
    seen, flying = count()
    assert(seen == 14 and flying == 0)
end
-- A new show while they are coming back turns them round.
birds.reset() made = {} nature()
run(-1, LAST + 60)
seen, flying = count()
assert(seen > 0 and seen < 14)
run(-1, 13)
seen, flying = count()
assert(seen == 0 and flying == 0)
-- The connection ends in the middle: they come back all the same.
for _ = 1, 50 * 105 do now = now + 20 birds.tick({}, LEVEL, viewer, LAUNCH, nil, nil, now) end
assert(count() == 14 and birds.state() == "birds as in the game")
-- One that the map takes away is forgotten; the mod switched off shows the others at once.
run(-1, 3)
walking[1].gone = true
run(3, 3.2)
birds.release()
seen, flying = count()
assert(seen == 13 and flying == 0)
-- Another map in the middle: nothing of the old one is touched.
nature() made = {}
run(-1, 3)
for _, list in ipairs({walking, sitting, made}) do for _, one in ipairs(list) do one.gone = true end end
local call = ue.call
ue.call = function(one) assert(not one.gone, "something of the old map") return true end
birds.reset()
walking, sitting = {}, {}
run(3, 10)
ue.call = call
-- Without the model they only hide, and come back.
birds.reset() made = {} nature() loaded = false
run(-1, 6)
seen, flying = count()
assert(seen == 0 and flying == 0)
run(6, LAST + birds.LAST_BACK_S + 12)
assert(count() == 14)
loaded = true
-- An error leaves the birds of the game as they were and says so once.
birds.reset() made = {} nature()
run(-1, 5)
local told, said = print, 0
print = function() said = said + 1 end
local real_move = ue.move
ue.move = function() error("no") end
run(5, 6)
ue.move, print = real_move, told
seen, flying = count()
assert(seen == 14 and flying == 0 and said == 1)

-- The square --------------------------------------------------------------------
made, flapped = {}, 0
local here, evening, show = require("brno_birds"), require("brno_evening"), require("brno_show")
local base = {x = 950000, y = -950000, z = 10000}
local sounds = {bells = {seconds = 40}, fanfare = {seconds = 20}}
local begins = 20 * 3600 + evening.plan(sounds).show
local since, over = evening.shots(begins + 5.3, sounds)
assert(since > 0 and since < 0.2 and over < -180)
assert(evening.shots(begins - 1, sounds) == nil and evening.shots(12 * 3600, sounds) == nil)
local eye = {x = base.x - 1900, y = base.y + 2500, z = base.z + 200}
local function square(from, to, each)
    for step = 0, math.floor((to - from) * 25) - 1 do
        now = now + 40
        local seconds = from + step / 25
        local a, b = evening.shots(seconds, sounds)
        here.tick({}, base, eye, seconds, a, b, now)
        if each then
            local low, high = 0, 0
            for _, one in ipairs(made) do if not one.gone then
                if one.pose.point.z < base.z + 100 then low = low + 1 else high = high + 1 end
            end end
            each(seconds, low, high)
        end
    end
end
square(begins - 60, begins - 58)
square(begins - 58, begins + 5.2, function(_, low, high) assert(low == 10 and high == 0, "the bells and the fanfare do not matter") end)
local moves = {}
for _, one in ipairs(made) do
    local p = one.pose.point
    local at = math.min(math.sqrt((p.x - base.x + 1430) ^ 2 + (p.y - base.y - 1210) ^ 2), math.sqrt((p.x - base.x + 610) ^ 2 + (p.y - base.y - 10) ^ 2))
    assert(at < here.WIDE_CM + 1, "in its place")
    moves[one.SkeletalMeshComponent.move:match("[^_]+$")] = true
end
assert(moves.Bite or moves.Look or moves.Walk)
square(begins + 5.2, begins + 16)
local ends = begins + 5.3 + since - over
square(begins + 16, ends + birds.BACK_S - 1, function(_, low, high) assert(low == 0 and high == 0) end)
square(ends + birds.BACK_S - 1, ends + birds.LAST_BACK_S + 12)
square(ends + birds.LAST_BACK_S + 12, ends + birds.LAST_BACK_S + 13, function(_, low, high) assert(low == 10 and high == 0, "all are back") end)
-- Somebody walks among them.
eye = {x = base.x - 1430, y = base.y + 1210, z = base.z + 230}
square(12 * 3600, 12 * 3600 + 12)
local left = 0
for _, one in ipairs(made) do if not one.gone then left = left + 1 end end
assert(left == 4, "the others stay " .. left)
square(12 * 3600 + 12, 12 * 3600 + 130)
left = 0
for _, one in ipairs(made) do if not one.gone then left = left + 1 end end
assert(left == 4, "not while he stands there")
eye = {x = base.x - 1900, y = base.y + 2500, z = base.z + 200}
square(12 * 3600 + 130, 12 * 3600 + 150, nil)
square(12 * 3600 + 150, 12 * 3600 + 151, function(_, low) assert(low == 10) end)
-- They fly away for the night, and who comes at night sees none.
square(23 * 3600, 23 * 3600 + 12)
square(23 * 3600 + 12, 23 * 3600 + 13, function(_, low, high) assert(low == 0 and high == 0) end)
here.release()
made = {}
square(2 * 3600, 2 * 3600 + 5, function() assert(#made == 0) end)
square(6 * 3600, 6 * 3600 + 60)
square(6 * 3600 + 60, 6 * 3600 + 61, function(_, low) assert(low == 10) end)
here.release()
for _, one in ipairs(made) do assert(one.gone) end
print("BisGhost birds harness passed")
