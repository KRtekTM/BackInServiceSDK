local motion = require("ghost_motion")
local own = require("ghost_own")
local ue = require("ghost_unreal")
local lang = require("ghost_lang")
local data = require("ghost_map_data")
local place = require("brno_place")
local where = require("ghost_map_place")
local trains = {}

-- Everything that moves on the map: trains of this game, the trains of the other
-- players and the players on foot. Places are metres of the map, see ghost_map_data.
local FIND_MS = 2000
local HALF_LENGTH_CM, HALF_WIDTH_CM, ABOVE_CM, BELOW_CM = 1020, 160, 350, 100
-- The game moves a far train only once in several seconds. On the map it goes on
-- evenly to its new place instead of jumping there.
local JUMP_M, LONGEST_MS = 400, 6500
-- Between the middles of two cars, on the map.
local SPACING_M, SLACK_M = 20.5 * 0.834, 2
local cars, next_find, shown, ranks, ranked, tracks
-- Trains of the other players come thirty times in a second from near, but only ten or
-- three times from far away. The map shows them a little later than they are, always
-- between two places it already knows, all the cars at the same moment. So they neither
-- stop and jump nor get longer and shorter in a bend.
-- Two lost messages do not stop them either.
local LEAST_DELAY_MS, MOST_DELAY_MS, SPARE, LOST, SPARE_MS, PAUSE_MS, GAPS = 80, 1000, 1.2, 3.2, 30, 800, 9

function trains.reset()
    cars, next_find, shown, tracks = {}, 0, {}, {}
    trains.rank()
end

-- From now on the nearest trains go first; the order then stays while they move.
function trains.rank()
    ranks, ranked = {}, 0
end

-- Brno stands in the world of the game only a few kilometres from the tracks. On the map
-- it is where it belongs, 185 km away to the south-east, and nothing is drawn there.
local BRNO_CM, BRNO_X, BRNO_Y = 150000, 129560, 82100
function trains.place(point)
    local x, y = where.street(point)
    if x then return x, y end
    local t, o = data.transform, place.origin
    local dx, dy = point.x - o.x, point.y - o.y
    if dx * dx + dy * dy < BRNO_CM * BRNO_CM then
        return t.ax * dx + t.ay * dy + BRNO_X, t.bx * dx + t.by * dy + BRNO_Y
    end
    return t.ax * point.x + t.ay * point.y + t.a0, t.bx * point.x + t.by * point.y + t.b0
end

-- The direction on the map of something that looks this way in the game.
function trains.angle(yaw)
    local t, a = data.transform, math.rad(yaw)
    local x, y = math.cos(a), math.sin(a)
    return math.atan(t.bx * x + t.by * y, t.ax * x + t.ay * y)
end

local function text_of(value)
    if type(value) == "string" then return value end
    return ue.result(value, "ToString")
end

