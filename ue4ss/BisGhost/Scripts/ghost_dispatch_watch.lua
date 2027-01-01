-- What the trains of the line do: where they are and how they went, and from that the train
-- graph. ``look`` gets the places of all trains, whoever drives them, players or the computer;
-- nothing here is made up: a train nobody has seen has no line in the graph.
-- The plan of a train is its timetable, when the game has told it. A train without one has no
-- plan and no delay, only its real run.
local scheme = require("ghost_dispatch_scheme")
local watch = {}

local STANDS_M, STANDS_S = 1.5, 3         -- metres of the map it may move while it stands
local PLATFORM_M = 45                     -- the middle of a train this near stands in the station
local KEEP_S = 45 * 60                    -- of the clock of the game
local GONE_S = 30
local EVEN_M = 6                          -- how far a run may be from a straight line in the graph
local JUMP_M = 400                        -- further between two looks is not a ride
local DAY = 86400
local APART_M = 60                        -- cars further from each other are not one train

local trains, clock, numbers

function watch.reset() trains, clock, numbers = {}, nil, 0 end
watch.reset()

local STATIONS = scheme.stations

-- The timetable the game has for a train: station id -> {arrive, depart} in seconds of the day.
function watch.timetable(id, times)
    local train = trains[id]
    if not train or type(times) ~= "table" then return end
    local plan, count = {}, 0
    for index, station in ipairs(STATIONS) do
        local item = times[station.id]
        if type(item) == "table" and type(item.arrive or item.depart) == "number" then
            local near = clock or 0
            local function here(value)
                if not value then return nil end
                return value + math.floor((near - value) / DAY + 0.5) * DAY
            end
            plan[index] = {arrive = here(item.arrive or item.depart), depart = here(item.depart or item.arrive)}
            count = count + 1
        end
    end
    if count > 1 then train.plan = plan end
end

