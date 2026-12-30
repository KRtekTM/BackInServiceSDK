-- When the guitarist on the square sleeps, over one whole day of the game.
package.path = assert(arg[1]):match("^(.*[/\\])") .. "?.lua;" .. package.path
StaticFindObject = function() return nil end
local evening = require("brno_evening")
local short, long, asleep = 0, 0, 0
for seconds = 0, 86399 do
    local since, length = evening.asleep(seconds)
    if since then
        assert(seconds < 19.5 * 3600 or seconds >= 21 * 3600, "around the evening he is awake")
        assert(length == nil and since < 30 or length and length >= 190 and length <= 270 and since < length)
        asleep = asleep + 1
        if since < 1 then
            if length then long = long + 1 else short = short + 1 end
        end
    end
end
assert(long >= 25 and long <= 55, long)
assert(short >= 120, short)
assert(asleep < 86400 * 0.2, "most of the time he plays")
assert(evening.asleep(5000) == evening.asleep(5000 + 86400))
-- In a long sleep he snores twice, in a short one never, and he is quiet before they speak.
local SNORE, snores, before = 18, 0, nil
for seconds = 0, 86399 do
    local from = evening.snores(seconds, SNORE)
    if from then
        local since, length = evening.asleep(seconds)
        local name, act = evening.act(seconds)
        assert(length and since >= 5 and from >= 0 and from < SNORE, "only in a long sleep")
        assert(not name or act <= -28, "he is quiet before they set off")
        if not before then snores = snores + 1 assert(from < 1, "from its beginning") end
        assert(evening.sounding(seconds, {snore = {seconds = SNORE}}).snore == from)
    end
    before = from
end
assert(snores == long * 2, snores .. " of " .. long * 2)
assert(evening.snores(5000, nil) == nil, "without the recording nothing")
print("BisGhost Brno naps harness passed")
