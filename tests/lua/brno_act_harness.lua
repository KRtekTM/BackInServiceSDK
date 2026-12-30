-- The sketches on the stage: when they are played over a day, the ways there and back, the
-- sentences, the clothes and that both men stand where they should.
local scripts = assert(arg[1]):match("^(.*[/\\])")
package.path = scripts .. "?.lua;" .. package.path
StaticFindObject = function() return nil end
FName, FText = function(name) return name end, function(text) return text end
local ue, assets, widget = require("ghost_unreal"), require("brno_asset"), require("ghost_widget")
local serial, attached, alive, moved = 0, {}, 0, {}
local function thing(kind) serial = serial + 1 alive = alive + 1 return {kind = kind, id = serial} end
ue.valid = function(one) return one ~= nil and not one.gone end
ue.key = function(one) return one.id end
ue.destroy = function(one) if one and not one.gone then one.gone = true alive = alive - 1 end end
ue.get = function(one, name) one[name] = one[name] or {kind = name, id = 0, actor = one} return one[name] end
-- Somebody 178 cm tall, seen along his way of looking; the figures of the game look along y.
local MAN = {pelvis = {0, 0, 97}, spine_01 = {-1, 0, 108}, spine_03 = {-2, 0, 132}, head = {0, 0, 160}}
for s, side in pairs({l = -1, r = 1}) do
    for bone, p in pairs({thigh = {0, 9, 95}, calf = {2, 10, 52}, foot = {-2, 11, 9}, upperarm = {-3, 17, 145}, lowerarm = {-5, 21, 117}, hand = {3, 23, 92}}) do
        MAN[bone .. "_" .. s] = {p[1], p[2] * side, p[3]}
    end
