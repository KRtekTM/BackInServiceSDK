-- What the guards of the fireworks and the crew behind the fence say when the player asks them
-- (key E, the game itself offers it at them). Each guard has two lines for the day, one for the
-- fireworks and one for the night after them; the four inside share theirs. Only who asks hears it.
local ue = require("ghost_unreal")
local crew = require("brno_crew")
local evening = require("brno_evening")
local show = require("brno_show")
local talk = require("brno_talk")
local guards = {}

guards.NEAR_CM = 260                     -- a little farther than the game offers it
guards.AHEAD = 0.7                       -- he must look at him, as a cosine
local MORNING_S, EIGHT_S = 5 * 3600, 20 * 3600
-- Which line, by its number; the day has two and they take turns.
guards.SAYS = {guard = {day = {1, 2}, show = {3}, night = {4}}, worker = {day = {1}, show = {2}, night = {3}}}
local VOICES = {"hlidaca", "hlidacb", "hlidacc", "hlidacd"}
local WORKER = "pyrotechnik"
local turn, key

function guards.reset() turn = {} end

-- Before the first rocket it is the day, after the last one the night.
function guards.part(seconds, sounds)
    if seconds < MORNING_S then return "night" end
    local since = seconds - EIGHT_S - evening.plan(sounds).show
    if since < 0 then return "day" end
    return since < show.LENGTH_S and "show" or "night"
end

-- The next line of him.
function guards.line(one, part)
    local list = guards.SAYS[one.guard and "guard" or "worker"][part]
    local voice = one.guard and VOICES[(one.guard - 1) % #VOICES + 1] or WORKER
    local at = turn[voice .. part] or 0
    turn[voice .. part] = at + 1
    return voice .. list[at % #list + 1], voice
end

-- Whom he looks at from near, and how far that one is.
function guards.asked(list, player, ahead)
    local found, least
    local flat = math.sqrt(ahead.x ^ 2 + ahead.y ^ 2)
    for _, one in ipairs(list) do
        local x, y = one.x - player.x, one.y - player.y
        local away = math.sqrt(x * x + y * y)
        if away < guards.NEAR_CM and away < (least or math.huge) and math.abs(one.z - player.z) < 250
            and flat > 0.01 and x * ahead.x + y * ahead.y >= guards.AHEAD * away * flat then
            found, least = one, away
        end
    end
    return found, least
end

-- ``at`` is that of brno_life, ``quiet`` is true while somebody else has the word.
function guards.tick(at, quiet)
    local list = crew.people(at.base)
    -- The recordings need to know where each voice comes from.
    for _, one in ipairs(list) do
        local voice = one.guard and VOICES[(one.guard - 1) % #VOICES + 1] or WORKER
        if one.guard or not talk.places[voice] then talk.places[voice] = {x = one.x, y = one.y, z = one.z} end
    end
    if quiet or not at.ahead or talk.busy() then return end
    local one, distance = guards.asked(list, at.player, at.ahead)
    if not one then return end
    key = key or {KeyName = FName("E")}
    if ue.get(at.context, "bShowMouseCursor") == true or ue.result(at.context, "WasInputKeyJustPressed", key) ~= true then return end
    local name, voice = guards.line(one, guards.part(at.seconds, at.sounds))
    talk.places[voice] = {x = one.x, y = one.y, z = one.z}
    talk.perform(at.world, {name}, distance, at.now)
end

guards.reset()
guards.release = guards.reset
return guards
