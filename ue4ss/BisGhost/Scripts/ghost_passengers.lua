local motion = require("ghost_motion")
local ue = require("ghost_unreal")
local own = require("ghost_own")
local passengers = {}

-- The passengers of the player's own train, and their copies in the trains of
-- the others. Every game fills its stations with people of its own; what the
-- others have to see is who rides in a train, boards it and leaves it. Places
-- are told within a car, so they fit the car wherever it is being drawn.
local NPC_CLASS = "BASE_NPC_C"
local SCAN_MS, IDLE_SCAN_MS = 100, 500
local SETTLED_MS = 1500           -- a seated passenger is not measured every time
local NEAR_CM, LEAVE_CM = 2200, 2800   -- how far from its car somebody walks
local MAX_ROWS, MAX_FIGURES = 120, 90
local SHOW_CM, KEEP_CM = 7000, 8500
local WALK_SPEED_LIMIT = 600
local RETRY_MS = 5000
local ASSET_FOLDERS = {"^/Game/GEN3/NPC_models/[%w_%-%./]+$", "^/Game/GEN2/characters/[%w_%-%./]+$"}
local SIT_FIELDS = {"sit?", "siting"}

local known, models, model_index, car_names, car_index, next_id, next_scan, exported, walking
local shown, figure_count, missing

function passengers.reset()
    known, models, model_index, car_names, car_index, next_id, next_scan = {}, {}, {}, {}, {}, 1, 0
    exported, walking = "", false
    shown, figure_count, missing = {}, 0, {}
end

-- Reading ------------------------------------------------------------------

