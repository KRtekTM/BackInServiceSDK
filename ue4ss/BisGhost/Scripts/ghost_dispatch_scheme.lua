-- The line as the dispatcher sees it: where on the diagram something of the world is, which
-- blocks between two signals are occupied, and in which place a train stands.
-- Everything here is counting only, nothing touches the game.
local data = require("ghost_dispatch_data")
local scheme = {stations = data.stations, lines = data.lines, signals = data.signals}

local FAR_M = 25                 -- who is further from every track is not on the line
local PLATFORM_M = 70            -- half of a platform, in metres of the map
scheme.FIRST, scheme.LAST = -900, 10363
scheme.TO_DEJVICKA, scheme.TO_SKALKA = 1, -1

-- The track, the place along the line and the lane; nil away from the line.
function scheme.locate(x, y)
    local best, s, lane = FAR_M * FAR_M, nil, nil
    for _, track in ipairs(data.tracks) do
        local p = track.points
        for index = 1, #p - 4, 4 do
            local ax, ay = p[index], p[index + 1]
            local dx, dy = p[index + 4] - ax, p[index + 5] - ay
            local long = dx * dx + dy * dy
            local part = long > 0 and math.max(0, math.min(1, ((x - ax) * dx + (y - ay) * dy) / long)) or 0
            local ox, oy = ax + dx * part - x, ay + dy * part - y
            local far = ox * ox + oy * oy
            if far < best then
                best = far
                s = p[index + 2] + (p[index + 6] - p[index + 2]) * part
                lane = p[index + 3] + (p[index + 7] - p[index + 3]) * part
            end
        end
    end
    return s, lane, s and math.sqrt(best) or nil
end

-- The other way round: the point of the map for a place along the line on this lane, or nil.
function scheme.point(at, lane)
    local best, x, y = 0.1, nil, nil
    for _, track in ipairs(data.tracks) do
        local p = track.points
        for index = 1, #p - 4, 4 do
            local a, b = p[index + 2], p[index + 6]
            if math.min(a, b) <= at and at <= math.max(a, b) and a ~= b then
                local part = (at - a) / (b - a)
                local far = math.abs(p[index + 3] + (p[index + 7] - p[index + 3]) * part - lane)
                if far < best then best, x, y = far, p[index] + (p[index + 4] - p[index]) * part, p[index + 1] + (p[index + 5] - p[index + 1]) * part end
            end
        end
    end
    return x, y
end

-- The whole line on one screen: the stations have the same room, the depot and the four tracks
-- behind Dejvicka are drawn wider than they are. Parts of the width from 0 to 1.
local ROOM = {{-900, 0}, {-660, 0.036}, {-570, 0.056}, {-470, 0.074}, {-420, 0.084}, {-30, 0.128}, {132, 0.158}, {262, 0.186}, {1213, 0.24}, {1450, 0.293}, {1534, 0.317},
    {2340, 0.368}, {2590, 0.405}, {2662, 0.422}, {2709, 0.441}, {3656, 0.5}, {4557, 0.553}, {5209, 0.59}, {5365, 0.612}, {5413, 0.626},
    {5490, 0.642}, {5570, 0.656}, {5840, 0.682}, {6299, 0.713}, {6884, 0.761}, {7633, 0.81}, {8527, 0.858}, {9198, 0.901}, {10049, 0.944}, {10132, 0.955}, {10226, 0.971}, {10363, 1}}
function scheme.whole(s)
    if s <= ROOM[1][1] then return 0 end
    for index = 2, #ROOM do
        local a, b = ROOM[index - 1], ROOM[index]
        if s <= b[1] then return a[2] + (b[2] - a[2]) * (s - a[1]) / (b[1] - a[1]) end
    end
    return 1
end

-- What the second screen shows of one station: from and to along the line.
local WINDOWS = {SK = {-420, 420}, SR = {1040, 1740}, ZE = {2260, 2860}, NM = {5110, 5930}, DE = {9880, 10380}, DEPO = {-920, -400}}
function scheme.window(code)
    local found = WINDOWS[code]
    if found then return found[1], found[2] end
    local station = scheme.station(code)
    if station then return station.s - 330, station.s + 330 end
end

function scheme.station(code)
    for _, station in ipairs(data.stations) do if station.code == code or station.id == code then return station end end
end

-- Between which stations it is: the one it stands in, or the one before and the one after.
function scheme.near(s)
    local before, after
    for _, station in ipairs(data.stations) do
        if math.abs(station.s - s) <= PLATFORM_M then return station, station, station end
        if station.s < s then before = station else after = after or station end
    end
    return nil, before, after
end

