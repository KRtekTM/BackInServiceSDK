-- The evening on náměstí Svobody. At eight by the clock of the game St James strikes,
-- the guitarist stops, the bells of Petrov ring, a fanfare is played, the fireworks
-- follow, the bells ring again, the songs are sung (brno_sing.lua) and the guitarist goes on. Everything is computed from
-- the clock: who comes late joins in the middle, and a clock that somebody moves only
-- leads to another place of the same evening.
local ue = require("ghost_unreal")
local mushroom = require("ghost_mushroom")
local recording = require("ghost_recording")
local sky, easy = require("brno_sky"), require("brno_easy")
local show = require("brno_show")
local sketches = require("brno_act_plan")
local sing = require("brno_sing")
local evening = {}

local EIGHT_S = 20 * 3600
local DAY_S = 86400
-- One stroke of the bell of St James every STROKE_S; the recording has twelve.
local STROKES, STROKE_S, RING_S = 12, 3, 6.5
local PAUSE_S = 1.5
local LATE_S = 0.15             -- a sound this far from the clock is moved
local AGAIN_MS = 300            -- but only when it still is after this long: one stuck frame is not enough
-- The evening itself is music, and music never jumps where it is heard. A little off it plays on and
-- the picture of the fireworks goes after it by LEAD of a second in every one. Only when it is
-- further ahead or behind than this, so the clock has really been set, it goes over in silence.
local AHEAD_S, BEHIND_S, LEAD, HUSH_S = 5, 1.5, 0.1, 0.4
local LOST_S, CLEAR_S = 1.5, 0.1    -- a sketch is moved into a sentence only when it is this far; how far from words a gap is
-- The stars are made in the order the show needs them, and it goes on with those that are ready.
-- How much of every frame that takes: before it, when it is near, when it is already on, and under
-- the loading screen. All of them take about 490 MB, so they are made only in the last minutes
-- before the show and given back after it. Who comes in the middle waits under the loading screen
-- a little longer for the next shots and then hardly feels the rest.
local STOCK_S, STOCK_SOON_S, STOCK_LATE_S, STOCK_HIDDEN_S = 0.003, 0.010, 0.020, 0.030
local STOCK_CALM_S, STOCK_WAIT_S, WAIT_MS, ENOUGH = 0.008, 0.080, 4000, 260
local SOON_S, READY_S = 60, 900
local ASIDE, AHEAD = {x = 0, y = 1}, {x = 1, y = 0}
-- Where each sound comes from, and how loud it is. The echoes of the houses and the
-- directions are already in the stereo sound of the fireworks, so it is heard around.
local PLACES = {
    hours = {x = 9000, y = -17500, z = 5000, loud = 0.55},
    bells = {x = -2540, y = -3410, z = 450, loud = 0.8},
    fanfare = {x = -2540, y = -3410, z = 450, loud = 0.9},
    show = {x = 0, y = 0, z = 2400, loud = 0.9, around = true},
    -- Out of the loudspeakers of the stage, as far as the guitarist is heard.
    sketchA = {x = -2540, y = -3410, z = 350, loud = 1, near = 900, far = 6500},
    sketchB = {x = -2540, y = -3410, z = 350, loud = 1, near = 900, far = 6500},
    -- From the guitarist, as his own song, see people.guitarist.
    song = {x = -2533, y = -3394, z = 219, loud = 0.8, near = 900, far = 6500},
    -- From the mouth of the guitarist.
    snore = {x = -2530, y = -3387, z = 240, loud = 0.8, near = 400, far = 3000},
}

local SONG_LATE_MS = 10000      -- so long the guitarist waits for the recording of the songs before he plays his own
local missing
local speakers, stocked, shining, last, waited, waits, lead, lead_at, clock_at
evening.hidden = false         -- true under the loading screen

function evening.reset() missing = nil speakers, stocked, shining, last, waited, waits, lead, lead_at = {}, false, false, nil, nil, false, 0, nil, nil end

-- From the end of the fireworks to the last bells; everything after them moves with it. Measured in
-- the recordings (s of the show): the music is hardly heard from 220 and silent at 223.2, the last
-- embers go out at 222, and the bells are heard only 0.5 s after they were started, so at 223.
evening.BELLS_S = 1.8

