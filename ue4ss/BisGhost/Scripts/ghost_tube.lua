-- How far a horn carries through the tunnel of the metro: along its tracks, not through
-- the rock. A straight tunnel leads it for hundreds of metres, a bend or a station on the
-- way takes half of it, and around a station or in the open it is as everywhere else.
local data = require("ghost_map_data")
local places = require("ghost_map_trains")
local tube = {}

local OPEN, STRAIGHT, BROKEN = 160, 600, 300 -- metres
local STEADY, BENT = math.rad(20), math.rad(60)
local HALL, OUTSIDE, BETWEEN = 60, 75, 140       -- the train from the middle of a station
local WAITING = 130                  -- a platform is longer to one side of that middle
local ON_TRACK, BESIDE, PLATFORM = 4, 12, 25 -- from the track; both tunnels end in a station
local SPREAD = 6
local JOINED, ALIKE = 3, 0.8
local YARD_X = 4550                  -- the depot behind Skalka is in the open
local LEVEL, SLOPE = 6, 0.05

-- The map is in metres of the city, which the game has a little bigger.
local METRE = math.sqrt(data.transform.ax ^ 2 + data.transform.ay ^ 2) * 100

local lines, halls

-- The nearest place on ``line``: how far from it and how far along.
local function project(line, x, y)
    local best, at = math.huge, 0
    for index = 1, #line.x - 1 do
        local ax, ay, length = line.x[index], line.y[index], line.length[index]
        local dx, dy = line.dx[index], line.dy[index]
        local along = math.max(0, math.min(length, (x - ax) * dx + (y - ay) * dy))
        local away = (x - ax - dx * along) ^ 2 + (y - ay - dy * along) ^ 2
        if away < best then best, at = away, line.from[index] + along end
    end
    return math.sqrt(best), at
end

local function segment(line, at)
    for index = #line.length, 1, -1 do
        if at >= line.from[index] then return index end
    end
    return 1
end

