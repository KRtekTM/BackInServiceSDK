-- The barrel organ in Brno: held, let go and gone on with, the grinder who makes room, and
-- what is taken over from the room.
package.path = assert(arg[1]):match("^(.*[/\\])") .. "?.lua;" .. package.path
local function object(fields)
    local item = fields or {}
    function item:IsValid() return not self.dead end
    function item:GetAddress() return tostring(self) end
    return item
end
StaticFindObject = function() return nil end
FName = function(name) return name end
local ue, mushroom, recording, widget = require("ghost_unreal"), require("ghost_mushroom"), require("ghost_recording"), require("ghost_widget")
local shown, played = {}, {}
mushroom.empty = function() return object() end
ue.destroy = function(actor) if actor then actor.dead = true end end
widget.create = function(_, text) local label = {text = text} shown[label] = true return label end
widget.remove = function(label) if label then shown[label] = nil end end
widget.valid = function(label) return label ~= nil and shown[label] == true end
recording.usable = function(spec) return spec ~= nil end
recording.load = function(_, spec)
    local sound = {name = spec, seconds = 3, component = object({AttenuationOverrides = {}})}
    -- As in the game: whatever is asked of a wave before it really plays is lost, for it begins at zero.
    function sound.component:SetVolumeMultiplier(loud)
        if loud > 0.1 and (self.loud or 0) < 0.1 then sound.at = sound.place end
        self.loud = loud
    end
    -- A silent sound is not played at all, unless its wave is told to.
    function sound.component:Play() self.playing, sound.waits = (self.loud or 0) > 0 or sound.wave.silent == 1, 2 end
    function sound.component:Stop() self.playing = false end
    sound.wave = object()
    sound.place = 0
    function sound.wave:RewindPlaybackTime(at) sound.place = at end
    function sound.wave:SetVirtualizationMode(mode) self.silent = mode end
    function sound.wave:GetPlaybackTime() return sound.place end
    function sound.hear()
        if not sound.component.playing then return end
        if sound.waits > 0 then
            sound.waits = sound.waits - 1
            if sound.waits == 0 then sound.place = 0 end
        else sound.place = sound.place + 0.02 end
    end
    played[spec] = sound
    return sound
end
recording.waiting = function() return false end
local score = {long = 8, stop = 2, stopped = 1.9, start = 1, beats = {0, 0.5, 1, 1.5, 2, 2.5, 3, 3.5, 4, 4.5, 5, 5.5, 6, 6.5, 7, 7.5}, run = {}}
for index = 1, 16 do score.run[index] = 0.6 end
local plan = {axle = {x = 0, y = 0, z = 100}, yaw = 0, middle = {x = 0, y = 0}, turner = {x = 90, y = 0}, grinder = {x = 130, y = 0}, aside = {x = 170, y = 40}, crank = {}}
dofile = function(name) return name:find("doby") and score or plan end

local organ = require("brno_organ")
local specs = {music = "music", stop = "stop", start = "start", line1 = "line1", line2 = "line2", line3 = "line3"}
local now, seconds, held, payload, player, crank = 0, 1003, false, {}, {x = 5000, y = 0, z = 0}, object()
function crank:K2_SetActorLocationAndRotation() end
function crank:K2_SetActorRotation(turn) self.roll = turn.Roll end
local context = object()
function context:IsInputKeyDown() return held end
local hush, quiet, rested = false, false, nil
local function run(time)
    for _ = 1, math.floor(time / 0.02 + 0.5) do
        now, seconds = now + 20, seconds + 0.02
        for _, room in ipairs({payload.forager and payload.forager.brno.organ_room}) do room.age = room.age + 0.02 end
        for _, name in ipairs({"music", "stop", "start"}) do if played[name] then played[name].hear() end end
        organ.tick(object(), context, {x = 0, y = 0, z = 0}, "", function() return crank end, player, specs, payload, seconds, hush, quiet, now, 0.02, rested)
    end
