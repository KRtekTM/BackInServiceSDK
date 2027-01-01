-- The punishment for scrawling on Brno: police, fine, bucket and Hóstibař's pardon.
package.path = assert(arg[1]):match("^(.*[/\\])") .. "?.lua;" .. package.path
FName = function(name) return name end
FText = FName
local texts, pressed, held, said, list = {}, {}, {}, {}, {}
local LIBRARY = "/Game/Blueprints/MetroFunkce.Default__MetroFunkce_C"
local blinks, fades, library, teleport = {}, {}, {}, false        -- the effect of the game, the camera, the other screen
package.preload.ghost_curtain = function() return {up = function() return teleport end} end
package.preload.ghost_widget = function() return {
    create = function(_, text) local item = {text = text} texts[#texts + 1] = item return item end,
    remove = function(item) if item then item.removed = true end end,
    valid = function(item) return item ~= nil and not item.removed end} end
package.preload.ghost_unreal = function() return {object = function(path) return path == LIBRARY and library or nil end,
    call = function(item, name, a, b, c, _, _, hold)
        if name == "lose money" then return false end
        if name == "blink" then assert(b == false and c.money) if library.broken then return false end blinks[#blinks + 1] = a return true end
        assert(name == "StartCameraFade" and hold == false, "a fade that holds could stay black")
        fades[#fades + 1] = {from = a, to = b, s = c}
        return true
    end, valid = function(item) return item ~= nil end, destroy = function() end,
    get = function(item, name) return item[name] end,
    result = function(_, name, key) if name == "WasInputKeyJustPressed" then return pressed[key.KeyName] == true end return held[key.KeyName] == true end} end
package.preload.ghost_graffiti = function() return {of = function(id)
    local mine = {} for _, piece in ipairs(list) do if piece.by == id then mine[#mine + 1] = piece end end return mine end} end
local speaks, mute = 0, false                                   -- until when the police talk
local talk = {places = {}, busy = function() return false end, perform = function(_, lines) if mute then error("no voice") end for _, line in ipairs(lines) do said[#said + 1] = line end end}
package.preload.brno_talk = function() return talk end
package.preload.brno_place = function() return {} end
package.preload.brno_asset = function() return {get = function() end} end
package.preload.brno_build = function() return {done = true} end
local inside, prague = true, false
package.preload.ghost_brno = function() return {here = function() return inside end, there = function() return inside and not prague end} end
local kit = require("brno_chore_kit")
-- Every side of the brush faces outward.
for _, part in ipairs(kit.brush_shape()) do
    local function at(corner) local i = corner * 8 return part.v[i + 1], part.v[i + 2], part.v[i + 3], part.v[i + 4], part.v[i + 5], part.v[i + 6] end
    assert(#part.t == 36 and #part.v == 24 * 8)
    for i = 1, #part.t, 3 do
        local ax, ay, az, nx, ny, nz = at(part.t[i]) local bx, by, bz = at(part.t[i + 1]) local cx, cy, cz = at(part.t[i + 2])
        local x1, y1, z1, x2, y2, z2 = cx - ax, cy - ay, cz - az, bx - ax, by - ay, bz - az
        assert(nx * (y1 * z2 - z1 * y2) + ny * (z1 * x2 - x1 * z2) + nz * (x1 * y2 - y1 * x2) > 0, "inside out")
    end
end
local shown, real_hold = nil, kit.hold
kit.hold = function(_, _, _, busy) shown = busy end
local chore, blink = require("brno_chore"), require("ghost_blink")

local base = {x = 950000, y = -950000, z = 10000}
local function spot(x, y) return {x = base.x + x, y = base.y + y, z = base.z + 100} end
local police = {standing = {spot(2000, 9000), spot(-8000, -3500)}, car = spot(2300, 9400)}
local function painting(id, by, x, y) return {id = id, key = tostring(id), by = by, height = 70, place = {point = spot(x, y)}} end
local context, now, where, payload = {money = 700}, 0, spot(0, 0), {graffiti = 1, player_id = "me", painting = {}}
local function run(ms, key)
    if key then pressed[key] = true end
    for _ = 1, math.max(1, ms // 50) do
        now = now + 50
        chore.tick({world = {}, context = context, payload = payload, base = base, eye = where, player = where, now = now}, police, 0.05)
        pressed = {}
    end
end
local function heard(name) local found = false for _, line in ipairs(said) do found = found or line == name end said = {} return found end

run(3000)
assert(chore.state() == nil and chore.export() == "" and not chore.busy(), "a clean conscience")
list = {painting(9, "other", 0, 0), {id = 8, by = "me", place = {point = {x = 0, y = 0, z = 0}}, height = 70}}
where = police.standing[1] run(3000)
assert(chore.state() == nil and chore.message() == nil, "neither paintings of others nor those in Prague count")

list[#list + 1] = painting(1, "me", 0, 0) list[#list + 1] = painting(2, "me", 3000, 0)
where = spot(0, 0) run(100)
assert(chore.state() == "guilty" and chore.message() == nil, "washing only with a brush")
where = police.standing[2] run(100)
assert(chore.message():find("přiznat"))
run(50, "E") assert(heard("policajtka1") and chore.state() == "guilty")
run(100) assert(chore.message():find("500"))
run(50, "Q") assert(heard("policajt3") and context.money == 700, "he thought better of it")
run(50, "E") run(50) run(50, "E")
assert(context.money == 200 and heard("policajt2") and chore.state() == "working" and chore.busy() == 1, "the fine is paid once")
assert(#blinks == 1 and blinks[1] == 3.5 and #fades == 0, "the blink of the game")
for _ = 1, 20 do
    local dark = blink.dark(now)
    assert((shown == 1) == dark and (chore.export() ~= "") == dark, "only while the eyes are shut")
    if shown then break end
    run(50)
end
assert(chore.export() == ',"chore":1' and shown == 1)
run(2000) assert(#blinks == 1 and not blink.on())

where = spot(0, 0) run(100) assert(chore.message():find("zbývá: 2"))
held.E = true run(2000)
assert(chore.busy() == 2 and chore.export():find('"scrub":{"id":1,"part":0.5'), chore.export())
held.E = false run(100) assert(chore.busy() == 1)
held.E = true run(2700) held.E = false
assert(chore.export():find('"id":1,"part":0.000'), "the last word is told")
assert(chore.state() == "working" and chore.message() == nil, "gone at once even when the list still has it")
table.remove(list, 3) run(100)
payload.graffiti = nil list = {} run(5000)
assert(chore.state() == "working" or chore.state() == nil) assert(chore.busy() == 1, "nothing is decided without the list")
payload.graffiti = 2 list = {painting(2, "me", 3000, 0)} run(100)
list = {} run(500) assert(chore.busy() == 1 and chore.state() ~= "done")
run(1500) assert(chore.state() == "done" and chore.busy() == 1, "washed by the administrator, so he is free")
where = police.standing[1] run(100) assert(heard("policajt6"))
chore.forgive() assert(chore.state() == nil and not chore.busy())
run(100) assert(#blinks == 2 and shown == 1, "he still has it until the eyes are shut")
run(500) assert(shown == nil and chore.export() == "") run(2000) assert(#blinks == 2)

payload.painting = {["7"] = 0.01} list = {painting(7, "me", 0, 0)} run(100) assert(chore.state() == nil, "hardly begun")
-- A second time, and without money.
list = {painting(3, "me", 0, 0)} run(100) run(50, "E") assert(heard("policajt7"))
run(50) run(50, "E") assert(context.money == 200 and heard("policajt4") and chore.busy() == 1)
where = spot(0, 0) run(100) assert(chore.message() == nil, "first the car")
where = police.car run(100) assert(chore.message():find("auto"))
held.E = true run(12200) held.E = false assert(heard("policajtka3"))
where = spot(0, 0) held.E = true run(4700) held.E = false list = {} run(1700)
assert(chore.state() == "done")
chore.release() assert(chore.state() == nil and not chore.busy())

-- More paintings on each other, washed off by one long press of E. The SDK reads the report only
-- now and then, and the relay takes a painting out of the list a while after it was told.
local function relay(count, lost, delay)
    list, payload.graffiti, payload.painting, context.money = {}, 1, {}, 5000
    for id = 1, count do list[#list + 1] = painting(100 + id, "me", 0, 0) end
    where = police.standing[2] run(100) run(50, "E") run(50) run(50, "E")
    assert(chore.state() == "working" and context.money == 4500)
    where = spot(0, 0)
    held.E = true
    local words, gone = {}, {}
    for step = 1, 1000 do
        run(50)
        if step == math.ceil(4500 / 50) * count + 6 then held.E = false end
        -- The export of the mod is every 125 ms at best.
        local id, part = chore.export():match('"id":(%d+),"part":([%d.]+)')
        if id and step % 5 == 0 then
            words[#words + 1] = id .. ":" .. part
            if tonumber(part) == 0 and not gone[id] then gone[id] = step end
        end
        for n = #list, 1, -1 do
            local at = gone[list[n].key]
            if at and step >= at + delay then
                if lost[list[n].key] then lost[list[n].key], gone[list[n].key] = nil, nil else table.remove(list, n) end
            end
        end
        if #list == 0 and chore.state() == "done" then break end
    end
    held.E = false
    assert(#list == 0, #list .. " paintings stayed in the list")
    assert(chore.state() == "done" and context.money == 4500, "one fine")
    run(5000) assert(not chore.export():find("scrub"), "and then it is quiet")
    chore.forgive() run(3000) said = {}
end
relay(1, {}, 4) relay(2, {}, 4) relay(3, {}, 4) relay(3, {}, 60)
relay(2, {["101"] = true}, 4) relay(3, {["101"] = true, ["103"] = true}, 20)
-- The room says all the time what is left, sooner or later, and so rounded as the relay sends it.
-- It must hear the zero of every painting, also when he lets go of E just before the end.
local function room(count, delay, let_go, outage)
    local parts, news, zero = {}, {}, {}
    list, payload.graffiti, payload.painting, context.money = {}, 1, {}, 5000
    for id = 1, count do list[#list + 1] = painting(300 + id, "me", 0, 0) parts[tostring(300 + id)] = 1 end
    where = police.standing[2] run(100) run(50, "E") run(50) run(50, "E") where = spot(0, 0)
    assert(chore.state() == "working")
    held.E = true
    for step = 1, 3000 do
        if let_go and step == let_go then held.E = false end
        if outage and step == outage then payload.graffiti = nil elseif outage and step == outage + 300 then payload.graffiti = 1 end
        run(50)
        local id, part = chore.export():match('"id":(%d+),"part":([%d.]+)')
        if id and step % 3 == 0 and payload.graffiti then news[#news + 1] = {at = step + delay, id = id, part = tonumber(part)} end
        while news[1] and news[1].at <= step do
            local one = table.remove(news, 1)
            if parts[one.id] and (one.part == 0 or one.part < parts[one.id]) then parts[one.id] = one.part end
            if parts[one.id] == 0 then
                zero[one.id], parts[one.id] = true, nil
                for n = #list, 1, -1 do if list[n].key == one.id then table.remove(list, n) end end
            end
            payload.painting = {}
            for key, value in pairs(parts) do if value < 1 then payload.painting[key] = value end end
        end
        if chore.state() == "done" then break end
        if let_go and step == let_go + 200 then held.E = true end
    end
    held.E = false
    assert(#list == 0, "dust stays on the wall for ever")
    for id = 1, count do assert(zero[tostring(300 + id)], "the room has not heard the zero") end
    assert(chore.state() == "done", "and he is free")
    chore.forgive() run(3000) said, payload.painting = {}, {}
end
for _, delay in ipairs({0, 1, 2, 5, 20, 100}) do
    room(1, delay) room(2, delay) room(3, delay)
    for let_go = 80, 91 do room(1, delay, let_go) end
    for _, outage in ipairs({40, 86, 90}) do room(2, delay, nil, outage) end
end
-- Dust from an older version, or from before a restart, goes away with the rest.
list, payload.painting, context.money = {painting(401, "me", 0, 0), painting(402, "me", 3000, 0)}, {["402"] = 0.052}, 5000
where = police.standing[2] run(100) run(50, "E") run(50) run(50, "E")
local swept = false
for _ = 1, 20 do run(50) swept = swept or chore.export():find('"scrub":{"id":402,"part":0.000', 1, true) ~= nil end
assert(swept and chore.state() == "working")
-- Until the room has taken it off he is not free, and it can be washed again.
where = spot(0, 0) table.remove(list, 2) held.E = true run(4700) held.E = false
run(10000) assert(chore.state() == "working" and chore.message() == nil)
run(21000) assert(chore.message():find("zbývá: 1"), "washed again when the room keeps it")
held.E = true run(4700) held.E = false list = {} run(1700) assert(chore.state() == "done")
chore.forgive() run(3000) said, payload.painting = {}, {}
-- Half washed it stays half washed; a painting made anew at the same place is not touched.
list = {painting(201, "me", 0, 0), painting(202, "me", 0, 0)}
where = police.standing[2] run(100) run(50, "E") run(50) run(50, "E") where = spot(0, 0)
held.E = true run(4500 + 2250) held.E = false
local words = {}
for _ = 1, 40 do run(50) words[chore.export():match('"scrub":(%b{})') or ""] = true end
local half
for word in pairs(words) do half = half or tonumber(word:match('"id":202,"part":([%d.]+)')) end
assert(words['{"id":201,"part":0.000}'] and half and half > 0.4 and half < 0.6, "both are told in turns")
list = {painting(202, "me", 0, 0), painting(203, "me", 0, 0)}
for _ = 1, 200 do run(50) assert(not chore.export():find('"part":0.000'), "nothing else is washed") end
assert(chore.state() == "working")
-- A short outage keeps what was washed, a long one or the way out of Brno forgets it.
held.E = true run(2600) held.E = false
payload.graffiti = nil run(3000) assert(not chore.export():find("scrub"))
payload.graffiti = 1 run(100) assert(chore.export():find('"part":0.000'))
payload.graffiti = nil run(11000) payload.graffiti = 1 run(100) assert(not chore.export():find("scrub"))
chore.release() assert(not chore.export():find("scrub"))
list = {} run(3000) said = {}

-- The end: the bucket goes back to the police after their praise, or to Hóstibař, and only once.
speaks = 0
talk.busy = function() return now < speaks end
local function eyes() for step = 1, 40 do run(50) if shown == nil then return step * 50 end end end
local function washed(id, poor)
    list, payload.graffiti, payload.painting, context.money, said = {painting(id, "me", 0, 0)}, 1, {}, poor and 100 or 5000, {}
    where = police.standing[2] run(100) run(50, "E") run(50) run(50, "E") run(2000)
    if poor then where = police.car held.E = true run(12200) held.E = false end
    where = spot(0, 0) held.E = true run(4700) held.E = false list = {} run(1700)
    assert(chore.state() == "done" and shown == 1 and chore.holds() and chore.export() == ',"chore":1')
    blinks, said = {}, {}
end
local function free_again() assert(shown == nil and not chore.holds() and not chore.busy() and chore.export() == "") end
local function praise()
    where = police.standing[1] run(50) assert(heard("policajt6")) speaks = now + 4000
end
for _, poor in ipairs({false, true}) do
    washed(501, poor)
    run(60000) assert(shown == 1 and chore.holds() and #blinks == 0, "whoever does not come back keeps it")
    praise()
    run(3900) assert(shown == 1 and #blinks == 0, "not before the last word")
    local ms = eyes() assert(ms >= 500 and ms <= 800 and #blinks == 1 and blinks[1] == 3.5, "in the dark of one blink")
    free_again() assert(chore.state() == "forgiven", "Hóstibař does not know yet")
    run(5000) assert(#blinks == 1 and not heard("policajt6"), "once")
    chore.forgive() run(3000) assert(chore.state() == nil and #blinks == 1)
end
-- To Hóstibař first: as before, and the police have nothing more to say.
washed(502) chore.forgive() assert(shown == 1) eyes() free_again() assert(chore.state() == nil)
where = police.standing[1] run(5000) assert(#blinks == 1 and not heard("policajt6"))
-- Both at once: at Hóstibař's during the praise, and at the police during his blink and the other way round.
washed(503) praise() run(1000) assert(chore.state() == "done") chore.forgive() eyes() run(6000) free_again() assert(#blinks == 1 and chore.state() == nil)
washed(504) chore.forgive() run(100) where = police.standing[1] run(6000) free_again() assert(#blinks == 1 and not heard("policajt6"))
washed(505) praise() run(4100) assert(#blinks == 1 and shown == 1) assert(chore.state() == "forgiven") chore.forgive() run(6000) free_again() assert(#blinks == 1)
-- He walks away from the praise, the messages stop, or it never ends: it goes on.
washed(506) praise() where = spot(-3000, 3000) run(6000) free_again() chore.forgive()
washed(507) praise() payload.graffiti = nil run(20000) free_again() payload.graffiti = 1 chore.forgive()
washed(508) praise() speaks = math.huge run(14000) assert(shown == 1) run(2500) free_again() speaks = 0 chore.forgive()
-- They cannot say it at all, or somebody else is talking all the time.
washed(509) mute = true where = police.standing[1] run(1500) free_again() mute = false chore.forgive()
washed(510) speaks = math.huge where = police.standing[1] run(7000) assert(shown == 1) run(2500) free_again() assert(not heard("policajt6")) speaks = 0 chore.forgive()
-- An open menu is waited for.
washed(511) context.bShowMouseCursor = true where = police.standing[1] run(20000) assert(shown == 1) context.bShowMouseCursor = nil praise() run(6000) free_again() chore.forgive()
-- He scrawled something more before he came back, or it came late: only that is washed, without a fine.
local paid
for _, late in ipairs({false, true}) do
    washed(512) paid = context.money
    if late then praise() run(500) end
    list = {painting(513, "me", 0, 0)} run(100)
    assert(chore.state() == "working" and shown == 1 and #blinks == 0)
    speaks = 0 where = spot(0, 0) held.E = true run(4700) held.E = false list = {} run(1700)
    assert(chore.state() == "done" and context.money == paid and #blinks == 0)
    said = {} praise() run(6000) free_again() assert(#blinks == 1)
    chore.forgive()
end
-- Afterwards it is a new punishment.
list, said = {painting(514, "me", 0, 0)}, {} run(100) assert(chore.state() == "guilty") run(50, "E") assert(heard("policajt7"))
run(50) run(50, "E") assert(context.money == paid - 500) run(2000) assert(shown == 1 and chore.holds())
-- Out of Brno, to the menu, out of the room: at once, and nothing is owed.
chore.release() list = {} free_again = nil assert(not chore.holds() and chore.export() == "" and chore.state() == nil)
run(3000) assert(chore.state() == nil and shown == nil)
washed(515) chore.reset() assert(not chore.holds() and chore.export() == "") run(3000) assert(chore.state() == nil)
blinks, fades, said, list = {}, {}, {}, {}

-- The effect without the game's one: what the camera shows is counted as the engine does,
-- and nothing of ours may be needed for the picture to come back.
context.PlayerCameraManager = {}
local function black()
    local last = fades[#fades]
    if not last then return 0 end
    local gone = (now - last.at) / 1000
    return gone >= last.s and 0 or last.from + (last.to - last.from) * gone / last.s
end
local function effect(ms)
    for _ = 1, ms // 10 do now = now + 10 local count = #fades blink.tick(now) for i = count + 1, #fades do fades[i].at = now end end
end
local function begin() fades = {} blink.start(context, now) for _, one in ipairs(fades) do one.at = now end end
library.broken = true
begin() effect(200) assert(not blink.dark(now) and black() > 0.4)
effect(140) while now % 10 > 0 do now = now + 1 end
effect(170) assert(blink.dark(now) and black() == 1, "changed in the dark")
effect(190) assert(black() > 0.9) effect(300) assert(black() < 0.7 and black() > 0) effect(500) assert(black() == 0 and not blink.on())
-- The script ends at any moment of it: the picture is back within a second.
for _, moment in ipairs({0, 100, 330, 400, 600, 800}) do begin() effect(moment) now = now + 1000 assert(black() == 0, "black at " .. moment) blink.reset() end
-- Another map, the connection lost or the mod switched off: at once.
begin() effect(400) blink.release() fades[#fades].at = now assert(black() == 0 and not blink.on())
-- No camera, no library, or the screen of the way to Brno: no waiting.
context.PlayerCameraManager = nil
begin() assert(blink.dark(now) and #fades == 0) blink.reset()
library, teleport = nil, true
begin() assert(blink.dark(now) and #fades == 0) teleport = false blink.reset()
-- And in the punishment: the outfit comes even without any effect.
context.money, payload.painting = 600, {}
list = {painting(4, "me", 0, 0)} where = police.standing[2] run(2000) run(50, "E") run(50) run(50, "E")
run(50) assert(shown == 1 and chore.busy() == 1)
-- The end in the middle leaves nothing behind.
chore.release() assert(chore.export() == "" and not blink.on())
-- The hands themselves: the bucket and the brush come and go together.
local ue, build, place = require("ghost_unreal"), require("brno_build"), require("brno_place")
local out = {}
local function thing(kind) local one = {kind = kind, SpotLight = {}} out[#out + 1] = one return one end
ue.valid = function(one) return one ~= nil and not one.gone end
ue.destroy = function(one) if one then one.gone = true end end
ue.spawn = function() return thing("bucket") end
ue.attach = function(one, _, pose) one.at = pose.point end
ue.xyz, ue.pyr = function(p) return p end, function(p) return p end
ue.get = function(one, name) if one and (name == "StaticMeshComponent" or name == "RootComponent") then return {} end return one and one[name] end
ue.call = function(one, name, p) if name == "K2_SetActorRelativeLocation" then one.at = {x = p.X, y = p.Y, z = p.Z} end return true end
place.origin = {x = 0, y = 0, z = 0}
package.loaded.brno_asset.get = function(path) return {path = path} end
build.model = function() return thing("brush") end
local function now_out(kind) local n, last = 0, nil for _, one in ipairs(out) do if one.kind == kind and not one.gone then n, last = n + 1, one end end return n, last end
local hands = {Pawn = {FirstPersonCamera = {}}}
local function hold(ms, busy) for _ = 1, ms // 20 do now = now + 20 real_hold({}, hands, {x = 0, y = 0, z = 0}, busy, now) end end
hold(20, 1)
local count, brush = now_out("brush")
assert(count == 1 and now_out("bucket") == 2, "in the same frame, with the water")
hold(3000, 1) assert(now_out("brush") == 1 and brush.at.z == kit.own.brush.rest.z and brush.at.y > 0, "at rest, low and to the right")
hold(100, 2) assert(brush.at.z > kit.own.brush.rest.z and brush.at.z < kit.own.brush.point.z - 3, "no jump")
hold(400, 2)
local low, high = math.huge, -math.huge
for _ = 1, 50 do hold(20, 2) low, high = math.min(low, brush.at.y), math.max(high, brush.at.y) end
assert(high - low > 12 and math.abs(brush.at.z - kit.own.brush.point.z) < 3.1, "it scrubs")
hold(400, 1) assert(not brush.gone and brush.at.z == kit.own.brush.rest.z)
hold(20, nil) assert(now_out("brush") == 0 and now_out("bucket") == 0, "both are gone")
hold(20, 1) assert(now_out("brush") == 1 and now_out("bucket") == 2) hold(20, nil)
-- And what the others see: a hanging arm that comes up to scrub.
local pose, look = kit.arm("other", 1, now)
assert(pose.rotation.pitch < -60 and pose.rotation.yaw == 0 and look.brush == kit.brush)
pose = kit.arm("other", 2, now + 100) assert(pose.rotation.pitch < -30)
pose = kit.arm("other", 2, now + 500) assert(math.abs(pose.rotation.pitch) <= 6)
pose = kit.arm("other", 1, now + 900) assert(pose.rotation.pitch < -60)
kit.release()
print("BisGhost chore harness passed")