-- What follows when, in seconds after eight.
local function plan(sounds)
    local bells, fanfare = sounds.bells and sounds.bells.seconds or 0, sounds.fanfare and sounds.fanfare.seconds or 0
    local first = 8 * STROKE_S + 2
    local list = {bells = first, fanfare = first + bells + PAUSE_S}
    list.show = list.fanfare + fanfare + PAUSE_S
    list.again = list.show + show.LENGTH_S + evening.BELLS_S
    list.over = list.again + bells + PAUSE_S
    return list
end
evening.plan = plan

-- Seconds since the first and since the last shot, or nil when there is no show around.
local first, last
function evening.shots(seconds, sounds)
    if not first then
        first, last = math.huge, 0
        for _, shot in ipairs(show.COURSES[1]) do first, last = math.min(first, shot.at), math.max(last, shot.at) end
    end
    local t = seconds - EIGHT_S - plan(sounds).show
    if t < 0 or t > show.LENGTH_S + 120 then return nil end
    return t - first, t - last
end

-- What should sound at ``seconds`` since midnight: name, from which second of it.
function evening.sounding(seconds, sounds)
    local wanted, t, p = {}, seconds - EIGHT_S, plan(sounds)
    local half = seconds % 1800
    local hour = math.floor(seconds / 3600) % 12
    local strokes = seconds % 3600 >= 1800 and 1 or hour == 0 and 12 or hour
    if half < (strokes - 1) * STROKE_S + RING_S then wanted.hours = (STROKES - strokes) * STROKE_S + half end
    local function during(name, from)
        local length = sounds[name] and sounds[name].seconds
        if length and t >= from and t < from + length - 0.2 then wanted[name] = t - from end
    end
    during("bells", p.bells)
    during("fanfare", p.fanfare)
    during("show", p.show)
    during("bells", p.again)
    local name, since = evening.act(seconds)
    local spec = name and sounds["sketch" .. name]
    if spec and since >= 0 and since < spec.seconds - 0.2 then wanted["sketch" .. name] = since end
    local song, at = evening.sing(seconds, sounds)
    if song and at >= 0 and at < sounds.song.seconds - 0.2 then wanted.song = at end
    local from = evening.snores(seconds, sounds.snore and sounds.snore.seconds)
    if from then wanted.snore = from end
    return wanted
end

-- How strongly the lamps of the streets shine: before the fireworks they are turned down to
-- ``low`` and after them up again. By the clock, so whoever comes sees them as everybody else.
evening.TURN_S = 20
function evening.dims(seconds, sounds, low)
    local t, begins = seconds - EIGHT_S, plan(sounds).show
    local down = math.min((t - begins) / evening.TURN_S + 1, 1 - (t - begins - show.LENGTH_S) / evening.TURN_S)
    down = math.max(0, math.min(1, down))
    down = down * down * (3 - 2 * down)
    return math.floor(100 * (1 - (1 - low) * down) + 0.5) / 100
end

-- The songs after the fireworks, as evening.act: "S" and the seconds since the first tone. Long
-- before it the two are already on their way, see brno_sing.lua.
local SLOWEST = 110                      -- cm/s, slower than either of them walks
function evening.sing(seconds, sounds)
    if not sounds.song or sketches.S.ends <= 0 then return nil end
    local p = plan(sounds)
    local begins = p.over + sing.AFTER_S
    sing.up = p.show + show.LENGTH_S - sing.EARLY_S - begins
    local since = seconds - EIGHT_S - begins
    local from, to = sing.span(SLOWEST)
    if since < from or since > to then return nil end
    return "S", since
end

-- Whether his own song is quiet for the songs. A recording that does not come must not leave him silent.
function evening.sings(now)
    local speaker = speakers.song
    if speaker and speaker.item.wave and ue.valid(speaker.item.component) then missing = nil return true end
    missing = missing or now
    return now - missing < SONG_LATE_MS
end

-- True while the guitarist leaves the square to the evening.
function evening.interrupts(seconds, sounds)
    local t = seconds - EIGHT_S
    return t >= 0 and t < plan(sounds).over
end

