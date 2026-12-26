local motion = {}
local CAR_SPACING_CM = 2050 -- measured between coupled 81-71 and Ecs cars
local MIN_DELAY_MS, MAX_DELAY_MS = 35, 170
local MAX_PREDICTION_MS = 140
local MAX_SAMPLES = 6

local function finite(value)
    return type(value) == "number" and value == value and math.abs(value) < math.huge
end

function motion.point(value)
    if type(value) ~= "table" and type(value) ~= "userdata" then return nil end
    local x, y, z = value.X or value.x, value.Y or value.y, value.Z or value.z
    if not finite(x) or not finite(y) or math.abs(x) > 1e7 or math.abs(y) > 1e7
        or (finite(z) and math.abs(z) > 1e7) then return nil end
    return { x = x, y = y, z = finite(z) and z or 0 }
end

function motion.rotation(value)
    if type(value) ~= "table" and type(value) ~= "userdata" then return nil end
    local p, y, r = value.Pitch or value.x, value.Yaw or value.y, value.Roll or value.z
    if not finite(y) then return nil end
    return { pitch = finite(p) and (p + 180) % 360 - 180 or 0, yaw = (y + 180) % 360 - 180,
        roll = finite(r) and (r + 180) % 360 - 180 or 0 }
end

function motion.angle_delta(a, b)
    return (a - b + 180) % 360 - 180
end

function motion.distance_squared(a, b)
    local x, y, z = a.x - b.x, a.y - b.y, a.z - b.z
    return x * x + y * y + z * z
end

-- Position and rotation of item ``index`` in the flat numbers of a feed row:
-- 0 is the walking player, cars start at 1. 1e9 fails the range check above.
function motion.unpack(numbers, index)
    if not numbers then return nil end
    local base = 4 + index * 6
    local x, y, z = numbers[base + 1], numbers[base + 2], numbers[base + 3]
    if not x or not y or math.abs(x) > 1e7 or math.abs(y) > 1e7 then return nil end
    local pitch, yaw, roll = numbers[base + 4], numbers[base + 5], numbers[base + 6]
    return {x = x, y = y, z = z and math.abs(z) <= 1e7 and z or 0},
        yaw and yaw ~= 1e9 and {pitch = pitch ~= 1e9 and (pitch + 180) % 360 - 180 or 0, yaw = (yaw + 180) % 360 - 180,
            roll = roll ~= 1e9 and (roll + 180) % 360 - 180 or 0} or nil
end

local function text(value)
    return type(value) == "string" and value ~= "" and value or nil
end

local function boolean(first, fallback)
    if type(first) == "boolean" then return first end
    if type(fallback) == "boolean" then return fallback end
end

local function names(list)
    local out = {}
    for _, name in ipairs(type(list) == "table" and list or {}) do
        if type(name) == "string" then out[name] = true end
    end
    return out
end