end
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
ue.move = function(figure, pose) figure.pose = pose moved[figure] = pose end
ue.call = function(one, name, a, b)
    if name == "K2_SetActorLocation" then one.at = a elseif name == "K2_SetActorRotation" then one.turned_to = a end
    if name == "SetActorHiddenInGame" then one.hidden = a elseif name == "SetCastShadow" then one.flat = not a end
    if name == "K2_AttachToComponent" then attached[#attached + 1] = one.kind end if one.turned and name:find("^SetBone") then one.turned[a] = b end return true end
assets.get = function(path) return {path = path} end
local shown, texts = 0, {}
widget.create = function(_, text) shown = shown + 1 texts[#texts + 1] = text return {label = {SetAutoWrapText = function() end}} end
widget.remove = function(item) if item and not item.name then shown = shown - 1 end end
local names = {}
widget.name_over = function(label, _, _, name, point, _, reach) assert(reach == widget.IN_BRNO_CM) names[name] = point return label or {name = name} end
local evening, act, plan, people = require("brno_evening"), require("brno_act"), require("brno_act_plan"), require("brno_people")

-- Over the day: whole sketches only, in turns, each ends in the second he wakes.
local was, last, count = nil, nil, 0
for second = 0, 86399 do
    local name, since = evening.act(second)
    if name and not was then
        assert(since < -28, "somebody appears in the middle of the way")
        assert(name ~= last, "they take turns")
        last, count = name, count + 1
    end
    if name and since >= 0 and since < plan[name].ends then
        assert(evening.asleep(second), "nobody plays into his song")
        assert(second < 19.5 * 3600 or second >= 21 * 3600)
    end
    if name and since >= plan[name].ends then assert(not evening.asleep(second) or since > plan[name].ends + 1, "the last word wakes him") end
    was = name
end
assert(count >= 25, count)

for _, man in ipairs(act.MEN) do
    assert(people.model(man.shape), man.shape .. " can walk")
    local way = plan.ways[man.way]
    for i = 1, #way.p - 3, 3 do
        local step = math.sqrt((way.p[i + 3] - way.p[i]) ^ 2 + (way.p[i + 4] - way.p[i + 1]) ^ 2)
        assert(step < 40 and math.abs(way.p[i + 5] - way.p[i + 2]) < 30, "a hole in the way")
    end
    local pace = people.model(man.shape).stride * people.HURRY * 1.33
    local _, speed = act.along(man, pace, "A", -20)
    assert(speed == act.RUN.pace, "he runs to the stage")
    assert(act.along(man, pace, "A", -evening.COME_S) == 0, "he has the time to come")
    assert(act.along(man, pace, "A", 0) == way.long and act.along(man, pace, "A", 58) == way.long)
    assert(act.along(man, pace, "A", plan.A.ends + evening.LEAVE_S) == 0, "and to go back")
end
-- They never are in one another, neither on the way nor on the stage.
for since = -evening.COME_S, plan.A.ends + evening.LEAVE_S, 0.1 do
    local p = {}
    for index, man in ipairs(act.MEN) do
        p[index] = act.place(plan.ways[man.way], (act.along(man, people.model(man.shape).stride * people.HURRY * 1.33, "A", since)))
    end
    local apart = math.sqrt((p[1].x - p[2].x) ^ 2 + (p[1].y - p[2].y) ^ 2)
    local home = since < -evening.COME_S + 5 or since > plan.A.ends + 19
    assert(apart > (home and 35 or 55), string.format("%.0f cm apart at %.1f", apart, since))
end
assert(act.line("A", 58)[3] == "K" and act.line("B", 75)[4] == "Akorát že falešně." and not act.line("A", 0) and not act.line(nil))

local folder = os.tmpname()
os.remove(folder)
local file = assert(io.open(folder .. "pyro.lua", "w"))
file:write("return {vest='vest',fanos='white',lojzek='yellow',boom='boom',mics='mics'}")
file:close()
local parts = {}
local function model(_, part) local one = thing(part) parts[part] = one return one, one end
local base, now = {x = 950000, y = -950000, z = 10000}, 0
local eye = {x = base.x + plan.crowd.x, y = base.y + plan.crowd.y, z = base.z + 170}
local function run(name, from, to)
    for since = from, to, 0.05 do now = now + 50 act.tick({}, {}, base, folder, model, eye, name, since, now, 0.05) end
end
run(nil, 0, 5)
run(nil, 0, 5)
assert(#attached == 4, #attached)
assert(act.state() == "act fanos at 0 stand 0%, lojzek at 0 stand 0%", act.state())
assert(alive == 8, alive)
-- The arm turns and the rest stands still, both at one place; from far away neither is seen.
assert(parts.boom.at.X == parts.mics.at.X and parts.boom.at.Z == parts.mics.at.Z and parts.boom.turned_to and not parts.mics.turned_to)
assert(not parts.boom.hidden and not parts.mics.hidden and not parts.mics.flat)
local near = eye
eye = {x = near.x + 9000, y = near.y, z = near.z}
run(nil, 5, 6)
assert(parts.boom.hidden and parts.mics.hidden)
-- One that the game has thrown away is made again, hidden as well and without a shadow in the light variant.
local easy, lost = require("brno_easy"), parts.mics
easy.on.shadows = true
ue.destroy(lost)
run(nil, 6, 7)
assert(parts.mics ~= lost and parts.mics.hidden and parts.mics.flat and alive == 8, alive)
easy.on.shadows, eye = false, near
run(nil, 7, 8)
assert(not parts.boom.hidden and not parts.mics.hidden)
assert(names["Fanóš"] and names["Lojzek"] and math.abs(names["Fanóš"].z - base.z - plan.ways.fanos.p[3] - 204) < 5)
run("B", -31, -10)
assert(act.state():find("run.*run"), act.state())
run("B", -10, 3)
-- Fanóš tries his microphone, Lojzek listens.
local function down(way) return tonumber(act.state():match(way .. " at %d+ stand (%d+)%%")) end
assert(down("fanos") == 100 and down("lojzek") < 40, act.state())
run("B", 3, 7.2)
assert(down("lojzek") == 100, act.state())
run("B", 7.2, 40)
assert(down("fanos") == 100, act.state())
run("B", 40, plan.B.ends)
assert(down("fanos") == 100, act.state())
-- Fanóš squats down once and gets up only to leave, Lojzek still gets up between his lines.
for _, name in ipairs({"A", "B"}) do
    local fanos, lojzek, first, lowest = {who = "F"}, {who = "L"}, nil, 1
    for step = -100, math.floor(plan[name].ends * 20) do
        local since = step / 20
        local far = act.down(fanos, name, since)
        first = first or far > 0 and since or nil
        assert(not first or far >= 0.8, name .. " " .. since)
        assert(since < plan[name].lines[1][1] or far == 1, name .. " " .. since)
        if since > 8 then lowest = math.min(lowest, act.down(lojzek, name, since)) end
    end
    assert(first and lowest < 0.5 and act.down(fanos, name, plan[name].ends + 0.05) == 0, name)
end
run("B", plan.B.ends, plan.B.ends + 0.3)
assert(act.state():find(string.format("fanos at %.0f stand %%d+%%%%, lojzek at %.0f stand", plan.ways.fanos.long, plan.ways.lojzek.long)), act.state())
assert(#texts == #plan.B.lines, #texts)
assert(texts[1]:find("^Fanóš: „Jede to"))
for _, pose in pairs(moved) do assert(math.abs(pose.point.z - base.z - 125) < 2, "on the floor of the stage") end
assert(down("fanos") < 50, act.state())
run("B", plan.B.ends + 0.3, plan.B.ends + 0.65)
assert(act.state():find("fanos at %d+ run 0%%"), act.state())
run("B", plan.B.ends + 0.65, plan.B.ends + 5)
assert(act.state():find("run"))
run("B", plan.B.ends + 5, plan.B.ends + 40)
assert(act.state() == "act fanos at 0 stand 0%, lojzek at 0 stand 0%" and shown == 0, act.state())
-- A clock moved into the middle finds them on the stage at once.
run("A", 20, 20.2)
assert(act.state():find(string.format("fanos at %.0f stand", plan.ways.fanos.long)))
-- Bent down, the mouth is at the microphone, the feet stay and nothing is torn off.
local bend, m = require("brno_bend"), require("brno_typing").math
for _, man in ipairs(act.MEN) do
    local way = plan.ways[man.way]
    local stand, source = act.place(way, way.long), {}
    local yaw = math.deg(math.atan(way.mic.y - stand.y, way.mic.x - stand.x))
    for bone, p in pairs(MAN) do source[bone] = {p = m.add({stand.x, stand.y, stand.z}, m.turn(m.around({0, 0, 1}, yaw), p)), q = m.around({0, 0, 1}, yaw)} end
    local set = bend.solve(source, yaw, {way.mic.x, way.mic.y, way.mic.z})
    assert(set.missing < 8, man.way .. " misses his microphone by " .. set.missing)
    for share = 0, 1, 0.1 do
        local list, hips, at = bend.pose(source, set, share, 0)
        local turned = {}
        for _, item in ipairs(list) do
            local q = item[2]
            assert(math.abs(q[1] ^ 2 + q[2] ^ 2 + q[3] ^ 2 + q[4] ^ 2 - 1) < 1e-6)
            turned[item[1]] = m.times(q, m.back(source[item[1]].q))
        end
        for _, s in ipairs(hips and {"l", "r"} or {}) do
            assert(m.long(m.sub(at["foot_" .. s], source["foot_" .. s].p)) < 1, "his feet slide")
            local hip = m.add(hips, m.turn(turned.pelvis, m.sub(source["thigh_" .. s].p, source.pelvis.p)))
            local knee = m.add(hip, m.turn(turned["thigh_" .. s], m.sub(source["calf_" .. s].p, source["thigh_" .. s].p)))
            local foot = m.add(knee, m.turn(turned["calf_" .. s], m.sub(source["foot_" .. s].p, source["calf_" .. s].p)))
            assert(m.long(m.sub(knee, at.knees[s])) < 0.5 and m.long(m.sub(foot, at["foot_" .. s])) < 0.5, "his leg is torn")
        end
    end
end
-- The arm of the other microphone: at rest to the guitarist, turned to Lojzek before his first
-- word, back again before he runs. His hand reaches it all the time and it never hits his face.
for name, sketch in pairs({A = plan.A, B = plan.B}) do
    assert(act.arm(name, 0) == 0 and act.arm(name, 5) == 1 and act.arm(name, sketch.ends - 0.6) == 1 and act.arm(name, sketch.ends + 0.8) == 0)
    assert(select(2, act.arm(name, 5)) == 0 and select(2, act.arm(name, 2.5)) == 1 and select(2, act.arm(name, sketch.ends + 0.4)) == 1)
    local _, speed = act.along(act.MEN[2], 121, name, sketch.ends + 1)
    assert(speed == 0, "he runs away only when it is back")
end
do
    local bend, m = require("brno_bend"), require("brno_typing").math
    local way = plan.ways.lojzek
    local stand, source, mic = act.place(way, way.long), {}, {way.mic.x, way.mic.y, way.mic.z}
    local yaw = math.deg(math.atan(way.mic.y - stand.y, way.mic.x - stand.x))
    for bone, p in pairs(MAN) do source[bone] = {p = m.add({stand.x, stand.y, stand.z}, m.turn(m.around({0, 0, 1}, yaw), p)), q = m.around({0, 0, 1}, yaw)} end
    local set = bend.solve(source, yaw, mic)
    for open = 0, 1, 0.1 do
        local grip = act.grip(open)
        local _, _, at = bend.pose(source, set, 0.3, 0, {mic = grip, share = 1, lift = 0})
        local on = m.sub(at.hand_r, at.elbow_r)
        local miss = m.long(m.sub(m.add(at.hand_r, on, bend.HAND / m.long(on)), grip))
        if os.getenv("SHOW") then print(open, miss, m.long(m.sub(at.mouth, grip))) end
        assert(miss < 6, "he cannot reach the arm: " .. miss)
        assert(m.long(m.sub(at.mouth, grip)) > 12)
    end
end
-- He taps when it is heard: the fingers are on the microphone then and above it between.
for _, at in ipairs(plan.knocks) do
    local share, lift = act.tap(act.MEN[1], "A", at)
    assert(share == 1 and lift < 0.01, "he taps in time")
end
assert(select(2, act.tap(act.MEN[1], "A", (plan.knocks[1] + plan.knocks[2]) / 2)) == 1)
assert(act.tap(act.MEN[2], "A", 0.3) == 0 and act.tap(act.MEN[1], "A", 1.4) == 0 and act.tap(act.MEN[1], "A", -1) == 0)
do
    local way = plan.ways.fanos
    local stand, source, mic = act.place(way, way.long), {}, {way.mic.x, way.mic.y, way.mic.z}
    local yaw = math.deg(math.atan(way.mic.y - stand.y, way.mic.x - stand.x))
    for bone, p in pairs(MAN) do source[bone] = {p = m.add({stand.x, stand.y, stand.z}, m.turn(m.around({0, 0, 1}, yaw), p)), q = m.around({0, 0, 1}, yaw)} end
    local _, _, at = bend.pose(source, bend.solve(source, yaw, mic), 0.8, 0, {mic = mic, share = 1, lift = 0})
    local way_on = m.sub(at.hand_r, at.elbow_r)
    local tips = m.add(at.hand_r, way_on, bend.HAND / m.long(way_on))
    assert(m.long(m.sub(tips, mic)) < 3, "his fingers miss the microphone by " .. m.long(m.sub(tips, mic)))
    assert(m.long(m.sub(at.mouth, mic)) > 12, "his face is out of the way of the hand")
end
act.release()
assert(parts.boom.gone and parts.mics.gone and alive == 0 and shown == 0)
os.remove(folder .. "pyro.lua")
-- The real models: every look is known and every corner has its point.
local square = scripts .. "../../../src/bis_telemetry/static/brno/"
local real, looks = dofile(square .. "pyro.lua"), dofile(square .. "materialy.lua")
for _, part in ipairs({"vest", "fanos", "lojzek", "boom", "mics"}) do
    assert(#assert(real[part], part) > 0)
    for _, section in ipairs(real[part]) do
        assert(looks[section.m], section.m)
        assert(#section.v % 8 == 0 and #section.t % 3 == 0 and #section.t > 0)
        for _, corner in ipairs(section.t) do assert(corner >= 0 and corner < #section.v // 8, part .. " " .. section.m) end
    end
end
print("BisGhost Brno act harness passed")
