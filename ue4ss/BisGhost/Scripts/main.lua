local decode = require("ghost_json")
local motion = require("ghost_motion")
local ue = require("ghost_unreal")
local train = require("ghost_train")
local world_sync = require("ghost_world")
local overlay = require("ghost_overlay")

local SAMPLE_INTERVAL_MS = 15
local PEER_GRACE_MS = 1250
local SLOT_GRACE_MS = 1000
local MAX_SPAWNS_PER_FRAME = 4
local BASE_PARTS = 6
local DRAW_DISTANCE_CM = 120000
local KEEP_DISTANCE_CM = 135000
local ghosts, retired = {}, {}
local world, context, camera, level_name, last_tick, next_read, next_lookup
local last_raw, last_payload
local peer_rows = {}
local avatar_asset, next_avatar_lookup = nil, 0
local train_collisions = false

local function env(name)
    local value = os.getenv(name)
    if value and value ~= "" then return value end
end

local function feed_path()
    local configured = env("BIS_MP_REMOTE_PIPE") or env("BIS_MP_REMOTE_FILE")
    if configured then return configured end
    local home = env("BIS_TELEMETRY_HOME")
    if not home then
        local local_data = env("LOCALAPPDATA")
        home = local_data and (local_data .. "/BackInServiceSDK")
            or ((env("USERPROFILE") or env("HOME") or ".") .. "/.backinservice-sdk")
    end
    return home .. "/mp_remote.json"
end

local pipe = env("BIS_MP_REMOTE_PIPE")
local path = feed_path()

