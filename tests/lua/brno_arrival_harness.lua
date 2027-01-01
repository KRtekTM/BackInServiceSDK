-- Players of one room come to Brno and back and never stand in each other, though nobody says
-- to the others where he is going to.
package.path = assert(arg[1]):match("^(.*[/\\])") .. "?.lua;" .. package.path
FName = function(name) return name end
local origin = {x = 950000, y = -950000, z = 10000}
local drawn = false
local function away() drawn = false end
package.preload.ghost_curtain = function() return {up = function() return drawn end, keep = function() end, open = function() drawn = true end, close = away,
    draw = function() end, covered = function() return drawn end, reset = away} end
local at, yaw, control = nil, 0, 0
local pawn = {}
local context = {Pawn = pawn}
-- Prague: the floor is at zero up to ``edge``, 110 cm deeper behind it, and there may be a wall across x.
local edge, wall
local function trace(from, to)
    if from.X == to.X and from.Y == to.Y then
        local floor = from.X < 100000 and (from.X > edge and -110 or 0) or -1e9
        return from.Z >= floor and to.Z <= floor
    end
    return wall ~= nil and (from.X - wall) * (to.X - wall) <= 0
end
package.preload.ghost_landing = function() return {solid = function() return true end, floor = function() return true end} end
package.preload.ghost_unreal = function() return {
    object = function(path) return path end, find_first = function() return nil end, valid = function(item) return item ~= nil end,
    get = function(item, name) return item and item[name] end, xyz = function(p) return {X = p.x, Y = p.y, Z = p.z} end,
    call = function(_, name, a, b)
        if name == "K2_TeleportTo" then at, yaw = {x = a.X, y = a.Y, z = a.Z}, b.Yaw elseif name == "SetControlRotation" then control = a.Yaw end
        return true
    end,
    result = function(_, name, ...)
        if name == "K2_GetActorLocation" then return {X = at.x, Y = at.y, Z = at.z} end
        if name == "GetControlRotation" then return {Pitch = 0, Yaw = 33, Roll = 0} end
        if name == "GetWorld" then return {} end
        if name == "LineTraceSingle" then local _, from, to = ... return trace(from, to) end
        return false
    end} end
local prilet = {point = {x = -1900.0, y = 600.0, z = 148.9}, yaw = -11.3}
package.preload.brno_place = function() return {origin = origin, data = function() return {prilet = prilet,
    ridic = {point = {x = 500, y = 0, z = 0}, yaw = 0}, nuse = {point = {x = 480, y = 0, z = 0}, yaw = 0}} end} end
local build
build = {steps = 0, prague = function() end, changing = function() return false end, start = function() build.frame, build.done = function() end, true end,
    clear = function() build.frame, build.done = nil, false end, reset = function() build.frame, build.done = nil, false end}
package.preload.brno_build = function() return build end
local nothing = setmetatable({}, {__index = function() return function() end end})
for _, name in ipairs({"brno_life", "brno_easy", "brno_asset", "brno_keep", "brno_chore"}) do package.preload[name] = function() return nothing end end
local settled = {count = function() return "" end, waits = function() return false end}
package.loaded.brno_life = setmetatable(settled, {__index = nothing})
local brno, square, arrival, spots = require("ghost_brno"), require("ghost_brno_square"), require("brno_arrival"), require("brno_arrival_places")
brno.use(square)