local function model_of(npc, mesh)
    local instance = ue.result(mesh, "GetAnimInstance")
    local shape = ue.path(ue.result(mesh, "GetSkeletalMeshAsset"))
    local moves = ue.valid(instance) and ue.path(ue.result(instance, "GetClass"))
    if not shape or not moves then return nil end
    local text = shape .. "|" .. moves
    if not model_index[text] then
        models[#models + 1] = text
        model_index[text] = #models
    end
    return model_index[text]
end

local function sits(mesh)
    local instance = ue.result(mesh, "GetAnimInstance")
    if not ue.valid(instance) then return false end
    for _, field in ipairs(SIT_FIELDS) do
        if ue.get(instance, field) == true then return true end
    end
    return false
end

local function world_pose(component)
    local point = motion.point(ue.result(component, "K2_GetComponentLocation"))
    local rotation = point and motion.rotation(ue.result(component, "K2_GetComponentRotation"))
    return rotation and {point = point, rotation = rotation} or nil
end

local function nearest_car(cars, point, limit)
    local best, found = limit ^ 2, nil
    for _, car in pairs(cars) do
        local distance = motion.distance_squared(car.pose.point, point)
        if distance < best then best, found = distance, car end
    end
    return found
end

local function row_of(npc, cars, record, now, told)
    local inside = ue.get(npc, "isAttached?") == true
    if inside and record and record.row and now < record.check_at and cars[record.car_key] then return record.row end
    local car, mesh
    if inside then
        local parent = ue.result(npc, "GetAttachParentActor")
        car = ue.valid(parent) and cars[ue.key(parent)] or nil
        if not car then return nil end
    elseif told and told(npc) then
        return nil
    elseif not record then
        -- Somebody the game has just sent to one of our cars.
        if ue.get(npc, "isCalled?") ~= true then return nil end
        local target = ue.get(npc, "Train Ref")
        if not (ue.valid(target) and cars[ue.key(target)]) then return nil end
    end
    mesh = ue.get(npc, "Mesh")
    local pose = ue.valid(mesh) and world_pose(mesh)
    if not pose then return nil end
    if not car then
        -- Keep the car, or the same step would be told in two frames.
        car = record and cars[record.car_key]
        if not car or motion.distance_squared(car.pose.point, pose.point) > LEAVE_CM ^ 2 then
            car = nearest_car(cars, pose.point, NEAR_CM)
        end
        if not car then return nil end
    end
    local model = record and record.model or model_of(npc, mesh)
    if not model then return nil end
    local place = ue.pose_in_frame(pose, car.pose)
    return {inside = inside, car = car, model = model, place = place, sits = inside and sits(mesh)}
end

local function own_cars(context, now)
    local cars, count = {}, 0
    if not own.loco(context) then return cars, 0 end
    for _, car in ipairs(own.cars(now)) do
        local pose = own.pose(car)
        local name = pose and ue.name(car)
        if name and name:match("^[%w_%-]+$") then
            if not car_index[name] then
                car_names[#car_names + 1] = name
                car_index[name] = #car_names
            end
            count = count + 1
            cars[ue.key(car)] = {pose = pose, index = car_index[name], key = ue.key(car)}
        end
    end
    return cars, count
end

local function quoted(list)
    return #list > 0 and '"' .. table.concat(list, '","') .. '"' or ""
end

-- ``told``: whether the others know about somebody on the platform already.
function passengers.scan(context, now, told)
    if now < next_scan then return end
    local cars, count = own_cars(context, now)
    next_scan = now + (walking and SCAN_MS or IDLE_SCAN_MS)
    if count == 0 then
        known, exported, walking = {}, "", false
        return
    end
    local fresh, riders, walkers = {}, {}, {}
    for _, npc in ipairs(ue.find_all(NPC_CLASS)) do
        if ue.valid(npc) and #riders + #walkers < MAX_ROWS then
            local key = ue.key(npc)
            local record = known[key]
            local row = row_of(npc, cars, record, now, told)
            if row then
                if not record then
                    record = {id = next_id}
                    next_id = next_id + 1
                end
                record.model, record.car_key = row.model, row.car.key
                fresh[key] = record
                local p = row.place.point
                -- Whole centimetres: a seated passenger must not be news.
                if row.inside and record.place and motion.distance_squared(record.place.point, p) < 9
                    and math.abs(motion.angle_delta(record.place.rotation.yaw, row.place.rotation.yaw)) < 4 then
                    row.place = record.place
                    p = row.place.point
                    if row ~= record.row then record.row, record.check_at = row, now + SETTLED_MS end
                else
                    record.row = nil
                end
                record.place = row.place
                local text = string.format("%d,%d,%d,%.0f,%.0f,%.0f,%.0f", record.id, row.model, row.car.index,
                    p.x, p.y, p.z, row.place.rotation.yaw)
                if row.inside then riders[#riders + 1] = text .. (row.sits and ",1" or ",0")
                else walkers[#walkers + 1] = text .. ",0" end
            end
        end
    end
    known, walking = fresh, #walkers > 0
    table.sort(riders)
    if #riders + #walkers == 0 then
        exported = ""
        return
    end
    exported = ',"passengers":{"models":[' .. quoted(models) .. '],"cars":[' .. quoted(car_names) .. ']},"riders":['
        .. table.concat(riders, ",") .. '],"walkers":[' .. table.concat(walkers, ",") .. "]"
end

function passengers.export()
    return exported
end

function passengers.moving()
    return walking
end

-- Drawing --------------------------------------------------------------------

local function asset(path, class, now)
    local allowed = false
    for _, folder in ipairs(ASSET_FOLDERS) do allowed = allowed or path:match(folder) ~= nil end
    if not allowed or now < (missing[path] or 0) then return nil end
    local found = ue.object(path)
    if not found and LoadAsset then
        pcall(LoadAsset, (path:match("^[^.]+")))
        found = ue.object(path)
    end
    if found and ue.class_name(found) == class then return found end
    missing[path] = now + RETRY_MS
end

local function remove(figures, id)
    ue.destroy(figures[id].actor)
    figures[id] = nil
    figure_count = figure_count - 1
end

function passengers.release()
    for _, figures in pairs(shown) do
        for id in pairs(figures) do remove(figures, id) end
    end
end

local function set_field(figure, field, value)
    local instance = ue.result(figure.component, "GetAnimInstance")
    if ue.valid(instance) then pcall(function() instance[field] = value end) end
end

local function animate(figure, speed, sitting)
    if math.abs(speed - figure.speed) > 12 or (speed == 0 and figure.speed ~= 0) then
        figure.speed = speed
        set_field(figure, "Speed", speed + 0.0)
    end
    if sitting ~= figure.sits then
        figure.sits = sitting
        -- The animation blueprints name the same thing in two ways.
        if figure.sit_field then set_field(figure, figure.sit_field, sitting) end
    end
end

local function create(world, slot, row, model, now)
    local shape, moves = model:match("^([^|]+)|([^|]+)$")
    local mesh = shape and asset(shape, "SkeletalMesh", now)
    local class = mesh and asset(moves, "AnimBlueprintGeneratedClass", now)
    if not class then return nil end
    local actor = ue.spawn(world, "SkeletalMeshActor", slot.pose)
    if not actor then return nil end
    local component = ue.get(actor, "SkeletalMeshComponent")
    if not (ue.valid(component) and ue.call(component, "SetSkeletalMeshAsset", mesh)
        and ue.attach(actor, ue.get(slot.actor, "RootComponent"), row.place, true)) then
        ue.destroy(actor)
        return nil
    end
    ue.call(component, "SetCollisionEnabled", 0)
    ue.call(component, "SetLightingChannels", true, true, false) -- as the train around them
    ue.call(component, "SetAnimInstanceClass", class)
    -- Nobody sees the steps of a passenger outside the view.
    pcall(function() component.VisibilityBasedAnimTickOption = 3 end)
    local figure = {actor = actor, component = component, slot = slot, model = model, speed = 0, sits = false, place = row.place}
    local instance = ue.result(component, "GetAnimInstance")
    for _, field in ipairs(SIT_FIELDS) do
        if ue.valid(instance) and type(ue.get(instance, field)) == "boolean" then figure.sit_field = field end
    end
    figure_count = figure_count + 1
    return figure
end

local function place_of(list, at)
    local x, y, z, yaw = list[at + 3], list[at + 4], list[at + 5], list[at + 6]
    for index = at, at + 7 do
        if type(list[index]) ~= "number" or math.abs(list[index]) > 1e6 then return nil end
    end
    if math.abs(x) > LEAVE_CM or math.abs(y) > LEAVE_CM or math.abs(z) > 1000 then return nil end
    return {point = {x = x, y = y, z = z}, rotation = {pitch = 0, yaw = yaw, roll = 0}}
end

local function read_rows(list, rows)
    for at = 1, math.min(#list - 7, MAX_ROWS * 8), 8 do
        local place = place_of(list, at)
        if place then
            rows[list[at]] = {model = list[at + 1], car = list[at + 2], place = place, sits = list[at + 7] == 1}
        end
    end
end

-- The parts of a feed row are the same tables until something changes.
function passengers.read(ghost, peer)
    local told = type(peer.passengers) == "table" and peer.passengers or nil
    local riders = type(peer.riders) == "table" and peer.riders or nil
    local walkers = type(peer.walkers) == "table" and peer.walkers or nil
    if told == ghost.told_passengers and riders == ghost.told_riders and walkers == ghost.told_walkers then return end
    ghost.told_passengers, ghost.told_riders, ghost.told_walkers = told, riders, walkers
    if not told then ghost.passengers = nil; return end
    local rows = {}
    read_rows(riders or {}, rows)
    read_rows(walkers or {}, rows)
    ghost.passengers = {rows = rows, models = type(told.models) == "table" and told.models or {},
        cars = type(told.cars) == "table" and told.cars or {}}
end

-- A walker goes evenly to the place told last; the next one is told when he
-- is about to get there.
local function walk(figure, row, now, dt)
    if figure.target ~= row.place then
        local period = math.max(60, math.min(400, now - (figure.told_at or now - SCAN_MS)))
        figure.period = figure.period and figure.period * 0.7 + period * 0.3 or period
        figure.target, figure.told_at, figure.from, figure.left = row.place, now, figure.place, figure.period * 1.15
        figure.total = figure.left
    end
    if figure.left <= 0 then
        if now - figure.told_at > 300 then animate(figure, 0, row.sits) end
        return
    end
    figure.left = math.max(0, figure.left - dt)
    local amount = 1 - figure.left / figure.total
    local a, b = figure.from, figure.target
    figure.place = {point = {x = a.point.x + (b.point.x - a.point.x) * amount, y = a.point.y + (b.point.y - a.point.y) * amount,
        z = a.point.z + (b.point.z - a.point.z) * amount},
        rotation = {pitch = 0, yaw = a.rotation.yaw + motion.angle_delta(b.rotation.yaw, a.rotation.yaw) * amount, roll = 0}}
    ue.move_inside(figure, figure.place)
    local speed = math.sqrt(motion.distance_squared(a.point, b.point)) * 1000 / figure.total
    if speed > WALK_SPEED_LIMIT or speed < 15 then speed = 0 end
    animate(figure, speed, row.sits)
end

function passengers.tick(world, ghosts, viewer, now, dt, budget)
    for id, figures in pairs(shown) do
        if not ghosts[id] then
            for key in pairs(figures) do remove(figures, key) end
            shown[id] = nil
        end
    end
    for id, ghost in pairs(ghosts) do
        local told = ghost.passengers
        local figures = shown[id] or {}
        shown[id] = figures
        local slots = {}
        for key, slot in pairs(told and ghost.slots or {}) do
            local name = ghost.metadata[key] and ghost.metadata[key].name
            if name and slot.pose and slot.lod and slot.lod > 0 then slots[name] = slot end
        end
        for key, figure in pairs(figures) do
            local row = told and told.rows[key]
            local slot = row and slots[told.cars[row.car] or ""]
            if not slot or figure.slot ~= slot or told.models[row.model] ~= figure.model
                or motion.distance_squared(viewer, slot.pose.point) > KEEP_CM ^ 2 then
                remove(figures, key)
            end
        end
        for key, row in pairs(told and told.rows or {}) do
            local figure = figures[key]
            if figure then
                walk(figure, row, now, dt)
            elseif budget > 0 and figure_count < MAX_FIGURES then
                local slot, model = slots[told.cars[row.car] or ""], told.models[row.model]
                if slot and type(model) == "string" and motion.distance_squared(viewer, slot.pose.point) < SHOW_CM ^ 2 then
                    figure = create(world, slot, row, model, now)
                    if figure then
                        budget = budget - 1
                        figures[key], figure.target, figure.told_at, figure.left = figure, row.place, now, 0
                        animate(figure, 0, row.sits)
                    end
                end
            end
        end
    end
    return budget
end

passengers.reset()
return passengers