local function build()
    lines, halls = {}, {}
    -- Dejvická is on the map twice, its platforms are at the second place.
    for index, station in ipairs(data.stations) do
        local after = data.stations[index + 1]
        if not after or after[3] ~= station[3] then halls[#halls + 1] = station end
    end
    for _, points in ipairs(data.tracks) do
        local line = {x = {}, y = {}, dx = {}, dy = {}, length = {}, from = {}, total = 0, joints = {}}
        for index = 1, #points - 1, 2 do
            local x, y, last = points[index] / METRE, points[index + 1] / METRE, #line.x
            local length = last > 0 and math.sqrt((x - line.x[last]) ^ 2 + (y - line.y[last]) ^ 2) or 1
            if length > 0.01 then
                line.x[last + 1], line.y[last + 1] = x, y
                if last > 0 then
                    line.length[last], line.from[last] = length, line.total
                    line.dx[last], line.dy[last] = (x - line.x[last]) / length, (y - line.y[last]) / length
                    line.total = line.total + length
                end
            end
        end
        if line.total > 2 then lines[#lines + 1] = line end
    end
    for _, line in ipairs(lines) do
        for _, at in ipairs({0, line.total}) do
            local last = at == 0 and 1 or #line.x
            for _, other in ipairs(lines) do
                if other ~= line then
                    local away, there = project(other, line.x[last], line.y[last])
                    if away < JOINED then
                        line.joints[#line.joints + 1] = {at = at, to = other, there = there}
                        other.joints[#other.joints + 1] = {at = there, to = line, there = at}
                    end
                end
            end
        end
    end
end

local function near(x, y, limit, spread)
    local found, best = {}, limit
    for _, line in ipairs(lines) do
        local away, at = project(line, x, y)
        if away <= limit then
            found[#found + 1] = {line = line, at = at, away = away}
            best = math.min(best, away)
        end
    end
    local result = {}
    for _, place in ipairs(found) do
        if place.away <= best + spread then result[place.line] = place.at end
    end
    return result
end

-- The way from one place to another without turning back: its length, how much it bends
-- and which way along the line it starts.
local function way(start, at, wanted)
    local best, bend, side, first
    local seen = {}
    local function go(line, from, direction, done, low, high)
        if done > STRAIGHT or best and done >= best then return end
        seen[line] = seen[line] or {}
        local mark = direction * (math.floor(from / 5) + 1)
        if seen[line][mark] and seen[line][mark] <= done then return end
        seen[line][mark] = done
        -- The headings met on the way, counted from the first one.
        local stops = {}
        local target = wanted[line]
        if target and (target - from) * direction >= 0 then stops[1] = {at = target, final = true} end
        for _, joint in ipairs(line.joints) do
            if (joint.at - from) * direction >= -0.01 then stops[#stops + 1] = joint end
        end
        table.sort(stops, function(a, b) return (a.at - b.at) * direction < 0 end)
        local index, turned_low, turned_high = segment(line, from), low, high
        local function heading(i) return math.atan(line.dy[i] * direction, line.dx[i] * direction) end
        local base = heading(index)
        local offset = 0
        for _, stop in ipairs(stops) do
            local goal = segment(line, stop.at)
            while index ~= goal do
                index = index + direction
                local step = heading(index) - base
                step = math.atan(math.sin(step), math.cos(step))
                base, offset = heading(index), offset + step
                turned_low, turned_high = math.min(turned_low, offset), math.max(turned_high, offset)
            end
            local length = done + math.abs(stop.at - from)
            if stop.final then
                if not best or length < best then best, bend, side = length, turned_high - turned_low, first end
                return
            end
            local other = segment(stop.to, stop.there)
            local alike = line.dx[index] * stop.to.dx[other] + line.dy[index] * stop.to.dy[other]
            if math.abs(alike) > ALIKE then
                go(stop.to, stop.there, alike > 0 and direction or -direction, length, turned_low - offset, turned_high - offset)
            end
        end
    end
    for direction = 1, -1, -2 do
        first, seen = direction, {}
        go(start, at, direction, 0, 0, 0)
    end
    return best, bend, side
end

local function share(value, from, to) return math.max(0, math.min(1, (value - from) / (to - from))) end

-- The depot behind Skalka has no roof.
function tube.outside(train) return (places.place(train)) > YARD_X end

-- How far the horn at ``train`` is heard and how far ``listener`` is from it along the
-- track, both in centimetres; nothing when no tunnel leads from one to the other. Then
-- whether the listener is before the train, which looks to ``ahead``.
function tube.hears(train, listener, ahead)
    if not lines then build() end
    local x, y = places.place(train)
    local u, v = places.place(listener)
    if x > YARD_X or u > YARD_X then return nil end
    x, y, u, v = x / METRE, y / METRE, u / METRE, v / METRE
    if (x - u) ^ 2 + (y - v) ^ 2 > STRAIGHT ^ 2 then return nil end
    local hall, inside = math.huge, false
    for _, station in ipairs(halls) do
        local a, b = station[1] / METRE, station[2] / METRE
        hall = math.min(hall, math.sqrt((a - x) ^ 2 + (b - y) ^ 2))
        inside = inside or (a - u) ^ 2 + (b - v) ^ 2 < WAITING ^ 2
    end
    local wanted = near(u, v, inside and PLATFORM or BESIDE, inside and PLATFORM or SPREAD)
    local length, bend, front
    if next(wanted) == nil then return nil end
    for line, at in pairs(near(x, y, ON_TRACK, SPREAD)) do
        local found, turned, side = way(line, at, wanted)
        if found and (not length or found < length) then
            length, bend = found, turned
            if ahead then
                local index = segment(line, at)
                local p, q = places.place(ahead)
                front = side * (line.dx[index] * (p / METRE - x) + line.dy[index] * (q / METRE - y)) > 0
            end
        end
    end
    if not length or math.abs(train.z - listener.z) / 100 > LEVEL + length * SLOPE then return nil end
    local reach = STRAIGHT + (BROKEN - STRAIGHT) * share(bend, STEADY, BENT)
    for _, station in ipairs(halls) do
        local a, b = station[1] / METRE, station[2] / METRE
        local here, there = math.sqrt((a - x) ^ 2 + (b - y) ^ 2), math.sqrt((a - u) ^ 2 + (b - v) ^ 2)
        if here > BETWEEN and there > BETWEEN and here < length and there < length and here + there < length * 1.1 then
            reach = BROKEN
        end
    end
    reach = OPEN + (reach - OPEN) * share(hall, HALL, OUTSIDE)
    return reach * 100, length * 100, front
end

return tube