-- For how many seconds it has been over today with the songs and the applause, 0 while it lasts, nil
-- before it. Songs whose recording does not come (see evening.sings) do not count.
function evening.over(seconds, sounds, now)
    local t, ends = seconds - EIGHT_S, plan(sounds).over
    if t < 0 then return nil end
    if sounds.song and sketches.S.ends > 0 then
        local later = ends + sing.AFTER_S + sketches.S.ends + sing.APPLAUSE_S
        if t < ends or t >= later or not now or evening.sings(now) then ends = later end
    end
    return math.max(0, t - ends)
end

-- The guitarist nods off now and then in the middle of a song and goes on where he
-- stopped, everybody sees the same. Sometimes he sleeps for some minutes. Around the
-- evening he is always awake. How long he has been asleep, or nil; and for a long sleep
-- how long it takes.
local NAP_EVERY_S, SLEEP_EVERY_S = 300, 1200
local AWAKE = {from = 19.5 * 3600, to = 21 * 3600}
local function chance(block, n) return (math.sin(block * 12.9898 + n * 78.233) * 43758.5453) % 1 end
-- Whole, or not at all: nothing ends in the middle because the evening comes.
local function nap(seconds, start, length)
    if seconds < start or seconds >= start + length or start < AWAKE.to and start + length > AWAKE.from then return nil end
    return seconds - start
end
-- When the long sleep in this part of the day begins and how long it takes, or nil.
local function sleep(block)
    if chance(block, 4) >= 0.6 then return nil end
    local start, length = block * SLEEP_EVERY_S + 60 + 800 * chance(block, 5), 190 + 80 * chance(block, 6)
    if nap(start, start, length) then return start, length end
end

-- During a long sleep the two pyrotechnicians play a sketch on the stage, one and then the
-- other in turns. Its last word wakes the guitarist, so it ends with the sleep. Which one it
-- is and how many seconds since its beginning; below zero they are still on the way.
evening.COME_S, evening.LEAVE_S = 31, 26
local counted = {}
function evening.act(seconds)
    seconds = seconds % DAY_S
    local block = math.floor(seconds / SLEEP_EVERY_S)
    local start, length = sleep(block)
    if not start then return nil end
    if counted.block ~= block then
        counted = {block = block, number = 0}
        for before = 0, block - 1 do if sleep(before) then counted.number = counted.number + 1 end end
    end
    local name = counted.number % 2 == 0 and "A" or "B"
    local since = seconds - (start + length - sketches[name].ends)
    if since < -evening.COME_S or since > sketches[name].ends + evening.LEAVE_S then return nil end
    return name, since
end

-- He snores only in a long sleep: soon after he has nodded off and once more just before
-- the two set off, never into their words. From which second of the recording, or nil.
local SNORE_AFTER_S, SNORE_BEFORE_S = 5, 28.5     -- since he sleeps, before the sketch begins
function evening.snores(seconds, takes)
    local since, length = evening.asleep(seconds)
    if not takes or not length then return nil end
    local name = evening.act(seconds + evening.COME_S + takes) or evening.act(seconds)
    local begins = name and length - sketches[name].ends
    for _, from in ipairs({SNORE_AFTER_S, begins and begins - SNORE_BEFORE_S - takes}) do
        if since >= from and since < from + takes - 0.2 then return since - from end
    end
end

function evening.asleep(seconds)
    seconds = seconds % DAY_S
    local block = math.floor(seconds / SLEEP_EVERY_S)
    local start, length = sleep(block)
    local since = start and nap(seconds, start, length)
    if since then return since, length end
    block = math.floor(seconds / NAP_EVERY_S)
    if chance(block, 1) > 0.7 then return nil end
    local from, takes = block * NAP_EVERY_S + 60 + 190 * chance(block, 2), 14 + 16 * chance(block, 3)
    -- Woken from a long sleep he plays for a while.
    if start and from + takes > start and from < start + length + 60 then return nil end
    return (nap(seconds, from, takes))
end

