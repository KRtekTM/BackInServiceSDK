-- Who stands below the stage claps after the songs: palm to palm in front of the chest, each in
-- his own time, and then everybody has his own arms back.
local scripts = assert(arg[1]):match("^(.*[/\\])")
package.path = scripts .. "?.lua;" .. package.path
FName = function(name) return name end
StaticFindObject = function() return nil end
local ue = require("ghost_unreal")
local calls = {}
ue.valid = function(one) return one ~= nil and not one.gone end
ue.object = function(path) return path end
ue.call = function(one, name, a)
    calls[name] = (calls[name] or 0) + 1
    if name == "SetVisibility" then one.seen = a elseif name == "K2_DestroyComponent" then one.gone = true end
    return true
end
local body
ue.result = function(one, name, bone)
    if name == "AddComponentByClass" then return {} end
    local at = body(one)[bone]
    if name == "GetSocketLocation" then return {X = at[1], Y = at[2], Z = at[3]} end
    if name == "GetSocketQuaternion" then return {X = 0, Y = 0, Z = 0, W = 1} end
end
require("brno_asset").get = function(path) return path end
local clap, plan, evening, routes = require("brno_clap"), require("brno_act_plan"), require("brno_evening"), require("brno_routes")
local m = require("brno_typing").math
assert(clap.PEOPLE == #routes.listeners // 4, "all who stand below the stage")

-- Somebody whose arms hang down, by the way he faces.
local function person(yaw)
    local r = math.rad(yaw)
    local function at(ahead, right, up) return {ahead * math.cos(r) - right * math.sin(r), ahead * math.sin(r) + right * math.cos(r), up} end
    return {upperarm_l = at(0, -17, 140), lowerarm_l = at(-3, -21, 113), hand_l = at(3, -23, 88),
        upperarm_r = at(0, 17, 140), lowerarm_r = at(-3, 21, 113), hand_r = at(3, 23, 88)}, at
end
for _, yaw in ipairs({0, -108, 75, 180}) do
    local places, at = person(yaw)
    local source = {}
    for bone, p in pairs(places) do source[bone] = {p = p, q = {0, 0, 0, 1}} end
    for number = 1, clap.PEOPLE do
        local from, to, pace = clap.times(number)
        assert(from > 0.5 and to < 8.6 and to - from > 4)
        local least, most = math.huge, 0
        for step = 0, 200 do
            local share, gap = clap.hands(number, from + step / 200 * 2 / pace)
            assert(share == 1)
            local _, palms = clap.pose(source, yaw, share, gap)
            local apart = m.long(m.sub(palms.l, palms.r))
            least, most = math.min(least, apart), math.max(most, apart)
            local middle = m.mix(palms.l, palms.r, 0.5)
            assert(m.long(m.sub(middle, at(31, 0, 127))) < 1.5, "in front of the chest")
        end
        assert(least > 4 and least < 6 and most > 20 and most < 25, "palms " .. least .. " to " .. most)
        -- The hands go up and down without a jump and never into the body.
        local before
        for after = from - 1, from, 1 / 60 do
            local share, gap = clap.hands(number, after)
            local _, palms = clap.pose(source, yaw, share, gap)
            if before then assert(m.long(m.sub(palms.r, before)) < 7, "a jump of " .. m.long(m.sub(palms.r, before))) end
            before = palms.r
        end
    end
end
local source = {}
for bone in pairs((person(0))) do source[bone] = {p = {0, 0, 0}, q = {0, 0, 0, 1}} end
assert(clap.pose(source, 0, 1, 3) == nil, "no such bones, no clapping")

-- Through the evening: nobody before, all during it, one new figure in a frame, nobody after it.
local standing, owner = {}, {}
for number = 1, clap.PEOPLE + 5 do
    local figure = {actor = {}, component = {}, model = {"mesh"}, pose = {point = {x = number * 100, y = 0, z = 0}}, yaw = 0}
    standing[number], owner[figure.component] = {figure = figure, yaw = 0}, figure
end
body = function() return (person(0)) end
local eye, now = {x = 0, y = 0, z = 160}, 0
local function count() local n = 0 for _, one in ipairs(standing) do if one.figure.double then n = n + 1 end end return n end
local function live(from, to, name)
    for after = from, to, 1 / 60 do
        now, calls.AddComponentByClass = now + 1000 / 60, 0
        local had = count()
        clap.tick(standing, eye, name or "S", plan.S.ends + after, now)
        assert(count() - had <= 1, "one new in a frame")
    end
end
live(-5, 0) assert(count() == 0)
live(0, 4)
assert(count() == clap.PEOPLE and not standing[clap.PEOPLE + 1].figure.double, "all below the stage and nobody else")
for number = 1, clap.PEOPLE do assert(standing[number].figure.component.seen == false) end
assert(clap.on("S", plan.S.ends + 4) and not clap.on("S", plan.S.ends) and not clap.on("A", plan.S.ends + 4) and not clap.on(nil, nil))
live(4, 9.5)
assert(count() == 0 and clap.state() == "clapping 0")
for number = 1, clap.PEOPLE do assert(standing[number].figure.component.seen == true and not standing[number].figure.claps) end
-- The clock jumps away in the middle, and somebody disappears.
live(3, 4)
standing[2].figure.actor.gone, standing[3].figure = true, nil
clap.tick(standing, eye, nil, nil, now)
for number, one in ipairs(standing) do if number ~= 2 and one.figure then assert(not one.figure.double) end end
clap.release()
-- From far away it costs nothing.
standing[2].figure, calls = nil, {}
eye = {x = 20000, y = 0, z = 0}
for after = 3, 4, 0.1 do clap.tick(standing, eye, "S", plan.S.ends + after, now) end
assert(not next(calls))
-- The two are still told to be on the stage or on their way home while it lasts.
local song = {bells = {seconds = 27.9}, fanfare = {seconds = 31.9}, song = {seconds = plan.S.ends + 9}}
for seconds = 72000, 73500 do
    local name, since = evening.sing(seconds, song)
    if name and since > plan.S.ends + 1 and since < plan.S.ends + 8.5 then assert(evening.sounding(seconds, song).song, "the clapping is heard") end
end
print("BisGhost Brno clap harness passed")