end
local function near(a, b, what) assert(math.abs(a - b) < 0.05, string.format("%s: %s instead of %s", what, tostring(a), tostring(b))) end
local function music_true(what)
    local music = played.music
    assert(music.component.playing and music.component.loud > 0.5, what .. ": the music is not heard")
    local wrong = (music.place - organ.at(now) + 4) % 8 - 4
    assert(math.abs(wrong) < 0.09, string.format("%s: the recording is %.2f s from its place", what, wrong))
end
local function text(part) for label in pairs(shown) do if label.text:find(part, 1, true) then return true end end return false end

run(3)
assert(organ.state():find("turning"), organ.state())
near(organ.at(now), organ.place(1, seconds % 8), "the grinder plays by the clock of the room")
music_true("the grinder")
assert(organ.grinder(now) and crank.roll and played.music.wave.bLooping)

player.x = 200
run(1)
assert(organ.export():find('"who":"grinder","turn":false,"beat":%d+,"line":1'), organ.export())
run(3)
assert(organ.state():find("still") and not organ.grinder(now) and not played.music.component.playing and not played.stop.component.playing)
assert(text("Poď si to zkusit") and played.line1.component.playing and organ.busy())
run(4)
assert(not text("Poď si to zkusit"), "the line is said once")

-- The player takes the crank, lets go and goes on where it stopped.
player.x = 90
run(0.1)
assert(text("držet kliku"))
local rest = organ.rest()
held = true
run(0.2)
assert(not text("držet kliku") and organ.state():find("starting") and played.start.component.playing)
near(played.start.at, rest - 1, "the recording of the beginning at this beat")
run(0.62)
assert(organ.state():find("turning") and not organ.grinder(now))
near(organ.at(now), (score.beats[rest % 16 + 1] + 0.1) % 8, "after the first beat comes the second")
assert(organ.export():find('"who":"player","turn":true'))
music_true("the player")
run(2.03)
held = false
run(0.02)
local beat = tonumber(organ.export():match('"turn":false,"beat":(%d+)'))
run(0.6)
assert(organ.state():find("stopping") and math.abs(played.stop.at - (beat - 1) * 2) < 0.05)
held = true
run(1)
assert(organ.state():find("stopping"), "first the air runs out")
run(1.1)
assert(organ.state():find("starting"))
near(played.start.at, (beat + 1) % 16, "two beats were still heard")
held = false
run(4)
assert(organ.state():find("still"), "a short pull")

-- They leave: the grinder waits a little and goes on; the next one hears another line.
player.x = 700
run(5)
assert(organ.state():find("still"))
local before = organ.rest()
run(2.3)
assert(organ.grinder(now) and organ.state():find("starting"))
near(played.start.at, before - 1, "from where they stopped")
run(5)
player.x = 200
run(3.5)
assert(text("Co čučíš?"), "the lines take turns")

-- The evening stops everything and nobody can turn.
player.x = 700
run(20)
assert(organ.grinder(now))
hush = true
run(3)
player.x = 90
held = true
run(1)
assert(organ.state():find("still") and not text("držet kliku"))
hush, held = false, false
player.x = 5000
run(12)
assert(organ.state():find("turning"), "after the evening he plays again")

