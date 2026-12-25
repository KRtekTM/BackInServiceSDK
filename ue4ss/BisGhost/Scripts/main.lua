-- Back in Service ghost multiplayer prototype.
-- Reads remote player state from the Python bridge named pipe and spawns visible mesh markers.
-- This does not spawn a second drivable consist and does not replicate the original game.

local INTERVAL_MS = 50
local MARKER_Z_OFFSET = 250.0
local MARKER_SCALE = 4.0
local MARKER_ASSETS = {
    "/Engine/BasicShapes/Sphere.Sphere",
    "/Engine/BasicShapes/Cube.Cube",
}
local markers = {}
local marker_mesh = nil
local marker_mesh_retry_ms = 0
local marker_class = nil
local marker_class_retry_ms = 0
local marker_spawn_retry_ms = 0
local warnings = {}
local last_payload_ms = 0

local function now_ms()
    return math.floor(os.clock() * 1000)
end

local function warn_once(key, message)
    if warnings[key] then
        return
    end
    warnings[key] = true
    print("[BisGhost] " .. message)
end

local function env(name)
    local value = os.getenv(name)
    if value == nil or value == "" then
        return nil
    end
    return value
end

local function remote_pipe()
    local override = env("BIS_MP_REMOTE_PIPE")
    if override then
        return override
    end
    return "\\\\.\\pipe\\BackInServiceSDK.remote"
end

local function skip_ws(text, index)
    while index <= #text do
        local ch = text:sub(index, index)
        if ch ~= " " and ch ~= "\n" and ch ~= "\r" and ch ~= "\t" then
            break
        end
        index = index + 1
    end
    return index
end

local parse_value

