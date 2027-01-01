-- How the recordings of the evening keep up with the clock of the game: a sketch never jumps
-- inside a sentence, a sound is not moved for one stuck frame, who comes late hears the right place.
package.path = assert(arg[1]):match("^(.*[/\\])") .. "?.lua;" .. package.path
local function object(fields)
    local item = fields or {}
    function item:IsValid() return not self.dead end
    function item:GetAddress() return tostring(self) end
    return item
end
StaticFindObject = function() return nil end
local ue, mushroom, recording = require("ghost_unreal"), require("ghost_mushroom"), require("ghost_recording")
local now, sound = 0, nil
mushroom.empty = function() return object() end
ue.destroy = function(actor) if actor then actor.dead = true end end
recording.waiting = function() return false end
recording.again = function() return false end
recording.load = function(_, spec)
    sound = {spec = spec, component = object({AttenuationOverrides = {}}), moves = {}, place = 0}
    local mine = sound
    function sound.component:SetVolumeMultiplier(loud) self.loud = loud end
    function sound.component:AdjustVolume(_, level) self.turned = level end
    function sound.component:Play() mine.began, mine.place = now, 0 end
    function sound.component:FadeOut() mine.began = nil end
    sound.wave = object({
        GetPlaybackTime = function() return mine.began and mine.place + (now - mine.began) / 1000 or 0 end,
        RewindPlaybackTime = function(self, at)
            mine.moves[#mine.moves + 1] = {at = self:GetPlaybackTime(), to = at, now = now, loud = mine.component.loud * (mine.component.turned or 1)}
            mine.place, mine.began = at, now
        end})
    return sound
end
local evening, plan = require("brno_evening"), require("brno_act_plan")

-- The second of the day at which sketch ``name`` begins.
local function begins(name)
    for second = 0, 86399 do
        local found, since = evening.act(second)
        if found == name and since >= 0 and since < 1 then return second - since end
    end
end
-- Plays ``spec`` from ``from`` to ``to`` (seconds of the day). ``slips`` = {[when] = by how much the clock jumps}.
local function play(sounds, from, to, slips)
    evening.release()
    now, sound = now + 1000, nil
    local start, shift, longest = now, 0, 0
    while true do
        local real = from + (now - start) / 1000
        for when, by in pairs(slips or {}) do if real >= when then shift, slips[when] = shift + by, nil end end
        local seconds = real + shift
        if real > to then break end
        evening.tick(object(), {}, sounds, {x = 0, y = 0, z = 0}, {x = 0, y = 0, z = 0}, {seconds = seconds, day = 1}, now)
        now = now + 16
    end
    return shift
end
local function heard(moves)
    local list = {}
    for _, move in ipairs(moves) do if move.loud > 0.01 then list[#list + 1] = move end end
    return list
end
local function in_words(name, at)
    for _, line in ipairs(plan[name].lines) do if at > line[1] - 0.1 and at < line[2] + 0.1 then return true end end
end

for _, name in ipairs({"A", "B"}) do
    local start, sounds = begins(name), {["sketch" .. name] = {file = "a.ogg", seconds = plan[name].ends + 2}}
    play(sounds, start - 1, start + 50)
    assert(#sound.moves == 0 and sound.component.loud == 1, name .. " plays by itself")
    -- A stuck clock in the middle of any sentence, in either way: moved once, between the words.
    for _, line in ipairs(plan[name].lines) do
        for _, slip in ipairs({-0.3, 0.3}) do
            local at = (line[1] + line[2]) / 2
            if at < 40 then
                play(sounds, start - 1, start + at + 15, {[start + at] = slip})
                assert(#sound.moves == 1, name .. " " .. at .. " moved " .. #sound.moves)
                local move = sound.moves[1]
                assert(not in_words(name, move.at) and not in_words(name, move.to) and move.at > line[2], name .. " jumps in a word at " .. move.at)
                assert(math.abs(move.to - move.at - slip) < 0.05)
            end
        end
    end
    -- A clock that really jumps is followed soon, also into a sentence.
    for _, slip in ipairs({-5, 5}) do
        play(sounds, start - 1, start + 30, {[start + 18] = slip})
        assert(#sound.moves == 1, #sound.moves)
        assert(math.abs(sound.moves[1].to - sound.moves[1].at - slip) < 0.05 and sound.moves[1].at < 18 + 2.5, sound.moves[1].at)
    end
    -- Who comes in the middle of a sentence hears the right place at once and nothing before it.
    play(sounds, start + 18, start + 19)
    assert(#sound.moves >= 1 and #heard(sound.moves) == 0 and sound.component.loud == 1)
    assert(math.abs(sound.wave.GetPlaybackTime() - 19) < 0.05, sound.wave.GetPlaybackTime())
end
-- What was heard on 29 December: the word that ends at 20.39 is not said twice.
do
    local start = begins("A")
    play({sketchA = {file = "a.ogg", seconds = 60}}, start - 1, start + 25, {[start + 19] = -0.2})
    assert(#sound.moves == 1 and sound.moves[1].to > 20.45 and sound.moves[1].at < 21.25, sound.moves[1] and sound.moves[1].at)
end

-- The songs: with their recording his own song is quiet; one that does not come is awaited for ten seconds.
do
    play({song = {file = "a.ogg", seconds = 90}}, 43000, 43001)
    assert(evening.sings(now) and evening.sings(now + 60000))
    local wave = sound.wave
    sound.wave = nil
    assert(evening.sings(now) and evening.sings(now + 9000) and not evening.sings(now + 10001), "he is not silent for ever")
    sound.wave = wave
    assert(evening.sings(now + 11000), "it came late")
    evening.release()
    assert(evening.sings(now) and not evening.sings(now + 10001), "nothing could be loaded")
end

-- The bells: moved for a difference that lasts, not for one that is gone after 300 ms.
local bells, twelve = {hours = {file = "a.ogg", seconds = 43}}, 12 * 3600
play(bells, twelve - 1, twelve + 20)
assert(#sound.moves == 0, #sound.moves)
play(bells, twelve - 1, twelve + 20, {[twelve + 5] = 0.4})
assert(#sound.moves == 0, "a bell is never said twice")
for tenth = 0, 19 do
    local at = twelve + 5 + tenth / 10
    play(bells, twelve - 1, twelve + 20, {[at] = 0.4, [at + 0.25] = -0.4})
    assert(#sound.moves == 0, "one stuck frame moved the bells")
end
-- The music of the evening never jumps where it is heard: not after a stop of the game, not when the
-- clock goes back a little. The picture goes after it instead, never backwards.
do
    local sky, sounds = require("brno_sky"), {show = {file = "a.ogg", seconds = 280}}
    local begins, times = 72000 + evening.plan(sounds).show, {}
    local tick, prepare = sky.tick, sky.prepare
    sky.tick = function(t) times[#times + 1] = t end
    sky.prepare = function() return true end
    for _, slip in ipairs({-3, -1, -0.3, -0.1, 0.1, 0.3, 1}) do
        times = {}
        play(sounds, begins - 1, begins + 80, {[begins + 20] = slip})
        assert(#sound.moves == 0, "moved for " .. slip)
        for n = 2, #times do
            local step = times[n] - times[n - 1]
            assert(step >= 0 and step < 0.05, "the picture jumped by " .. step)
        end
        -- What is seen goes with what is heard.
        assert(math.abs(times[#times] - sound.wave:GetPlaybackTime()) < 0.16, slip .. " picture off by " .. times[#times] - sound.wave:GetPlaybackTime())
    end
    -- The clock is set: over there in silence, and loud again after it.
    for _, slip in ipairs({-15, 4, 40}) do
        play(sounds, begins - 1, begins + 80, {[begins + 20] = slip})
        assert(#sound.moves >= 1 and #heard(sound.moves) == 0 and sound.component.turned == 1, "heard the jump of " .. slip)
        assert(math.abs(sound.wave:GetPlaybackTime() - 80 - slip) < 0.2)
    end
    -- Who comes in the middle.
    play(sounds, begins + 100, begins + 105)
    assert(#heard(sound.moves) == 0 and math.abs(sound.wave:GetPlaybackTime() - 105) < 0.2)
    sky.tick, sky.prepare = tick, prepare
end
-- The lamps go down in twenty seconds before the fireworks and up again after them, by the
-- clock alone, never in a jump.
do
    local sounds = {bells = {seconds = 24}, fanfare = {seconds = 12}}
    local begins, length = 72000 + evening.plan(sounds).show, require("brno_show").LENGTH_S
    local last = 1
    for tenth = 0, 864000 do
        local second = tenth / 10
        local dim = evening.dims(second, sounds, 0.3)
        assert(math.abs(dim - last) <= 0.011 and dim >= 0.3 and dim <= 1, "a jump at " .. second)
        if second >= begins and second <= begins + length then assert(dim == 0.3, "not down in the show") end
        if second <= begins - 20 or second >= begins + length + 20 then assert(dim == 1, "down at " .. second) end
        last = dim
    end
end
-- The bells after the fireworks are heard at 223.0 s of the show: after the last embers (222 s), three
-- seconds after the music has faded for the ear. The songs, the radio, the guitarist and the grinder
-- follow the bells, all by the clock, so who comes in the middle finds the same evening.
do
    local EMBERS_S, FADED_S, SILENT_S = 222, 220, 0.5     -- measured in the recordings and in brno_sky.lua
    local sounds = {bells = {seconds = 27.9}, fanfare = {seconds = 12}, show = {seconds = 226.7}, song = {seconds = 90}}
    local p, first = evening.plan(sounds), nil
    for tenth = 0, 3000 do
        local wanted = evening.sounding(72000 + p.show + tenth / 10 + 0.01, sounds)
        if wanted.bells and not first then first = tenth / 10 end
        assert(not (wanted.bells and wanted.song), "they sing into the bells")
    end
    local heard = first + SILENT_S
    assert(math.abs(heard - 223) < 0.15 and heard > EMBERS_S and heard - FADED_S >= 2.5, "the bells are heard at " .. heard)
    assert(math.abs(p.over - p.again - 27.9 - 1.5) < 1e-6, "what follows the bells")
    local later = evening.BELLS_S
    local name, since = evening.sing(72000 + p.over + 5, sounds)
    evening.BELLS_S = later + 6.2                         -- as it was until 0.3.260
    local old = evening.plan(sounds)
    local old_name, old_since = evening.sing(72000 + old.over + 5, sounds)
    assert(old.show == p.show and old.bells == p.bells and math.abs(old.over - p.over - 6.2) < 1e-6, "all of it moves by the same")
    assert(name == "S" and old_name == "S" and math.abs(since - old_since) < 1e-6)
    evening.BELLS_S = later
end
evening.release()
print("BisGhost Brno evening harness passed")