function motion.consist(peer)
    local train = type(peer.train) == "table" and peer.train or {}
    local raw = type(peer.consist) == "table" and peer.consist or {}
    local train_class = text(train.class_name)
    local anchor = motion.point(train.world_position)
    if #raw == 0 and (not anchor or not train_class) then return {}, {} end
    local count = math.min(16, #raw > 0 and #raw or math.max(1, math.floor(tonumber(train.wagon_count) or 1)))
    local train_rotation = motion.rotation(train.rotation)
    local cars, metadata = {}, {}
    local anchor_index = 1
    local name_counts = {}
    for index = 1, count do
        local name = text(type(raw[index]) == "table" and raw[index].name or nil)
        if name then name_counts[name] = (name_counts[name] or 0) + 1 end
    end
    for index = 1, count do
        local raw_car = type(raw[index]) == "table" and raw[index] or {}
        if raw_car.possessed == true then anchor_index = index end
        local class = text(raw_car.class_name)
        local role = text(raw_car.role)
        if role ~= "cab" and role ~= "wagon" then
            if class and class:lower():find("vagon", 1, true) then role = "wagon"
            elseif class == "BP_Train_8171_C" or class == "BP_Train_8172_C" then role = "cab"
            else role = index > 1 and index < count and "wagon" or "cab" end
        end
        if not class then
            class = train_class
            if role == "wagon" and (class == "BP_Train_8171_C" or class == "BP_Train_8172_C") then
                class = "BP_Train_8171_vagon_C"
            end
        end
        -- Live actor names carry the instance suffix, so they stay stable
        -- when Vagons is reordered. Names are only ambiguous if an exporter
        -- omits the suffix; keep the array position as the fallback.
        local raw_name = text(raw_car.name)
        local unique_name = raw_name and name_counts[raw_name] == 1
        local id = unique_name and (raw_name .. "/" .. (class or "") .. "/" .. role)
            or (index .. "/" .. (class or "") .. "/" .. role)
        local beam = tonumber(raw_car.headlight_state)
            or (raw_car.headlights_on == true and raw_car.possessed == true and 1) or 0
        local point, rotation = motion.unpack(peer.motion, index)
        if not peer.motion then
            point, rotation = motion.point(raw_car.world_position), motion.rotation(raw_car.rotation)
        end
        cars[index] = { id = id, point = point, rotation = rotation }
        metadata[id] = {
            index = index, name = raw_name, class = class, role = role, possessed = raw_car.possessed == true,
            -- The lamps every car really shows. A sender without them only
            -- knows that the driven cab has its headlights on.
            low_beam = beam >= 1, high_beam = beam >= 2,
            tail_lights = raw_car.tail_lights_on == true,
            saloon_light = boolean(raw_car.saloon_light_on),
            cab_light = raw_car.cab_light_on == true,
            left_door = boolean(raw_car.left_door_open, train.left_door_open),
            right_door = boolean(raw_car.right_door_open, train.right_door_open),
            open_doors = names(raw_car.open_doors),
            destination = text(raw_car.destination) or text(train.destination),
            code = text(raw_car.route_code) or text(train.route_code),
            number = text(raw_car.vehicle_number),
        }
    end
    local first, any_measured = cars[anchor_index], false
    for _, car in ipairs(cars) do any_measured = any_measured or car.point ~= nil end
    first.point = first.point or anchor
    if not any_measured and anchor and train_rotation then
        local yaw = math.rad(train_rotation.yaw)
        for index, car in ipairs(cars) do
            local distance = (index - anchor_index) * CAR_SPACING_CM
            -- The rear cab of a consist faces the other way.
            local reversed = index == count and count > 1 and metadata[car.id].role == "cab"
            car.rotation = car.rotation or {pitch = 0, roll = 0,
                yaw = train_rotation.yaw + (reversed and anchor_index ~= index and 180 or 0)}
            car.point = car.point or { x = anchor.x - distance * math.cos(yaw), y = anchor.y - distance * math.sin(yaw), z = anchor.z }
        end
    end
    local poses = {}
    for index, car in ipairs(cars) do
        if car.point then
            local rotation = car.rotation or train_rotation
            if not car.rotation then
                local before = index > 1 and cars[index - 1].point or car.point
                local after = index < #cars and cars[index + 1].point or car.point
                local dx, dy = before.x - after.x, before.y - after.y
                if dx * dx + dy * dy > 1 then
                    local yaw = math.deg(math.atan(dy, dx))
                    if rotation and math.abs(motion.angle_delta(yaw, rotation.yaw)) > 90 then yaw = yaw + 180 end
                    rotation = { pitch = (rotation or {}).pitch or 0, yaw = yaw, roll = (rotation or {}).roll or 0 }
                end
            end
            poses[car.id] = { point = car.point, rotation = rotation or { pitch = 0, yaw = 0, roll = 0 } }
        end
    end
    return poses, metadata
end

local function same_poses(previous, poses)
    for id, pose in pairs(poses) do
        local prior = previous[id]
        if not prior or motion.distance_squared(pose.point, prior.point) ~= 0
            or pose.rotation.yaw ~= prior.rotation.yaw or pose.rotation.pitch ~= prior.rotation.pitch
            or pose.rotation.roll ~= prior.rotation.roll then return false end
    end
    for id in pairs(previous) do if not poses[id] then return false end end
    return true
end

function motion.push(track, poses, stamp, arrival, max_speed)
    local samples = track.samples or {}
    local previous = samples[#samples]
    if previous and stamp == track.stamp and same_poses(previous.poses, poses) then return end
    local at = arrival
    if finite(stamp) then
        local measured_offset = arrival - stamp
        if not previous or arrival - (track.arrival or arrival) > 600
            or (track.stamp and (stamp < track.stamp or stamp - track.stamp > 600)) then
            track.offset, samples, previous = measured_offset, {}, nil
        end
        -- Equal timestamps from legacy exporters still carry real movement.
        -- Time those samples by arrival instead of inventing 1 ms intervals.
        if stamp ~= track.stamp then
            track.offset = math.min(measured_offset, (track.offset or measured_offset) + 0.5)
            local mapped = stamp + track.offset
            -- How late samples come after the quickest ones; decays slowly.
            track.late = math.max(math.min(arrival - mapped, 120), (track.late or 0) * 0.97)
            if (not previous or mapped > previous.at + 4) and arrival - mapped < 180 then at = mapped end
        end
    end
    if previous and at <= previous.at then return end
    if previous then
        local gap = at - previous.at
        local limit = math.max(400, max_speed * gap / 1000 * 2.5)
        for id, pose in pairs(poses) do
            if previous.poses[id] and motion.distance_squared(pose.point, previous.poses[id].point) > limit * limit then
                samples, previous = {}, nil -- teleport or possession change
                break
            end
        end
        if previous and gap <= 180 then
            track.period = track.period and (track.period * 0.8 + gap * 0.2) or gap
        end
    end
    samples[#samples + 1] = { at = at, poses = poses }
    if #samples > MAX_SAMPLES then table.remove(samples, 1) end
    track.samples, track.stamp, track.arrival = samples, stamp, arrival
end

-- The newest known place, without interpolation.
function motion.newest(track)
    local samples = track.samples
    if samples and #samples > 0 then
        local _, pose = next(samples[#samples].poses)
        return pose and pose.point
    end
end

function motion.at(track, now)
    local samples = track.samples
    if not samples or #samples == 0 then return nil end
    local latest = samples[#samples]
    if #samples == 1 then return latest.poses end
    local wanted = math.max(MIN_DELAY_MS, math.min(MAX_DELAY_MS, (track.period or 50) + math.max(12, (track.late or 0) + 4)))
    -- A sudden change of the delay would stop or jerk a moving train.
    local step = math.max(0, now - (track.asked_at or now)) * 0.08
    local delay = track.delay and math.max(track.delay - step, math.min(track.delay + step, wanted)) or wanted
    track.delay, track.asked_at = delay, now
    local target = math.max(samples[1].at, now - delay, track.render_at or 0)
    track.render_at = target
    local left, right = samples[#samples - 1], latest
    for index = 2, #samples do
        if target <= samples[index].at then
            left, right = samples[index - 1], samples[index]
            break
        end
    end
    local span = right.at - left.at
    local amount = math.min(1, (target - left.at) / span)
    if target > right.at and span >= 12 and span <= 180 then
        -- Ease out a short extrapolation rather than jumping or adding a
        -- second permanently trailing position filter.
        local ahead = math.min(target - right.at, MAX_PREDICTION_MS)
        amount = 1 + ahead * (1 - ahead / (2 * MAX_PREDICTION_MS)) / span
    end
    if amount == 1 then return right.poses end
    local interpolated = {}
    for id, b in pairs(right.poses) do
        local a = left.poses[id]
        if a and motion.distance_squared(a.point, b.point) < 1e-6
            and a.rotation.yaw == b.rotation.yaw and a.rotation.pitch == b.rotation.pitch and a.rotation.roll == b.rotation.roll then a = nil end
        if not a then
            interpolated[id] = b
        else
            local rotation_amount = math.min(1, amount)
            interpolated[id] = {
                point = { x = a.point.x + (b.point.x - a.point.x) * amount,
                    y = a.point.y + (b.point.y - a.point.y) * amount, z = a.point.z + (b.point.z - a.point.z) * amount },
                rotation = { pitch = a.rotation.pitch + motion.angle_delta(b.rotation.pitch, a.rotation.pitch) * rotation_amount,
                    yaw = a.rotation.yaw + motion.angle_delta(b.rotation.yaw, a.rotation.yaw) * rotation_amount,
                    roll = a.rotation.roll + motion.angle_delta(b.rotation.roll, a.rotation.roll) * rotation_amount },
            }
        end
    end
    return interpolated
end

return motion
