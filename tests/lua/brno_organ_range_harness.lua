-- The barrel organ in Brno is heard only around it, also when its recording arrives in the very
-- moment the grinder begins to play.
package.path = assert(arg[1]):match("^(.*[/\\])") .. "?.lua;" .. package.path
local clock, LAG = 0, 1000
local function object(fields)
    local item = fields or {}
    function item:IsValid() return not self.dead end
    function item:GetAddress() return tostring(self) end
    return item
end
FName = function(name) return name end
local waves, coming, components = {}, {}, {}
local SECONDS = {music = 213.16, stop = 164, start = 80, line1 = 3, line2 = 4, line3 = 5}
local library = object()
function library:CreateRuntimeAudioImporter()
    local importer = object()
    function importer:ImportAudioFromFile(file) coming[#coming + 1] = {at = clock + LAG, file = file} end
    return importer
end
StaticFindObject = function(path)
    return path:find("RuntimeAudioImporter", 1, true) and library or path:find("AudioComponent", 1, true) and object() or nil
end
local ue, widget = require("ghost_unreal"), require("ghost_widget")
ue.find_all = function() return waves end
ue.destroy = function(actor) if actor then actor.dead = true end end
widget.create, widget.remove, widget.valid = function() return {} end, function() end, function() return true end
require("ghost_mushroom").empty = function()
    local actor = object()
    function actor:AddComponentByClass()
        -- What the engine has for a component nobody has told anything.
        local component = object({AttenuationOverrides = {bAttenuate = true, AttenuationShapeExtents = {X = 400}, FalloffDistance = 3600}, volume = 1})
        function component:SetSound(wave) self.wave = wave end
        function component:SetVolumeMultiplier(volume) self.volume = volume end
        function component:Stop() self.playing = false end
        -- The range is taken over when a sound begins and stays until it ends.
        function component:Play()
            local a = self.AttenuationOverrides
            self.playing, self.plays, self.played_at = true, (self.plays or 0) + 1, clock
            self.range = a.bAttenuate and {near = a.AttenuationShapeExtents.X, fall = a.FalloffDistance} or nil
            self.wave.since, self.wave.from = clock, 0
        end
        components[#components + 1] = component
        return component
    end
    return actor
end
local crank = object()
function crank:K2_SetActorLocationAndRotation() end
function crank:K2_SetActorRotation() end
local score = {long = 8, stop = 2, stopped = 1.9, start = 1, beats = {0, 0.5, 1, 1.5, 2, 2.5, 3, 3.5, 4, 4.5, 5, 5.5, 6, 6.5, 7, 7.5}, run = {}}
for index = 1, 16 do score.run[index] = 0.6 end
local plan = {axle = {x = 0, y = 0, z = 100}, yaw = 0, middle = {x = 0, y = 0}, turner = {x = 90, y = 0}, grinder = {x = 130, y = 0}, aside = {x = 170, y = 40}, crank = {}}
dofile = function(name) return name:find("doby") and score or plan end

local organ, specs, hush, x, payload = nil, {}, true, 11000, {}
for name, seconds in pairs(SECONDS) do specs[name] = {file = name, seconds = seconds} end
local function step()
    clock = clock + 20
    if payload.forager and payload.forager.brno.organ_room then payload.forager.brno.organ_room.age = payload.forager.brno.organ_room.age + 0.02 end
    for index = #coming, 1, -1 do
        if clock >= coming[index].at then
            local wave = object({Duration = SECONDS[coming[index].file], file = coming[index].file})
            function wave:GetPlaybackTime() return self.since and self.from + (clock - self.since) / 1000 or 0 end
            function wave:RewindPlaybackTime(at) self.since, self.from = clock, at end
            function wave:SetVirtualizationMode() end
            waves[#waves + 1] = wave
            table.remove(coming, index)
        end
    end
    if type(hush) == "number" and #waves > 0 then hush = hush > 0 and hush - 1 end
    organ.tick(object(), object(), {x = 0, y = 0, z = 0}, "", function() return crank end, {x = x, y = 0, z = 0}, specs, payload, 1000 + clock / 1000, hush ~= false, false, clock, 0.02)
end
local function run(seconds) for _ = 1, seconds * 50 do step() end end
local function start(waits)
    if organ then organ.release() end
    waves, coming, components, clock, x = {}, {}, {}, 0, 11000
    package.loaded.brno_organ = nil
    organ, hush = require("brno_organ"), waits
end
-- The volume of the script and the even fall of the game, together.
local function heard(at)
    x = at
    run(0.2)
    local loudest
    for _, component in ipairs(components) do
        if component.playing and component.wave.file == "music" then
            local range = component.range
            loudest = component.volume * (range and math.max(0, math.min(1, 1 - (at - range.near) / range.fall)) or 1)
        end
    end
    return assert(loudest, "the music does not play")
end
local function check(what)
    local list = {}
    -- From far away to near, for he stops when somebody comes to him.
    for _, metres in ipairs({124, 57, 30, 22, 15, 10, 4}) do list[metres] = heard(metres * 100) end
    for _, metres in ipairs({124, 57, 30, 22}) do assert(list[metres] < 0.001, string.format("%s: at %d m there is still %.3f of the organ", what, metres, list[metres])) end
    assert(list[4] > 0.65 and list[4] > list[10] and list[10] > list[15] and list[15] > 0.2, what .. ": loud at the instrument")
end

-- The recording of the music comes just when he begins: it must not be without a range.
LAG = 300
for frames = 1, 12 do
    start(frames)
    run(6)
    assert(hush == false)
    for _, component in ipairs(components) do
        if component.playing and component.wave.file == "music" then
            assert(component.range, "the music plays without a range, so over the whole square")
            assert(component.wave.bLooping, "the music would end")
        end
    end
end
LAG = 1000
-- Somebody comes during the evening and the grinder begins when it is over.
start(true)
run(5)
hush = false
run(3)
check("after the evening")
-- Out of the range it goes on, so whoever returns hears it from its place.
heard(11000)
run(5)
assert(heard(700) > 0.4, "after a walk")

-- The same at another player's, who comes later to a room where the crank has been turned for a while.
start(true)
run(5)
payload = {modes = {multiplayer = true}, forager = {brno = {organ = {}, organ_room = {id = 2 ^ 52 // 1, who = "player", turn = true, beat = 5, line = 0, age = 10, by = "b"}}}}
hush = false
run(3)
check("in a room")

-- The recordings come long after somebody began to turn.
local function music()
    for _, component in ipairs(components) do if component.wave and component.wave.file == "music" then return component end end
end
local function in_place(what)
    local one = assert(music(), what .. ": no recording")
    assert(one.playing and one.plays == 1, what .. ": it plays once, not " .. tostring(one.plays))
    assert(one.volume > 0.5 and one.range and one.range.near == 250 and one.range.fall == 1950, what .. ": loud, with its range")
    assert(one.wave.bLooping, what .. ": the music would end")
    local wrong = (one.wave:GetPlaybackTime() - organ.at(clock) + 4) % 8 - 4
    assert(math.abs(wrong) < 0.06, string.format("%s: %.2f s from its place", what, wrong))
end
local function turning(who, age, by)
    return {modes = {multiplayer = true}, forager = {brno = {organ = {}, organ_room = {id = 2 ^ 52 // 1, who = who, turn = true, beat = 5, line = 0, age = age, by = by}}}}
end
for _, lag in ipairs({700, 3000, 3700, 4400, 5100, 5800, 6500, 7200}) do
    for _, room in ipairs({false, "grinder", "player"}) do
        LAG = lag
        start(false)
        payload = room and turning(room, 10, "b") or {}
        run(lag / 1000 - 0.1)
        assert(not organ.state():find("still") and not music(), organ.state())
        -- At most two seconds are waited for the end, never begun in them.
        local began
        for _ = 1, 150 do
            step()
            local one = music()
            if one and one.plays and not began then
                began = organ.at(clock)
                assert(began <= 6 or began > 7.85, "begun just before the end")
            end
        end
        assert(began, "the organ stays silent though he turns")
        in_place("late by " .. lag)
        run(20)
        in_place("late by " .. lag .. ", after a while")
    end
end
-- He has let go meanwhile, or lets go in that very moment; and the evening began.
LAG = 3000
for _, way in ipairs({"let go", "evening"}) do
    for frames = -40, 60, 4 do
        start(false)
        payload = turning("player", 10, "b")
        run(3 + frames * 0.02)
        if way == "evening" then hush = true
        else
            local room = payload.forager.brno.organ_room
            room.id, room.turn, room.beat, room.age = room.id + 1, false, organ.next_beat(organ.at(clock) + 0.12), 0
        end
        local since = clock
        run(5)
        assert(organ.state():find("still"), organ.state())
        local one = music()
        assert(one and not one.playing and (one.plays or 0) <= 1, way .. ": nothing plays")
        assert(not one.plays or one.played_at <= since, way .. ": it does not begin any more")
        if way == "evening" then hush = false payload = {} run(4) assert(one.playing and one.volume > 0.5, "and after it he plays again") end
    end
end
-- What never comes is not asked for all the time.
LAG, payload = 1e9, {}
start(false)
for _ = 1, 3000 do step() end        -- a minute
assert(not music() and organ.state():find("turning") and #coming < 16, "asked for " .. #coming .. " times")

-- No messages come from the SDK for a while. The organ goes on from the same place, whoever has
-- changed it last; what changes meanwhile or right after counts at once.
LAG = 300
local count                               -- how many times the music began
local function begun(room)
    start(false)
    payload = room
    run(6)
    x = 1000
    run(1)
    local one = music()
    local play = one.Play
    count = 0
    function one:Play() count = count + 1 play(self) end
    return one
end
local function silent(seconds)
    local longest, quiet = 0, 0
    for _ = 1, seconds * 50 do
        step()
        local one = music()
        quiet = one.playing and one.volume > 0.5 and 0 or quiet + 0.02
        longest = math.max(longest, quiet)
    end
    return longest
end
local function in_time(room, what)
    local wrong = (organ.at(clock) - organ.place(room.beat, room.age) + 4) % 8 - 4
    assert(math.abs(wrong) < 0.06, string.format("%s: %.2f s from the others", what, wrong))
    local one = music()
    wrong = (one.wave:GetPlaybackTime() - organ.at(clock) + 4) % 8 - 4
    assert(math.abs(wrong) < 0.06, what .. ": the recording is elsewhere")
end
for _, who in ipairs({"grinder", "player"}) do
    for _, seconds in ipairs({3, 10, 0.04, 60}) do
        local full = turning(who, 10, "b")
        local room = full.forager.brno.organ_room
        begun(full)
        in_time(room, "before")
        payload = {}
        assert(silent(seconds) == 0, who .. ": silent when messages do not come for " .. seconds .. " s")
        room.age = room.age + seconds
        in_time(room, "meanwhile")
        payload = full
        assert(silent(5) == 0 and count == 0, "and nothing begins anew when they come again")
        in_time(room, "after")
    end
end
-- With the time of the message, as the SDK sends it: its age is of that moment and it may be read many times.
do
    local full = turning("grinder", 10, "b")
    local room = full.forager.brno.organ_room
    begun(full)
    full.generated_ms = 1
    for _ = 1, 100 do step() room.age = room.age - 0.02 end
    assert(silent(1) == 0)
end
-- He was sent away, somebody took the crank or the evening began while nothing came.
do
    local full = turning("grinder", 10, "b")
    local room = full.forager.brno.organ_room
    begun(full)
    payload = {}
    run(3)
    room.id, room.turn, room.beat, room.age = room.id + 1, false, 0, 2
    payload = full
    run(0.7)
    assert(not organ.state():find("turning"), "he stops at once: " .. organ.state())
    run(3)
    assert(organ.state():find("still"))
    payload = {}
    run(20)
    assert(organ.state():find("still") and not organ.export():find('"turn":true'), "only the room can send him back")
    room.id, room.who, room.turn, room.beat, room.age = room.id + 1, "player", true, 5, 4
    payload = full
    run(2)
    in_time(room, "taken by somebody")
    payload = {}
    run(1)
    hush = true
    run(4)
    assert(organ.state():find("still"), "the evening does not wait for messages")
    hush = false
    run(2)
    assert(organ.state():find("turning"))
    -- An older message does not bring back what was before it, but another room may count from less.
    local old = turning("grinder", 100, "b")
    payload = full
    run(1)
    old.forager.brno.organ_room.id, old.forager.brno.organ_room.turn = room.id - 1, false
    payload = old
    run(1)
    assert(organ.state():find("turning"), "an older state")
    run(5)
    assert(organ.state():find("still"), "but not for ever")
end
-- This computer has sent him away itself, before the message or while nothing came.
for _, early in ipairs({true, false}) do
    local full = turning("grinder", 10, "b")
    local room = full.forager.brno.organ_room
    begun(full)
    if early then x = 200 run(0.5) end
    payload = {}
    if not early then run(1) x = 200 end
    run(8)
    local id = tonumber(organ.export():match('"id":(%d+),"who":"grinder","turn":false'))
    assert(id and organ.state():find("still"), organ.state())
    x = 1000
    run(15)
    assert(organ.state():find("still"), "he does not begin without the room")
    -- The room hears it a while after the messages are back.
    payload = full
    run(1)
    assert(organ.state():find("still") and tonumber(organ.export():match('"id":(%d+)')) == id, "what was done here is told again")
    room.id, room.turn, room.age, room.by = id, false, 0, "me"
    run(2)
    assert(organ.state():find("still"))
    run(9)
    id = tonumber(organ.export():match('"id":(%d+),"who":"grinder","turn":true'))
    assert(id, "then he comes back")
    room.id, room.turn, room.beat, room.age = id, true, 7, 0
    run(3)
    assert(organ.state():find("turning"), "and plays")
    payload = {}
    assert(silent(10) == 0, "his own change is kept too")
end
-- Not for ever: the SDK has ended, there is no room any more, or he has left Brno.
do
    local full = turning("player", 10, "b")
    begun(full)
    payload = {}
    run(119)
    assert(silent(10) > 1, "after two minutes it is no longer true")
    begun(turning("player", 10, "b"))
    payload = {modes = {multiplayer = false}, forager = {brno = {}}}
    assert(silent(3) > 1, "no room, no state of it")
    begun(turning("player", 10, "b"))
    payload = {modes = {multiplayer = true}, forager = {brno = {}}}
    assert(silent(3) > 1, "a room where nobody has touched it")
    begun(turning("player", 10, "b"))
    organ.release()
    components, waves, coming, payload, x = {}, {}, {}, {}, 1000
    run(6)
    assert(organ.state():find("turning"))
    assert(math.abs((organ.at(clock) - organ.place(1, (1000 + clock / 1000) % 8) + 4) % 8 - 4) < 0.06, "whoever comes again begins anew")
end
print("BisGhost Brno organ range harness passed")
