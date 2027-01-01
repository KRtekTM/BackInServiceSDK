local decode = require("ghost_json")
local motion = require("ghost_motion")
local ue = require("ghost_unreal")
local train = require("ghost_train")
local train_sound = require("ghost_train_sound")
local world_sync = require("ghost_world")
local lang = require("ghost_lang")
local overlay = require("ghost_overlay")
local widget = require("ghost_widget")
local menu = require("ghost_menu")
local ai = require("ghost_ai")
local tunnel = require("ghost_tunnel")
local arrivals = require("ghost_arrivals")
local ars = require("ghost_ars")
local avatars = require("ghost_avatar")
local torches = require("ghost_torch")
local can = require("ghost_can")
local crash = require("ghost_crash")
local ride = require("ghost_ride")
local vanish = require("ghost_vanish")
local daylight = require("ghost_daylight")
local own = require("ghost_own")
local first = require("ghost_first")
local own_sign = require("ghost_sign")
local passengers = require("ghost_passengers")
local crowd = require("ghost_crowd")
local notices = require("ghost_notices")
local radio = require("ghost_radio")
local dispatcher = require("ghost_dispatcher")
local depot = require("ghost_depot")
local graffiti = require("ghost_graffiti")
local spray = require("ghost_spray")
local handset = require("ghost_handset")
local hands = require("ghost_hands")
local shop = require("ghost_shop")
local inventory = require("ghost_inventory")
local hiss = require("ghost_hiss")
local crouch = require("ghost_crouch")
local jump = require("ghost_jump")
local tidy = require("ghost_tidy")
local mushroom = require("ghost_mushroom")
local forager = require("ghost_forager")
local chore_kit = require("brno_chore_kit")
local brno_place = require("brno_place")
local square = require("ghost_brno_square")
local brno = require("ghost_brno")
brno.use(square)
local street = require("ghost_street")
local portal, portal_brno = require("ghost_portal"), require("portal_brno")
local PORTALS = {praha = {place = require("street_place"), build = require("street_build")}, brno = portal_brno}
local dispatch = require("ghost_dispatch")
local curtain = require("ghost_curtain")
local landing = require("ghost_landing")
local veil = require("ghost_veil")
local tv = require("ghost_tv")
local fireworks = require("ghost_fireworks")
local birds = require("ghost_birds")
local live_map = require("ghost_map")
local postcard = require("ghost_postcard")
local start_sdk = require("ghost_start")
local gap = require("ghost_gap")

local SAMPLE_INTERVAL_MS = 15
local PEER_GRACE_MS = 1250
local SLOT_GRACE_MS = 1000
local MAX_SPAWNS_PER_FRAME = 4
local BASE_PARTS = 7
local MAX_LIT_CARS = 16
local COLLISION_DISTANCE_CM = 8000
local DRAW_DISTANCE_CM = 120000
local KEEP_DISTANCE_CM = 135000
local FAR_DISTANCE_CM = 175000
local LABEL_DISTANCE_CM = 40000
local ghosts, retired = {}, {}
local world, context, camera, level_name, last_tick, next_read, next_lookup
local last_raw, last_payload, feed_file
local peer_rows, peer_heads = {}, {}
local lists = setmetatable({}, {__mode = "k"})
local last_world_line, last_world
local train_collisions = false

local function env(name)
    local value = os.getenv(name)
    if value and value ~= "" then return value end
end

local function feed_path()
    local configured = env("BIS_MP_REMOTE_PIPE") or env("BIS_MP_REMOTE_FILE")
    if configured then return configured end
    -- Not in AppData: Windows hides there the files of Python from its store.
    -- paths.py in the launcher builds the same path.
    local home = env("BIS_TELEMETRY_HOME")
        or ((env("USERPROFILE") or env("HOME") or ".") .. "/.backinservice-sdk")
    return home .. "/mp_remote.json"
end

