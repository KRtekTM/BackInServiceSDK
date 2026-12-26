local motion = require("ghost_motion")
local ue = require("ghost_unreal")
local own = {}

-- The player's own real train: the driven one, which stays theirs after they
-- leave the cab.
local REFRESH_MS = 3000
local loco, cars, next_refresh

function own.reset()
    loco, cars, next_refresh = nil, {}, 0
end

function own.loco(context)
    local pawn = ue.get(context, "Pawn")
    local driven = ue.valid(pawn) and ue.get(pawn, "Loco")
    if ue.valid(driven) and (not ue.valid(loco) or ue.key(driven) ~= ue.key(loco)) then
        loco, cars, next_refresh = driven, {}, 0
    end
    if loco and not ue.valid(loco) then own.reset() end
    return loco
end

function own.cars(now)
    if loco and now >= next_refresh then
        next_refresh, cars = now + REFRESH_MS, {}
        local key = ue.key(loco)
        for _, car in ipairs(ue.find_all("BP_train_master_BASE_C")) do
            local head = ue.get(car, "Loco")
            if ue.valid(head) and ue.key(head) == key then cars[#cars + 1] = car end
        end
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

function own.find(name, now)
    for _, car in ipairs(own.cars(now)) do
        if ue.name(car) == name then return car end
    end
end

own.reset()
return own
