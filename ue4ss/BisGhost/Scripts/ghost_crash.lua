local motion = require("ghost_motion")
local ue = require("ghost_unreal")
local own = require("ghost_own")
local crash = {}

-- The game notices a crash when the detectors of two real trains meet. A
-- displayed train has none, so its contact with the player's own train is
-- measured here and handed to the game's own crash_to_loco. Displayed trains
-- are never compared with each other: a crash concerns only its participants.
local HALF_LENGTH_CM = 1028
local HALF_WIDTH_CM = 200
local HALF_HEIGHT_CM = 300
local NEAR_CM = 10000
local TOUCHING_CM = 5
local APART_CM = 100
-- The other train is drawn slightly in the past.
local LEAD_MS = 80
local MAX_LEAD_CM = 200
local QUIET_MS = 3000
local RECOVERY_MS = 12000
local ENDS = {{x = HALF_LENGTH_CM, y = 0, z = 0}, {x = -HALF_LENGTH_CM, y = 0, z = 0}}
local level = {pitch = 0, yaw = 0, roll = 0}
local unit = {x = 1, y = 1, z = 1}
local contacts, last_tick, recover_at
local counter, report = os.time() * 1000, nil

function crash.reset()
    contacts, last_tick = {}, nil
    recover_at = nil
    report = nil
end

-- Distance of the ends of one car from the body of another, along that body.
local function gap_to(pose, other)
    local gap = math.huge
    for _, point in ipairs(ENDS) do
        local place = ue.compose_pose({point = pose.point, rotation = pose.rotation, scale = unit}, point, level, unit)
        local relative = ue.pose_in_frame(place, other).point
        if math.abs(relative.y) < HALF_WIDTH_CM and math.abs(relative.z) < HALF_HEIGHT_CM then
            gap = math.min(gap, math.abs(relative.x) - HALF_LENGTH_CM)
        end
    end
    return gap
end

local function fire(loco, contact, now)
    contact.quiet_until, recover_at = now + QUIET_MS, now + RECOVERY_MS
    ue.call(loco, "crash_to_loco")
end

local function measure(loco, mine, ghost, near, now, elapsed)
    local contact = ghost.contact
    local gap, distance = math.huge, math.huge
    for _, pose in ipairs(near) do
        for _, car in ipairs(mine) do
            local apart = math.sqrt(motion.distance_squared(pose.point, car.point))
            distance = math.min(distance, apart)
            if apart < 2 * HALF_LENGTH_CM + 500 then
                gap = math.min(gap, gap_to(car, pose), gap_to(pose, car))
            end
        end
    end
    local closing = math.max(0, (contact.distance or distance) - distance)
    -- A train that appears or jumps into another one has not crashed. All
    -- players start on the same tracks.
    local jumped = not contact.distance or closing > 800 + 6 * math.min(500, elapsed)
    contact.distance = distance
    local lead = elapsed > 0 and math.min(MAX_LEAD_CM, closing / elapsed * LEAD_MS) or 0
    if gap > APART_CM + lead then
        contact.apart = true
    elseif gap < TOUCHING_CM + lead then
        if contact.apart and not jumped and now >= (contact.quiet_until or 0) then
            counter = counter + 1
            report = {id = ghost.id, count = counter}
            fire(loco, contact, now)
        end
        contact.apart = false
    end
end

-- ``candidates`` are the displayed cars of all players.
function crash.tick(context, candidates, ghosts, player_id, enabled, now)
    local elapsed = last_tick and now - last_tick or 0
    last_tick = now
    local loco = own.loco(context)
    if loco and recover_at and now >= recover_at then
        -- The game releases the controls about 8 seconds after a crash, but
        -- not when the train was set up only moments before it.
        recover_at = nil
        if ue.get(loco, "crashed?") == true then pcall(function() loco["crashed?"] = false end) end
    end
    if not enabled or not loco then
        contacts = {}
        return
    end
    local center = motion.point(ue.result(own.body(loco), "K2_GetComponentLocation"))
    if not center then return end
    local near = {}
    for _, car in ipairs(candidates) do
        if motion.distance_squared(car.pose.point, center) < NEAR_CM ^ 2 then
            near[car.ghost.id] = near[car.ghost.id] or {}
            table.insert(near[car.ghost.id], car.pose)
        end
    end
    local mine
    for id, ghost in pairs(ghosts) do
        local contact = contacts[id] or {}
        contacts[id] = contact
        if near[id] then
            if not mine then
                mine = {}
                for _, car in ipairs(own.cars(now)) do mine[#mine + 1] = own.pose(car) end
            end
            measure(loco, mine, {id = id, contact = contact}, near[id], now, elapsed)
        else
            contact.distance, contact.apart = nil, true
        end
        -- The other participant may have measured the contact first, or the
        -- only one when the trains bounced apart between two samples.
        local told = ghost.crash
        if told and told.count ~= contact.told then
            if contact.heard and told.with == player_id and near[id] and now >= (contact.quiet_until or 0) then
                contact.apart = false
                fire(loco, contact, now)
            end
            contact.told = told.count
        end
        contact.heard = true
    end
    for id in pairs(contacts) do if not ghosts[id] then contacts[id] = nil end end
end

-- The last crash of the own train, for its other participant.
function crash.export()
    if not report or not report.id:match("^[%w_%-]+$") then return "" end
    return string.format(',"crash":{"with":"%s","count":%d}', report.id, report.count)
end

crash.reset()
return crash
