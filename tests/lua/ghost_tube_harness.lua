local scripts = arg[1]:gsub("main%.lua$", "")
package.path = scripts .. "?.lua;" .. package.path
StaticFindObject = function() end
FName = function(name) return name end
local tube, data = require("ghost_tube"), require("ghost_map_data")

local t = data.transform
local function world(x, y, z)
    local a, b, det = x - t.a0, y - t.b0, t.ax * t.by - t.ay * t.bx
    return {x = (t.by * a - t.ay * b) / det, y = (t.ax * b - t.bx * a) / det, z = z or 0}
end
-- One of the tunnels between Náměstí Míru and Dejvická, and the other one next to it.
local function line_of(first_x, last_x)
    for _, line in ipairs(data.tracks) do
        if line[1] == first_x and line[#line - 1] == last_x then return line end
    end
end
local one, other = line_of(-827.1, -4036.3), line_of(-807.5, -4028.7)
local function at(line, index, z) return world(line[index * 2 - 1], line[index * 2], z) end

local here = at(one, 60)
local reach, along = tube.hears(here, here)
assert(reach == 60000 and along < 1)
-- The other tunnel is only a few metres behind the rock.
assert(not tube.hears(here, at(other, 60)) or #other ~= #one)
-- A bend takes up to a half, and behind 600 m nothing is heard.
local least, furthest, last = 60000, 0, 0
for index = 60, #one // 2 do
    local far, way = tube.hears(at(one, index), here)
    if not far then break end
    assert(way >= last and far <= 60000 and far >= 16000)
    least, furthest, last = math.min(least, far), math.max(furthest, way), way
end
assert(least < 60000 and furthest > 20000 and furthest <= 60000)
-- Listening on the platform: both tunnels are open to it, the train may stand in it too.
local platform = {x = 123341, y = -152900, z = 7752}
for _, line in ipairs({one, other}) do
    local far, way = tube.hears(at(line, #line // 2 - 5, 7650), platform)
    assert(far and far > 30000 and way > 10000, "from the tunnel into the station")
end
-- A train that comes to the platform is never lost on the way: the closer, the clearer.
assert(tube.hears({x = 122245, y = -152500, z = 7650}, platform) == 16000, "in the station as everywhere else")
for y = -148000, -138500, 500 do
    local far, way = tube.hears({x = 122245, y = y, z = 7650}, platform)
    assert(way < 0.5 * far, "clear from the end of the platform on")
end
assert(not tube.hears(at(one, #one // 2 - 5, 7650), {x = platform.x, y = platform.y, z = 12000}), "the street above")
assert(not tube.hears(here, {x = here.x + 20000, y = here.y + 20000, z = 0}), "away from the tracks")
-- The depot is in the open.
local yard = line_of(4655.9, 4807.2)
assert(yard and not tube.hears(at(yard, 5), at(yard, 6)))
-- And Brno has no metro.
assert(not tube.hears({x = -312110, y = 881500, z = 9620}, {x = -312110, y = 881600, z = 9620}))
io.write("BisGhost tube harness passed\n")
