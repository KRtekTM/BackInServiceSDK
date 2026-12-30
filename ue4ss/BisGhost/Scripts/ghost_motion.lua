local motion = {}
local CAR_SPACING_CM = 2050 -- measured between coupled 81-71 and Ecs cars
local MIN_DELAY_MS, MAX_DELAY_MS = 35, 170
local MAX_PREDICTION_MS = 140
local MAX_SAMPLES = 6
-- A train is replayed later than a walking player, but evenly.
local TRAIN_SPEED = 2000 -- cm/s, only tracks of trains allow more
local HALF_GAPS, MIN_HALF_MS, MAX_HALF_MS = 2.2, 110, 750
local SPARE_MS, MAX_TRAIN_SAMPLES, CLOCK_STEER = 20, 64, 0.03
-- A train cannot change its speed at once. Over a gap it goes on as before, then it slows down.
local TRUST_MS, SLOWING_MS = 250, 200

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

-- The samples of a train keep the times of their sender. How late they come only leads
-- the clock that replays them, so a trembling network does not move the train.
local function push_train(track, poses, stamp, arrival, max_speed)
    local samples = track.samples or {}
    local previous = samples[#samples]
    if previous and stamp == track.stamp and same_poses(previous.poses, poses) then return end
    if previous then
        for id in pairs(previous.poses) do
            if not poses[id] then previous = nil break end -- another train
        end
    end
    if not previous or arrival - (track.arrival or arrival) > 1000
        or stamp < track.stamp or stamp - track.stamp > 1000 then
        samples, previous = {}, nil
        track.base, track.low, track.late, track.gaps, track.play, track.half = arrival - stamp, 0, 0, {}, nil, nil
    end
    local lag = arrival - stamp - track.base
    track.low = math.min(lag, track.low + 0.05)
    track.late = math.max(math.min(lag - track.low, 250), track.late * 0.995)
    local at = stamp + track.base
    if previous then
        at = math.max(at, previous.at + (stamp == track.stamp and 4 or 0.5))
        local gap = at - previous.at
        local limit = math.max(400, max_speed * gap / 1000 * 2.5)
        for id, pose in pairs(poses) do
            local before = previous.poses[id]
            if not before or motion.distance_squared(pose.point, before.point) > limit * limit then
                samples, previous, track.play = {}, nil, nil -- teleport or another train
                break
            end
        end
        if previous then
            table.insert(track.gaps, gap)
            if #track.gaps > 12 then table.remove(track.gaps, 1) end
        end
    end
    samples[#samples + 1] = {at = at, poses = poses}
    if #samples > MAX_TRAIN_SAMPLES then table.remove(samples, 1) end
    track.samples, track.stamp, track.arrival = samples, stamp, arrival
end

function motion.push(track, poses, stamp, arrival, max_speed)
    if max_speed > TRAIN_SPEED and finite(stamp) then return push_train(track, poses, stamp, arrival, max_speed) end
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

-- Cars are shown a moment later than they are known, so their doors and the sound of
-- them wait for the same moment.
function motion.note_doors(ghost, metadata, arrival)
    local known = ghost.doors or {}
    ghost.doors = {}
    for id, details in pairs(metadata) do
        local car = known[id] or {}
        for _, side in ipairs({"left_door", "right_door"}) do
            local door = car[side] or {shown = details[side], last = details[side], waiting = {}}
            if details[side] ~= door.last then
                door.last = details[side]
                door.waiting[#door.waiting + 1] = {at = arrival, open = details[side]}
            end
            car[side], details[side] = door, door.shown
        end
        ghost.doors[id] = car
    end
end

function motion.move_doors(ghost, now)
    for id, car in pairs(ghost.doors or {}) do
        for side, door in pairs(car) do
            while door.waiting[1] and now - (ghost.motion.delay or 0) >= door.waiting[1].at do
                door.shown = table.remove(door.waiting, 1).open
                if ghost.metadata[id] then ghost.metadata[id][side] = door.shown end
            end
        end
    end
end

-- The newest known place, without interpolation.
function motion.newest(track)
    local samples = track.samples
    if samples and #samples > 0 then
        local _, pose = next(samples[#samples].poses)
        return pose and pose.point
    end
end

local FIELDS = {{"point", "x"}, {"point", "y"}, {"point", "z"}, {"rotation", "pitch"}, {"rotation", "yaw"}, {"rotation", "roll"}}

-- The share of every sample in the place at ``time``: a straight line laid through the
-- samples around it, the near ones count more. All cars get the same shares, so they
-- keep their distances. A sample comes in and goes out with none, so nothing jumps.
local function shares(samples, time, half)
    local list, s0, s1, s2 = {}, 0, 0, 0
    for index, sample in ipairs(samples) do
        local d = (sample.at - time) / half
        if d > -1 and d < 1 then
            local w = (1 - d * d) ^ 2
            list[#list + 1] = {index = index, w = w, d = d}
            s0, s1, s2 = s0 + w, s1 + w * d, s2 + w * d * d
        end
    end
    local spread = s0 * s2 - s1 * s1
    if #list >= 2 and spread > 0.002 * s0 * s0 then
        for _, item in ipairs(list) do item.w = item.w * (s2 - s1 * item.d) / spread end
        return list
    end
    local right = #samples
    while right > 2 and samples[right - 1].at >= time do right = right - 1 end
    local left, last = samples[right - 1], samples[right]
    local part = math.max(0, math.min(1, (time - left.at) / (last.at - left.at)))
    return {{index = right - 1, w = 1 - part}, {index = right, w = part}}
end

local function blend(samples, list)
    local out = {}
    local reference = samples[list[1].index].poses
    for id, base in pairs(reference) do
        local pose = {point = {}, rotation = {}}
        for _, field in ipairs(FIELDS) do
            local part, key = field[1], field[2]
            local origin, sum = base[part][key], 0
            for _, item in ipairs(list) do
                local value = samples[item.index].poses[id][part][key]
                sum = sum + item.w * (part == "rotation" and motion.angle_delta(value, origin) or value - origin)
            end
            pose[part][key] = origin + sum
        end
        out[id] = pose
    end
    return out
end

local function train_at(track, now)
    local samples = track.samples
    if track.shown_at == now and track.shown_samples == #samples and track.shown then return track.shown end
    local gaps = {table.unpack(track.gaps)}
    table.sort(gaps)
    local usual = gaps[(#gaps + 1) // 2] or 50
    local dt = math.max(0, now - (track.asked_at or now))
    local half = math.max(MIN_HALF_MS, math.min(MAX_HALF_MS, usual * HALF_GAPS))
    track.half = track.half and track.half + (half - track.half) * math.min(1, dt / 1500) or half
    -- At this delay the newest sample has just come when its share is still none.
    local wanted = now - track.low - (track.half + track.late + SPARE_MS)
    if not track.play or math.abs(wanted - track.play) > 1500 then
        track.play, track.rate, track.shown_play = wanted, 0, nil
    else
        -- A little faster or slower, and even that only gradually.
        local rate = math.max(-CLOCK_STEER, math.min(CLOCK_STEER, (wanted - track.play - dt) / 1000))
        track.rate = track.rate + (rate - track.rate) * math.min(1, dt / 300)
        track.play = track.play + dt * (1 + track.rate)
    end
    track.asked_at = now
    track.delay = now - track.low - track.play -- what is shown now came so long ago
    if #samples == 1 then return samples[1].poses end
    local newest = samples[#samples]
    local function curve(play)
        -- If the data are missing, go on for a moment, slower and slower.
        local ahead = math.max(0, play - newest.at)
        local slowing = math.max(0, math.min(ahead - TRUST_MS, SLOWING_MS))
        local time = math.min(play, newest.at) + math.min(ahead, TRUST_MS) + slowing * (1 - slowing / (2 * SLOWING_MS))
        return blend(samples, shares(samples, time, track.half + math.max(0, time - newest.at))), ahead > 0
    end
    local poses, lost = curve(track.play)
    if track.lost and track.shown_play and track.shown_stamp ~= track.stamp then
        -- They have come again: the train does not jump to where it really is.
        track.fix = {}
        for id, pose in pairs(curve(track.shown_play)) do
            local old = track.shown[id]
            if old then
                track.fix[id] = {x = old.point.x - pose.point.x, y = old.point.y - pose.point.y, z = old.point.z - pose.point.z}
            end
        end
    end
    track.lost, track.shown_play, track.shown_stamp = lost, track.play, track.stamp
    if track.fix then
        local fade, rest = math.exp(-dt / 300), 0
        for id, fix in pairs(track.fix) do
            fix.x, fix.y, fix.z = fix.x * fade, fix.y * fade, fix.z * fade
            local pose = poses[id]
            if pose then pose.point = {x = pose.point.x + fix.x, y = pose.point.y + fix.y, z = pose.point.z + fix.z} end
            rest = math.max(rest, math.abs(fix.x) + math.abs(fix.y) + math.abs(fix.z))
        end
        if rest < 0.05 or rest > 1000 then track.fix = nil end
    end
    while #samples > 2 and samples[2].at < math.min(track.play, newest.at) - track.half do table.remove(samples, 1) end
    track.shown, track.shown_at, track.shown_samples = poses, now, #samples
    return poses
end

function motion.at(track, now)
    local samples = track.samples
    if not samples or #samples == 0 then return nil end
    if track.gaps then return train_at(track, now) end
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
