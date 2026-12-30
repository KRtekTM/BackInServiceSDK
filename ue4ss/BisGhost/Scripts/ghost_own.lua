local motion = require("ghost_motion")
local ue = require("ghost_unreal")
local own = {}

-- The player's own real train: the driven one, which stays theirs after they
-- leave the cab.
local REFRESH_MS = 3000
-- Beyond the signals of the depot all the tracks of the hall run side by side: where they begin
-- and end along the first of them, for the middle of a car, and how far beside it they are.
local HALL = {x = -303999, y = 874037, along_x = 0.9603, along_y = 0.2790, from = -2900, to = 26000, left = -400, right = 3000}
local loco, cars, next_refresh, switching

function own.reset()
    loco, cars, next_refresh, switching = nil, {}, 0, nil
end

function own.loco(context)
    local pawn = ue.get(context, "Pawn")
    local driven = ue.valid(pawn) and ue.get(pawn, "Loco")
    if ue.valid(driven) and (not ue.valid(loco) or ue.key(driven) ~= ue.key(loco)) then
        -- The other cab of the same train: the game tells the cars of it only a moment later.
        local same = false
        for _, car in ipairs(cars) do same = same or ue.valid(car) and ue.key(car) == ue.key(driven) end
        loco, next_refresh, switching = driven, 0, same or nil
        if not same then cars = {} end
    end
    if loco and not ue.valid(loco) then own.reset() end
    return loco
end

function own.cars(now)
    if loco and now >= next_refresh then
        next_refresh = now + REFRESH_MS
        -- The cars know of the other cab a second before the driver sits in it.
        local lead = ue.get(loco, "Loco")
        local key, found = ue.key(ue.valid(lead) and lead or loco), {}
        for _, car in ipairs(ue.find_all("BP_train_master_BASE_C")) do
            local head = ue.get(car, "Loco")
            if ue.valid(head) and ue.key(head) == key then found[#found + 1] = car end
        end
        if switching == true then switching = now + REFRESH_MS end
        if switching and now < switching and #found < #cars then next_refresh = now + 200
        else cars, switching = found, nil end
    end
    return cars
end

-- The body, which moves separately from the root of the train actor.
function own.body(car)
    local body = ue.valid(car) and ue.get(car, "train")
    return ue.valid(body) and body or nil
end

function own.pose(car)
    local body = own.body(car)
    local point = body and motion.point(ue.result(body, "K2_GetComponentLocation"))
    local rotation = body and motion.rotation(ue.result(body, "K2_GetComponentRotation"))
    return point and rotation and {point = point, rotation = rotation} or nil
end

-- Whether the whole train stands in the hall of the depot, clear of all the switches. The game
-- does not know it: it counts the train to the last signal it passed for as long as it stands there.
function own.in_hall(now)
    local all = own.cars(now)
    for _, car in ipairs(all) do
        local pose = own.pose(car)
        if not pose then return false end
        local x, y = pose.point.x - HALL.x, pose.point.y - HALL.y
        local along, beside = x * HALL.along_x + y * HALL.along_y, y * HALL.along_x - x * HALL.along_y
        if along < HALL.from or along > HALL.to or beside < HALL.left or beside > HALL.right then return false end
    end
    return #all > 0
end

function own.find(name, now)
    for _, car in ipairs(own.cars(now)) do
        if ue.name(car) == name then return car end
    end
end

own.reset()
return own