-- What another player of the room does.
-- The recordings come under a name of their own: nobody in the room has touched the crank yet.
payload = {modes = {multiplayer = true}, forager = {brno = {organ = {music = {}}}}}
run(0.1)
payload = {modes = {multiplayer = true}, peers = {{motion = {1, 0, 0, 0, 50, 0, 0, 0, 0, 0}}},
    forager = {brno = {organ = {music = {}}, organ_room = {id = 2 ^ 52 // 1, who = "player", turn = true, beat = 5, line = 0, age = 10, by = "b"}}}}
run(6)
assert(organ.state():find("turning") and not organ.grinder(now))
near(organ.at(now) % 8, organ.place(5, payload.forager.brno.organ_room.age) % 8, "who comes late hears the same place")
player.x = 90
held = true
run(1)
assert(text("Zrovna točí někdo jiný") and not organ.export():find('"who":"player","turn":true'))
held = false
payload.forager.brno.organ_room = {id = 2 ^ 52 // 1 + 1, who = "player", turn = false, beat = 0, line = 0, age = 0, by = "b"}
player.x = 5000
run(12)
assert(organ.state():find("still"), "the other player still stands there")
-- The same told by the pipe, where the place has a name.
local function stands(x, y) payload.peers = {{player_avatar = {mode = "onfoot", world_position = {x = x, y = y, z = 0}}}} end
local quiet_so_far = organ.export()
stands(50, 0)
run(12)
assert(organ.state():find("still") and organ.export() == quiet_so_far, "the pipe is not understood")
-- Who is in his train, has no place yet or has just gone elsewhere is not there.
payload.peers = {{motion = {1, 0, 0, 0, 1e9, 1e9, 1e9, 1e9, 1e9, 1e9}}, {motion = {1, 0, 0, 0, 9000, 0, 0, 0, 0, 0}}, {player_avatar = {mode = "cab"}}, {}}
run(7.5)
assert(organ.export() ~= quiet_so_far and organ.export():find('"who":"grinder","turn":true'), "nobody is there any more")
assert(organ.state():find("still") and organ.grinder(now), "he waits by the crank for what the room says")
run(4)
assert(organ.state():find("still") and not organ.grinder(now), "the room knows of somebody there: he steps aside again")
local asked = organ.export():match('"id":(%d+)')
run(8)
local again = organ.export():match('"id":(%d+)')
assert(again ~= asked and organ.state():find("still"), "he asks again after a while")
payload.forager.brno.organ_room = {id = math.tointeger(again), who = "grinder", turn = true, beat = 7, line = 0, age = 0, by = "a"}
run(3)
assert(organ.state():find("turning") and organ.grinder(now), "the room agrees")

-- Caught and let go again and again in the middle of the song it never goes back.
payload = {}
player.x = 200
run(12)
player.x = 90
local function beats_on(from, to) return (to - from) % 16 end
for time = 1, 6 do
    local from = organ.rest()
    held = true
    run(0.9 + 0.17 * time)
    assert(played.start.at and math.abs(played.start.at - (from - 1)) < 0.05, "the beginning of beat " .. from .. ": " .. played.start.at)
    music_true("pull " .. time)
    held = false
    run(3)
    assert(organ.state():find("still"))
    local on = beats_on(from, organ.rest())
    assert(on >= 3 and on <= 7, "pull " .. time .. " went " .. on .. " beats on")
end

-- The window of the game comes back to the front and all sounds begin anew.
held = true
run(1.5)
played.music.place = (organ.at(now) + 3) % 8
run(0.1)
music_true("after another window")
held = false
run(3)

-- Whoever leaves the square with the crank in his hand finds the music where he left it.
held = true
run(1.5)
local left = organ.next_beat(organ.at(now))
organ.release()
held, player.x = false, 90
run(1)
assert(organ.state():find("still") and beats_on(left, organ.rest()) == 2, "after a journey: " .. left .. " and " .. organ.rest())

-- Who only stands there and does not turn for a minute hears the grinder again.
local function fresh(x)
    organ.release()
    package.loaded.brno_organ = nil
    organ = require("brno_organ")
    payload, player.x, held, hush, rested = {}, x, false, false, nil
    seconds = 1003
    run(2)
end
fresh(5000)
player.x = 300
run(3)
assert(organ.state():find("still") and text("Poď si to zkusit"))
local stopped = organ.rest()
run(52)
assert(organ.state():find("still") and not organ.grinder(now), "not yet a minute")
run(4)
assert(organ.state():find("still") and organ.grinder(now), "he sets off")
run(6)
assert(organ.state():find("turning") and organ.export():find('"who":"grinder","turn":true'))
near(played.start.at, stopped - 1, "from where it stopped")
run(60)
assert(organ.state():find("turning"), "standing there does not stop him again")
player.x = 90
run(3)
assert(organ.state():find("turning") and text("držet kliku"), "not even at the crank, but it is offered")
held = true
run(0.3)
assert(organ.export():find('"who":"grinder","turn":false,"beat":%d+,"line":0') and not organ.export():find("player"), "first he steps aside")
run(4)
assert(organ.state():find("turning") and organ.held() and not organ.busy(), "then the player turns, without being invited")
run(70)
assert(organ.held(), "no minute runs while somebody turns")
held = false
run(50)
assert(organ.state():find("still"))
run(30)
assert(organ.state():find("still") and not organ.grinder(now), "somebody stands on his place")
player.x = 300
run(2)
assert(organ.state():find("still") and organ.grinder(now), "now he can go there")
run(4)
assert(organ.state():find("turning"))
player.x = 5000
run(1)
player.x = 300
run(3)
assert(organ.state():find("still") and text("Co čučíš?"), "who has come back is invited again")

-- The evening does not count to the minute.
run(30)
hush, rested = true, 0
run(60)
hush = false
for _ = 1, 50 do rested = rested + 1 run(1) end
assert(organ.state():find("still"))
for _ = 1, 15 do rested = rested + 1 run(1) end
assert(organ.state():find("turning"))

local evening, sounds = require("brno_evening"), {bells = {seconds = 60}, fanfare = {seconds = 20}}
for _, hour in ipairs({0, 12, 19.99, 20, 20.01, 20.05, 20.2, 21, 23.9}) do
    local over = evening.over(hour * 3600, sounds)
    assert((over == 0) == evening.interrupts(hour * 3600, sounds) and (over == nil) == (hour < 20), "the evening at " .. hour)
end

-- With the songs it is over after the applause, and as before when their recording does not come.
do
    local plan, sing = require("brno_act_plan"), require("brno_sing")
    sounds.song = {seconds = plan.S.ends + 9}
    local bells = 72000 + evening.plan(sounds).over
    local ends = bells + sing.AFTER_S + plan.S.ends + sing.APPLAUSE_S
    assert(evening.over(bells + 1, sounds) == 0 and evening.over(ends - 0.1, sounds) == 0 and math.abs(evening.over(ends + 5, sounds) - 5) < 1e-6)
    evening.reset()
    assert(evening.over(bells + 1, sounds, 1000) == 0, "it may still come")
    assert(math.abs(evening.over(bells + 13, sounds, 13000) - 13) < 1e-6, "he does not wait for songs nobody hears")
    evening.reset()
end

-- Two in one room: one lets him wait, the other comes later. This is the game of the other one.
fresh(5000)
payload = {modes = {multiplayer = true}, peers = {{motion = {1, 0, 0, 0, 300, 0, 0, 0, 0, 0}}},
    forager = {brno = {organ = {music = {}}, organ_room = {id = 2 ^ 52 // 1 + 90, who = "grinder", turn = false, beat = 5, line = 2, age = 0, by = "b"}}}}
run(50)
assert(organ.state():find("still"))
run(11)
local start = math.tointeger(organ.export():match('"id":(%d+),"who":"grinder","turn":true'))
assert(start, "whoever is far away sends him back as well")
payload.forager.brno.organ_room = {id = start, who = "grinder", turn = true, beat = 7, line = 0, age = 0, by = "a"}
run(3)
assert(organ.state():find("turning"))
player.x = 300
run(1)
assert(organ.export():find('"who":"grinder","turn":false,"beat":%d+,"line":3'), "the one who has just come is invited: " .. organ.export())

player.x, held = 90, false
organ.release()
assert(next(shown) == nil)
print("BisGhost Brno organ harness passed")
