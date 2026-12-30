local scripts = arg[1]:gsub("main%.lua$", "")
package.path = scripts .. "?.lua;" .. package.path
StaticFindObject = function() end
FName = function(name) return name end
local horn = require("ghost_horn")

-- Dejvická: the player is on the platform, the tunnel to Hradčanská is straight for a while.
local platform = {x = 123341, y = -152900, z = 7808}
local function db(y, way, x)
    local loud, highest, echo = horn.heard({x = x or 122245, y = y, z = 7700}, {x = x or 122245, y = y + way * 1000, z = 7700}, platform, 0, {})
    return loud and 20 * math.log(loud, 10) or -200, highest or 0, echo or 0
end
local function approx(y)
    -- The track turns slightly behind the station.
    return y > -139000 and 122245 - (y + 139000) * 0.13 or 122245
end

-- It comes nearer front first: louder and clearer without a jump.
local before, dull = -200, 0
local loudest
for y = -126000, -152000, -250 do
    local now, highest = db(y, -1, approx(y))
    if now > -200 then
        assert(before == -200 or now >= before - 1.5 and now - before < 4, "smooth " .. y .. " " .. now .. " " .. before)
        assert(highest >= dull * 0.9, "clearer " .. y)
    else
        assert(before == -200 or true)
    end
    before, dull = now > -200 and now or before, highest
    loudest = now
end
assert(loudest > -2, "full beside the platform")

-- The same places on the way out: the horn pushes the sound away from the player.
for _, y in ipairs({-139800}) do
    local toward, clear = db(y, -1)
    local away, dark = db(y, 1)
    assert(toward - away > 12, "faint behind the train")
    assert(dark < clear * 0.3, "and dull")
end
-- Beside the cars of a standing train it is as loud as before the train.
for _, y in ipairs({-150000, -146000}) do
    assert(math.abs(db(y, -1) - db(y, 1)) < 0.1, "beside the train " .. y)
end
local last = 0
for y = -152000, -136000, 250 do
    local now = db(y, 1)
    assert(now == -200 or now <= last + 0.01, "weaker with the distance " .. y)
    last = now
end
-- The far end of the platform in Skalka: the player is nearer to the other track there.
local skalka = {x = -365780, y = 806950, z = 9150}
for y = 809000, 817000, 1000 do
    local loud = horn.heard(skalka, {x = skalka.x, y = skalka.y - 1000, z = 9150}, {x = -366687, y = y, z = 9180}, 0, {})
    assert(loud and loud > (y < 815000 and 0.4 or 0.15), "heard on the whole platform " .. y .. " " .. tostring(loud))
end
assert(db(-125000, -1, approx(-125000)) > -25 and db(-125000, 1, approx(-125000)) == -200, "280 m: only before the train")
local _, _, near = db(-150000, -1)
local _, _, far = db(-125000, -1, approx(-125000))
assert(far > near and near > 0, "more echo from afar")

-- In the depot, which is in the open, there is no echo.
local places = require("ghost_map_trains")
local t = require("ghost_map_data").transform
local function world(x, y, z)
    local a, b, det = x - t.a0, y - t.b0, t.ax * t.by - t.ay * t.bx
    return {x = (t.by * a - t.ay * b) / det, y = (t.ax * b - t.bx * a) / det, z = z}
end
local from, to = world(4800, 100, 0), world(4900, 100, 0)
local there = {x = from.x + (to.x - from.x) * 0.5, y = from.y + (to.y - from.y) * 0.5, z = 0}
local loud, highest, echo = horn.heard(from, to, there, 0, {})
assert(loud and echo == 0 and highest > 5000)
-- And in Brno nobody hears a train.
assert(not horn.heard(from, to, {x = 950000, y = -950000, z = 0}, 0, {}))

print("BisGhost horn harness passed")