-- The tracks as points and what joins them, each line cut where another one begins or ends on it.
local points, joined
local function net()
    points, joined = {}, {}
    local function id(s, lane)
        for index, p in ipairs(points) do if math.abs(p.s - s) < 0.5 and math.abs(p.lane - lane) < 0.01 then return index end end
        points[#points + 1] = {s = s, lane = lane}
        joined[#points] = {}
        return #points
    end
    for _, line in ipairs(data.lines) do for index = 1, #line - 1, 2 do id(line[index], line[index + 1]) end end
    for _, line in ipairs(data.lines) do
        for index = 1, #line - 3, 2 do
            local s1, l1, s2, l2 = line[index], line[index + 1], line[index + 2], line[index + 3]
            local on = {}
            for number, p in ipairs(points) do
                if p.s > s1 - 0.5 and p.s < s2 + 0.5 and math.abs(l1 + (l2 - l1) * (p.s - s1) / (s2 - s1) - p.lane) < 0.01 then on[#on + 1] = number end
            end
            table.sort(on, function(a, b) return points[a].s < points[b].s end)
            for number = 2, #on do
                joined[on[number - 1]][on[number]], joined[on[number]][on[number - 1]] = true, true
            end
        end
    end
end

-- The piece of a track nearest to this place: its two ends, and the lane of the track there.
local function piece(s, lane, reach)
    local best, from, to, there = reach or 0.3, nil, nil, nil
    for a, others in ipairs(joined) do
        for b in pairs(others) do
            local p, q = points[a], points[b]
            if p.s < q.s and p.s <= s and s <= q.s then
                local at = p.lane + (q.lane - p.lane) * (s - p.s) / (q.s - p.s)
                if math.abs(at - lane) < best then best, from, to, there = math.abs(at - lane), a, b, at end
            end
        end
    end
    return from, to, there
end

-- The way along the tracks from one place to another: {s, lane, s, lane...}, or nil when none leads
-- there. ``forth`` is 1 towards Dejvicka and -1 towards Skalka. Some signals stand behind the point
-- of the switch that belongs to them: to such a one the way goes back, or it ends at the switch.
local BACK = 20
function scheme.way(s1, lane1, s2, lane2, forth)
    if not points then net() end
    local a, b, first = piece(s1, lane1)
    local c, d, last = piece(s2, lane2)
    if not a or not c then return nil end
    if a == c and b == d or math.abs(first - last) < 0.01 then return {s1, first, s2, last} end
    local function far(from, to)
        local step = (to - from) * forth
        return step >= 0 and step or -step * BACK
    end
    local cost, before, done = {[a] = far(s1, points[a].s), [b] = far(s1, points[b].s)}, {}, {}
    while true do
        local now
        for index, value in pairs(cost) do if not done[index] and value < math.huge and (not now or value < cost[now]) then now = index end end
        if not now then break end
        done[now] = true
        for other in pairs(joined[now]) do
            local value = cost[now] + far(points[now].s, points[other].s)
            if value < (cost[other] or math.huge) then cost[other], before[other] = value, now end
        end
    end
    local by_c, by_d = (cost[c] or math.huge) + far(points[c].s, s2), (cost[d] or math.huge) + far(points[d].s, s2)
    if math.min(by_c, by_d) == math.huge then return nil end
    local index = by_c < by_d and c or d
    local out = (s2 - points[index].s) * forth >= 0 and {s2, last} or {}
    while index do
        table.insert(out, 1, points[index].lane)
        table.insert(out, 1, points[index].s)
        index = before[index]
    end
    table.insert(out, 1, first)
    table.insert(out, 1, s1)
    return out
end

-- The part of a way {s, lane, s, lane...} between two places along the line, or nil. The way goes only on.
function scheme.cut(way, from, to)
    local out = {}
    for index = 1, #way - 3, 2 do
        local s1, l1, s2, l2 = way[index], way[index + 1], way[index + 2], way[index + 3]
        local a, b = math.max(from, s1), math.min(to, s2)
        if b > a then
            local function lane(s) return l1 + (l2 - l1) * (s - s1) / (s2 - s1) end
            if #out == 0 then out[1], out[2] = a, lane(a) end
            out[#out + 1], out[#out + 2] = b, lane(b)
        end
    end
    return #out >= 4 and out or nil
end

-- A train as it lies on the tracks that are drawn: {s, lane, s, lane...}, or nil when it stands
-- where none is, as on the track around the depot or in its hall. ``spots`` are its cars along the
-- line, {s, lane, how far from the track}. The tracks of the depot lie close to each other, so a
-- car has to be right on one of them.
local ON_TRACK_M, YARD_S, CAR_M = 6, -420, 8
function scheme.along(spots)
    if not points then net() end
    -- Most trains are simply on one of the two tracks of the line.
    local plain, from, to = spots[1] and math.floor(spots[1][2] + 0.5), math.huge, -math.huge
    for _, spot in ipairs(spots) do
        if spot[1] <= YARD_S + CAR_M or plain and (plain < 0 or plain > 1 or math.abs(spot[2] - plain) > 0.01) then plain = nil end
        from, to = math.min(from, spot[1]), math.max(to, spot[1])
    end
    if plain then return {from - CAR_M, plain, math.min(scheme.LAST, to + CAR_M), plain} end
    local on = {}
    for _, spot in ipairs(spots) do
        if spot[1] > YARD_S or spot[3] <= ON_TRACK_M then
            -- Of a train that is still partly in the hall the rest is seen.
            local _, _, lane = piece(math.max(scheme.FIRST, math.min(scheme.LAST, spot[1])), spot[2], 0.5)
            if lane then on[#on + 1] = {spot[1], lane} end
        end
    end
    if #on * 2 <= #spots then return nil end
    table.sort(on, function(a, b) return a[1] < b[1] end)
    local low, high = math.max(scheme.FIRST, on[1][1] - CAR_M), math.min(scheme.LAST, on[#on][1] + CAR_M)
    if high <= low then return nil end
    local _, _, first = piece(low, on[1][2], 0.5)
    local _, _, last = piece(high, on[#on][2], 0.5)
    local way = first and last and scheme.way(low, first, high, last, scheme.TO_DEJVICKA)
    for index = 3, way and #way or 0, 2 do if way[index] < way[index - 2] then way = nil break end end
    if way then return way end
    -- Its ends are not on one way, then only the piece under its middle.
    local middle = on[(#on + 1) // 2]
    local a, b = piece(middle[1], middle[2])
    if not a then return nil end
    return scheme.cut({points[a].s, points[a].lane, points[b].s, points[b].lane}, low, high)
end

-- The signals of the line one after another, in the way of the trains.
local chains = {[0] = {}, [1] = {}}
for _, signal in ipairs(data.signals) do
    local lane, way = signal[3], signal[4]
    if (lane == 0 and way == -1 and signal[1] < 8000) or (lane == 1 and way == 1 and signal[1] < 8000) then
        table.insert(chains[lane], {number = signal[1], s = signal[2]})
    end
end
for _, chain in pairs(chains) do table.sort(chain, function(a, b) return a.s < b.s end) end

-- The blocks of a lane: from one signal to the next one, each with the signal that leads into it.
local blocks = {}
for lane, chain in pairs(chains) do
    local list, from = {}, -420
    for _, signal in ipairs(chain) do
        list[#list + 1] = {from = from, to = signal.s, lane = lane}
        from = signal.s
    end
    list[#list + 1] = {from = from, to = scheme.LAST, lane = lane}
    for index, block in ipairs(list) do
        block.signal = lane == 1 and chain[index - 1] and chain[index - 1].number or lane == 0 and chain[index] and chain[index].number or nil
        blocks[#blocks + 1] = block
    end
end
scheme.blocks = blocks

-- The occupied parts of the tracks: {from, to, lane, track = the way when it is not a whole block}.
-- ``trains`` have ``low`` and ``high`` along the line, a lane and the track they lie on; ``sections`` is the table of the game, train -> signal it has passed,
-- for those whose cars are not known.
function scheme.occupied(trains, sections)
    local list, taken = {}, {}
    local function whole(block)
        if not taken[block] then
            taken[block] = true
            list[#list + 1] = {block.from, block.to, block.lane}
        end
    end
    for _, train in ipairs(trains) do
        local main = train.lane < 0.25 and train.lane > -0.2 and 0 or train.lane > 0.75 and train.lane < 1.2 and 1 or nil
        if main and train.high > -420 then
            for _, block in ipairs(blocks) do
                if block.lane == main and block.from < train.high and block.to > train.low then whole(block) end
            end
        end
        local track = train.track and (not main and train.track or scheme.cut(train.track, scheme.FIRST, YARD_S))
        if track then list[#list + 1] = {track[1], track[#track - 1], train.lane, track = track} end
    end
    for _, number in pairs(sections or {}) do
        for _, block in ipairs(blocks) do if block.signal == number then whole(block) end end
    end
    return list
end

-- The signal a train stands before, when there is one close enough.
function scheme.ahead(train, reach)
    local best, found
    for _, signal in ipairs(data.signals) do
        if signal[4] == train.way and math.abs(signal[3] - train.lane) < 0.2 then
            local far = train.way == 1 and signal[2] - train.high or train.low - signal[2]
            if far > -8 and far < (reach or 60) and (not best or far < best) then best, found = far, signal end
        end
    end
    return found, best
end

return scheme