local function decode_feed(raw)
    local first_line, from = raw:match("^([^\n]+)\n()")
    local prefix = first_line and first_line:match('^(.*),"peers":%[$')
    if not prefix then return decode(raw) end
    local payload = decode(prefix .. "}")
    local peers, rows = {}, {}
    for line in raw:sub(from):gmatch("[^\n]+") do
        if line == "]}" then break end
        local row = line:sub(-1) == "," and line:sub(1, -2) or line
        local peer = peer_rows[row] or decode(row)
        peers[#peers + 1], rows[row] = peer, peer
    end
    payload.peers, peer_rows = peers, rows
    return payload
end

local function read_feed(wall_ms)
    local file = io.open(path, "rb")
    if not file then return last_payload end
    local raw = file:read(pipe and "*l" or 1000001)
    file:close()
    if raw and raw ~= last_raw and #raw <= 1000000 then
        local ok, payload = pcall(decode_feed, raw)
        last_raw = raw
        if ok and type(payload) == "table" then
            -- Older explicitly configured pipe writers don't send a heartbeat
            -- timestamp. Treat a changed packet from them as a fresh sample.
            payload.generated_ms = tonumber(payload.generated_ms) or wall_ms
            last_payload = payload
        end
    end
    return last_payload
end

local function reset_world()
    -- The engine destroys old-world actors on travel. Drop Lua references
    -- before touching cached objects from the next map.
    world, context, camera, level_name, last_tick = nil, nil, nil, nil, nil
    next_read, next_lookup = 0, 0
    ghosts, retired = {}, {}
    avatar_asset, next_avatar_lookup = nil, 0
    train_collisions = false
    train.reset()
    world_sync.reset()
    overlay.reset()
end

local function get_world()
    if ue.valid(world) then return world end
    local now = os.clock()
    if now < next_lookup then return nil end
    next_lookup = now + 0.5
    context = ue.find_first("playerController_C") or ue.find_first("BP_FirstPersonCharacter_C")
        or ue.find_first("BP_Train_Master_TM_NewOVRDRW_V2_C") or ue.find_first("BP_Train_8171_C")
        or ue.find_first("BP_Train_8172_C") or ue.find_first("BP_train_master_BASE_C")
    world = context and ue.result(context, "GetWorld")
    if ue.valid(world) then
        level_name = ue.name(world)
        return world
    end
end

local function retire(slot)
    -- The scene root can hide its attached mesh, sign and light components in
    -- one call. Destroy actors in batches so disconnects don't stall a frame.
    ue.call(ue.get(slot.actor, "RootComponent"), "SetHiddenInGame", true, true)
    for _, item in pairs(slot.meshes) do retired[#retired + 1] = item.actor end
    for _, item in pairs(slot.extras) do if item then retired[#retired + 1] = item.actor end end
    retired[#retired + 1] = slot.actor
end

local function remove_player(ghost)
    for _, item in pairs({label = ghost.label, avatar = ghost.avatar}) do
        ue.call(item.actor, "SetActorHiddenInGame", true)
        retired[#retired + 1] = item.actor
    end
    for _, slot in pairs(ghost.slots) do retire(slot) end
end

local function remember(ghost, peer, payload, now)
    if ghost.seq ~= nil and ghost.seq == peer.seq and ghost.stamp == peer.timestamp_ms
        and ghost.received_ms == peer.received_ms then return end
    if ghost.seq and type(peer.seq) == "number" and peer.seq < ghost.seq then
        ghost.motion, ghost.walk = {}, {} -- a peer reconnected with a new sequence
    end
    ghost.seq, ghost.stamp, ghost.received_ms = tonumber(peer.seq), peer.timestamp_ms, peer.received_ms
    ghost.name = type(peer.name) == "string" and peer.name or ghost.id
    local age = math.max(0, math.min(500, payload.generated_ms - (tonumber(peer.received_ms) or payload.generated_ms)))
    local arrival = now - age
    local poses, metadata = motion.consist(peer)
    motion.push(ghost.motion, poses, peer.timestamp_ms, arrival, 5500)
    ghost.metadata = metadata
    local avatar = type(peer.player_avatar) == "table" and peer.player_avatar or {}
    local avatar_pos = motion.point(avatar.world_position) or motion.point(avatar.position)
    local avatar_rotation = motion.rotation(avatar.rotation)
    ghost.in_cab = avatar.mode == "cab"
    if avatar.mode == "onfoot" and avatar_pos then
        motion.push(ghost.walk, {body = {point = avatar_pos, rotation = {
            yaw = avatar_rotation and avatar_rotation.yaw or 0, pitch = 0, roll = 0,
        }}}, peer.avatar_timestamp_ms or peer.timestamp_ms, arrival, 850)
        ghost.on_foot = true
    else
        ghost.on_foot = false
        if ghost.in_cab then ghost.walk = {} end
    end
end

local function get_camera()
    if not ue.valid(camera) then
        camera = ue.get(context, "PlayerCameraManager")
        if not ue.valid(camera) then camera = ue.find_first("PlayerCameraManager") end
    end
    local point = motion.point(ue.result(camera, "GetCameraLocation"))
        or motion.point(ue.result(context, "K2_GetActorLocation")) or {x = 0, y = 0, z = 0}
    local rotation = motion.rotation(ue.result(camera, "GetCameraRotation"))
    return point, rotation and {pitch = -rotation.pitch, yaw = rotation.yaw + 180, roll = 0}
        or {pitch = 0, yaw = 180, roll = 0}
end

local function get_avatar_asset(now)
    if ue.valid(avatar_asset) then return avatar_asset end
    if now < next_avatar_lookup then return nil end
    next_avatar_lookup = now + 3000
    for _, mesh in ipairs(ue.find_all("SkeletalMesh")) do
        local name = ue.name(mesh)
        if name == "ridic_v5_UE4" or name == "ridic_tlusty_v4_UE4" then
            avatar_asset = mesh
            return mesh
        end
    end
end

local function new_avatar(pose, mesh, parent, seat)
    local actor = ue.spawn(world, "SkeletalMeshActor", pose)
    if not actor then return nil end
    local component = ue.get(actor, "SkeletalMeshComponent")
    local assigned = ue.valid(component) and ue.call(component, "SetSkeletalMeshAsset", mesh)
    if not assigned or (parent and not ue.attach(actor, parent, seat)) then
        ue.destroy(actor)
        return nil
    end
    ue.call(component, "SetCollisionEnabled", 0)
    return {actor = actor, pose = pose, parent = parent}
end

local function update_player(ghost, point, facing, anchor, cab_slot, now, budget)
    local walk = ghost.on_foot and motion.at(ghost.walk, now)
    local pose = walk and walk.body
    if pose then
        -- The shipped driver skeleton's authored forward axis is aside from the
        -- player's movement heading. Rotating the clone by -90 degrees makes
        -- the model's front match the reported view direction.
        pose = {point = pose.point, rotation = {pitch = pose.rotation.pitch or 0,
            yaw = ((pose.rotation.yaw - 90 + 180) % 360) - 180, roll = pose.rotation.roll or 0}}
    end
    local seat = ghost.in_cab and cab_slot and cab_slot.lod > 0 and cab_slot.model.driver_pose
    local parent = seat and cab_slot.actor or nil
    if ghost.avatar and (ghost.avatar.parent ~= parent or (not pose and not seat)) then
        ue.destroy(ghost.avatar.actor)
        ghost.avatar = nil
    end
    local avatar_point = pose and pose.point or (anchor and anchor.point)
    if not avatar_point or motion.distance_squared(point, avatar_point) > KEEP_DISTANCE_CM ^ 2 then
        if ghost.avatar then ue.destroy(ghost.avatar.actor); ghost.avatar = nil end
        if ghost.label then ue.destroy(ghost.label.actor); ghost.label = nil end
        return budget
    end
    if pose then -- position from the character capsule; the mesh is placed at its feet
        pose = {point = {x = pose.point.x, y = pose.point.y, z = pose.point.z - 88}, rotation = pose.rotation}
    end
    if (pose or seat) and not ghost.avatar and budget > 0 and now >= (ghost.avatar_retry or 0) then
        ghost.avatar_retry = now + 1000
        local mesh = seat and cab_slot.model.driver_mesh
        if not ue.valid(mesh) then mesh = get_avatar_asset(now) end
        if ue.valid(mesh) then
            ghost.avatar = new_avatar(pose or cab_slot.pose, mesh, parent, seat)
            budget = budget - 1
        end
    elseif pose and ghost.avatar then
        ue.move(ghost.avatar, pose)
    end
    local label_pose = {point = {x = avatar_point.x, y = avatar_point.y,
        z = avatar_point.z + (pose and 120 or 395)}, rotation = facing}
    if not ghost.label and budget > 0 and now >= (ghost.label_retry or 0) then
        ghost.label_retry = now + 1000
        ghost.label = train.label(world, label_pose, ghost.name, 110)
        budget = budget - 1
    elseif ghost.label then
        if ghost.label.text ~= ghost.name and train.text(ghost.label.component, ghost.name) then
            ghost.label.text = ghost.name
        end
        ue.move(ghost.label, label_pose)
    end
    return budget
end

local function candidate_cars(point, now)
    local cars = {}
    for _, ghost in pairs(ghosts) do
        ghost.anchor, ghost.cab_slot = nil, nil
        local poses = motion.at(ghost.motion, now)
        for id, pose in pairs(poses or {}) do
            local details = ghost.metadata[id]
            if details then
                local slot = ghost.slots[id]
                if details.possessed or not ghost.anchor then ghost.anchor = pose end
                if details.possessed then ghost.cab_slot = slot end
                local distance = motion.distance_squared(point, pose.point)
                local limit = slot and slot.lod and slot.lod > 0 and KEEP_DISTANCE_CM or DRAW_DISTANCE_CM
                if distance < limit ^ 2 then
                    cars[#cars + 1] = {id = id, ghost = ghost, slot = slot, pose = pose, details = details, distance = distance}
                    if slot then slot.last_seen = now end
                elseif slot then
                    train.set_lod(slot, 0)
                    train.update_details(world, slot, details, false, false, 0, 0)
                end
            end
        end
        for id, slot in pairs(ghost.slots) do
            if not ghost.metadata[id] or now - slot.last_seen > SLOT_GRACE_MS then
                retire(slot)
                ghost.slots[id] = nil
            end
        end
    end
    table.sort(cars, function(a, b)
        if a.distance ~= b.distance then return a.distance < b.distance end
        if a.ghost.id ~= b.ghost.id then return a.ghost.id < b.ghost.id end
        return a.id < b.id
    end)
    return cars
end

local function draw_cars(cars, now, dt, budget)
    local light_count, close_count = 0, 0
    for _, candidate in ipairs(cars) do
        local slot, details = candidate.slot, candidate.details
        local close = close_count < 4 and candidate.distance < (slot and slot.close and 8000 or 6500) ^ 2
        if close then close_count = close_count + 1 end
        candidate.close = close
        if slot then
            ue.move(slot, candidate.pose)
            slot.close = close
            train.set_lod(slot, math.min(close and 44 or BASE_PARTS, #slot.model.parts))
        else
            candidate.model = train.get_template(details.class, details.role, now, world)
        end
    end

    -- Budget newly allocated actors after moving the existing ones. The first
    -- pass admits complete bodies, then lights/signs, then decorative meshes.
    local deadline = os.clock() + 0.0025
    local function can_spawn(cost)
        return budget >= cost and (budget == MAX_SPAWNS_PER_FRAME or os.clock() < deadline)
    end
    for _, candidate in ipairs(cars) do
        if not candidate.slot and candidate.model and can_spawn(2) then
            budget = budget - 1
            local slot = train.create(world, candidate.pose, candidate.model)
            if slot then
                train.set_collisions(slot, train_collisions)
                budget = budget - 1
                if train.add_mesh(world, slot) then
                    slot.close, slot.last_seen = candidate.close, now
                    train.set_lod(slot, math.min(candidate.close and 44 or BASE_PARTS, #slot.model.parts))
                    candidate.slot = slot
                    candidate.ghost.slots[candidate.id] = slot
                    if candidate.details.possessed then candidate.ghost.cab_slot = slot end
                else
                    ue.destroy(slot.actor)
                end
            end
        end
    end
    for _, candidate in ipairs(cars) do
        local slot, details = candidate.slot, candidate.details
        if slot then
            candidate.light = light_count < 24 and candidate.distance < 35000 ^ 2
                and (details.lights == true or details.saloon_light == true)
            if candidate.light then light_count = light_count + 1 end
            local remaining = can_spawn(1) and math.min(2, budget) or 0
            budget = budget - remaining + train.update_details(world, slot, candidate.details,
                candidate.light, candidate.distance < 28000 ^ 2, dt, remaining)
        end
    end
    for _, candidate in ipairs(cars) do
        if not can_spawn(1) then break end
        local slot = candidate.slot
        if slot and slot.mesh_count < slot.lod then
            train.add_mesh(world, slot)
            budget = budget - 1
        end
    end
    return budget
end

local function tick()
    local current_world = get_world()
    if not current_world then return end
    local statics = ue.object("/Script/Engine.Default__GameplayStatics")
    local seconds = ue.result(statics, "GetRealTimeSeconds", current_world)
    if type(seconds) ~= "number" then return end
    local now = seconds * 1000
    if last_tick and now <= last_tick then return end
    local dt = last_tick and math.min(100, now - last_tick) or 0
    last_tick = now
    local wall = os.time() * 1000
    local payload = last_payload
    if now >= next_read then
        next_read = now + SAMPLE_INTERVAL_MS
        payload = read_feed(wall)
    end
    if not payload or wall - payload.generated_ms > 2500 then payload = {} end
    local collisions = type(payload.config) == "table" and payload.config.train_collisions == true
    if collisions ~= train_collisions then
        train_collisions = collisions
        for _, ghost in pairs(ghosts) do
            for _, slot in pairs(ghost.slots) do train.set_collisions(slot, collisions) end
        end
    end
    world_sync.tick(current_world, payload, now, wall)
    for _, peer in ipairs(type(payload.peers) == "table" and payload.peers or {}) do
        local id = peer.player_id
        if type(id) == "string" and id ~= "" and (not level_name or not peer.world_id or peer.world_id == level_name) then
            local ghost = ghosts[id]
            if not ghost then
                ghost = {id = id, slots = {}, motion = {}, walk = {}, metadata = {}}
                ghosts[id] = ghost
            end
            ghost.seen = now
            if ghost.peer ~= peer then
                remember(ghost, peer, payload, now)
                ghost.peer = peer
            end
        end
    end
    for id, ghost in pairs(ghosts) do
        if now - ghost.seen > PEER_GRACE_MS then
            remove_player(ghost)
            ghosts[id] = nil
        end
    end
    for _ = 1, math.min(10, #retired) do ue.destroy(table.remove(retired)) end
    local point, facing = get_camera()
    overlay.tick(current_world, camera, payload)
    if next(ghosts) == nil then return end
    train.build_template(now)
    local budget = draw_cars(candidate_cars(point, now), now, dt, MAX_SPAWNS_PER_FRAME)
    for _, ghost in pairs(ghosts) do
        budget = update_player(ghost, point, facing, ghost.anchor, ghost.cab_slot, now, budget)
    end
end

reset_world()
if RegisterLoadMapPreHook then RegisterLoadMapPreHook(reset_world) end
if ModRef then ModRef.OnUnload = function()
    for _, ghost in pairs(ghosts) do remove_player(ghost) end
    for _, actor in ipairs(retired) do ue.destroy(actor) end
    reset_world()
end end
print("[BisGhost] rendering multiplayer from " .. path)
if EngineTickAvailable and LoopInGameThreadAfterFrames then
    LoopInGameThreadAfterFrames(1, tick)
else
    LoopInGameThreadWithDelay(8, tick)
end