local now = 0
local function run(ms, payload) for _ = 1, ms // 20 do now = now + 20 brno.travel({}, context, pawn, now, payload) end end
local function flat(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end
local function world(index) local p = spots[index] return {x = origin.x + p.x, y = origin.y + p.y, z = origin.z + p.z + 5} end
local function name(n) return string.format("p%03d", n * 37 % 101) end       -- not in the order they came
local function peer(id, p) return {player_id = id, player_avatar = {mode = "onfoot", world_position = p}} end
-- What player ``me`` hears of the others, in an order of his own.
local function heard(me, count, where)
    local peers = {}
    for n = count, 1, -1 do if n ~= me then peers[#peers + 1] = peer(name(n), where and where[n] or {x = 100, y = 200, z = 95}) end end
    return {player_id = name(me), peers = peers}
end
local function there(payload)
    brno.reset()
    at = {x = 100, y = 200, z = 95}
    edge, wall = 1e9, nil
    assert(brno.eat(now, {folder = "x/", always = true}))
    run(6000, payload)
    assert(brno.here() and not brno.waiting(), "he is in Brno")
    return at
end
local function same(a, b) return flat(a, b) < 0.01 and math.abs(a.z - b.z) < 0.01 end
local before = {x = origin.x - 1900, y = origin.y + 600, z = origin.z + 153.9}

assert(#spots == 35)
-- Alone, without a room and with a room that is not known, everything is as it always was.
for _, payload in ipairs({false, {}, {player_id = "me"}, {player_id = "me", peers = {}}, {peers = {peer("a", before)}}}) do
    assert(same(there(payload or nil), before) and yaw == -11.3 and control == -11.3, "the place he always came to")
end
-- All at once, while each of them sees the others still in Prague.
for _, count in ipairs({2, 5, 35}) do
    local came, first = {}, 0
    for me = 1, count do
        came[me] = there(heard(me, count))
        assert(yaw == -11.3 and control == -11.3)
        if same(came[me], before) then first = first + 1 end
        for other = 1, me - 1 do assert(flat(came[me], came[other]) >= 100, count .. ": two in one place") end
    end
    assert(first == 1, "one of them comes to the first place")
end
-- One after another, each one stays where he came to.
for _, count in ipairs({2, 5, 35}) do
    local where = {}
    for n = 1, count do where[n] = {x = 100, y = 200, z = 95} end
    for me = 1, count do
        where[me] = there(heard(me, count, where))
        for other = 1, me - 1 do assert(flat(where[me], where[other]) >= 100) end
    end
end
-- Somebody with an older SDK stands on the first place, whatever his number is: also as motion.
for _, id in ipairs({"a", "z"}) do
    local payload = {player_id = "me", peers = {peer(id, before)}}
    assert(flat(there(payload), before) >= 100, "not into the one who stands there")
    payload.peers[1] = {player_id = id, motion = {0, 0, 0, 0, before.x + 40, before.y, before.z, 0, 0, 0}}
    assert(flat(there(payload), before) >= 100, "not into the one who has moved a little")
end
-- Two whose places are both taken do not meet on a third one.
do
    local taken = {[3] = world(1), [4] = world(2), [1] = {x = 0, y = 0, z = 0}, [2] = {x = 0, y = 0, z = 0}}
    local ids = {"a", "b", "c", "d"}
    local function of(me)
        local peers = {}
        for n = 1, 4 do if n ~= me then peers[#peers + 1] = peer(ids[n], taken[n]) end end
        return there({player_id = ids[me], peers = peers})
    end
    local a, b = of(1), of(2)
    assert(flat(a, b) >= 100 and flat(a, world(1)) >= 100 and flat(b, world(2)) >= 100 and flat(a, world(2)) >= 100 and flat(b, world(1)) >= 100)
end
-- All but one are taken, and then all of them.
do
    local places, peers = {}, {}
    for n = 1, 35 do places[n] = {point = world(n)} if n ~= 20 then peers[#peers + 1] = peer("x" .. n, world(n)) end end
    assert(arrival.pick(places, {player_id = "a", peers = peers}) == 20)
    peers[#peers + 1] = peer("x20", world(20))
    assert(arrival.pick(places, {player_id = "a", peers = peers}) == 1, "then where he always came")
end

-- Back in Prague he stands exactly where he left, unless somebody is there now.
local left = {x = 100, y = 200, z = 95}
local function back(id, others, border, across)
    local payload = {player_id = id, peers = {}}
    for other, p in pairs(others) do payload.peers[#payload.peers + 1] = peer(other, p) end
    there({player_id = id, peers = {}})
    edge, wall = border or 1e9, across
    assert(brno.back(now, true, "a trial"))
    run(6000, payload)
    assert(not brno.here() and not brno.waiting() and yaw == 33, "he is in Prague")
    return at
end
assert(same(back("me", {}), left) and same(back("me", {a = {x = 200, y = 200, z = 95}}), left))
assert(same(back("me", {a = {x = 100, y = 200, z = 995}}), left), "he is on another floor")
local moved = back("me", {a = left})
assert(math.abs(flat(moved, left) - arrival.ASIDE_CM) < 1 and moved.z == left.z, "beside him")
-- Two who left the same place and come back at once.
assert(flat(back("a", {b = left}), back("b", {a = left})) >= 95)
-- Never over the edge of the platform nor through a wall, and rather into him than nowhere.
assert(back("a", {b = left}, 150).x < 150 - 35)
assert(back("a", {b = left}, nil, 160).x < 160 - 35)
assert(same(back("a", {b = left}, -1000), left), "there is no safe place")
print("BisGhost Brno arrival harness passed")
