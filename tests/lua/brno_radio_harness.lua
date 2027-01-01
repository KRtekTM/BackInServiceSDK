-- The radio of the pyrotechnicians: at the right place of the programme, one part after another, quiet when it should be.
package.path = assert(arg[1]):match("^(.*[/\\])") .. "?.lua;" .. package.path
local function object(fields)
    local item = fields or {}
    function item:IsValid() return not self.dead end
    function item:GetAddress() return tostring(self) end
    return item
end
StaticFindObject = function() return nil end
FName = function(name) return name end
local ue, mushroom, recording = require("ghost_unreal"), require("ghost_mushroom"), require("ghost_recording")
local played, awaited, loads = {}, 0, 0
mushroom.empty = function() return object() end
ue.destroy = function(actor) if actor then actor.dead = true end end
recording.load = function(_, spec, _, near, far)
    assert(near == 600 and far == 1600, "the game makes it quieter with the distance")
    assert(awaited == 0, "only one recording is loaded at a time")
    loads = loads + 1
    local sound = {seconds = spec.seconds, component = object({AttenuationOverrides = {}}), place = 0, wait = 10}
    awaited = 1
    function sound.component:SetVolumeMultiplier(loud) self.loud = loud end
    function sound.component:Play() self.playing, sound.starts = true, 2 end
    function sound.component:IsPlaying() return self.playing == true end
    function sound.component:SetLowPassFilterEnabled(on) assert(self.playing and on) self.filtered = true end
    function sound.component:SetLowPassFilterFrequency(hz) assert(self.playing) self.hz = hz end
    function sound.component:Stop() self.playing = false end
    played[spec.file] = sound
    return sound
end
recording.waiting = function(sound)
    if sound.wave then return false end
    sound.wait = sound.wait - 1
    if sound.wait > 0 then return true end
    awaited = 0
    sound.wave = object()
    -- As in the game: a wave can be moved only when it really plays.
    function sound.wave:RewindPlaybackTime(at) if sound.starts == 0 then sound.place = at end end
    function sound.wave:SetVirtualizationMode(mode) self.silent = mode end
    function sound.wave:GetPlaybackTime() return sound.place end
    return true
