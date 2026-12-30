-- The songs after the fireworks: when they are over a day, the walk there and home, the arm of
-- the microphone at the mouth of the guitarist and the two own microphones in the hands.
local scripts = assert(arg[1]):match("^(.*[/\\])")
package.path = scripts .. "?.lua;" .. package.path
StaticFindObject = function() return nil end
FName, FText = function(name) return name end, function(text) return text end
local ue, assets, widget = require("ghost_unreal"), require("brno_asset"), require("ghost_widget")
local evening, act, plan, people = require("brno_evening"), require("brno_act"), require("brno_act_plan"), require("brno_people")
local sing, bend, m = require("brno_sing"), require("brno_bend"), require("brno_typing").math
local show = require("brno_show")
local function flat(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end

-- The real plan of the songs: whole lines, one after another, each sung by somebody.
for index, line in ipairs(plan.S.lines) do
    assert(line[1] >= 0 and line[2] > line[1] and line[2] <= plan.S.ends and line[3]:find("^[FLK]+$") and #line[4] > 0, index)
    assert(index == 1 or line[1] > plan.S.lines[index - 1][1], index)
end
plan.S.ends, plan.S.lines = 90, {{4, 9, "K", "Jedna"}, {9.2, 40, "FLK", "Dvě"}, {45, 60, "L", "Tři"}, {61, 88, "FLK", "Čtyři"}}

local sounds = {bells = {seconds = 26}, fanfare = {seconds = 32}, song = {seconds = 94}}
local spans, was, begins = 0, nil, nil
for tenth = 0, 863999 do
    local second = tenth / 10
    local name, since = evening.sing(second, sounds)
    if name and not was then spans = spans + 1 end
    if name then
        assert(name == "S" and not evening.act(second), "a sketch at the same time")
        if since >= 0 then begins = begins or second end
        if since > -10 and since < 95 then assert(evening.interrupts(second, sounds) == (since < 0) and not evening.asleep(second), "the guitarist has no time") end
    end
    was = name
end
assert(spans == 1 and begins, spans)
local over = 72000 + evening.plan(sounds).show + show.LENGTH_S
assert(begins - over < 36, "right after the bells, not " .. begins - over)
-- From eight until the last tone the guitarist never plays his own song, and nobody sings into the bells.
do
    local silent
    for tenth = 720000, math.floor((begins + plan.S.ends) * 10) do
        local second = tenth / 10
        local name, since = evening.sing(second, sounds)
        assert(evening.interrupts(second, sounds) or name == "S" and sing.sounds(since), "his own song at " .. second - begins)
        local heard = evening.sounding(second, sounds)
        assert(not (heard.song and (heard.bells or heard.show)), "they sing into the bells")
        if second > over + 8 and heard.bells then silent = second end
    end
    assert(silent and begins - silent < 2, "a long silence after the bells: " .. begins - silent)
    local name, since = evening.sing(begins + plan.S.ends + 2, sounds)
    assert(name == "S" and not sing.sounds(since) and not evening.interrupts(begins + plan.S.ends + 2, sounds), "then he goes on with his own")
    -- Without the recording he goes on after the bells.
    assert(not evening.interrupts(begins + 1, sounds) and not evening.sing(begins + 1, {bells = sounds.bells, fanfare = sounds.fanfare}))
end
assert(evening.sounding(begins + 5, sounds).song and not evening.sounding(begins - 5, sounds).song)
assert(not evening.sing(begins, {bells = sounds.bells, fanfare = sounds.fanfare}), "nobody sings without the recording")

-- The walk: they start and end at home, never run, never jump and never are in one another.
local walk = {}
for index, man in ipairs(act.MEN) do walk[index] = people.model(man.shape).stride * people.HURRY * 1.33 walk[index] = math.min(140, walk[index]) end
local from, to = sing.span(110)
local before = {}
for step = 0, math.floor((to - from) * 20) do
    local since, p = from + step / 20, {}
    for index, man in ipairs(act.MEN) do
        local at, speed = act.along(man, walk[index], "S", since)
        assert(math.abs(speed) <= 140, "he walks")
        if before[index] then assert(math.abs(at - before[index]) <= walk[index] / 20 + 0.01, man.way .. " jumps at " .. since) end
        before[index], p[index] = at, act.place(plan.ways[man.way], at)
        if step == 0 then assert(at == 0, "he is at home") end
        if at > plan.ways[man.way].top then assert(flat(p[index], plan.guitarist) > 60, man.way .. " walks into the guitarist") end
        if since >= over - begins and since < 90 then assert(at > plan.ways[man.way].top, "he sees the end from the stage") end
        if since >= -20 and since <= 93 then assert(at == plan.ways[man.way].long and speed == 0, "he stands while he sings") end
    end
    local home = before[1] < 1500 and before[2] < 1500
    assert(flat(p[1], p[2]) > (home and 35 or 55), string.format("%.0f cm apart at %.1f", flat(p[1], p[2]), since))
end
assert(before[1] == 0 and before[2] == 0, "both are at home again")

-- The arm is at the mouth of the guitarist, does not touch him and stays in its clamp.
local MAN = {pelvis = {0, 0, 97}, spine_01 = {-1, 0, 108}, spine_03 = {-2, 0, 132}, head = {0, 0, 160}}
for s, side in pairs({l = -1, r = 1}) do
    for bone, p in pairs({thigh = {0, 9, 95}, calf = {2, 10, 52}, foot = {-2, 11, 9}, upperarm = {-3, 17, 145}, lowerarm = {-5, 21, 117}, hand = {3, 23, 92}}) do
        MAN[bone .. "_" .. s] = {p[1], p[2] * side, p[3]}
    end
end
local function standing(at, yaw)
    local source = {}
    for bone, p in pairs(MAN) do source[bone] = {p = m.add({at.x, at.y, at.z}, m.turn(m.around({0, 0, 1}, yaw), p)), q = m.around({0, 0, 1}, yaw)} end
    return source
end
for _, face in ipairs({{x = -2532, y = -3392, z = 238}, {x = -2526, y = -3380, z = 243}, {x = -2538, y = -3398, z = 232}}) do
    sing.reset()
    local yaw, pitch = sing.boom(walk[2], 0, face)
    local r = math.rad(66)
    local mouth = {face.x + bend.MOUTH.ahead * math.cos(r), face.y + bend.MOUTH.ahead * math.sin(r), face.z + bend.MOUTH.up}
    local tip = sing.boom_point(yaw, pitch, {59, 0, 6})
    local away = m.long(m.sub(tip, mouth))
    if os.getenv("SHOW") then print("boom", yaw, pitch, away) end
    assert(away > 6 and away < 26, "the microphone is " .. away .. " cm from his mouth")
    local clamp = sing.boom_point(yaw, pitch, {0, 0, -9.5})
    assert(m.long(m.sub(clamp, {plan.boom.x, plan.boom.y, plan.boom.z - 9.5})) < 0.01, "the arm left its stand")
end
assert(select(2, pcall(sing.boom, walk[2], sing.up - 60)) == plan.boom.rest and sing.arm(walk[2], 95 + 5) >= 0)
-- Lojzek has his hand on its end while it turns, and it is back when he goes on.
for step = -3000, 2400 do
    local since = step / 10
    local share, holds = sing.arm(walk[2], since)
    if share > 0.001 and share < 0.999 then
        assert(holds == 1, "it turns by itself at " .. since)
        local at, speed = act.along(act.MEN[2], walk[2], "S", since)
        assert(speed == 0)
        local p = act.place(plan.ways.lojzek, at)
        local yaw = math.deg(math.atan(plan.boom.y - p.y, plan.boom.x - p.x))
        local _, _, where = nil, nil, nil
        local list = assert(sing.pose("L", yaw, standing(p, yaw), since, walk[2]))
        assert(#list == 2)
    end
end
do      -- and he reaches it
    local at = act.place(plan.ways.lojzek, plan.ways.lojzek.long - sing.STOP_CM)
    local yaw = math.deg(math.atan(plan.boom.y - at.y, plan.boom.x - at.x))
    local shoulder = standing(at, yaw).upperarm_r.p
    for share = 0, 1, 0.25 do
        local turn, pitch = sing.boom(walk[2], 0)
        local tail = sing.boom_point(plan.boom.rest + (turn - plan.boom.rest) * share, pitch * share, {-20, 0, -12})
        local far = m.long(m.sub(tail, shoulder))
        if os.getenv("SHOW") then print("tail", share, far) end
        assert(far < 58 and far > 15, "the end of the arm is " .. far .. " cm from his shoulder")
    end
end

-- The microphones: out of the pocket, at the mouth in every line, back again; the hand holds them all the time.
for index, man in ipairs(act.MEN) do
    local way = plan.ways[man.way]
    local at = act.place(way, way.long)
    local yaw = math.deg(math.atan(plan.crowd.y - at.y, plan.crowd.x - at.x))
    local source, last, first = standing(at, yaw), nil, nil
    for step = -200, 1900 do
        local since = step / 20
        local list, mic, body = sing.pose(man.who, yaw, source, since, walk[index])
        for _, item in ipairs(list or {}) do
            local q = item[2]
            assert(math.abs(q[1] ^ 2 + q[2] ^ 2 + q[3] ^ 2 + q[4] ^ 2 - 1) < 1e-6)
        end
        if mic then
            assert(math.abs(m.long(mic.along) - 1) < 1e-6)
            assert(m.long(m.sub(body.palm, body.grip)) < 4, string.format("%s misses his microphone by %.1f at %.2f", man.way, m.long(m.sub(body.palm, body.grip)), since))
            if not first then first = since assert(m.long(m.sub(mic.head, source.thigh_r.p)) < 32, "it comes out of the pocket") end
            if last then assert(m.long(m.sub(mic.head, last)) < 14, string.format("%s: the microphone jumps %.1f at %.2f", man.way, m.long(m.sub(mic.head, last)), since)) end
            last = mic.head
            local mouth = m.long(m.sub(mic.head, body.mouth))
            for _, line in ipairs(plan.S.lines) do
                if line[3]:find(man.who) and since > line[1] and since < line[2] then assert(mouth > 4 and mouth < 11, man.way .. " sings elsewhere, " .. mouth .. " at " .. since) end
            end
            assert(mouth > 4)
        elseif since > 0 and since < 90 then error(man.way .. " has no microphone at " .. since) end
    end
    assert(first and first < -3 and not select(2, sing.pose(man.who, yaw, source, 90 + 3.2, walk[index])), "and he puts it back")
end

-- In the game: the two microphones are made for the songs only and the arm is where it was.
local serial, alive, hidden = 0, 0, {}
local function thing(kind) serial = serial + 1 alive = alive + 1 return {kind = kind, id = serial} end
ue.valid = function(one) return one ~= nil and not one.gone end
ue.key = function(one) return one.id end
ue.destroy = function(one) if one and not one.gone then one.gone = true alive = alive - 1 end end
ue.get = function(one, name) one[name] = one[name] or {kind = name, id = 0, actor = one} return one[name] end
ue.result = function(one, name, bone)
    if name == "GetAnimInstance" then one.anim = one.anim or {} return one.anim end
    if name == "AddComponentByClass" then return {kind = "double", id = 0, turned = {}} end
    if name == "GetSocketQuaternion" then return {X = 0, Y = 0, Z = 0, W = 1} end
    if name == "GetSocketLocation" then
        local pose, p = one.actor.pose, assert(MAN[bone], bone)
        local r = math.rad(pose.rotation.yaw + 90)
        return {X = pose.point.x + p[1] * math.cos(r) - p[2] * math.sin(r), Y = pose.point.y + p[1] * math.sin(r) + p[2] * math.cos(r), Z = pose.point.z + p[3]}
    end
end
ue.xyz, ue.pyr = function(p) return p end, function(p) return p end
ue.spawn = function(_, class, pose) local one = thing(class) one.pose = pose return one end
ue.move = function(figure, pose) figure.pose = pose end
ue.call = function(one, name, a, b)
    if name == "K2_SetActorLocation" then one.at = a elseif name == "K2_SetActorRotation" then one.turned_to = a
    elseif name == "SetActorHiddenInGame" then one.hidden = a elseif name == "SetBoneRotationByName" then one.turned[a] = b end
    return true
end
assets.get = function(path) return {path = path} end
local texts, shown = {}, 0
widget.create = function(_, text) shown = shown + 1 texts[#texts + 1] = text return {label = {SetAutoWrapText = function() end}} end
widget.remove = function(item) if item and not item.name then shown = shown - 1 end end
widget.name_over = function(label, _, _, name) return label or {name = name} end
local folder = os.tmpname()
os.remove(folder)
local file = assert(io.open(folder .. "pyro.lua", "w"))
file:write("return {vest='vest',fanos='white',lojzek='yellow',boom='boom',mics='mics',own={F='narrow',L='round'}}")
file:close()
local parts = {}
local function model(_, part) local one = thing(part) parts[part] = one return one, one end
local base, now = {x = 950000, y = -950000, z = 10000}, 0
local eye = {x = base.x + plan.crowd.x, y = base.y + plan.crowd.y, z = base.z + 170}
local function run(name, a, b)
    for since = a, b, 0.05 do now = now + 50 act.tick({}, {}, base, folder, model, eye, name, since, now, 0.05, function() return {x = -2532, y = -3392, z = 238} end) end
end
sing.reset()
run(nil, 0, 5)
assert(alive == 8 and not parts.narrow, alive)
run("S", from, from + 30)
assert(act.state():find("fanos at %d+ walk"), act.state())
run("S", from + 30, -12)
assert(alive == 8 and act.state():find(string.format("fanos at %.0f stand 0%%%%, lojzek at %.0f stand", plan.ways.fanos.long, plan.ways.lojzek.long)), act.state())
assert(parts.boom.turned_to.pitch < -10 and parts.boom.turned_to.yaw < plan.boom.rest - 20)
run("S", -12, 20)
assert(alive == 10 and not parts.narrow.hidden and not parts.round.hidden and shown == 1 and texts[#texts] == "„Dvě“", alive)
local worn = {}
act.crowd(worn)
assert(#worn == 2 and #worn[1].worn == 3)
run("S", 20, to)
assert(alive == 8 and parts.narrow.gone and parts.round.gone and shown == 0 and #texts == 4, alive)
run(nil, 0, 2)
assert(act.state() == "act fanos at 0 stand 0%, lojzek at 0 stand 0%", act.state())
assert(parts.boom.turned_to.yaw == plan.boom.rest and parts.boom.turned_to.pitch == 0 and math.abs(parts.boom.at.X - base.x - plan.boom.x) < 1e-6)
-- Who comes in the middle of the songs finds all of it as it is.
act.release()
assert(alive == 0, alive)
run("S", 30, 36)
assert(not parts.narrow.hidden and parts.boom.turned_to.pitch < -10)
act.release()
assert(alive == 0 and shown == 0)
os.remove(folder .. "pyro.lua")
print("BisGhost Brno sing harness passed")