local pipe = env("BIS_MP_REMOTE_PIPE")
local path = feed_path()
graffiti.setup(path)
if not pipe then start_sdk.setup(path) end

local function known(value)
    return value ~= 1e9 and value or nil
end

-- Movement arrives as plain numbers after the named values, which are decoded
-- only when they change. Each sample is a new table: a new table is what marks
-- a new sample.
local function split_list(text, key)
    local before, list = text:match('^(.*),"' .. key .. '":%[([^%]]*)%]$')
    return before or text, list
end

-- The same text gives the same table, so its reader sees that nothing changed.
local function numbers_of(head, key, text)
    if not text then return nil end
    local last = lists[head] or {}
    lists[head] = last
    if not last[key] or last[key].text ~= text then
        local numbers = {}
        for value in text:gmatch("[^,]+") do numbers[#numbers + 1] = tonumber(value) end
        last[key] = {text = text, numbers = numbers}
    end
    return last[key].numbers
end

local function decode_peer(row)
    local text, list = row:match('^(.*),"motion":%[([^%]]*)%]}$')
    if not text then return decode(row) end
    -- The passengers of a train are plain numbers too.
    local walkers, riders, people, torch, can, phone, noise
    text, noise = split_list(text, "sound")
    text, phone = split_list(text, "handset")
    text, can = split_list(text, "spray")
    text, torch = split_list(text, "torch")
    text, walkers = split_list(text, "walkers")
    text, riders = split_list(text, "riders")
    text, people = split_list(text, "people")
    local head = peer_heads[text] or decode(text .. "}")
    local n, count = {}, 0
    for value in list:gmatch("[^,]+") do count = count + 1; n[count] = tonumber(value) end
    return {head = head, head_text = text, player_id = head.player_id, name = head.name, sdk = head.sdk, world_id = head.world_id, train = head.train,
        consist = head.consist, player_avatar = head.player_avatar, motion = n,
        passengers = head.passengers, riders = numbers_of(head, "riders", riders), walkers = numbers_of(head, "walkers", walkers),
        crowd = head.crowd, people = numbers_of(head, "people", people),
        torch = numbers_of(head, "torch", torch), spray = numbers_of(head, "spray", can), handset = numbers_of(head, "handset", phone), sound = numbers_of(head, "sound", noise), paint = head.paint,
        seq = known(n[1]), timestamp_ms = known(n[2]), avatar_timestamp_ms = known(n[3]), received_ms = known(n[4])}
end

local function decode_feed(raw)
    local first_line, from = raw:match("^([^\n]+)\n()")
    local prefix = first_line and first_line:match('^(.*),"world":$')
    if not prefix then return decode(raw) end
    local payload = decode(prefix .. "}")
    local world_line, rest = raw:match('^([^\n]*),"peers":%[\n()', from)
    if world_line ~= last_world_line then last_world_line, last_world = world_line, decode(world_line) end
    payload.world, from = last_world, rest
    local peers, rows, heads = {}, {}, {}
    for line in raw:sub(from):gmatch("[^\n]+") do
        if line:sub(1, 1) == "]" then break end
        local row = line:sub(-1) == "," and line:sub(1, -2) or line
        local peer = peer_rows[row] or decode_peer(row)
        peers[#peers + 1], rows[row] = peer, peer
        if peer.head_text then heads[peer.head_text] = peer.head end
    end
    payload.peers, peer_rows, peer_heads = peers, rows, heads
    return payload
end

local function close_feed()
    if feed_file then feed_file:close() end
    feed_file = nil
end

local function read_raw()
    if pipe then
        local file = io.open(path, "rb")
        local raw = file and file:read("*l")
        if file then file:close() end
        return raw
    end
    -- Opening the file every frame costs several milliseconds under antivirus,
    -- so it stays open; without a buffer each read sees the current contents.
    if not feed_file then
        feed_file = io.open(path, "rb")
        if not feed_file then return nil end
        feed_file:setvbuf("no")
    end
    local raw = feed_file:seek("set", 0) and feed_file:read(1000001)
    if not raw then
        close_feed()
        return nil
    end
    -- A snapshot caught half-written has different frame numbers at its ends.
    local first = raw:match('^{"frame":(%d+)')
    if first then
        local tail = raw:find('],"frame_end":', 1, true)
        if not tail or raw:match('^],"frame_end":(%d+)}', tail) ~= first then return nil end
    end
    return raw
end

local function read_feed(wall_ms)
    local raw = read_raw()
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
    for _, ghost in pairs(ghosts) do widget.remove(ghost.label) end
    ghosts, retired = {}, {}
    avatars.reset()
    torches.reset()
    graffiti.reset()
    spray.reset()
    handset.reset()
    hands.reset()
    shop.reset()
    inventory.reset()
    crouch.reset()
    jump.reset()
    tv.reset()
    train_collisions = false
    train.reset()
    train_sound.reset()
    world_sync.reset()
    overlay.reset()
    notices.reset()
    radio.reset()
    dispatcher.reset()
    forager.reset()
    chore_kit.reset()
    street.reset()
    portal.reset()
    portal_brno.reset()
    fireworks.reset()
    birds.reset()
    live_map.reset()
    dispatch.reset()
    menu.reset()
    postcard.reset()
    ai.reset()
    tunnel.reset()
    ars.reset()
    arrivals.reset()
    crash.reset()
    ride.reset()
    vanish.reset()
    daylight.reset()
    own.reset()
    first.reset()
    own_sign.reset()
    depot.reset()
    passengers.reset()
    crowd.reset()
    landing.reset()
    veil.reset()
    gap.reset()
end

local function get_world()
    if ue.valid(world) then return world end
    local now = os.clock()
    if now < next_lookup then return nil end
    next_lookup = now + veil.seek(0.5)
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
    train_sound.drop(slot)
    -- The scene root can hide its attached mesh, sign and light components in
    -- one call. Destroy actors in batches so disconnects don't stall a frame.
    ue.call(ue.get(slot.actor, "RootComponent"), "SetHiddenInGame", true, true)
    for _, item in pairs(slot.meshes) do retired[#retired + 1] = item.actor end
    for _, item in pairs(slot.extras) do if item then retired[#retired + 1] = item.actor end end
    retired[#retired + 1] = slot.actor
end

local function drop_figure(ghost)
    if not ghost.avatar then return end
    chore_kit.undress(ghost.id)     -- a destroyed figure stays valid for a while, so sweep() would come late
    torches.drop(ghost.avatar)
    ue.destroy(ghost.avatar.actor)
    ghost.avatar = nil
end

local function remove_player(ghost)
    widget.remove(ghost.label)
    ghost.label = nil
    chore_kit.undress(ghost.id)
    if ghost.avatar then
        torches.drop(ghost.avatar)
        ue.call(ghost.avatar.actor, "SetActorHiddenInGame", true)
        retired[#retired + 1] = ghost.avatar.actor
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
    ghost.sdk = type(peer.sdk) == "string" and peer.sdk or nil
    ghost.name = type(peer.name) == "string" and peer.name or ghost.id
    local age = math.max(0, math.min(500, payload.generated_ms - (tonumber(peer.received_ms) or payload.generated_ms)))
    local arrival = now - age
    local poses, metadata = motion.consist(peer)
    motion.push(ghost.motion, poses, peer.timestamp_ms, arrival, 5500)
    motion.note_doors(ghost, metadata, arrival)
    ghost.metadata = metadata
    passengers.read(ghost, peer)
    local told = type(peer.train) == "table" and peer.train.crash
    ghost.crash = type(told) == "table" and type(told.count) == "number" and told or nil
    local avatar = type(peer.player_avatar) == "table" and peer.player_avatar or {}
    local avatar_pos, avatar_rotation = motion.unpack(peer.motion, 0)
    if not peer.motion then
        avatar_pos = motion.point(avatar.world_position) or motion.point(avatar.position)
        avatar_rotation = motion.rotation(avatar.rotation)
    end
    ghost.in_cab = avatar.mode == "cab"
    ghost.mushroom = avatar.mushroom == true
    ghost.chore = (avatar.chore == 1 or avatar.chore == 2) and avatar.chore or nil
    ghost.sitting, ghost.in_train, ghost.crouching = avatar.is_sitting == true, avatar.is_in_train == true, avatar.is_crouching == true
    local seat = avatar.mode == "onfoot" and ride.read(avatar.ride) or nil
    local before = ghost.ride
    if (seat and seat.with .. "/" .. seat.car) ~= (before and before.with .. "/" .. before.car) then ghost.walk = {} end
    ghost.ride, ghost.world_place = seat, avatar_pos and {point = avatar_pos, rotation = avatar_rotation}
    train_sound.read(ghost, peer.sound, now)
    train_sound.hear(ghost, type(peer.train) == "table" and peer.train.announcement, now)
    local torch, can, phone
    torch, ghost.light = torches.read(peer.torch or avatar.torch)
    ghost.paint = nil
    if peer.spray and type(peer.paint) == "string" then
        can = torches.read({0, peer.spray[1], peer.spray[2]})
        ghost.paint, ghost.can_state = can and peer.paint, peer.spray[3]
    end
    if peer.handset then phone, ghost.phone_state = torches.read({0, peer.handset[1], peer.handset[2]}), peer.handset[3] end
    if seat then
        motion.push(ghost.walk, {body = seat.place, torch = torch, can = can, phone = phone}, peer.avatar_timestamp_ms or peer.timestamp_ms, arrival, 850)
        ghost.on_foot = true
    elseif avatar.mode == "onfoot" and avatar_pos then
        motion.push(ghost.walk, {body = {point = avatar_pos, rotation = {
            yaw = avatar_rotation and avatar_rotation.yaw or 0, pitch = 0, roll = 0,
        }}, torch = torch, can = can, phone = phone}, peer.avatar_timestamp_ms or peer.timestamp_ms, arrival, 850)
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
    return motion.point(ue.result(camera, "GetCameraLocation"))
        or motion.point(ue.result(context, "K2_GetActorLocation")) or {x = 0, y = 0, z = 0}
end

local function update_label(ghost, point, anchor, now)
    if ghost.label and not widget.valid(ghost.label) then ghost.label = nil end
    local distance = anchor and math.sqrt(motion.distance_squared(point, anchor))
    if not distance or distance > LABEL_DISTANCE_CM then
        if ghost.label then widget.show(ghost.label, false) end
        return
    end
    if not ghost.label then
        if now < (ghost.label_retry or 0) then return end
        ghost.label_retry = now + 1000
        ghost.label = widget.create(world, ghost.name, {size = 18, order = -5, alignment = {X = 0.5, Y = 1}})
        if not ghost.label then return end
    end
    widget.set_text(ghost.label, ghost.name)
    local far = math.max(0, math.min(1, (distance - 1500) / (LABEL_DISTANCE_CM - 1500)))
    widget.place(ghost.label, camera, anchor, 1 - 0.45 * far, 1 - 0.5 * far)
end

-- The same print for everybody, their own color. From 4 the state is one of the
-- marker.
local function can_look(paint, state)
    return paint and can.look(last_payload and last_payload.spray_can, (state or 0) >= 4, paint) or nil
end

local function phone_look()
    local room = last_payload and last_payload.room
    return type(room) == "table" and type(room.radio) == "table" and room.radio.handset or nil
end

-- The vest and the bucket are only for who is in Brno. A player with 0.3.260 went on telling of them
-- in Prague after he had left through the menu.
local WASHING_CM = 60000
local function washes(ghost, at)
    local o = brno_place.origin
    return ghost.chore and math.abs(at.x - o.x) < WASHING_CM and math.abs(at.y - o.y) < WASHING_CM and ghost.chore or nil
end

local function update_player(ghost, point, anchor, cab_slot, player_id, now, dt, budget)
    local walk = ghost.on_foot and motion.at(ghost.walk, now)
    local pose = walk and walk.body
    local car, body, step
    if pose and ghost.ride then
        car, body = ride.car(ghost.ride, ghosts, player_id, context, now)
        -- Without that car in sight only the place in the world is known.
        if not car then pose = ghost.world_place and ghost.world_place.rotation and ghost.world_place or nil end
    end
    if pose then
        -- The shipped driver skeleton's authored forward axis is aside from the
        -- player's movement heading. Rotating the clone by -90 degrees makes
        -- the model's front match the reported view direction.
        pose = {point = pose.point, rotation = {pitch = pose.rotation.pitch or 0,
            yaw = ((pose.rotation.yaw - 90 + 180) % 360) - 180, roll = pose.rotation.roll or 0}}
    end
    local seat = ghost.in_cab and cab_slot and cab_slot.lod > 0 and cab_slot.model.driver_pose
    local parent = body or seat and cab_slot.actor or nil
    if ghost.avatar and ((ghost.avatar.mushroom == true) ~= ghost.mushroom or ghost.avatar.parent ~= (parent and ue.key(parent)) or (not pose and not seat)) then
        drop_figure(ghost)
    end
    if car then
        -- The figure hangs on the car, so it needs only its place inside.
        step = {point = {x = pose.point.x, y = pose.point.y, z = pose.point.z - 84}, rotation = pose.rotation}
        pose = ride.compose(car, pose)
    end
    local avatar_point = pose and pose.point or (anchor and anchor.point)
    if not avatar_point or motion.distance_squared(point, avatar_point) > KEEP_DISTANCE_CM ^ 2 then
        drop_figure(ghost)
        update_label(ghost, point, nil, now)
        return budget
    end
    local busy = walk and washes(ghost, avatar_point) or nil
    if pose then -- position from the character capsule; the mesh is placed at its feet
        pose = {point = {x = pose.point.x, y = pose.point.y, z = pose.point.z - 84}, rotation = pose.rotation}
    end
    if (pose or seat) and not ghost.avatar and budget > 0 and now >= (ghost.avatar_retry or 0) then
        ghost.avatar_retry = now + 1000
        if ghost.mushroom then
            ghost.avatar = mushroom.create(world, last_payload and last_payload.forager, pose or cab_slot.pose, parent, step or seat, now, step ~= nil)
        else
            ghost.avatar = avatars.create(world, pose or cab_slot.pose, parent, step or seat, now, step ~= nil)
        end
        budget = budget - 1
    elseif step and ghost.avatar then
        ue.move_inside(ghost.avatar, step)
    elseif pose and ghost.avatar then
        ue.move(ghost.avatar, pose)
    end
    if ghost.avatar then
        (ghost.mushroom and mushroom or avatars).animate(ghost.avatar, (step or pose or cab_slot.pose).point, (seat or ghost.sitting) and true or false, ghost.in_train, dt, now, pose and ghost.crouching)
        -- A mushroom has no hands.
        local can, can_state, look = walk and walk.can, ghost.can_state, nil
        if busy then
            can_state, can, look = 0, chore_kit.arm(ghost.id, busy, now)
        else look = can_look(ghost.paint, ghost.can_state) end
        if not ghost.mushroom then budget = torches.update(world, ghost.avatar, {torch = walk and walk.torch, light = ghost.light, can = can,
            phone = walk and walk.phone, phone_state = ghost.phone_state, phone_look = phone_look(),
            can_state = can_state, crouch = pose and not ghost.sitting and ghost.crouching, look = look}, motion.distance_squared(point, avatar_point), now, dt, budget) end
    end
    chore_kit.dress(world, ghost.id, not ghost.mushroom and ghost.avatar or nil, busy, avatar_point, motion.distance_squared(point, avatar_point), now)
    update_label(ghost, point, {x = avatar_point.x, y = avatar_point.y,
        z = avatar_point.z + (walk and (ghost.sitting and 75 or 120 - 50 * (ghost.avatar and ghost.avatar.low or 0)) or 395)}, now)
    return budget
end

local function candidate_cars(point, now)
    local cars = {}
    for _, ghost in pairs(ghosts) do
        ghost.anchor, ghost.cab_slot = nil, nil
        local anchor_index
        local newest = next(ghost.slots) == nil and motion.newest(ghost.motion)
        -- Most of a full room is far away: no need to interpolate its cars.
        local poses = not (newest and motion.distance_squared(point, newest) > FAR_DISTANCE_CM ^ 2)
            and motion.at(ghost.motion, now)
        motion.move_doors(ghost, now)
        for id, pose in pairs(poses or {}) do
            local details = ghost.metadata[id]
            if details then
                local slot = ghost.slots[id]
                -- The name belongs above the driven car, or the first one.
                local index = details.possessed and 0 or details.index
                if not anchor_index or index < anchor_index then ghost.anchor, anchor_index = pose, index end
                if details.possessed then ghost.cab_slot = slot end
                local distance = motion.distance_squared(point, pose.point)
                local limit = slot and slot.lod and slot.lod > 0 and KEEP_DISTANCE_CM or DRAW_DISTANCE_CM
                if distance < limit ^ 2 then
                    -- A car that already has its details or lights keeps them
                    -- until another is clearly nearer, or both would flicker.
                    cars[#cars + 1] = {id = id, ghost = ghost, slot = slot, pose = pose, details = details, distance = distance,
                        rank = slot and (slot.close or slot.lit) and distance * 0.7 or distance}
                    if slot then slot.last_seen = now end
                elseif slot then
                    train.set_lod(slot, 0)
                    train.set_collisions(slot, false)
                    train.update_details(world, slot, details, math.huge, false, now, 0, 0)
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
        if a.rank ~= b.rank then return a.rank < b.rank end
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
            train.set_lod(slot, math.min(close and train.MAX_PARTS or BASE_PARTS, #slot.model.parts))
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
                budget = budget - 1
                if train.add_mesh(world, slot) then
                    slot.close, slot.last_seen = candidate.close, now
                    train.set_lod(slot, math.min(candidate.close and train.MAX_PARTS or BASE_PARTS, #slot.model.parts))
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
            train.set_collisions(slot, train_collisions and candidate.distance < COLLISION_DISTANCE_CM ^ 2)
            slot.lit = light_count < MAX_LIT_CARS and (details.low_beam and candidate.distance < 38500 ^ 2
                or (details.saloon_light or details.cab_light) and candidate.distance < 5000 ^ 2) or false
            if slot.lit then light_count = light_count + 1 end
            local remaining = can_spawn(1) and math.min(2, budget) or 0
            budget = budget - remaining + train.update_details(world, slot, details,
                candidate.distance, slot.lit, now, dt, remaining)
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
    lang.tick(now)
    if veil.armed() and not last_payload then read_feed(os.time() * 1000) end
    local fine, problem = pcall(veil.tick, current_world, context, level_name, last_payload and last_payload.loading == false, now)
    if not fine then
        print("[BisGhost] loading screen: " .. tostring(problem))
        veil.fail()
    end
    curtain.tick(now)
    landing.tick(context, brno.safe() or street.safe() or dispatch.safe(), brno.waiting() or vanish.waiting() or street.waiting() or dispatch.waiting(), now, veil.up(), brno.level())
    local wall = os.time() * 1000
    local payload = last_payload
    if now >= next_read then
        next_read = now + SAMPLE_INTERVAL_MS
        payload = read_feed(wall)
    end
    -- After a long stop of the game itself (another resolution, a slow disk) what was read before it is old,
    -- but the client went on: read again first, or a player in Brno would be sent back to Prague.
    if payload and wall - payload.generated_ms > 2500 then payload = read_feed(wall) end
    if not payload or wall - payload.generated_ms > 2500 then payload = {} end
    -- ``payload`` is empty as soon as the messages stop, ``held`` keeps the last one for a while.
    local held = gap.tick(payload, now, dt)
    lang.hear(payload.language)
    start_sdk.tick(payload)
    ars.tick(context, payload.config, now)
    local collisions = type(payload.config) == "table" and payload.config.train_collisions == true
    -- When the room ends, its rule must not take the floor away from under who still rides.
    if not collisions and train_collisions and (type(payload.config) ~= "table" or payload.config.train_collisions == nil)
        and (ride.host() or vanish.waiting()) then collisions = true end
    train_collisions = collisions
    local point = get_camera()
    world_sync.tick(current_world, payload, now, wall, context, point)
    crowd.tick(current_world, payload, point, now, dt)
    arrivals.tick(now)
    for _, peer in ipairs(type(payload.peers) == "table" and payload.peers or {}) do
        local id = peer.player_id
        local here = not level_name or not peer.world_id or peer.world_id == level_name
        if not here and ghosts[id] then ghosts[id].elsewhere = true end
        if type(id) == "string" and id ~= "" and here then
            local ghost = ghosts[id]
            if not ghost then
                ghost = {id = id, slots = {}, motion = {}, walk = {}, metadata = {}}
                ghosts[id] = ghost
            end
            ghost.seen, ghost.elsewhere = now, nil
            vanish.back(id)
            if ghost.peer ~= peer then
                remember(ghost, peer, payload, now)
                ghost.peer = peer
            end
        end
    end
    ride.tick(context, ghosts, train_collisions)
    daylight.tick(level_name, point, ride.host() ~= nil, brno.here() or brno.waiting() or street.here() or street.waiting() or dispatch.here() or dispatch.waiting(), now)
    local moved = brno.waiting() or street.waiting() or dispatch.waiting() or veil.up()
    vanish.tick(current_world, context, payload, ghosts, now, moved)
    first.tick(current_world, context, type(payload.room) == "table", moved or vanish.waiting(), now)
    own_sign.tick(context, now)
    local news = vanish.news()
    if news then notices.say(news) end
    for id, ghost in pairs(ghosts) do
        -- A train does not vanish from under its passenger: he is taken to a station first.
        local unseen = now - ghost.seen
        -- When nothing comes at all, they stand where they were seen last. Collisions are off by then, and
        -- the sections under their trains stay occupied for longer (ghost_traffic), so nobody is sent into them.
        local waits = not ghost.elsewhere and gap.covers(ghost.seen)
        if unseen > (vanish.told(id) and 0 or waits and math.huge or PEER_GRACE_MS) and not vanish.holds(id, ghost, payload, unseen, ghost.elsewhere, now, moved) then
            remove_player(ghost)
            ghosts[id] = nil
            ride.left(id)
        end
    end
    chore_kit.sweep()
    for _ = 1, math.min(10, #retired) do ue.destroy(table.remove(retired)) end
    overlay.tick(current_world, payload, now)
    notices.tick(current_world, context, held, now, radio.writing(), level_name, overlay.below(), live_map.opened() or forager.talking())
    radio.tick(current_world, context, held, now, ghosts, point, forager.offering(), live_map.text_place())
    dispatcher.tick(current_world, context, now)
    depot.tick(current_world, context, held, level_name, ghosts, point, world_sync.signal_at, now)
    menu.tick(level_name, payload, now, current_world)
    postcard.tick(current_world, level_name, payload, now)
    ai.tick(current_world, type(held.config) == "table" and held.config.disable_ai_trains == true, point, now)
    local look = ue.result(camera, "GetCameraRotation")
    tunnel.tick(current_world, type(held.config) == "table" and held.config.tunnel_lights == true, point, now, look and tonumber(look.Yaw))
    crouch.tick(current_world, context, dt)
    jump.tick(current_world, context, now)
    hiss.tick(current_world, held.spray_can, now)
    spray.tick(current_world, context, held, ghosts, collisions, now, dt)
    handset.tick(current_world, context, held, spray.passed(), radio.writing(), now, dt)
    shop.tick(current_world, context, held, now)
    inventory.tick(context, now)
    tv.tick(current_world, level_name, context, held, point, now, live_map.opened())
    graffiti.tick(current_world, level_name, held, ghosts, context, point, now)
    -- Brno has a longer reserve of its own and has to know that the messages have stopped.
    forager.tick(current_world, context, camera, (brno.here() or brno.waiting()) and payload or held, level_name, point, now, dt)
    -- An empty message says to everything in Brno that the next one is late, and it goes on with what it knows.
    square.tick(current_world, context, point, radio.writing() or forager.talking(), forager.late() and {} or payload, now)
    hands.tick(context)
    street.tick(current_world, context, held.street, brno.here() or brno.waiting() or vanish.waiting() or veil.up(), now)
    portal_brno.tick(current_world, type(held.portal) == "table" and held.portal.brno, brno.here() and not brno.waiting(), now)
    portal.tick(current_world, held.portal, PORTALS, now, point, look, context, type(held.forager) == "table" and held.forager.mushroom == true)
    fireworks.tick(current_world, context, held, level_name, point, now)
    local launch, since, over = fireworks.shots()
    birds.tick(current_world, level_name, point, launch, since, over, now)
    live_map.tick(current_world, level_name, context, ghosts, world_sync.signals(), radio.writing(), now, held.room, held.player_id)
    dispatch.tick(current_world, context, held, ghosts, world_sync.signals(), point, look, radio.writing(), held.player_id, now, level_name, world_sync.closed)
    if next(ghosts) == nil then
        passengers.release()
        return
    end
    train.build_template(now)
    local cars = candidate_cars(point, now)
    local budget = draw_cars(cars, now, dt, MAX_SPAWNS_PER_FRAME)
    train_sound.tick(current_world, cars, now, point)
    ride.follow(context, ghosts, now)
    crash.tick(context, cars, ghosts, held.player_id, train_collisions, now)
    for _, ghost in pairs(ghosts) do
        budget = update_player(ghost, point, ghost.anchor, ghost.cab_slot, held.player_id, now, dt, budget)
    end
    passengers.tick(current_world, ghosts, point, now, dt, budget)
end

reset_world()
if RegisterLoadMapPreHook then RegisterLoadMapPreHook(function()
    reset_world()
    veil.arm()
end) end
if ModRef then ModRef.OnUnload = function()
    passengers.release()
    crowd.release(world)
    for _, ghost in pairs(ghosts) do remove_player(ghost) end
    for _, actor in ipairs(retired) do ue.destroy(actor) end
    menu.release()
    postcard.release()
    ai.release()
    tunnel.release()
    ars.release()
    radio.release()
    dispatcher.release()
    depot.release()
    spray.release()
    handset.release()
    hands.release()
    shop.release()
    hiss.release()
    crouch.release()
    jump.release()
    tidy.release()
    tv.release()
    graffiti.release()
    forager.release()
    chore_kit.release()
    portal.release()
    portal_brno.release()
    square.release()
    street.release()
    if veil.up() then curtain.close() end
    vanish.release()
    landing.release()
    fireworks.release()
    birds.release()
    live_map.release()
    dispatch.release()
    world_sync.release()
    close_feed()
    reset_world()
end end
-- The clean-up comes first, so that it also runs in the menu and after an error.
local function frame()
    veil.guard()
    tidy.tick()
    tick()
end
tidy.start()
if EngineTickAvailable and LoopInGameThreadAfterFrames then
    LoopInGameThreadAfterFrames(1, frame)
else
    LoopInGameThreadWithDelay(8, frame)
end
-- Last on purpose: the launcher takes this line as proof that the mod started.
print("[BisGhost] rendering multiplayer from " .. path)