local function add_point(train, time, s)
    local run = train.runs[#train.runs]
    if not run then
        run = {}
        train.runs[1] = run
    end
    local count = #run
    -- The last point is moved as long as the way since the one before it stays straight.
    if count >= 2 then
        local a, b = run[count - 1], run[count]
        local part = (b[1] - a[1]) / math.max(0.001, time - a[1])
        local bend = math.abs(a[2] + (s - a[2]) * part - b[2])
        train.bent = math.max(train.bent or 0, bend)
        if train.bent <= EVEN_M then
            b[1], b[2] = time, s
            return
        end
        train.bent = 0
    end
    run[count + 1] = {time, s}
end

local function forget(train, since)
    for index = #train.runs, 1, -1 do
        local run = train.runs[index]
        while run[2] and run[2][1] < since do table.remove(run, 1) end
        if #run == 0 or run[#run][1] < since then table.remove(train.runs, index) end
    end
end

local function station_index(s)
    for index, station in ipairs(STATIONS) do if math.abs(station.s - s) <= PLATFORM_M then return index end end
end

local function at_station(train, index, time)
    local before = train.stop
    if index and train.stands_since and time - train.stands_since >= STANDS_S and (not before or before.index ~= index) then
        train.stop = {index = index, arrive = train.stands_since}
        local planned = train.plan and train.plan[index]
        if planned then train.delay = train.stop.arrive - planned.arrive end
    elseif before and not index then
        train.stop = nil
        local planned = train.plan and train.plan[before.index]
        if planned then train.delay = (train.moved_at or time) - planned.depart end
    elseif index and before and before.index == index and train.plan and train.plan[index] then
        -- Still standing after the time it had to leave.
        train.delay = math.max(train.delay or 0, time - train.plan[index].depart)
    end
end

-- A car that is told to be elsewhere would make the train as long as the way there (932 m in the third
-- run for two): only the largest group of cars that are near each other counts, of two as large the
-- one with the first car. The second value is whether that is most of the train.
local function together(spots)
    local lead = spots[1]
    table.sort(spots, function(a, b) return a[1] < b[1] end)
    local groups = {}
    for index, spot in ipairs(spots) do
        if index == 1 or spot[1] - spots[index - 1][1] > APART_M then groups[#groups + 1] = {} end
        local group = groups[#groups]
        group[#group + 1] = spot
        group.lead = group.lead or spot == lead
    end
    local best = groups[1] or {}
    for _, group in ipairs(groups) do if #group > #best or #group == #best and group.lead then best = group end end
    return best, #best * 2 > #spots
end

-- Once for each train that falls apart, to find out why.
local function note_torn(train, spots, whole)
    if whole then train.torn = nil return end
    if train.torn then return end
    train.torn = true
    local places = {}
    for _, spot in ipairs(spots) do places[#places + 1] = string.format("%.0f/%.2f", spot[1], spot[2]) end
    print("[BisGhost] dispatcher: train " .. train.number .. " (" .. tostring(train.kind) .. ") is torn, its cars are at " .. table.concat(places, ", "))
end

-- ``list``: {id, kind, name, waits, cars = {{x, y}, ...}} with places on the map, ``waits`` whether
-- the computer that drives it has not decided about the signal yet, ``time`` the clock of
-- the game in seconds. To be called about twice in a second.
function watch.look(list, time)
    if clock then
        while time - clock < -DAY / 2 do time = time + DAY end
        -- Somebody has moved the clock: what was before cannot be in the same graph.
        if time < clock - 2 or time > clock + 300 then
            for _, train in pairs(trains) do train.runs, train.plan, train.stop, train.stands_since, train.delay = {}, nil, nil, nil, nil end
        end
    end
    clock = time
    for _, item in ipairs(list) do
        local low, high, lane, sum = math.huge, -math.huge, 0, 0
        local spots = {}
        for _, car in ipairs(item.cars) do
            local s, l, far = scheme.locate(car.x, car.y)
            if s then spots[#spots + 1] = {s, l, far} end
        end
        local near, most = together(spots)
        for _, spot in ipairs(near) do
            low, high, sum, lane = math.min(low, spot[1]), math.max(high, spot[1]), sum + 1, lane + spot[2]
        end
        local train = trains[item.id]
        if sum > 0 then
            lane = lane / sum
            local middle = (low + high) / 2
            if not train then
                numbers = numbers + 1
                train = {id = item.id, number = numbers, runs = {}, way = lane > 0.5 and scheme.TO_DEJVICKA or scheme.TO_SKALKA, s = middle, still = middle, stands_since = time}
                trains[item.id] = train
            end
            if math.abs(middle - train.s) > JUMP_M then
                train.runs[#train.runs + 1], train.bent = {}, 0
                train.stop, train.plan, train.delay, train.still = nil, nil, nil, middle
            end
            if math.abs(middle - train.still) > STANDS_M then
                train.way = middle > train.still and scheme.TO_DEJVICKA or scheme.TO_SKALKA
                if train.stands_since then train.moved_at = time end
                train.still, train.stands_since = middle, nil
            else
                train.stands_since = train.stands_since or time
            end
            train.kind, train.name, train.seen, train.cars = item.kind, item.name, time, #item.cars
            train.waits, train.loco = item.waits, item.loco
            train.s, train.low, train.high, train.lane = middle, low - 8, high + 8, lane
            -- Where a train without most of its cars is, nobody knows, so it is not in the diagram.
            train.track = most and scheme.along(near) or nil
            note_torn(train, spots, #near == #spots)
            local main = middle > -420 and lane > -0.2 and lane < 1.2
            at_station(train, main and station_index(middle) or nil, time)
            add_point(train, time, middle)
        end
    end
    for id, train in pairs(trains) do
        forget(train, time - KEEP_S)
        if time - train.seen > GONE_S and not train.gone then train.gone = true elseif time - train.seen <= GONE_S then train.gone = nil end
        if train.gone and #train.runs == 0 then trains[id] = nil end
    end
end

function watch.clock() return clock end

-- Those on the line now, from the depot to Dejvicka.
function watch.trains()
    local list = {}
    for _, train in pairs(trains) do if not train.gone then list[#list + 1] = train end end
    table.sort(list, function(a, b) if a.s == b.s then return a.number < b.number end return a.s < b.s end)
    return list
end

-- All with a line in the graph, also those that are gone.
function watch.runs()
    local list = {}
    for _, train in pairs(trains) do if #train.runs > 0 then list[#list + 1] = train end end
    table.sort(list, function(a, b) return a.number < b.number end)
    return list
end

function watch.get(id) return trains[id] end

-- How long ago the train before it went the same way through the place where it is now, in seconds,
-- or nil when none did. That is known of every train, also of one without a timetable.
function watch.headway(train)
    local best
    for id, other in pairs(trains) do
        if id ~= train.id then
            for _, run in ipairs(other.runs) do
                for index = 2, #run do
                    local a, b = run[index - 1], run[index]
                    local step = (b[2] - a[2]) * train.way
                    if step > 0 and (train.s - a[2]) * train.way >= 0 and (b[2] - train.s) * train.way >= 0 then
                        local time = a[1] + (b[1] - a[1]) * (train.s - a[2]) / (b[2] - a[2])
                        if not best or time > best then best = time end
                    end
                end
            end
        end
    end
    return best and clock and clock - best or nil
end

-- How long a train stands and where: a station, or nil between them.
function watch.stands(train)
    if not train.stands_since or not clock then return 0, nil end
    return clock - train.stands_since, train.stop and STATIONS[train.stop.index] or nil
end

-- The digit by the number of a train: 0 to 9 minutes late, "+" for more. Up to half a minute is on time.
function watch.digit(train)
    if not train.delay then return "" end
    local late = math.floor((train.delay + 30) / 60)
    return late < 0 and "-" or late > 9 and "+" or tostring(late)
end

return watch