local function parse_string(text, index)
    index = index + 1
    local out = {}
    while index <= #text do
        local ch = text:sub(index, index)
        if ch == "\"" then
            return table.concat(out), index + 1
        end
        if ch == "\\" then
            local nxt = text:sub(index + 1, index + 1)
            local mapped = { ["\""] = "\"", ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }
            out[#out + 1] = mapped[nxt] or nxt
            index = index + 2
        else
            out[#out + 1] = ch
            index = index + 1
        end
    end
    return nil, index
end

local function parse_number(text, index)
    local start = index
    if text:sub(index, index) == "-" then
        index = index + 1
    end
    while text:sub(index, index):match("%d") do
        index = index + 1
    end
    if text:sub(index, index) == "." then
        index = index + 1
        while text:sub(index, index):match("%d") do
            index = index + 1
        end
    end
    local exponent = text:sub(index, index)
    if exponent == "e" or exponent == "E" then
        index = index + 1
        local sign = text:sub(index, index)
        if sign == "+" or sign == "-" then
            index = index + 1
        end
        while text:sub(index, index):match("%d") do
            index = index + 1
        end
    end
    return tonumber(text:sub(start, index - 1)), index
end

local function parse_array(text, index)
    index = skip_ws(text, index + 1)
    local out = {}
    if text:sub(index, index) == "]" then
        return out, index + 1
    end
    while index <= #text do
        local value
        value, index = parse_value(text, index)
        out[#out + 1] = value
        index = skip_ws(text, index)
        local ch = text:sub(index, index)
        if ch == "]" then
            return out, index + 1
        end
        if ch ~= "," then
            return out, index
        end
        index = skip_ws(text, index + 1)
    end
    return out, index
end

local function parse_object(text, index)
    index = skip_ws(text, index + 1)
    local out = {}
    if text:sub(index, index) == "}" then
        return out, index + 1
    end
    while index <= #text do
        local key
        key, index = parse_string(text, index)
        index = skip_ws(text, index)
        if text:sub(index, index) == ":" then
            index = skip_ws(text, index + 1)
        end
        local value
        value, index = parse_value(text, index)
        if key ~= nil then
            out[key] = value
        end
        index = skip_ws(text, index)
        local ch = text:sub(index, index)
        if ch == "}" then
            return out, index + 1
        end
        if ch ~= "," then
            return out, index
        end
        index = skip_ws(text, index + 1)
    end
    return out, index
end

parse_value = function(text, index)
    index = skip_ws(text, index)
    local ch = text:sub(index, index)
    if ch == "\"" then
        return parse_string(text, index)
    end
    if ch == "{" then
        return parse_object(text, index)
    end
    if ch == "[" then
        return parse_array(text, index)
    end
    if text:sub(index, index + 3) == "true" then
        return true, index + 4
    end
    if text:sub(index, index + 4) == "false" then
        return false, index + 5
    end
    if text:sub(index, index + 3) == "null" then
        return nil, index + 4
    end
    return parse_number(text, index)
end

local function read_remote()
    local file = io.open(remote_pipe(), "rb")
    if file == nil then
        return nil
    end
    local text = file:read("*l")
    file:close()
    if text == nil or text == "" then
        return nil
    end
    local ok, payload = pcall(function()
        return parse_value(text, 1)
    end)
    if ok then
        return payload
    end
    warn_once("json-parse", "received malformed multiplayer JSON: " .. tostring(payload))
    return nil
end

local function valid(obj)
    if obj == nil then
        return false
    end
    local ok, result = pcall(function()
        if obj.IsValid then
            return obj:IsValid()
        end
        return true
    end)
    return ok and result
end

-- Wait until the game has a loaded train actor before asking for its UWorld.
local function world_ready()
    local classes = {
        "BP_Train_Master_TM_NewOVRDRW_V2_C",
        "BP_Train_8172_C",
        "BP_Train_8171_C",
        "BP_train_master_BASE_C",
    }
    for _, class in ipairs(classes) do
        local train = nil
        pcall(function()
            train = FindFirstOf(class)
        end)
        if valid(train) then
            return train
        end
    end
    return nil
end

local function plausible_world(x, y)
    return x ~= nil and y ~= nil and (math.abs(x) > 1000 or math.abs(y) > 1000)
end

local function load_asset(path)
    local found = nil
    local ok = pcall(function()
        found = StaticFindObject(path)
    end)
    if ok and valid(found) then
        return found
    end
    if type(LoadAsset) == "function" then
        local loaded_ok, asset = pcall(LoadAsset, path)
        if loaded_ok and valid(asset) then
            return asset
        end
    end
    return nil
end

local function train_static_mesh(context)
    local component_class = nil
    local class_ok = pcall(function()
        component_class = StaticFindObject("/Script/Engine.StaticMeshComponent")
    end)
    if not class_ok or not valid(component_class) then
        return nil
    end
    local components = nil
    local components_ok = pcall(function()
        components = context:K2_GetComponentsByClass(component_class)
    end)
    if not components_ok or type(components) ~= "table" then
        return nil
    end
    for _, component in ipairs(components) do
        if valid(component) then
            local mesh = nil
            pcall(function()
                mesh = component.StaticMesh
            end)
            if valid(mesh) then
                return mesh
            end
        end
    end
    return nil
end

local function get_marker_mesh(context)
    if valid(marker_mesh) then
        return marker_mesh
    end
    if now_ms() < marker_mesh_retry_ms then
        return nil
    end
    marker_mesh_retry_ms = now_ms() + 5000
    for _, path in ipairs(MARKER_ASSETS) do
        marker_mesh = load_asset(path)
        if valid(marker_mesh) then
            print("[BisGhost] using visible marker mesh " .. path)
            return marker_mesh
        end
    end
    marker_mesh = train_static_mesh(context)
    if valid(marker_mesh) then
        print("[BisGhost] using a loaded train mesh as the marker fallback")
        return marker_mesh
    end
    warn_once("mesh-missing", "Engine sphere/cube mesh could not be loaded; no world marker can be shown yet.")
    return nil
end

local function get_marker_class()
    if valid(marker_class) then
        return marker_class
    end
    if now_ms() < marker_class_retry_ms then
        return nil
    end
    marker_class_retry_ms = now_ms() + 5000
    local ok, found = pcall(StaticFindObject, "/Script/Engine.StaticMeshActor")
    if ok and valid(found) then
        marker_class = found
        return marker_class
    end
    warn_once("actor-class-missing", "Engine.StaticMeshActor class was not found; cannot spawn visible markers.")
    return nil
end

local function destroy_marker(key)
    local actor = markers[key]
    markers[key] = nil
    if valid(actor) then
        pcall(function()
            actor:K2_DestroyActor()
        end)
    end
end

local function clear_markers(keep)
    for key, _ in pairs(markers) do
        if keep == nil or not keep[key] then
            destroy_marker(key)
        end
    end
end

local function marker_location(peer)
    local train = type(peer.train) == "table" and peer.train or {}
    -- world_position is computed by the sender from its live spline. Spline actor
    -- names/indices are local to one UE world, so never reinterpret a remote name
    -- on this client.
    local world = type(train.world_position) == "table" and train.world_position or {}
    local x = tonumber(world.x or world.X)
    local y = tonumber(world.y or world.Y)
    local z = tonumber(world.z or world.Z) or 0
    if not plausible_world(x, y) then
        return nil
    end
    local rotation = type(train.rotation) == "table" and train.rotation or {}
    return {
        location = { X = x, Y = y, Z = z + MARKER_Z_OFFSET },
        rotation = {
            Pitch = tonumber(rotation.x or rotation.Pitch) or 0,
            Yaw = tonumber(rotation.y or rotation.Yaw) or 0,
            Roll = tonumber(rotation.z or rotation.Roll) or 0,
        },
    }
end

local function configure_marker(actor, mesh)
    if not valid(mesh) then
        return false
    end
    local component = nil
    pcall(function()
        component = actor.StaticMeshComponent
    end)
    if not valid(component) then
        warn_once("mesh-component-missing", "spawned StaticMeshActor has no StaticMeshComponent.")
        return false
    end
    pcall(function() component:SetMobility(2) end) -- EComponentMobility::Movable
    local ok, result = pcall(function()
        return component:SetStaticMesh(mesh)
    end)
    if not ok then
        warn_once("set-mesh-failed", "could not assign the marker mesh: " .. tostring(result))
        return false
    end
    if result == false then
        warn_once("set-mesh-failed", "StaticMeshComponent:SetStaticMesh returned false.")
        return false
    end
    -- A moving, non-interactive mesh is safe to update every network tick.
    pcall(function() component:SetCollisionEnabled(0) end) -- ECollisionEnabled::NoCollision
    pcall(function() component:SetGenerateOverlapEvents(false) end)
    pcall(function() component:SetWorldScale3D({ X = MARKER_SCALE, Y = MARKER_SCALE, Z = MARKER_SCALE }) end)
    pcall(function() actor:SetActorEnableCollision(false) end)
    pcall(function() actor:SetActorTickEnabled(false) end)
    pcall(function() actor:SetActorHiddenInGame(false) end)
    return true
end

local function spawn_marker(world, context, key, peer, transform)
    if now_ms() < marker_spawn_retry_ms then
        return nil
    end
    local mesh = get_marker_mesh(context)
    if not valid(mesh) then
        return nil
    end
    local actor_type = get_marker_class()
    if not valid(actor_type) then
        return nil
    end
    local ok, actor = pcall(function()
        return world:SpawnActor(actor_type, transform.location, transform.rotation)
    end)
    if not ok then
        marker_spawn_retry_ms = now_ms() + 1000
        warn_once("spawn-failed", "UWorld:SpawnActor failed: " .. tostring(actor))
        return nil
    end
    if not valid(actor) then
        marker_spawn_retry_ms = now_ms() + 1000
        warn_once("spawn-failed", "UWorld:SpawnActor returned an invalid actor.")
        return nil
    end
    if not configure_marker(actor, mesh) then
        marker_spawn_retry_ms = now_ms() + 1000
        pcall(function() actor:K2_DestroyActor() end)
        return nil
    end
    markers[key] = actor
    print(string.format("[BisGhost] visible marker spawned for %s", tostring(peer.name or key)))
    return actor
end

local function update_marker(world, context, key, peer, transform)
    local actor = markers[key]
    if not valid(actor) then
        markers[key] = nil
        actor = spawn_marker(world, context, key, peer, transform)
        if not valid(actor) then
            return
        end
    end
    local location_ok = pcall(function()
        actor:K2_SetActorLocation(transform.location, false, {}, false)
    end)
    local rotation_ok = pcall(function()
        actor:K2_SetActorRotation(transform.rotation, false)
    end)
    if not location_ok or not rotation_ok then
        warn_once("transform-failed", "could not update a marker transform.")
    end
end

local function tick()
    local payload = read_remote()
    local now = now_ms()
    if type(payload) ~= "table" then
        if now - last_payload_ms > 3000 then
            clear_markers()
        end
        return
    end
    last_payload_ms = now
    local peers = type(payload.peers) == "table" and payload.peers or {}
    if #peers == 0 then
        clear_markers()
        return
    end

    local context = world_ready()
    if not valid(context) then
        clear_markers()
        warn_once("waiting-world", "waiting for the loaded train world before spawning peer markers.")
        return
    end
    local world = nil
    local world_ok, world_error = pcall(function()
        world = context:GetWorld()
    end)
    if not world_ok or not valid(world) then
        clear_markers()
        warn_once("world-missing", "the local train has no valid UWorld: " .. tostring(world_error))
        return
    end

    local seen = {}
    for index, peer in ipairs(peers) do
        if type(peer) == "table" then
            local key = tostring(peer.player_id or peer.name or index)
            seen[key] = true
            local transform = marker_location(peer)
            if transform then
                update_marker(world, context, key, peer, transform)
            else
                destroy_marker(key)
                warn_once("position-missing", "a peer has no usable world_position; it will not be drawn.")
            end
        end
    end
    clear_markers(seen)
end

print("[BisGhost] reading " .. remote_pipe() .. " (spawned mesh markers; UE Shipping disables DrawDebug)")
-- Actor creation and movement must run on the UE game thread.
LoopInGameThreadWithDelay(INTERVAL_MS, tick)