-- One after another, see ghost_recording.lua.
local function load(world, sounds, base, now)
    for name, spec in pairs(sounds) do
        local speaker = speakers[name]
        if speaker and not ue.valid(speaker.actor) then speakers[name], speaker = nil, nil end
        if speaker and recording.waiting(speaker.item, spec, now) then return end
    end
    for name, spec in pairs(sounds) do
        if not speakers[name] and PLACES[name] and recording.usable(spec) then
            local p = PLACES[name]
            local actor = mushroom.empty(world, {point = {x = base.x + p.x, y = base.y + p.y, z = base.z + p.z}, rotation = {pitch = 0, yaw = 0, roll = 0}})
            if actor then
                local item = recording.load(actor, spec, now)
                speakers[name] = {actor = actor, item = item}
            end
            return
        end
    end
    for name, spec in pairs(sounds) do
        if speakers[name] and recording.again(speakers[name].item, spec, now) then return end
    end
end

-- Only once the wave is there, because its loading sets how it is heard too.
local function spread(component, place)
    pcall(function()
        component.bOverrideAttenuation = true
        local a = component.AttenuationOverrides
        a.bAttenuate, a.bSpatialize = place.near ~= nil, not place.around
        if place.near then
            a.AttenuationShapeExtents = {X = place.near, Y = 0, Z = 0}
            a.FalloffDistance = place.far
        end
    end)
end

-- Whether a sketch can go from one second of its recording to another and nobody hears it:
-- both lie in the same gap between the sentences.
local function unheard(sketch, at, from)
    local low, high = math.min(at, from) - CLEAR_S, math.max(at, from) + CLEAR_S
    for _, line in ipairs(sketch.lines) do if low < line[2] and high > line[1] then return false end end
    for _, knock in ipairs(sketches.knocks) do if low < knock + CLEAR_S and high > knock then return false end end
    return true
end

-- A sound that is already heard and does not go with the clock: a bit of a word said twice
-- is worse than a sketch a little late, so that waits for a gap.
local function catch_up(name, speaker, at, from, now)
    local off, sketch = math.abs(at - from), name == "song" and sketches.S or sketches[name:match("^sketch(.)$")]
    if off < LATE_S then
        speaker.check, speaker.tries, speaker.late = now + 2000, 0, nil
        return
    end
    local far = not sketch or off > LOST_S
    speaker.late = far and (speaker.late or now) or nil
    if far and now - speaker.late >= AGAIN_MS or sketch and unheard(sketch, at, from) then
        ue.call(speaker.item.wave, "RewindPlaybackTime", from)
        speaker.late, speaker.tries = nil, speaker.tries + 1
        speaker.check = now + (speaker.tries > 4 and 2000 or AGAIN_MS)
    else
        speaker.check = now + (sketch and 60 or AGAIN_MS)
    end
end

-- The same for the bells, the fanfare and the fireworks: they are only moved after they were turned down.
local function follow(speaker, at, from, now)
    local off = at - from
    if off > -BEHIND_S and off < AHEAD_S then
        speaker.lead, speaker.late, speaker.check = math.abs(off) >= LATE_S and off or 0, nil, now + AGAIN_MS
        return
    end
    speaker.late = speaker.late or now
    if now - speaker.late < AGAIN_MS then speaker.check = now + 100 return end
    ue.call(speaker.item.component, "AdjustVolume", HUSH_S, 0.001, 0)
    speaker.hushed, speaker.late, speaker.lead = true, nil, 0
    speaker.found, speaker.tries, speaker.check = false, 0, now + HUSH_S * 1000 + 50
end

-- How far the picture is ahead of the clock, because the music is. A small jump of the clock is no
-- jump of the picture.
local function leads(seconds, now)
    local playing, passed = speakers.show and speakers.show.playing, (now - (lead_at or now)) / 1000
    local wanted, jump = playing and speakers.show.lead or 0, seconds - (clock_at or seconds) - passed
    if playing and math.abs(jump) > 0.05 and jump > -AHEAD_S and jump < BEHIND_S then lead = lead - jump end
    clock_at = seconds
    local most = LEAD * math.max(0, math.min(0.25, passed))
    lead, lead_at = lead + math.max(-most, math.min(most, wanted - lead)), now
    return lead
end

