local data = require("ghost_map_data")
local lang = require("ghost_lang")
local place = {}

-- Where on the line somebody is, in words. Everything in metres of the map, see
-- ghost_map_data.lua. Between stations their straight join is enough: the track is
-- never farther from it than ASIDE_M.
local STATION_M = 85            -- the platform, its tunnels and the hall above
local ASIDE_M = 400             -- farther from the line it is only near a station
local BEHIND_M = 500
local DEPOT = {left = 4500, right = 5200, top = 0, bottom = 900, line = 2000}
local FAR_AWAY_M = 41700        -- only the square in Brno is so far

-- The street Kaprova stands in the world of the game far from the tracks, but on the
-- map it belongs above Staroměstská. Its middle lies where the door in the hall is; a step
-- in it is a step on the map, x of the game goes to the east and y to the south.
local STREET = {x = -950000, y = -950000, reach = 60000, door = {x = -51728, y = 47437}}

-- The place on the map of a point of the game in that street, nothing anywhere else.
function place.street(point)
    local dx, dy = point.x - STREET.x, point.y - STREET.y
    if dx * dx + dy * dy > STREET.reach * STREET.reach then return nil end
    local t, door = data.transform, STREET.door
    return t.ax * door.x + t.ay * door.y + t.a0 + dx / 100, t.bx * door.x + t.by * door.y + t.b0 + dy / 100
end

local stops = {}
for _, station in ipairs(data.stations) do if not station.part then stops[#stops + 1] = station end end

-- What it is ("station", "between", "behind", "to_depot", "depot", "near" or "away")
-- and the names that belong to it.
function place.at(x, y)
    local inside = x < DEPOT.right and y > DEPOT.top
    if inside and x > DEPOT.left and y < DEPOT.bottom then return "depot" end
    local name, gap = nil, math.huge
    for _, stop in ipairs(stops) do
        local far = math.sqrt((stop[1] - x) ^ 2 + (stop[2] - y) ^ 2)
        if far < gap then name, gap = stop[3], far end
    end
    if gap > FAR_AWAY_M then return "away" end
    if gap < STATION_M then return "station", name end
    local best, aside, part = 1, math.huge, 0
    for index = 1, #stops - 1 do
        local a, b = stops[index], stops[index + 1]
        local dx, dy = b[1] - a[1], b[2] - a[2]
        local t = math.max(0, math.min(1, ((x - a[1]) * dx + (y - a[2]) * dy) / (dx * dx + dy * dy)))
        local far = math.sqrt((a[1] + dx * t - x) ^ 2 + (a[2] + dy * t - y) ^ 2)
        if far < aside then best, aside, part = index, far, t end
    end
    if best == #stops - 1 and part == 1 and gap < BEHIND_M then return "behind", name end
    if best == 1 and part == 0 and inside and x > stops[1][1] and y < DEPOT.line then return "to_depot", name end
    if aside > ASIDE_M then return "near", name end
    return "between", stops[best][3], stops[best + 1][3]
end

local depot
for _, station in ipairs(data.other_stations) do if station.near then depot = station[3] end end
-- ``street`` says that he is up in the street and not in the station below it.
function place.text(x, y, street)
    if street then return lang.text("game.map.street") end
    local what, name, other = place.at(x, y)
    if what == "station" then return name end
    if what == "between" then return name .. " – " .. other end
    if what == "to_depot" then return name .. " – " .. depot end
    if what == "depot" then return depot end
    if what == "away" then return lang.text("game.map.brno") end
    return lang.text(what == "behind" and "game.map.turnback" or "game.map.near", {station = name})
end

return place