local function find(world)
    cars = {}
    local key = ue.key(world)
    for _, car in ipairs(ue.find_all("BP_train_master_BASE_C")) do
        if ue.valid(car) and ue.key(ue.world(car)) == key then
            local loco = ue.get(car, "Loco")
            if not ue.valid(loco) then loco = car end
            cars[#cars + 1] = {actor = car, key = ue.key(car), loco = loco, train = ue.key(loco)}
        end
    end
end

local function glide(key, x, y, now)
    local item = shown[key]
    if not item or (item.x - x) ^ 2 + (item.y - y) ^ 2 > JUMP_M ^ 2 then
        item = {x = x, y = y, from_x = x, from_y = y, to_x = x, to_y = y, at = now, span = 1}
        shown[key] = item
    elseif item.to_x ~= x or item.to_y ~= y then
        item.from_x, item.from_y, item.to_x, item.to_y = item.x, item.y, x, y
        -- A train that has just set off waited long, that is not its pace.
        item.span = now - item.at <= LONGEST_MS and now - item.at or 100
        item.at = now
    end
    local part = math.min(1, (now - item.at) / math.max(1, item.span))
    -- What moves in every frame is already there.
    if item.span < 100 then part = 1 end
    item.x, item.y = item.from_x + (item.to_x - item.from_x) * part, item.from_y + (item.to_y - item.from_y) * part
    item.seen = now
    return item.x, item.y
end

local function first_place(poses)
    local _, pose = next(poses)
    return pose and pose.point
end

-- The poses of all cars of another player for the map. ``now`` is the clock of the samples.
function trains.steady(id, samples, now)
    local newest = samples and samples[#samples]
    if not newest then return nil end
    local track = tracks[id]
    local last = track and track[#track]
    if last and newest.at < last.at then track = nil end
    if not track then
        track = {gaps = {}}
        tracks[id], last = track, nil
    end
    for _, sample in ipairs(samples) do
        if not last or sample.at > last.at then
            local a, b = last and first_place(last.poses), first_place(sample.poses)
            if a and b and (a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 > (JUMP_M * 100) ^ 2 then
                for index = #track, 1, -1 do track[index] = nil end
                track.shown = nil
            elseif last and sample.at - last.at <= PAUSE_MS then
                table.insert(track.gaps, sample.at - last.at)
                if #track.gaps > GAPS then table.remove(track.gaps, 1) end
            end
            track[#track + 1], last = sample, sample
        end
    end
    local sorted = {table.unpack(track.gaps)}
    table.sort(sorted)
    local longest, usual = sorted[#sorted] or 0, sorted[(#sorted + 1) // 2] or 0
    local wanted = math.max(LEAST_DELAY_MS, math.min(MOST_DELAY_MS, math.max(longest * SPARE, usual * LOST) + SPARE_MS))
    -- A sudden change of the delay would itself be a jerk.
    local step = math.max(0, now - (track.asked or now)) * 0.1
    track.delay = track.delay and math.max(track.delay - step, math.min(track.delay + step, wanted)) or wanted
    track.asked, track.seen = now, now
    local target = math.max(track.shown or -math.huge, now - track.delay)
    track.shown = target
    while track[2] and track[2].at <= target do table.remove(track, 1) end
    local from, to = track[1], track[2]
    if not to or target <= from.at then return from.poses end
    local part, poses = (target - from.at) / (to.at - from.at), {}
    for key, b in pairs(to.poses) do
        local a = from.poses[key]
        poses[key] = a and {
            point = {x = a.point.x + (b.point.x - a.point.x) * part, y = a.point.y + (b.point.y - a.point.y) * part,
                z = a.point.z + (b.point.z - a.point.z) * part},
            rotation = {pitch = b.rotation.pitch, roll = b.rotation.roll,
                yaw = a.rotation.yaw + motion.angle_delta(b.rotation.yaw, a.rotation.yaw) * part}} or b
    end
    return poses
end

-- Whether a walking player stands in the car.
local function aboard(walker, pose)
    if not walker then return false end
    local dx, dy, dz = walker.x - pose.point.x, walker.y - pose.point.y, walker.z - pose.point.z
    if math.abs(dx) > 1200 or math.abs(dy) > 1200 or dz > ABOVE_CM or dz < -BELOW_CM then return false end
    local a = math.rad(pose.rotation.yaw)
    local along, across = dx * math.cos(a) + dy * math.sin(a), dy * math.cos(a) - dx * math.sin(a)
    return math.abs(along) < HALF_LENGTH_CM and math.abs(across) < HALF_WIDTH_CM
end

local function add(train, key, pose, now)
    local x, y = trains.place(pose.point)
    if key then x, y = glide(key, x, y, now) end
    train.cars[#train.cars + 1] = {x = x, y = y, angle = trains.angle(pose.rotation.yaw)}
end

-- The game moves the cars of a far train each at another time, so they lie apart or
-- over one another. The first one is right, the others are drawn in behind it.
local function couple(train)
    local first = train.cars[1]
    for index, car in ipairs(train.cars) do if car.first then first, train.cars[1], train.cars[index] = car, car, first end end
    for _, car in ipairs(train.cars) do car.far = (car.x - first.x) ^ 2 + (car.y - first.y) ^ 2 end
    table.sort(train.cars, function(a, b) return a.far < b.far end)
    local last = train.cars[#train.cars]
    local dx, dy = last.x - first.x, last.y - first.y
    for index = 2, #train.cars do
        local before, car = train.cars[index - 1], train.cars[index]
        local x, y = car.x - before.x, car.y - before.y
        local length = math.sqrt(x * x + y * y)
        if math.abs(length - SPACING_M) > SLACK_M then
            -- One that is not behind the previous car at all goes the way of the train.
            if length < 1 or x * dx + y * dy <= 0 then x, y, length = dx, dy, math.sqrt(dx * dx + dy * dy) end
            if length < 1 then return end
            car.x, car.y = before.x + x / length * SPACING_M, before.y + y / length * SPACING_M
        end
    end
end

-- Trains in a steady order: own, the other players, the rest. The second value is
-- the player and the third one the train he drives or rides in.
function trains.collect(world, context, ghosts, now)
    if now >= next_find then
        next_find = now + FIND_MS
        find(world)
        for key, item in pairs(shown) do if now - item.seen > 10000 then shown[key] = nil end end
        for id, track in pairs(tracks) do if now - track.seen > 10000 then tracks[id] = nil end end
    end
    local pawn = ue.get(context, "Pawn")
    pawn = ue.valid(pawn) and pawn or nil
    local driven = pawn and ue.get(pawn, "Loco")
    driven = ue.valid(driven) and ue.key(driven) or nil
    local loco = own.loco(context)
    local mine = loco and ue.key(loco)
    -- The driver is the train itself, and its actor stays where the game made it; only the body goes.
    local cab = driven and own.pose(pawn)
    local at = cab and cab.point or pawn and motion.point(ue.result(pawn, "K2_GetActorLocation"))
    local walker = not driven and at or nil
    local list, by_key, inside = {}, {}, nil
    for _, car in ipairs(cars) do
        local pose = ue.valid(car.actor) and ue.valid(car.loco) and own.pose(car.actor)
        if pose then
            local train = by_key[car.train]
            if not train then
                train = {id = "game:" .. tostring(car.train), kind = car.train == mine and "own" or "game", loco = car.loco, cars = {}}
                by_key[car.train], list[#list + 1] = train, train
            end
            add(train, car.key, pose, now)
            train.cars[#train.cars].first = car.key == car.train
            if driven == car.train or aboard(walker, pose) then inside = train end
        end
    end
    for _, train in ipairs(list) do couple(train) end
    local people = {}
    for id, ghost in pairs(ghosts) do
        local poses, real = trains.steady(id, ghost.motion.samples, now), motion.at(ghost.motion, now)
        if poses and next(poses) then
            local train = {id = "player:" .. id, player = id, kind = "player", name = ghost.name, sdk = ghost.sdk, ghost = ghost, cars = {}}
            for key, pose in pairs(poses) do
                local details = ghost.metadata[key]
                if details then
                    add(train, nil, pose, now)
                    train.cars[#train.cars].index = details.index
                    if aboard(walker, real and real[key] or pose) then inside = train end
                end
            end
            table.sort(train.cars, function(a, b) return a.index < b.index end)
            if #train.cars > 0 then list[#list + 1] = train end
        end
        if ghost.on_foot and ghost.world_place then
            local x, y = trains.place(ghost.world_place.point)
            people[#people + 1] = {id = "player:" .. id .. ":foot", player = id, name = ghost.name, sdk = ghost.sdk, x = x, y = y}
        end
    end
    local order = {own = 1, player = 2, game = 3}
    table.sort(people, function(a, b) return a.id < b.id end)
    local me
    if at then
        local x, y = trains.place(at)
        local yaw = motion.rotation(ue.result(context, "GetControlRotation"))
        local street = where.street(at) ~= nil
        me = {x = x, y = y, street = street, angle = yaw and (street and math.rad(yaw.yaw) or trains.angle(yaw.yaw)), driving = driven ~= nil}
    end
    local new = {}
    for _, train in ipairs(list) do
        if not ranks[train.id] then
            local x, y = trains.middle(train)
            train.far = me and (x - me.x) ^ 2 + (y - me.y) ^ 2 or 0
            new[#new + 1] = train
        end
    end
    table.sort(new, function(a, b) return a.far < b.far end)
    for _, train in ipairs(new) do ranked = ranked + 1; ranks[train.id] = ranked end
    table.sort(list, function(a, b)
        if a.kind ~= b.kind then return order[a.kind] < order[b.kind] end
        return ranks[a.id] < ranks[b.id]
    end)
    return list, me, inside, people
end

function trains.middle(train)
    local x, y = 0, 0
    for _, car in ipairs(train.cars) do x, y = x + car.x, y + car.y end
    return x / #train.cars, y / #train.cars
end

-- What the players call a train of this class.
function trains.kind(class)
    if type(class) ~= "string" then return nil end
    if class:find("8171", 1, true) or class:find("8172", 1, true) then return "81-71" end
    return (class:find("Master_TM", 1, true) or class == "BP_train_master_BASE_C") and lang.text("game.map.ecs") or nil
end

-- The class of a train on the map or of the train of another player.
function trains.class(item)
    if item.loco then return ue.valid(item.loco) and text_of(ue.result(ue.result(item.loco, "GetClass"), "GetFName")) or nil end
    for _, details in pairs((item.ghost or item).metadata or {}) do if details.class then return details.class end end
end

-- The other players' speed is not in the feed, their movement is.
local function speed_of(track)
    local samples = track.samples or {}
    local first, last = samples[1], samples[#samples]
    if not first or last.at - first.at < 60 then return nil end
    for key, pose in pairs(last.poses) do
        local before = first.poses[key]
        if before then return math.sqrt(motion.distance_squared(pose.point, before.point)) / (last.at - first.at) * 36 end
    end
end

local function number(value)
    return type(value) == "number" and value == value and math.abs(value) < 1e6 and value or nil
end

-- The number painted on the front of the car. The game's "evidencni_cislo" is only its
-- own mark of the whole train, nobody sees it there.
local function painted(car)
    local text = text_of(ue.get(ue.get(car, "VEVC_front"), "Text"))
    if text and text:match("^%d+$") then return text end
    return text_of(ue.get(car, "Vevc Given"))
end

-- The same of another player's train: the cab driven from, otherwise the first car.
local function peer_number(ghost)
    local best
    for _, details in pairs(ghost.metadata or {}) do
        if details.number and (not best or details.possessed and not best.possessed
            or details.possessed == best.possessed and details.index < best.index) then best = details end
    end
    return best and best.number
end

-- What the side panel tells about a train.
function trains.about(train)
    if train.kind == "player" then
        local peer = type(train.ghost.peer) == "table" and type(train.ghost.peer.train) == "table" and train.ghost.peer.train or {}
        return {title = train.name or lang.text("game.map.player"), destination = peer.destination, station = peer.station_id,
            speed = number(speed_of(train.ghost.motion)), limit = number(peer.speed_limit), left = peer.left_door_open, right = peer.right_door_open,
            number = peer_number(train.ghost), cars = #train.cars}
    end
    local loco = train.loco
    if not ue.valid(loco) then return {title = lang.text("game.map.train"), cars = #train.cars} end
    local speed = number(ue.get(loco, "Speed"))
    return {title = train.kind == "own" and lang.text("game.map.your_train") or lang.text("game.map.train"), destination = text_of(ue.get(loco, "Destinace")),
        station = text_of(ue.get(loco, "StaniceID")), speed = speed and math.abs(speed) * 0.036, limit = number(ue.get(loco, "speedLIMIT")),
        left = ue.get(loco, "IsLeftDoorOpen?"), right = ue.get(loco, "IsRightDoorOpen?"),
        number = painted(loco), cars = #train.cars}
end

trains.reset()
return trains