end
local models = {}
dofile = function() return {point = {x = 10, y = 20, z = 30}, yaw = 5, pieces = {"return {}", "return {}"}} end
local function model() local actor = object() models[#models + 1] = actor return actor, object() end

local radio = require("brno_radio")
local START = 1700000000
START = START - START % 200
local now, show, talk, offset = 0, false, false, 5000
local base = {x = 0, y = 0, z = 0}
-- So many cm from it and so many degrees from where it looks.
local function at(away, turn)
    local yaw = math.rad(5 + turn)
    return {x = 10 + away * math.cos(yaw), y = 20 + away * math.sin(yaw), z = 30}
end
local eye = at(200, 0)
local a, b = {file = "a.wav", seconds = 70, start = 0}, {file = "b.wav", seconds = 130.004, start = 70}
local parts, payload = {a}, {}
local function room() return START + now / 1000 end
local function run(time)
    for _ = 1, math.floor(time / 0.02 + 0.5) do
        now = now + 20
        if now % 500 == 0 then
            payload = {generated_ms = room() * 1000 - offset, forager = {clock_offset_ms = offset, brno = {radio = parts and {loop = 200, parts = parts}}}}
        end
        for _, sound in pairs(played) do
            if sound.component.playing then
                if sound.starts > 0 then sound.starts = sound.starts - 1 else sound.place = sound.place + 0.02 end
                if sound.place >= sound.seconds then sound.component.playing = false end
            end
        end
        radio.tick(object(), base, "", model, payload, eye, show, talk, now)
    end
end
local function heard(file, wanted, what)
    local sound = played[file]
    assert(sound and sound.component.playing, what .. ": it does not play")
    assert(math.abs(sound.component.loud - wanted) < 0.02, what .. ": loudness " .. tostring(sound.component.loud))
end
local function placed(file, start) return math.abs(played[file].place - (room() - START - start) % 200) < 0.45 end

run(8)
assert(#models == 2, "the radio stands there")
heard("a.wav", radio.loud, "the first part")
assert(placed("a.wav", 0), radio.state())
assert(played["a.wav"].wave.silent == 1)

parts = {a, b}
run(37)
assert(loads == 2 and not played["b.wav"].component.playing, "it is ready before its turn")
run(26.5)
heard("b.wav", radio.loud, "the second part")
assert(placed("b.wav", 70) and not played["a.wav"].component.playing, "one follows the other")

show = true
run(2)
heard("b.wav", 0, "the fireworks")
run(10)
show = false
run(2)
heard("b.wav", radio.loud, "after the fireworks")
assert(placed("b.wav", 70), "meanwhile it went on")
talk = true
run(2)
heard("b.wav", radio.loud * radio.UNDER_TALK, "somebody talks")
talk = false

-- To the front it is loud, behind it quieter and duller; the distance in front is made by the game.
local function ear(away, turn)
    eye = at(away, turn)
    run(2)
    return played["b.wav"].component.loud / radio.loud * math.max(0, math.min(1, (radio.far - away) / (radio.far - radio.near)))
end
local heard_at = {[200] = {1, 0.725, 0.45}, [600] = {1, 0.725, 0.45}, [1000] = {0.6, 0.327, 0.054}, [1400] = {0.2, 0.1, 0}, [1800] = {0, 0, 0}}
for _, away in ipairs({200, 600, 1000, 1400, 1800}) do
    local row = {}
    for index, turn in ipairs({0, 90, 180}) do
        row[index] = ear(away, turn)
        assert(math.abs(row[index] - heard_at[away][index]) < 0.005, away .. " cm, " .. turn .. ": " .. row[index])
    end
    if arg[2] then print(string.format("%d m: front %.1f %%, side %.1f %%, back %.1f %%", away // 100, row[1] * 100, row[2] * 100, row[3] * 100)) end
end
assert(ear(150, 180) > 0.4, "well heard at the fence")
assert(played["b.wav"].component.filtered and math.abs(played["b.wav"].component.hz / radio.DULL_HZ - 1) < 0.04, "duller behind it")
-- Around it in two seconds and at once to the other side: never a jump.
local last = played["b.wav"].component.loud
local function smooth(limit) local loud = played["b.wav"].component.loud assert(math.abs(loud - last) <= limit, "a jump " .. loud - last) last = loud end
for turn = 180, 540, 4 do eye = at(150, turn) run(0.02) smooth(0.09) end
eye = at(200, 0)
run(2)
last = played["b.wav"].component.loud
eye = at(200, 180)
for _ = 1, 60 do run(0.02) smooth(0.13) end
eye = at(200, 0)
run(2)
assert(played["b.wav"].component.hz > 0.96 * radio.CLEAR_HZ)

-- What stopped or went astray is put right.
played["b.wav"].place = played["b.wav"].place - 9
run(2)
assert(placed("b.wav", 70))
played["b.wav"].component.playing = false
run(4)
heard("b.wav", radio.loud, "it goes on")
assert(placed("b.wav", 70))

-- Without the programme it is silent and nothing breaks.
parts = nil
run(2)
assert(not played["b.wav"].component.playing and radio.state():find("silent"))
parts = {{file = 5, seconds = "x"}}
run(2)
assert(radio.state():find("silent"))
payload = {}
radio.tick(object(), base, "", model, payload, eye, show, talk, now)

parts = {b}
run(3)
heard("b.wav", radio.loud, "again")
models[1].dead = true
run(4)
assert(#models == 3, "a lost piece is made again")
radio.release()
assert(not played["b.wav"].component.playing and models[2].dead and models[3].dead)
print("BisGhost Brno radio harness passed")