-- Where a wave is can be moved only when it already plays, so a sound that begins
-- in the middle starts silent.
local function play(wanted, now)
    for name, speaker in pairs(speakers) do
        local from, item = wanted[name], speaker.item
        if not from then
            if speaker.playing then
                speaker.playing = nil
                ue.call(item.component, "FadeOut", 0.5, 0, 0)
            end
        elseif item.wave and ue.valid(item.component) then
            local loud = PLACES[name].loud
            if not speaker.playing then
                speaker.playing, speaker.loud, speaker.check, speaker.tries = true, from > LATE_S and 0.001 or loud, now + 60, 0
                speaker.found, speaker.late, speaker.lead = false, nil, 0
                if speaker.hushed then speaker.hushed = nil ue.call(item.component, "AdjustVolume", 0, 1, 0) end
                spread(item.component, PLACES[name])
                ue.call(item.component, "SetVolumeMultiplier", speaker.loud)
                ue.call(item.component, "Play", 0)
            elseif now >= speaker.check then
                local at = ue.result(item.wave, "GetPlaybackTime") or 0
                if speaker.found and sketches[name:match("^sketch(.)$")] then
                    catch_up(name, speaker, at, from, now)
                elseif speaker.found then
                    follow(speaker, at, from, now)
                elseif math.abs(at - from) < LATE_S or speaker.tries > 40 then
                    speaker.check, speaker.tries, speaker.found = now + 2000, 0, true
                    if speaker.loud ~= loud then
                        speaker.loud = loud
                        ue.call(item.component, "SetVolumeMultiplier", loud)
                    end
                    if speaker.hushed then speaker.hushed = nil ue.call(item.component, "AdjustVolume", HUSH_S, 1, 0) end
                else
                    speaker.check, speaker.tries = now + 60, speaker.tries + 1
                    ue.call(item.wave, "RewindPlaybackTime", from)
                end
            end
        end
    end
end

local function fireworks(world, look, base, eye, seconds, day, p, now)
    local t = seconds - EIGHT_S - p.show
    local over = t < 0 or t > show.LENGTH_S + show.SMOKE_S
    sky.use(show)
    sky.begin((day * DAY_S + EIGHT_S) * 1000)
    local saving = easy.save.stock
    if saving and (t < -READY_S or t > show.LENGTH_S + show.SMOKE_S) then
        if stocked or sky.made() > 0 then
            sky.release()
            stocked, shining = false, false
        end
        waits = false
        return
    end
    if not stocked then
        local soon = t > -SOON_S and t < show.LENGTH_S
        waits = saving and evening.hidden and soon and sky.made() < ENOUGH
        local part = waits and STOCK_WAIT_S or evening.hidden and STOCK_HIDDEN_S or t >= 0 and soon and (saving and sky.made() >= ENOUGH and STOCK_CALM_S or STOCK_LATE_S) or soon and STOCK_SOON_S or STOCK_S
        local ends, wait = os.clock() + part, nil
        repeat stocked, wait = sky.prepare(world, look, base, now, over and 0 or t) until stocked or wait or os.clock() >= ends
    end
    waits = waits and not stocked
    if over then
        if shining then sky.dark() shining = false end
        return
    end
    local boxes = {}
    for index, box in ipairs(show.BOXES) do boxes[index] = {x = base.x + box.x, y = base.y + box.y, z = base.z + box.z} end
    sky.tick(t, boxes, ASIDE, AHEAD, eye, now)
    shining = true
end

-- ``clock`` is {seconds = since midnight, day = number of the day} of the game.
function evening.tick(world, look, sounds, base, eye, clock, now)
    load(world, sounds, base, now)
    play(evening.sounding(clock.seconds, sounds), now)
    fireworks(world, look, base, eye, clock.seconds + leads(clock.seconds, now), clock.day, plan(sounds), now)
end

-- True while the loading screen should stay for the first stars, a few seconds at most.
function evening.waits(now)
    if not waits then waited = nil return false end
    waited = waited or now
    return now - waited < WAIT_MS
end

function evening.state()
    local list = {"stock " .. tostring(stocked) .. " shining " .. tostring(shining)}
    for name, speaker in pairs(speakers) do
        list[#list + 1] = string.format("%s wave=%s playing=%s at=%s", name, tostring(speaker.item.wave ~= nil), tostring(speaker.playing), tostring(speaker.item.wave and ue.result(speaker.item.wave, "GetPlaybackTime")))
    end
    return table.concat(list, "\n")
end

function evening.release()
    for _, speaker in pairs(speakers) do ue.destroy(speaker.actor) end
    sky.release()
    evening.reset()
end

evening.reset()
return evening
