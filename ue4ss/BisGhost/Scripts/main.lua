-- Back in Service ghost multiplayer prototype.
-- Reads remote player state and draws static car copies plus a world-space player label.
-- This does not spawn a second drivable consist and does not replicate the original game.

local INTERVAL_MS = 33
-- Render delay for network samples. Receivers stay within the agreed
-- 200 ms budget; the exact delay adapts to the observed sample interval.
local PEER_INTERPOLATION_DELAY_MS = 120
local PEER_INTERPOLATION_DELAY_MIN_MS = 80
local PEER_INTERPOLATION_DELAY_MAX_MS = 200
local PEER_MAX_EXTRAPOLATION_MS = 300
local MAX_PEER_SAMPLES = 8
local MAX_GHOST_SPEED_CM_S = 6000.0
local REMOTE_READ_INTERVAL_MS = 50
local PEER_LOSS_GRACE_MS = 1500
local WORLD_LOSS_GRACE_MS = 3000
local DATA_LOSS_TIMEOUT_MS = 5000
local TRANSFORM_LOSS_GRACE_MS = 2500
local LABEL_Z_OFFSET = 400.0
local LABEL_WORLD_SIZE = 130.0
local LABEL_FONT_ASSETS = {
    "/Engine/Fonts/RobotoDistanceField.RobotoDistanceField",
    "/Engine/Fonts/Roboto.Roboto",
}
local MAX_TEMPLATE_ACTORS = 256
local MAX_CHILD_ACTOR_DEPTH = 3
local MAX_CONSIST_TEMPLATE_DEPTH = 4
local LOCATION_EPSILON_CM = 2.0
local ROTATION_EPSILON_DEG = 0.2
-- A car slot is rebuilt only after its class stays different this long, so
-- a single flickering payload cannot destroy/respawn the whole car.
local SLOT_CLASS_CHANGE_GRACE_MS = 400
local TEMPLATE_SOURCE_CLASSES = {
    -- Prefer individual cars before train-level Blueprint actors. This avoids
    -- accidentally using a whole multi-car actor as the fallback for each car.
    "BP_Train_8171_vagon_C",
    "BP_Train_8171_C",
    "BP_Train_8172_C",
    "BP_Train_Master_TM_NewOVRDRW_V2_C",
    "BP_train_master_BASE_C",
}
local AVATAR_BODY_ASSETS = {
    "/Engine/BasicShapes/Capsule.Capsule",
    "/Engine/BasicShapes/Cylinder.Cylinder",
}
local AVATAR_MATERIAL_ASSETS = {
    "/Engine/BasicShapes/BasicShapeMaterial.BasicShapeMaterial",
}
local ghosts = {}
local car_templates = {}
local car_template_retry_ms = {}
local avatar_body_mesh = nil
local avatar_material = nil
local avatar_material_retry_ms = 0
local avatar_body_mesh_retry_ms = 0
local mesh_actor_class = nil
local mesh_actor_class_retry_ms = 0
local text_actor_class = nil
local text_actor_class_retry_ms = 0
local text_render_component_class = nil
local text_render_component_class_retry_ms = 0
local label_font = nil
local label_font_retry_ms = 0
local player_camera_manager = nil
local player_controller = nil
local camera_lookup_retry_ms = 0
local static_mesh_component_class = nil
local static_mesh_component_class_retry_ms = 0
local actor_component_class = nil
local actor_component_class_retry_ms = 0
local skeletal_mesh_component_class = nil
local skeletal_mesh_component_class_retry_ms = 0
local child_actor_component_class = nil
local child_actor_component_class_retry_ms = 0
local fallback_template_actor = nil
local fallback_templates = {}
local fallback_template_retry_ms = {}
local warnings = {}
local last_payload_ms = 0
local last_monotonic_ms = 0
local next_remote_read_ms = 0
local last_remote_payload = nil
local last_remote_text = nil
local cached_world_context = nil
local cached_world = nil
local next_world_lookup_ms = 0

local function now_ms()
    local ok, value = pcall(function()
        if type(GetTickCount64) == "function" then
            return tonumber(GetTickCount64())
        end
        return tonumber(os.time()) * 1000
    end)
    if not ok or value == nil then
        value = os.clock() * 1000
    end
    value = math.floor(value)
    if value < last_monotonic_ms then return last_monotonic_ms end
    last_monotonic_ms = value
    return value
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
    -- The Python bridge republishes the same payload most loops; parsing it
    -- again on the game thread is the expensive part, not reading it.
    if text == last_remote_text and type(last_remote_payload) == "table" then
        return last_remote_payload
    end
    last_remote_text = text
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

local CONSIST_CAR_SPACING_CM = 1950.0
local CONSIST_SPACING_TOLERANCE = 0.15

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

local function get_avatar_body_mesh()
    if valid(avatar_body_mesh) then return avatar_body_mesh end
    if now_ms() < avatar_body_mesh_retry_ms then return nil end
    avatar_body_mesh_retry_ms = now_ms() + 5000
    for _, path in ipairs(AVATAR_BODY_ASSETS) do
        avatar_body_mesh = load_asset(path)
        if valid(avatar_body_mesh) then
            print("[BisGhost] using avatar body mesh " .. path)
            return avatar_body_mesh
        end
    end
    warn_once("avatar-body-mesh-missing", "no basic avatar body mesh could be loaded.")
    return nil
end

local function get_avatar_material()
    if valid(avatar_material) then return avatar_material end
    if now_ms() < avatar_material_retry_ms then return nil end
    avatar_material_retry_ms = now_ms() + 5000
    for _, path in ipairs(AVATAR_MATERIAL_ASSETS) do
        avatar_material = load_asset(path)
        if valid(avatar_material) then
            print("[BisGhost] using avatar material " .. path)
            return avatar_material
        end
    end
    warn_once("avatar-material-missing", "no basic avatar material could be loaded; BasicShapes defaults may be used.")
    return nil
end

local function get_mesh_actor_class()
    if valid(mesh_actor_class) then
        return mesh_actor_class
    end
    if now_ms() < mesh_actor_class_retry_ms then
        return nil
    end
    mesh_actor_class_retry_ms = now_ms() + 5000
    local ok, found = pcall(StaticFindObject, "/Script/Engine.StaticMeshActor")
    if ok and valid(found) then
        mesh_actor_class = found
        return mesh_actor_class
    end
    warn_once("actor-class-missing", "Engine.StaticMeshActor class was not found; cannot spawn ghost meshes.")
    return nil
end

local function destroy_actor(actor)
    if valid(actor) then
        pcall(function() actor:K2_DestroyActor() end)
    end
end

local function destroy_ghost(key)
    local ghost = ghosts[key]
    ghosts[key] = nil
    if type(ghost) ~= "table" then
        return
    end
    destroy_actor(ghost.label)
    destroy_actor(ghost.avatar_body)
    for _, slot in pairs(ghost.cars or {}) do
        if type(slot) == "table" then
            if type(slot.parts) == "table" then
                for _, part in pairs(slot.parts) do
                    if type(part) == "table" then destroy_actor(part.actor) end
                end
            else
                -- Clean up actors created by the earlier single-mesh template.
                destroy_actor(slot.actor)
            end
        end
    end
end

local function clear_ghosts(keep, now, grace_ms)
    now = now or now_ms()
    local expired = {}
    for key, _ in pairs(ghosts) do
        local ghost = ghosts[key]
        if keep == nil then
            expired[#expired + 1] = key
        elseif keep[key] then
            ghost.missing_since_ms = nil
            ghost.last_seen_ms = now
        else
            ghost.missing_since_ms = ghost.missing_since_ms or now
            if now - ghost.missing_since_ms >= (grace_ms or PEER_LOSS_GRACE_MS) then
                expired[#expired + 1] = key
            end
        end
    end
    for _, key in ipairs(expired) do destroy_ghost(key) end
end

local function member(obj, name)
    local ok, value = pcall(function() return obj[name] end)
    return ok and value or nil
end

local function unwrap_array_value(value)
    if value == nil then return nil end
    local getter = member(value, "get")
    if getter then
        local ok, unwrapped = pcall(function() return value:get() end)
        if ok and unwrapped ~= nil then return unwrapped end
    end
    return value
end

local function array_items(collection, limit)
    local out = {}
    if collection == nil then return out end
    limit = math.max(1, math.floor(tonumber(limit) or 256))
    if type(collection) == "table" then
        local zero_ok, zero_item = pcall(function() return collection[0] end)
        if zero_ok and zero_item ~= nil then
            for index = 0, limit - 1 do
                local item_ok, value = pcall(function() return collection[index] end)
                if not item_ok or value == nil then break end
                out[#out + 1] = unwrap_array_value(value)
            end
        else
            for _, value in ipairs(collection) do
                out[#out + 1] = unwrap_array_value(value)
                if #out >= limit then break end
            end
        end
        if #out > 0 then return out end
    end

    -- UE4SS exposes Unreal TArrays as 1-based userdata. GetArrayNum() is the
    -- stable API across builds; #TArray is only a fallback for older runtimes.
    local count = nil
    local count_ok, count_value = pcall(function() return tonumber(collection:GetArrayNum()) end)
    if count_ok and count_value and count_value >= 0 then count = math.floor(count_value) end
    if count == nil then
        local length_ok, length = pcall(function() return tonumber(#collection) end)
        if length_ok and length and length >= 0 then count = math.floor(length) end
    end
    if count then
        for index = 1, math.min(count, limit) do
            local item_ok, value = pcall(function() return collection[index] end)
            if not item_ok then break end
            if value ~= nil then out[#out + 1] = unwrap_array_value(value) end
        end
        return out
    end

    local each = member(collection, "ForEach")
    if each then
        local each_ok = pcall(function()
            collection:ForEach(function(_index, value)
                if #out >= limit then return true end
                out[#out + 1] = unwrap_array_value(value)
                return #out >= limit
            end)
        end)
        if each_ok and #out > 0 then return out end
    end

    local iter_ok, iter, state, index = pcall(ipairs, collection)
    if iter_ok and type(iter) == "function" then
        while #out < limit do
            local next_ok, key, value = pcall(iter, state, index)
            if not next_ok or key == nil then break end
            index = key
            out[#out + 1] = value
        end
    end
    return out
end

local function vector_from(value)
    if value == nil then
        return nil
    end
    local ok, x, y, z = pcall(function()
        return tonumber(value.X or value.x), tonumber(value.Y or value.y), tonumber(value.Z or value.z)
    end)
    if not ok or x == nil or y == nil then
        return nil
    end
    return { x = x, y = y, z = z or 0 }
end

local function rotator_from(value)
    if value == nil then
        return nil
    end
    local ok, pitch, yaw, roll = pcall(function()
        return tonumber(value.Pitch or value.pitch or value.x or value.X),
            tonumber(value.Yaw or value.yaw or value.y or value.Y),
            tonumber(value.Roll or value.roll or value.z or value.Z)
    end)
    if not ok or (pitch == nil and yaw == nil and roll == nil) then
        return nil
    end
    return { pitch = pitch or 0, yaw = yaw or 0, roll = roll or 0 }
end

local function actor_front_world(actor)
    local spline = member(actor, "current_splineBP_actor_front")
    local distance = tonumber(member(actor, "Front Whell Distance"))
    if valid(spline) and distance ~= nil then
        local ok, location = pcall(function()
            local component = spline.Spline
            if component ~= nil and component.GetLocationAtDistanceAlongSpline then
                return component:GetLocationAtDistanceAlongSpline(distance, 1)
            end
            return nil
        end)
        local point = ok and vector_from(location) or nil
        if point and plausible_world(point.x, point.y) then
            return point
        end
    end
    local ok, location = pcall(function() return actor:K2_GetActorLocation() end)
    local point = ok and vector_from(location) or nil
    if point and plausible_world(point.x, point.y) then
        return point
    end
    return nil
end

local function actor_train_rotation(actor)
    local rotation = rotator_from(member(actor, "Move_Train_rotator"))
    if rotation then
        return rotation
    end
    local ok, value = pcall(function() return actor:K2_GetActorRotation() end)
    return ok and rotator_from(value) or { pitch = 0, yaw = 0, roll = 0 }
end

local function angle_delta(left, right)
    return (left - right + 180.0) % 360.0 - 180.0
end

local function atan2(y, x)
    if math.atan2 then return math.atan2(y, x) end
    if x > 0 then return math.atan(y / x) end
    if x < 0 and y >= 0 then return math.atan(y / x) + math.pi end
    if x < 0 then return math.atan(y / x) - math.pi end
    if y > 0 then return math.pi / 2.0 end
    if y < 0 then return -math.pi / 2.0 end
    return 0.0
end

local function aligned_track_yaw(track_yaw, reference_yaw)
    if reference_yaw == nil then return track_yaw end
    local reverse_yaw = track_yaw + 180.0
    if math.abs(angle_delta(reverse_yaw, reference_yaw)) < math.abs(angle_delta(track_yaw, reference_yaw)) then
        return reverse_yaw
    end
    return track_yaw
end

local function actor_spline_rotation(actor)
    local spline_actor = member(actor, "current_splineBP_actor_front")
    local distance = tonumber(member(actor, "Front Whell Distance"))
    if not valid(spline_actor) or distance == nil then return nil end
    local spline = member(spline_actor, "Spline")
    if not valid(spline) then return nil end

    local ok, value = pcall(function()
        if spline.GetRotationAtDistanceAlongSpline then
            return spline:GetRotationAtDistanceAlongSpline(distance, 1)
        end
        return nil
    end)
    local rotation = ok and rotator_from(value) or nil
    if rotation then return rotation end

    local tangent_ok, tangent_value = pcall(function()
        if spline.GetTangentAtDistanceAlongSpline then
            return spline:GetTangentAtDistanceAlongSpline(distance, 1)
        end
        return nil
    end)
    local tangent = tangent_ok and vector_from(tangent_value) or nil
    if not tangent or math.abs(tangent.x) + math.abs(tangent.y) < 0.001 then return nil end
    return { pitch = 0, yaw = math.deg(atan2(tangent.y, tangent.x)), roll = 0 }
end

local function actor_track_rotation(actor)
    local reference = actor_train_rotation(actor)
    local rotation = actor_spline_rotation(actor)
    if not rotation then return reference end
    rotation.yaw = aligned_track_yaw(rotation.yaw, reference and reference.yaw)
    return rotation
end

local function get_static_mesh_component_class()
    if valid(static_mesh_component_class) then
        return static_mesh_component_class
    end
    if now_ms() < static_mesh_component_class_retry_ms then
        return nil
    end
    static_mesh_component_class_retry_ms = now_ms() + 5000
    local ok, found = pcall(StaticFindObject, "/Script/Engine.StaticMeshComponent")
    if ok and valid(found) then
        static_mesh_component_class = found
        return found
    end
    warn_once("static-mesh-component-class-missing", "Engine.StaticMeshComponent class could not be resolved; trying the ActorComponent base class and scene hierarchy.")
    return nil
end

local function get_actor_component_class()
    if valid(actor_component_class) then return actor_component_class end
    if now_ms() < actor_component_class_retry_ms then return nil end
    actor_component_class_retry_ms = now_ms() + 5000
    local ok, found = pcall(StaticFindObject, "/Script/Engine.ActorComponent")
    if ok and valid(found) then
        actor_component_class = found
        return found
    end
    warn_once("actor-component-class-missing", "Engine.ActorComponent class could not be resolved; using only class-specific component queries.")
    return nil
end

local function get_child_actor_component_class()
    if valid(child_actor_component_class) then return child_actor_component_class end
    if now_ms() < child_actor_component_class_retry_ms then return nil end
    child_actor_component_class_retry_ms = now_ms() + 5000
    local ok, found = pcall(StaticFindObject, "/Script/Engine.ChildActorComponent")
    if ok and valid(found) then
        child_actor_component_class = found
        return found
    end
    return nil
end

local function get_skeletal_mesh_component_class()
    if valid(skeletal_mesh_component_class) then return skeletal_mesh_component_class end
    if now_ms() < skeletal_mesh_component_class_retry_ms then return nil end
    skeletal_mesh_component_class_retry_ms = now_ms() + 5000
    local ok, found = pcall(StaticFindObject, "/Script/Engine.SkeletalMeshComponent")
    if ok and valid(found) then
        skeletal_mesh_component_class = found
        return found
    end
    return nil
end

local function object_name(obj)
    if obj == nil or not valid(obj) then return nil end
    local method = obj.GetName
    if type(method) ~= "function" then return nil end
    local ok, result = pcall(function() return method(obj) end)
    if ok and type(result) == "string" and result ~= "" and result ~= tostring(obj) then
        return result
    end
    return nil
end

local function object_key(obj)
    return object_name(obj) or tostring(obj)
end

local function actor_object_name(actor)
    return object_name(actor) or tostring(actor)
end

local function actor_class_name(actor)
    if not valid(actor) then return nil end
    local ok, class = pcall(function() return actor:GetClass() end)
    if not ok or class == nil then return nil end
    for _, method in ipairs({ "GetName", "GetFName", "GetFullName" }) do
        local name_ok, value = pcall(function() return class[method](class) end)
        if name_ok and value ~= nil then
            if type(value) == "string" and value ~= "" then return value end
            if type(value) == "table" or type(value) == "userdata" then
                local tostring_ok, text = pcall(function() return value:ToString() end)
                if tostring_ok and type(text) == "string" and text ~= "" then return text end
            end
        end
    end
    return nil
end

local function consist_actors(actor)
    local collection = member(actor, "Vagons")
    if collection == nil then collection = member(actor, "parent_Vagons") end
    local actors = {}
    local self_key = object_key(actor)
    for _, candidate in ipairs(array_items(collection, 16)) do
        if valid(candidate) and object_key(candidate) ~= self_key then
            actors[#actors + 1] = candidate
        end
    end
    return actors
end

local function exclude_consist_siblings(excluded, actors, selected)
    local out = {}
    for actor, value in pairs(excluded or {}) do
        if value then out[object_key(actor)] = true end
    end
    local selected_key = object_key(selected)
    for _, actor in ipairs(actors or {}) do
        if object_key(actor) ~= selected_key then
            out[object_key(actor)] = true
        end
    end
    return out
end

local function actor_is_excluded(excluded, actor)
    if type(excluded) ~= "table" then return false end
    return excluded[object_key(actor)] == true
end

local function is_wagon_class(class_name)
    return type(class_name) == "string" and class_name:lower():find("vagon", 1, true) ~= nil
end

local function known_vehicle_role(class_name)
    if type(class_name) ~= "string" then return nil end
    local lowered = class_name:lower()
    if lowered:find("vagon", 1, true) then return "wagon" end
    if lowered:find("8171_c", 1, true) or lowered:find("8171 ", 1, true) then return "cab" end
    if lowered == "bp_train_8171_c" then return "cab" end
    return nil
end

local function vehicle_template_class(train_class, role)
    if role == "cab" then
        return train_class
    end
    if type(train_class) == "string" then
        local lowered = train_class:lower()
        if lowered:find("8171", 1, true) or lowered:find("8172", 1, true) then
            return "BP_Train_8171_vagon_C"
        end
        if lowered:find("master_tm", 1, true) or lowered:find("train_master_base", 1, true) then
            return train_class
        end
    end
    return nil
end

local function template_family(class_name)
    if type(class_name) ~= "string" then return nil end
    local lowered = class_name:lower()
    if lowered:find("8171", 1, true) then return "8171" end
    if lowered:find("8172", 1, true) then return "8172" end
    if lowered:find("master_tm", 1, true) or lowered:find("train_master_base", 1, true) then
        return "ecs"
    end
    return nil
end

local function vehicle_role_matches(class_name, role)
    local known_role = known_vehicle_role(class_name)
    return known_role == nil or known_role == role
end

local function select_consist_template_actor(actors, role, expected_class)
    local candidates = {}
    for index, actor in ipairs(actors) do
        if valid(actor) then
            local class_name = actor_class_name(actor)
            candidates[#candidates + 1] = { actor = actor, index = index, class_name = class_name }
        end
    end
    if #candidates == 0 then return nil end

    if type(expected_class) == "string" then
        local matching = {}
        for _, candidate in ipairs(candidates) do
            if candidate.class_name == expected_class then
                matching[#matching + 1] = candidate
            end
        end
        if #matching > 0 then candidates = matching end
    end

    if role == "wagon" then
        for _, candidate in ipairs(candidates) do
            if is_wagon_class(candidate.class_name) then return candidate.actor end
        end
        -- A train-level Blueprint can own the complete consist. Use one
        -- interior car as its reusable template, never the whole consist tree.
        return candidates[math.floor(#candidates / 2) + 1].actor
    end

    for _, candidate in ipairs(candidates) do
        if not is_wagon_class(candidate.class_name) then return candidate.actor end
    end
    return candidates[1].actor
end

local function components_by_class(actor, component_class)
    if not valid(actor) or not valid(component_class) then return {} end
    local items, seen = {}, {}
    local function add(collection)
        for _, component in ipairs(array_items(collection, 100000)) do
            local key = object_key(component)
            if valid(component) and not seen[key] then
                seen[key] = true
                items[#items + 1] = component
            end
        end
    end
    local function add_one(component)
        local key = object_key(component)
        if valid(component) and not seen[key] then
            seen[key] = true
            items[#items + 1] = component
        end
    end

    local ok, components = pcall(function() return actor:K2_GetComponentsByClass(component_class) end)
    if ok then add(components) end
    -- K2_GetComponentsByClass is the Blueprint wrapper, but some UE4SS/game
    -- builds expose the ScriptName instead.
    ok, components = pcall(function() return actor:GetComponentsByClass(component_class) end)
    if ok then add(components) end
    ok, components = pcall(function() return actor:GetComponentByClass(component_class) end)
    if ok then add_one(components) end
    ok, components = pcall(function() return actor:K2_GetComponentByClass(component_class) end)
    if ok then add_one(components) end
    return items
end

local function component_is_visible(component)
    local hidden_in_game = member(component, "bHiddenInGame")
    if hidden_in_game == true then return false end
    local visible = member(component, "bVisible")
    if visible == false then return false end
    return true
end

local function collect_static_mesh_components(
    actor,
    path,
    depth,
    seen_actors,
    seen_components,
    out,
    excluded_actors
)
    local actor_key = object_key(actor)
    if not valid(actor) or depth > MAX_CHILD_ACTOR_DEPTH or seen_actors[actor_key] then
        return
    end
    seen_actors[actor_key] = true

    local candidates, candidate_set = {}, {}
    local function add_candidates(items)
        for _, component in ipairs(items or {}) do
            local component_key = object_key(component)
            if valid(component) and not candidate_set[component_key] then
                candidate_set[component_key] = true
                candidates[#candidates + 1] = component
            end
        end
    end

    -- Query both the specific render class and the ActorComponent base. The
    -- base-class pass also catches Blueprint/ChildActor-owned components when
    -- UE's class-specific Blueprint query returns an incomplete TArray.
    add_candidates(components_by_class(actor, get_static_mesh_component_class()))
    add_candidates(components_by_class(actor, get_actor_component_class()))
    add_candidates(components_by_class(actor, get_child_actor_component_class()))
    local skeletal_components = components_by_class(actor, get_skeletal_mesh_component_class())
    add_candidates(skeletal_components)

    -- Root + attached descendants are a final engine-native path for actors
    -- whose reflected GetComponentsByClass result is empty in Shipping.
    local root = member(actor, "RootComponent")
    if valid(root) then
        add_candidates({ root })
        local children_ok, children = pcall(function() return root:GetChildrenComponents(true) end)
        if children_ok then add_candidates(array_items(children, 100000)) end
    end

    for _, component in ipairs(candidates) do
        local component_key = object_key(component)
        if not seen_components[component_key] then
            seen_components[component_key] = true
            local mesh = member(component, "StaticMesh")
            if valid(mesh) and component_is_visible(component) then
                out[#out + 1] = {
                    component = component,
                    key = path .. "/" .. actor_object_name(component),
                }
            end

            if depth < MAX_CHILD_ACTOR_DEPTH then
                local child_actor = member(component, "ChildActor")
                if not valid(child_actor) and member(component, "GetChildActor") then
                    local child_ok, found = pcall(function() return component:GetChildActor() end)
                    if child_ok then child_actor = found end
                end
                if valid(child_actor) then
                    local child_name = actor_object_name(child_actor)
                    local child_consist = consist_actors(child_actor)
                    if actor_is_excluded(excluded_actors, child_actor) or #child_consist > 1 then
                        warn_once(
                            "skip-consist-child-" .. child_name,
                            "skipping a ChildActor that belongs to or exposes a multi-car consist while collecting a one-car template."
                        )
                    else
                        collect_static_mesh_components(
                            child_actor,
                            path .. "/" .. child_name,
                            depth + 1,
                            seen_actors,
                            seen_components,
                            out,
                            excluded_actors
                        )
                    end
                end
            end
        end
    end

    if #skeletal_components > 0 then
        warn_once(
            "skeletal-components-skipped",
            "this car has SkeletalMeshComponents; BisGhost only copies static meshes to avoid spawning animated/gameplay actors."
        )
    end
end

local function mesh_size_score(mesh, component_scale)
    local score = 0.0
    local ok, bounds = pcall(function() return mesh:GetBounds() end)
    if ok and bounds then
        local radius = tonumber(member(bounds, "SphereRadius"))
        if radius ~= nil and radius > score then score = radius end
        local extent = vector_from(member(bounds, "BoxExtent"))
        if extent then
            score = math.max(score, (extent.x or 0) + (extent.y or 0) + (extent.z or 0))
        end
    end
    if score <= 0 and component_scale then
        local sx, sy, sz = math.abs(component_scale.x or 1), math.abs(component_scale.y or 1), math.abs(component_scale.z or 1)
        score = math.max(sx, sy, sz)
    end
    return score
end

local function make_component_template(actor, component, component_key, anchor, source_rotation)
    local mesh = member(component, "StaticMesh")
    if not valid(mesh) then
        return nil
    end
    local component_location, component_rotation, component_scale = nil, nil, nil
    -- GetComponent* are native C++ helpers, while UE4SS reliably exposes the
    -- Blueprint K2_* wrappers. Without these, every part silently fell back to
    -- the actor origin and bogies/doors collapsed into the body mesh.
    pcall(function() component_location = vector_from(component:K2_GetComponentLocation()) end)
    if not component_location then
        pcall(function() component_location = vector_from(component:GetComponentLocation()) end)
    end
    pcall(function() component_rotation = rotator_from(component:K2_GetComponentRotation()) end)
    if not component_rotation then
        pcall(function() component_rotation = rotator_from(component:GetComponentRotation()) end)
    end
    pcall(function() component_scale = vector_from(component:K2_GetComponentScale()) end)
    if not component_scale then
        pcall(function() component_scale = vector_from(component:GetComponentScale()) end)
    end
    anchor = anchor or component_location
    if not anchor then
        return nil
    end
    component_location = component_location or anchor
    source_rotation = source_rotation or actor_track_rotation(actor)
    component_rotation = component_rotation or source_rotation
    component_scale = component_scale or { x = 1, y = 1, z = 1 }

    local dx = component_location.x - anchor.x
    local dy = component_location.y - anchor.y
    local angle = math.rad(source_rotation.yaw)
    local materials = {}
    local material_count = nil
    pcall(function() material_count = tonumber(component:GetNumMaterials()) end)
    if material_count then
        for slot = 0, math.min(material_count, 16) - 1 do
            local material = nil
            pcall(function() material = component:GetMaterial(slot) end)
            if valid(material) then
                materials[#materials + 1] = { slot = slot, material = material }
            end
        end
    end
    return {
        key = component_key,
        mesh = mesh,
        offset_x = dx * math.cos(angle) + dy * math.sin(angle),
        offset_y = -dx * math.sin(angle) + dy * math.cos(angle),
        offset_z = component_location.z - anchor.z,
        pitch = component_rotation.pitch - source_rotation.pitch,
        yaw = component_rotation.yaw - source_rotation.yaw,
        roll = component_rotation.roll - source_rotation.roll,
        scale = component_scale,
        size_score = mesh_size_score(mesh, component_scale),
        source_index = component_key,
        materials = materials,
    }
end

local function component_part_key(part)
    local function q(value, step)
        return math.floor((tonumber(value) or 0.0) / step + 0.5)
    end
    local materials = {}
    for _, material in ipairs(part.materials or {}) do
        materials[#materials + 1] = tostring(material.slot) .. ":" .. object_key(material.material)
    end
    table.sort(materials)
    return table.concat({
        object_key(part.mesh),
        q(part.offset_x, 0.5), q(part.offset_y, 0.5), q(part.offset_z, 0.5),
        q(part.pitch, 0.1), q(part.yaw, 0.1), q(part.roll, 0.1),
        q(part.scale.x, 0.001), q(part.scale.y, 0.001), q(part.scale.z, 0.001),
        table.concat(materials, ","),
    }, "|")
end

local function dedupe_component_parts(parts)
    local deduped = {}
    local seen = {}
    for _, part in ipairs(parts) do
        if type(part) == "table" and (part.size_score or 0.0) > 0.0 then
            local key = component_part_key(part)
            if not seen[key] then
                seen[key] = true
                deduped[#deduped + 1] = part
            end
        end
    end
    table.sort(deduped, function(left, right)
        local left_score, right_score = left.size_score or 0.0, right.size_score or 0.0
        if left_score ~= right_score then return left_score > right_score end
        return (left.source_index or 0) < (right.source_index or 0)
    end)
    return deduped
end

local function make_car_template(
    actor,
    role,
    expected_class,
    depth,
    seen_actors,
    excluded_actors,
    selected_from_consist
)
    if not valid(actor) then return nil end
    depth = tonumber(depth) or 0
    seen_actors = seen_actors or {}
    local actor_key = object_key(actor)
    if seen_actors[actor_key] then return nil end
    seen_actors[actor_key] = true

    local consist = consist_actors(actor)
    if #consist > 1 then
        if selected_from_consist then
            -- Some car actors retain a reference to their parent's complete
            -- Vagons array. Do not select another sibling; exclude them only
            -- while walking ChildActorComponent descendants.
            excluded_actors = exclude_consist_siblings(excluded_actors, consist, actor)
        else
            if depth >= MAX_CONSIST_TEMPLATE_DEPTH then
                warn_once(
                    "template-consist-depth-" .. actor_object_name(actor),
                    "a multi-car train template could not be reduced to one car; refusing to duplicate the complete consist."
                )
                return nil
            end
            local source_car = select_consist_template_actor(consist, role, expected_class)
            if source_car then
                local siblings = exclude_consist_siblings(excluded_actors, consist, source_car)
                siblings[object_key(actor)] = true
                local isolated = make_car_template(
                    source_car,
                    role,
                    expected_class,
                    depth + 1,
                    seen_actors,
                    siblings,
                    true
                )
                if isolated then
                    isolated.source_actor = source_car
                    return isolated
                end
            end
            warn_once(
                "template-consist-unresolved-" .. actor_object_name(actor),
                "a multi-car train Blueprint did not expose an individual car template; the whole consist will not be reused as one car."
            )
            return nil
        end
    end

    local components = {}
    collect_static_mesh_components(
        actor,
        actor_object_name(actor),
        0,
        {},
        {},
        components,
        excluded_actors
    )
    if #components == 0 then
        warn_once(
            "template-components-" .. actor_object_name(actor),
            "no StaticMesh asset was found on actor " .. actor_object_name(actor)
                .. " or its child actors; BisGhost will keep searching loaded train actors."
        )
        return nil
    end

    local anchor = actor_front_world(actor)
    if not anchor then
        for _, entry in ipairs(components) do
            local ok, location = pcall(function()
                return vector_from(entry.component:K2_GetComponentLocation())
            end)
            if not ok or not location then
                ok, location = pcall(function() return vector_from(entry.component:GetComponentLocation()) end)
            end
            if ok and location then
                anchor = location
                break
            end
        end
    end
    if not anchor then
        -- Keep the static mesh visible rather than giving up. With
        -- no source transform, per-part offsets collapse to the car anchor.
        anchor = { x = 0, y = 0, z = 0 }
        warn_once(
            "template-anchor-" .. actor_object_name(actor),
            "no world transform could be read from actor " .. actor_object_name(actor)
                .. "; spawning its static meshes at the received car positions with zero source offsets."
        )
    end

    local source_rotation = actor_track_rotation(actor)
    local parts = {}
    for _, entry in ipairs(components) do
        local template = make_component_template(actor, entry.component, entry.key, anchor, source_rotation)
        if template then
            template.source_index = #parts + 1
            parts[#parts + 1] = template
        end
    end
    parts = dedupe_component_parts(parts)
    if #parts == 0 then
        warn_once(
            "template-no-valid-mesh-" .. actor_object_name(actor),
            "static mesh components were found on actor " .. actor_object_name(actor)
                .. " but no reusable StaticMesh asset could be read."
        )
        return nil
    end
    return { parts = parts, source_actor = actor }
end

local function loaded_actors(class_name)
    local ok, found = pcall(FindAllOf, class_name)
    local actors = ok and array_items(found, MAX_TEMPLATE_ACTORS) or {}
    if #actors == 0 then
        local first_ok, first = pcall(FindFirstOf, class_name)
        if first_ok and valid(first) then actors[1] = first end
    end
    return actors
end

local function get_fallback_car_template(actor, role, expected_class)
    if not valid(actor) then return nil end
    role = role == "wagon" and "wagon" or "cab"
    local family = template_family(expected_class)
    local fallback_key = role .. "|" .. (family or "generic")
    if fallback_template_actor ~= actor then
        fallback_template_actor = actor
        fallback_templates = {}
        fallback_template_retry_ms = {}
    end
    local cached = fallback_templates[fallback_key]
    if type(cached) == "table" and type(cached.parts) == "table"
        and #cached.parts > 0 and valid(cached.parts[1].mesh) then
        return cached
    end
    if now_ms() < (fallback_template_retry_ms[fallback_key] or 0) then return nil end
    fallback_template_retry_ms[fallback_key] = now_ms() + 5000
    -- Prefer loaded individual-car actors over the world_ready() context: the
    -- latter can be a train-level actor whose child tree spans the whole train.
    local seen = { [actor] = true }
    for _, class_name in ipairs(TEMPLATE_SOURCE_CLASSES) do
        local compatible = family == nil or template_family(class_name) == family
        if compatible and vehicle_role_matches(class_name, role) then
            for _, candidate in ipairs(loaded_actors(class_name)) do
                local candidate_key = object_key(candidate)
                if valid(candidate) and not seen[candidate_key] then
                    seen[candidate_key] = true
                    local template = make_car_template(candidate, role, class_name)
                    if template then
                        template.is_fallback = true
                        print(string.format(
                            "[BisGhost] using %d static mesh parts from loaded %s car %s (%s) as a ghost template fallback",
                            #template.parts,
                            role,
                            actor_object_name(candidate),
                            class_name
                        ))
                        fallback_templates[fallback_key] = template
                        return template
                    end
                end
            end
        end
    end
    -- world_ready() can still be the only usable actor for an unlisted class.
    local context_class = actor_class_name(actor)
    if (family == nil or template_family(context_class) == family)
        and vehicle_role_matches(context_class or expected_class, role) then
        fallback_templates[fallback_key] = make_car_template(actor, role, expected_class)
    end
    if fallback_templates[fallback_key] then
        fallback_templates[fallback_key].is_fallback = true
        print(string.format(
            "[BisGhost] using %d static mesh parts from fallback %s car actor %s",
            #fallback_templates[fallback_key].parts,
            role,
            actor_object_name(actor)
        ))
        return fallback_templates[fallback_key]
    end
    warn_once("fallback-template-missing-" .. fallback_key,
        "no static " .. role .. " car template from family " .. tostring(family or "unknown")
            .. " was found among loaded train actors; the peer will remain without a consist until a real vehicle template becomes available.")
    return nil
end

local function get_car_template(class_name, fallback_actor, role)
    role = role == "wagon" and "wagon" or "cab"
    if type(class_name) ~= "string" or class_name == "" then
        return get_fallback_car_template(fallback_actor, role, nil)
    end
    local cache_key = class_name .. "|" .. role
    local cached = car_templates[cache_key]
    if type(cached) == "table" and type(cached.parts) == "table" and #cached.parts > 0 then
        if cached.is_fallback and (cached.source_actor ~= fallback_actor
            or now_ms() >= (car_template_retry_ms[cache_key] or 0)) then
            car_templates[cache_key] = nil
            cached = nil
        end
    end
    if type(cached) == "table" and type(cached.parts) == "table" and #cached.parts > 0 then
        if valid(cached.parts[1].mesh) then return cached end
        car_templates[cache_key] = nil
    end
    if now_ms() < (car_template_retry_ms[cache_key] or 0) then
        return nil
    end
    car_template_retry_ms[cache_key] = now_ms() + 5000
    local candidates = loaded_actors(class_name)
    local best_template = nil
    local best_count = 0
    for _, actor in ipairs(candidates) do
        if valid(actor) then
            local candidate_class = actor_class_name(actor) or class_name
            if vehicle_role_matches(candidate_class, role) then
                local template = make_car_template(actor, role, class_name)
                local part_count = type(template) == "table" and type(template.parts) == "table" and #template.parts or 0
                if part_count > best_count then
                    best_template = template
                    best_count = part_count
                    break
                end
            end
        end
    end
    if best_template then
        car_templates[cache_key] = best_template
        local source_actor = best_template.source_actor
        local source_label = valid(source_actor)
            and (actor_object_name(source_actor) .. " / " .. (actor_class_name(source_actor) or "unknown class"))
            or "unknown source actor"
        print(string.format(
            "[BisGhost] loaded %d static mesh parts for %s car template %s from %s",
            best_count,
            role,
            class_name,
            source_label
        ))
        return best_template
    end
    local fallback = get_fallback_car_template(fallback_actor, role, class_name)
    if fallback then
        fallback.source_actor = fallback_actor
        car_templates[cache_key] = fallback
        return fallback
    end
    warn_once(
        "car-template-" .. class_name,
        string.format(
            "no static-mesh template for %s (loaded actors: %d); see preceding template-component warnings. No primitive placeholder is drawn.",
            class_name .. " (" .. role .. ")",
            #candidates
        )
    )
    return nil
end

local function create_mesh_actor(world, mesh, location, rotation, scale, materials)
    local actor_type = get_mesh_actor_class()
    if not valid(actor_type) or not valid(mesh) then
        return nil
    end
    local ok, actor = pcall(function() return world:SpawnActor(actor_type, location, rotation) end)
    if not ok or not valid(actor) then
        warn_once("spawn-failed", "UWorld:SpawnActor could not create a static ghost mesh: " .. tostring(actor))
        return nil
    end
    local component = member(actor, "StaticMeshComponent")
    if not valid(component) then
        destroy_actor(actor)
        warn_once("mesh-component-missing", "spawned StaticMeshActor has no StaticMeshComponent.")
        return nil
    end
    pcall(function() component:SetMobility(2) end) -- EComponentMobility::Movable
    pcall(function() component:SetCollisionEnabled(0) end) -- ECollisionEnabled::NoCollision
    pcall(function() component:SetGenerateOverlapEvents(false) end)
    pcall(function() component:SetVisibility(true, true) end)
    pcall(function() component:SetHiddenInGame(false, true) end)
    pcall(function() actor:SetActorEnableCollision(false) end)
    pcall(function() actor:SetActorTickEnabled(false) end)
    local set_ok, result = pcall(function() return component:SetStaticMesh(mesh) end)
    if not set_ok or result == false then
        destroy_actor(actor)
        warn_once("set-mesh-failed", "could not assign a source StaticMesh to a static ghost actor: " .. tostring(result))
        return nil
    end
    pcall(function() component:SetCollisionEnabled(0) end)
    pcall(function() component:SetGenerateOverlapEvents(false) end)
    if scale then
        pcall(function() actor:SetActorScale3D({ X = scale.x, Y = scale.y, Z = scale.z }) end)
    end
    for _, item in ipairs(materials or {}) do
        pcall(function() component:SetMaterial(item.slot, item.material) end)
    end
    pcall(function() actor:SetActorHiddenInGame(false) end)
    return actor
end

local function destroy_car_slot(ghost, index)
    local slot = ghost.cars[index]
    if type(slot) == "table" then
        if slot.hierarchy then
            destroy_actor(slot.root_actor or slot.actor)
        elseif type(slot.parts) == "table" then
            for _, part in pairs(slot.parts) do
                if type(part) == "table" then destroy_actor(part.actor) end
            end
        else
            destroy_actor(slot.actor)
        end
    end
    ghost.cars[index] = nil
end

local function slot_has_actors(slot)
    if type(slot) ~= "table" then return false end
    if slot.hierarchy then return valid(slot.root_actor or slot.actor) end
    if type(slot.parts) ~= "table" then return valid(slot.actor) end
    for _, part in pairs(slot.parts) do
        if type(part) == "table" and valid(part.actor) then return true end
    end
    return false
end

local function copy_location(location)
    return { X = location.X, Y = location.Y, Z = location.Z }
end

local function copy_rotation(rotation)
    return { Pitch = rotation.Pitch, Yaw = rotation.Yaw, Roll = rotation.Roll }
end

local function location_changed(left, right)
    if not left or not right then return true end
    local dx, dy, dz = left.X - right.X, left.Y - right.Y, left.Z - right.Z
    return dx * dx + dy * dy + dz * dz >= LOCATION_EPSILON_CM * LOCATION_EPSILON_CM
end

local function rotation_changed(left, right)
    if not left or not right then return true end
    return math.abs(angle_delta(left.Pitch, right.Pitch)) >= ROTATION_EPSILON_DEG
        or math.abs(angle_delta(left.Yaw, right.Yaw)) >= ROTATION_EPSILON_DEG
        or math.abs(angle_delta(left.Roll, right.Roll)) >= ROTATION_EPSILON_DEG
end

local function set_part_transform(slot, transform)
    if location_changed(slot.location, transform.location) then
        local ok, result = pcall(function()
            return slot.actor:K2_SetActorLocation(transform.location, false, {}, false)
        end)
        if ok and result ~= false then slot.location = copy_location(transform.location) end
    end
    if rotation_changed(slot.rotation, transform.rotation) then
        local ok, result = pcall(function()
            return slot.actor:K2_SetActorRotation(transform.rotation, false)
        end)
        if ok and result ~= false then slot.rotation = copy_rotation(transform.rotation) end
    end
end

local AVATAR_BODY_SCALE = { x = 0.42, y = 0.42, z = 1.65 }
local AVATAR_MAX_SPEED_CM_S = 700.0

local function normalize_player_avatar(peer)
    local avatar = type(peer.player_avatar) == "table" and peer.player_avatar or {}
    local position = vector_from(avatar.world_position) or vector_from(avatar.position)
    if not position or not plausible_world(position.x, position.y) then return nil end
    local rotation = rotator_from(avatar.rotation) or { pitch = 0, yaw = 0, roll = 0 }
    return {
        name = type(avatar.name) == "string" and avatar.name or nil,
        class_name = type(avatar.class_name) == "string" and avatar.class_name or nil,
        mode = type(avatar.mode) == "string" and avatar.mode or "unknown",
        is_in_train = type(avatar.is_in_train) == "boolean" and avatar.is_in_train or nil,
        is_sitting = type(avatar.is_sitting) == "boolean" and avatar.is_sitting or nil,
        world_position = position,
        rotation = rotation,
    }
end

local function smooth_player_avatar(ghost, avatar, now)
    local previous = ghost.avatar_smooth
    local delta_ms = previous
        and math.max(0, math.min(now - (ghost.avatar_smooth_at_ms or now), 100))
        or 0
    local current = {
        name = avatar.name,
        class_name = avatar.class_name,
        mode = avatar.mode,
        is_in_train = avatar.is_in_train,
        is_sitting = avatar.is_sitting,
        world_position = {
            x = avatar.world_position.x,
            y = avatar.world_position.y,
            z = avatar.world_position.z,
        },
        rotation = {
            pitch = avatar.rotation.pitch,
            yaw = avatar.rotation.yaw,
            roll = avatar.rotation.roll,
        },
    }
    if previous and delta_ms > 0 then
        local from, to = previous.world_position, current.world_position
        local dx, dy, dz = to.x - from.x, to.y - from.y, to.z - from.z
        local distance = math.sqrt(dx * dx + dy * dy + dz * dz)
        local max_distance = AVATAR_MAX_SPEED_CM_S * delta_ms / 1000.0
        local frac = 1.0 - math.exp(-delta_ms / 60.0)
        current.world_position = {
            x = from.x + dx * frac,
            y = from.y + dy * frac,
            z = from.z + dz * frac,
        }
        from, to = previous.world_position, current.world_position
        dx, dy, dz = to.x - from.x, to.y - from.y, to.z - from.z
        distance = math.sqrt(dx * dx + dy * dy + dz * dz)
        if distance > max_distance and distance > 0 then
            local amount = max_distance / distance
            current.world_position = {
                x = from.x + dx * amount,
                y = from.y + dy * amount,
                z = from.z + dz * amount,
            }
        end
        if previous.rotation and current.rotation then
            for _, axis in ipairs({ "pitch", "yaw", "roll" }) do
                current.rotation[axis] = previous.rotation[axis]
                    + angle_delta(current.rotation[axis], previous.rotation[axis]) * frac
            end
        end
    end
    ghost.avatar_smooth = current
    ghost.avatar_smooth_at_ms = now
    return current
end

local function update_player_avatar(world, ghost, avatar, now)
    local body_mesh = get_avatar_body_mesh()
    if not valid(body_mesh) then return false end
    local material = get_avatar_material()
    local materials = valid(material) and { { slot = 0, material = material } } or nil

    local rotation = {
        Pitch = avatar.rotation.pitch,
        Yaw = avatar.rotation.yaw,
        Roll = avatar.rotation.roll,
    }
    if not valid(ghost.avatar_body) then
        if now < (ghost.avatar_body_retry_ms or 0) then return false end
        ghost.avatar_body_retry_ms = now + 1000
        ghost.avatar_body = create_mesh_actor(
            world,
            body_mesh,
            {
                X = avatar.world_position.x,
                Y = avatar.world_position.y,
                Z = avatar.world_position.z + 90.0,
            },
            rotation,
            AVATAR_BODY_SCALE,
            nil
        )
        ghost.avatar_body_location, ghost.avatar_body_rotation = nil, nil
        if valid(ghost.avatar_body) then ghost.avatar_body_retry_ms = 0 end
    end
    if not valid(ghost.avatar_body) then return false end

    local body_transform = {
        location = {
            X = avatar.world_position.x,
            Y = avatar.world_position.y,
            Z = avatar.world_position.z + 90.0,
        },
        rotation = rotation,
    }
    local body_slot = { actor = ghost.avatar_body, location = ghost.avatar_body_location, rotation = ghost.avatar_body_rotation }
    set_part_transform(body_slot, body_transform)
    ghost.avatar_body_location, ghost.avatar_body_rotation = body_slot.location, body_slot.rotation

    ghost.avatar_last_good_ms = now
    return true
end

local function infer_consist_track_yaws(cars)
    for index, car in ipairs(cars) do
        local current = car.world_position
        if current and plausible_world(current.x, current.y) then
            local before, after = nil, nil
            for previous = index - 1, 1, -1 do
                local point = cars[previous].world_position
                if point and plausible_world(point.x, point.y) then
                    before = point
                    break
                end
            end
            for following = index + 1, #cars do
                local point = cars[following].world_position
                if point and plausible_world(point.x, point.y) then
                    after = point
                    break
                end
            end

            local start_point = before or current
            local end_point = after or current
            local dx, dy = end_point.x - start_point.x, end_point.y - start_point.y
            if math.abs(dx) + math.abs(dy) > 1.0 then
                local tangent_yaw = math.deg(atan2(dy, dx))
                car.rotation.yaw = aligned_track_yaw(tangent_yaw, car.rotation.yaw)
            end
        end
    end
end

local function regularize_consist_spacing(cars)
    for index = 2, #cars do
        local previous = cars[index - 1].world_position
        local current = cars[index].world_position
        if previous and plausible_world(previous.x, previous.y) then
            local use_track_direction = false
            local dx, dy, distance = 0.0, 0.0, 0.0
            if current and plausible_world(current.x, current.y) then
                dx = current.x - previous.x
                dy = current.y - previous.y
                distance = math.sqrt(dx * dx + dy * dy)
            end
            if distance < CONSIST_CAR_SPACING_CM * (1.0 - CONSIST_SPACING_TOLERANCE)
                or distance > CONSIST_CAR_SPACING_CM * (1.0 + CONSIST_SPACING_TOLERANCE) then
                if distance <= 1.0 then
                    local yaw = cars[index - 1].rotation.yaw or 0.0
                    use_track_direction = true
                    dx = -math.cos(math.rad(yaw))
                    dy = -math.sin(math.rad(yaw))
                    distance = 1.0
                end
                local scale = CONSIST_CAR_SPACING_CM / distance
                local previous_z = current and current.z or previous.z or 0.0
                cars[index].world_position = {
                    x = previous.x + dx * scale,
                    y = previous.y + dy * scale,
                    z = previous_z,
                }
                warn_once("consist-spacing-regularized", "received consist positions were outside the natural car spacing; adjacent cars were canonicalized to 1950 cm.")
            end
        end
    end
end

local function normalize_consist(peer)
    local train = type(peer.train) == "table" and peer.train or {}
    local raw = type(peer.consist) == "table" and peer.consist or {}
    local count = #raw
    if count == 0 then
        count = math.floor(tonumber(train.wagon_count) or 1)
    end
    count = math.max(1, math.min(math.floor(tonumber(count) or 1), 16))
    local base = vector_from(train.world_position)
    local train_rotation = rotator_from(train.rotation) or { pitch = 0, yaw = 0, roll = 0 }
    local yaw = math.rad(train_rotation.yaw)
    local cars = {}
    for index = 1, count do
        local car = type(raw[index]) == "table" and raw[index] or {}
        local class_name = car.class_name
        if type(class_name) ~= "string" or class_name == "" then class_name = nil end
        local possessed = nil
        if type(car.possessed) == "boolean" then possessed = car.possessed end
        local role = (car.role == "cab" or car.role == "wagon") and car.role
            or known_vehicle_role(class_name)
        if not role then
            role = index > 1 and index < count and "wagon" or "cab"
        end
        if class_name == nil then
            class_name = vehicle_template_class(train.class_name, role)
        end
        local position = vector_from(car.world_position)
        if not position and base then
            local spacing = 1950.0 * (index - 1)
            position = {
                x = base.x - spacing * math.cos(yaw),
                y = base.y - spacing * math.sin(yaw),
                z = base.z,
            }
        end
        cars[#cars + 1] = {
            name = type(car.name) == "string" and car.name or nil,
            class_name = class_name,
            possessed = possessed,
            role = role,
            world_position = position,
            rotation = rotator_from(car.rotation) or {
                pitch = train_rotation.pitch,
                yaw = train_rotation.yaw,
                roll = train_rotation.roll,
            },
        }
    end
    infer_consist_track_yaws(cars)
    regularize_consist_spacing(cars)
    return cars
end

local function copy_sample_car(car)
    local point = car.world_position
    local rotation = car.rotation
    return {
        name = car.name,
        class_name = car.class_name,
        possessed = car.possessed,
        role = car.role,
        world_position = point and { x = point.x, y = point.y, z = point.z } or nil,
        rotation = rotation and {
            pitch = rotation.pitch,
            yaw = rotation.yaw,
            roll = rotation.roll,
        } or nil,
    }
end

local function copy_sample_cars(cars)
    local out = {}
    for index, car in ipairs(cars) do out[index] = copy_sample_car(car) end
    return out
end

local function same_sample_cars(left, right)
    if #left ~= #right then return false end
    for index, car in ipairs(left) do
        local other = right[index]
        if not other or car.class_name ~= other.class_name then return false end
        local point, other_point = car.world_position, other.world_position
        if (point == nil) ~= (other_point == nil) then return false end
        if point and other_point and (
            point.x ~= other_point.x or point.y ~= other_point.y or point.z ~= other_point.z
        ) then
            return false
        end
    end
    return true
end

local function remember_peer_sample(ghost, peer, cars, now)
    -- Prefer the sender's sequence/timestamp: reconstructing the sample
    -- timeline from send times (anchored by the smallest observed
    -- arrival-minus-send offset) removes network jitter from the spacing
    -- between samples instead of baking it into the rendered motion.
    local seq = tonumber(peer.seq)
    local sender_ts = tonumber(peer.timestamp_ms)
    local token = seq or sender_ts or tonumber(peer.received_ms)
    local samples = ghost.samples
    if type(samples) ~= "table" then
        samples = {}
        ghost.samples = samples
    end
    local latest = samples[#samples]
    if token ~= nil and token == ghost.last_sample_token then return end
    if token == nil and latest and same_sample_cars(cars, latest.cars) then return end

    local sample_time = now
    if sender_ts ~= nil then
        local offset = now - sender_ts
        if ghost.min_sender_offset_ms == nil or offset < ghost.min_sender_offset_ms then
            ghost.min_sender_offset_ms = offset
        end
        sample_time = sender_ts + ghost.min_sender_offset_ms
    end
    if latest and sample_time <= latest.at_ms then sample_time = latest.at_ms + 1 end
    samples[#samples + 1] = { at_ms = sample_time, cars = copy_sample_cars(cars) }
    if token ~= nil then ghost.last_sample_token = token end
    while #samples > MAX_PEER_SAMPLES do table.remove(samples, 1) end
end

local function peer_interpolation_delay_ms(samples)
    if type(samples) ~= "table" or #samples < 3 then
        return PEER_INTERPOLATION_DELAY_MS
    end
    local intervals = {}
    for index = 1, #samples - 1 do
        local delta = samples[index + 1].at_ms - samples[index].at_ms
        if delta > 0 and delta <= 1000 then intervals[#intervals + 1] = delta end
    end
    if #intervals == 0 then return PEER_INTERPOLATION_DELAY_MS end
    table.sort(intervals)
    local median = intervals[math.floor(#intervals / 2) + 1]
    local delay = 2.0 * median
    if delay < PEER_INTERPOLATION_DELAY_MIN_MS then delay = PEER_INTERPOLATION_DELAY_MIN_MS end
    if delay > PEER_INTERPOLATION_DELAY_MAX_MS then delay = PEER_INTERPOLATION_DELAY_MAX_MS end
    return delay
end

local function interpolate_number(left, right, amount)
    if left == nil then return right end
    if right == nil then return left end
    return left + (right - left) * amount
end

local function interpolate_angle(left, right, amount)
    if left == nil then return right end
    if right == nil then return left end
    return left + angle_delta(right, left) * amount
end

local function interpolate_sample_cars(current, left, right, amount, extrapolate)
    amount = math.max(0.0, amount)
    if not extrapolate then amount = math.min(1.0, amount) end
    local out = {}
    for index, car in ipairs(current) do
        local rendered = copy_sample_car(car)
        local a, b = left[index], right[index]
        local same_car = a and b and a.class_name == b.class_name
            and (car.class_name == nil or car.class_name == a.class_name)
        if same_car then
            local from, to = a.world_position, b.world_position
            if from and to then
                rendered.world_position = {
                    x = interpolate_number(from.x, to.x, amount),
                    y = interpolate_number(from.y, to.y, amount),
                    z = interpolate_number(from.z, to.z, amount),
                }
            end
            local from_rotation, to_rotation = a.rotation, b.rotation
            if from_rotation and to_rotation then
                rendered.rotation = {
                    pitch = interpolate_angle(from_rotation.pitch, to_rotation.pitch, amount),
                    yaw = interpolate_angle(from_rotation.yaw, to_rotation.yaw, amount),
                    roll = interpolate_angle(from_rotation.roll, to_rotation.roll, amount),
                }
            end
        end
        out[#out + 1] = rendered
    end
    return out
end

local function interpolated_peer_cars(ghost, peer, cars, now)
    remember_peer_sample(ghost, peer, cars, now)
    local samples = ghost.samples or {}
    if #samples < 2 then return cars end

    local render_at = now - peer_interpolation_delay_ms(samples)
    if render_at <= samples[1].at_ms then
        return interpolate_sample_cars(cars, samples[1].cars, samples[1].cars, 0.0)
    end
    for index = 1, #samples - 1 do
        local left, right = samples[index], samples[index + 1]
        if render_at <= right.at_ms then
            local duration = right.at_ms - left.at_ms
            local amount = duration > 0 and (render_at - left.at_ms) / duration or 1.0
            return interpolate_sample_cars(cars, left.cars, right.cars, amount)
        end
    end

    local left, right = samples[#samples - 1], samples[#samples]
    local duration = right.at_ms - left.at_ms
    local ahead = math.min(math.max(0, render_at - right.at_ms), PEER_MAX_EXTRAPOLATION_MS)
    local amount = duration > 0 and (1.0 + ahead / duration) or 1.0
    return interpolate_sample_cars(cars, left.cars, right.cars, amount, true)
end

local function limit_peer_motion(ghost, cars, now)
    local previous = ghost.rendered_cars
    local delta_ms = previous and math.max(0, math.min(now - (ghost.rendered_at_ms or now), 100)) or 0
    local max_distance = MAX_GHOST_SPEED_CM_S * delta_ms / 1000.0
    local max_rotation = 360.0 * delta_ms / 1000.0
    local rendered = {}
    for index, car in ipairs(cars) do
        local current = copy_sample_car(car)
        local old = previous and previous[index] or nil
        if old and old.class_name == current.class_name then
            local from, to = old.world_position, current.world_position
            if from and to and delta_ms > 0 then
                -- Frame-rate independent exponential smoothing (tau ~60 ms)
                -- on top of sample interpolation: removes one-tick steps
                -- without adding a large fixed delay.
                local frac = 1.0 - math.exp(-delta_ms / 60.0)
                current.world_position = {
                    x = from.x + (to.x - from.x) * frac,
                    y = from.y + (to.y - from.y) * frac,
                    z = from.z + (to.z - from.z) * frac,
                }
                from, to = old.world_position, current.world_position
                if old.rotation and current.rotation then
                    for _, axis in ipairs({ "pitch", "yaw", "roll" }) do
                        current.rotation[axis] = old.rotation[axis]
                            + angle_delta(current.rotation[axis], old.rotation[axis]) * frac
                    end
                end
            end
            if from and to then
                local dx, dy, dz = to.x - from.x, to.y - from.y, to.z - from.z
                local distance = math.sqrt(dx * dx + dy * dy + dz * dz)
                if distance > max_distance and distance > 0 then
                    local amount = max_distance / distance
                    current.world_position = {
                        x = from.x + dx * amount,
                        y = from.y + dy * amount,
                        z = from.z + dz * amount,
                    }
                end
            end
            if old.rotation and current.rotation then
                for _, axis in ipairs({ "pitch", "yaw", "roll" }) do
                    local delta = angle_delta(current.rotation[axis], old.rotation[axis])
                    if math.abs(delta) > max_rotation then
                        current.rotation[axis] = old.rotation[axis]
                            + (delta < 0 and -max_rotation or max_rotation)
                    end
                end
            end
        end
        rendered[index] = current
    end
    ghost.rendered_cars = copy_sample_cars(rendered)
    ghost.rendered_at_ms = now
    return rendered
end

local function car_transform(car, fallback_actor)
    local anchor = car.world_position
    if not anchor or not plausible_world(anchor.x, anchor.y) then return nil end
    local rotation = car.rotation or { pitch = 0, yaw = 0, roll = 0 }
    local template = get_car_template(car.class_name, fallback_actor, car.role)
    if not template then return nil end
    return template, rotation
end

local function component_transform(car, rotation, template)
    local anchor = car.world_position
    local angle = math.rad(rotation.yaw)
    local cos_yaw, sin_yaw = math.cos(angle), math.sin(angle)
    return {
        location = {
            X = anchor.x + template.offset_x * cos_yaw - template.offset_y * sin_yaw,
            Y = anchor.y + template.offset_x * sin_yaw + template.offset_y * cos_yaw,
            Z = anchor.z + template.offset_z,
        },
        rotation = {
            Pitch = rotation.pitch + template.pitch,
            Yaw = rotation.yaw + template.yaw,
            Roll = rotation.roll + template.roll,
        },
    }
end

local function relative_part_transform(transform, root_transform, root_scale, part_scale)
    local dx, dy = transform.location.X - root_transform.location.X, transform.location.Y - root_transform.location.Y
    local angle = math.rad(root_transform.rotation.Yaw)
    local function divide(value, base)
        if base == nil or math.abs(base) < 0.000001 then return value or 1.0 end
        return (value or 1.0) / base
    end
    return {
        location = {
            X = dx * math.cos(angle) + dy * math.sin(angle),
            Y = -dx * math.sin(angle) + dy * math.cos(angle),
            Z = transform.location.Z - root_transform.location.Z,
        },
        rotation = {
            Pitch = transform.rotation.Pitch - root_transform.rotation.Pitch,
            Yaw = transform.rotation.Yaw - root_transform.rotation.Yaw,
            Roll = transform.rotation.Roll - root_transform.rotation.Roll,
        },
        scale = {
            x = divide(part_scale.x, root_scale.x),
            y = divide(part_scale.y, root_scale.y),
            z = divide(part_scale.z, root_scale.z),
        },
    }
end

local function create_attached_mesh_component(actor, root_component, part_template, transform, root_transform, root_scale)
    local component_class = get_static_mesh_component_class()
    if not valid(component_class) or actor == nil or actor.AddComponentByClass == nil then
        return nil
    end
    local relative = relative_part_transform(transform, root_transform, root_scale, part_template.scale)
    local empty_transform = {
        Rotation = { X = 0.0, Y = 0.0, Z = 0.0, W = 1.0 },
        Translation = { X = 0.0, Y = 0.0, Z = 0.0 },
        Scale3D = { X = 1.0, Y = 1.0, Z = 1.0 },
    }
    local created_ok, component = pcall(function()
        return actor:AddComponentByClass(component_class, true, empty_transform, false)
    end)
    if not created_ok or not valid(component) then return nil end
    pcall(function() component:FinishAddComponent() end)
    local mesh_ok = pcall(function() component:SetStaticMesh(part_template.mesh) end)
    if not mesh_ok then return nil end
    pcall(function() component:SetMobility(2) end)
    pcall(function() component:SetCollisionEnabled(0) end)
    pcall(function() component:SetGenerateOverlapEvents(false) end)
    pcall(function() component:SetVisibility(true, true) end)
    pcall(function() component:SetHiddenInGame(false, true) end)
    pcall(function() component:SetRelativeScale3D({ X = relative.scale.x, Y = relative.scale.y, Z = relative.scale.z }) end)
    pcall(function()
        component:K2_SetRelativeLocationAndRotation(
            relative.location,
            relative.rotation,
            false
        )
    end)
    local attach_ok, attached = pcall(function()
        return component:K2_AttachToComponent(root_component, "None", 0, 0, 0, false)
    end)
    if not attach_ok or attached == false then return nil end
    for _, item in ipairs(part_template.materials or {}) do
        pcall(function() component:SetMaterial(item.slot, item.material) end)
    end
    return component
end

local function create_hierarchy_car_slot(world, car, rotation, template)
    if type(template) ~= "table" or type(template.parts) ~= "table" or #template.parts < 1 then
        return nil
    end
    local root_template = template.parts[1]
    local root_transform = component_transform(car, rotation, root_template)
    local actor = create_mesh_actor(
        world,
        root_template.mesh,
        root_transform.location,
        root_transform.rotation,
        { x = 1, y = 1, z = 1 },
        root_template.materials
    )
    if not valid(actor) then return nil end
    local root_component = member(actor, "StaticMeshComponent")
    if not valid(root_component) then
        destroy_actor(actor)
        return nil
    end
    pcall(function()
        root_component:SetRelativeScale3D({
            X = root_template.scale.x or 1.0,
            Y = root_template.scale.y or 1.0,
            Z = root_template.scale.z or 1.0,
        })
    end)
    local slot = {
        actor = actor,
        root_actor = actor,
        root_component = root_component,
        hierarchy = true,
        template = template,
        class_name = car.class_name,
        location = copy_location(root_transform.location),
        rotation = copy_rotation(root_transform.rotation),
    }
    for index = 2, #template.parts do
        local part_template = template.parts[index]
        local transform = component_transform(car, rotation, part_template)
        local component = create_attached_mesh_component(
            actor, root_component, part_template, transform, root_transform, root_template.scale
        )
        if not valid(component) then
            destroy_actor(actor)
            return nil
        end
    end
    return slot
end

local function update_car(world, fallback_actor, ghost, index, car, now)
    local template, rotation = car_transform(car, fallback_actor)
    local slot = ghost.cars[index]
    if not template or not rotation then
        if type(slot) == "table" and now - (slot.last_good_ms or now) >= TRANSFORM_LOSS_GRACE_MS then
            destroy_car_slot(ghost, index)
            slot = nil
        end
        return slot_has_actors(slot)
    end

    if type(slot) ~= "table" or (not slot.hierarchy and type(slot.parts) ~= "table") then
        destroy_car_slot(ghost, index)
        slot = { parts = {}, class_name = car.class_name }
        ghost.cars[index] = slot
    elseif slot.class_name ~= car.class_name then
        -- Rebuilding a slot destroys and respawns every mesh actor, which
        -- reads as flicker. Only rebuild after the new class persists.
        if slot.pending_class ~= car.class_name then
            slot.pending_class = car.class_name
            slot.pending_class_since_ms = now
        elseif now - (slot.pending_class_since_ms or now) >= SLOT_CLASS_CHANGE_GRACE_MS then
            destroy_car_slot(ghost, index)
            slot = { parts = {}, class_name = car.class_name }
            ghost.cars[index] = slot
        end
        -- Until the grace expires we keep rendering the existing slot; the
        -- template returned for the new class is not applied yet.
        if slot.class_name ~= car.class_name and slot_has_actors(slot) then
            return true
        end
    else
        slot.pending_class = nil
        slot.pending_class_since_ms = nil
    end

    if slot.hierarchy then
        if slot.template ~= template then
            destroy_car_slot(ghost, index)
            slot = { parts = {}, class_name = car.class_name }
            ghost.cars[index] = slot
        else
            local root_transform = component_transform(car, rotation, template.parts[1])
            set_part_transform(slot, root_transform)
            slot.last_good_ms = now
            return true
        end
    end

    if not slot.hierarchy_unavailable or now >= (slot.hierarchy_retry_ms or 0) then
        local hierarchy_slot = create_hierarchy_car_slot(world, car, rotation, template)
        if valid(hierarchy_slot and hierarchy_slot.root_actor) then
            destroy_car_slot(ghost, index)
            ghost.cars[index] = hierarchy_slot
            slot = hierarchy_slot
            slot.last_good_ms = now
            return true
        end
        slot.hierarchy_unavailable = true
        slot.hierarchy_retry_ms = now + 5000
    end

    local any_visible = false
    for part_index, part_template in ipairs(template.parts) do
        local transform = component_transform(car, rotation, part_template)
        local part_slot = slot.parts[part_index]
        if type(part_slot) ~= "table" or part_slot.key ~= part_template.key then
            if type(part_slot) == "table" then destroy_actor(part_slot.actor) end
            part_slot = { key = part_template.key }
            slot.parts[part_index] = part_slot
        end
        if valid(part_slot.actor) then
            set_part_transform(part_slot, transform)
        elseif now >= (part_slot.retry_ms or 0) then
            part_slot.actor = create_mesh_actor(
                world,
                part_template.mesh,
                transform.location,
                transform.rotation,
                part_template.scale,
                part_template.materials
            )
            part_slot.retry_ms = now + 1000
            if valid(part_slot.actor) then
                part_slot.location = copy_location(transform.location)
                part_slot.rotation = copy_rotation(transform.rotation)
            end
        end
        if valid(part_slot.actor) then any_visible = true end
    end

    local obsolete = {}
    for part_index, part_slot in pairs(slot.parts) do
        if type(part_index) == "number" and part_index > #template.parts then
            if type(part_slot) == "table" then destroy_actor(part_slot.actor) end
            obsolete[#obsolete + 1] = part_index
        end
    end
    for _, part_index in ipairs(obsolete) do slot.parts[part_index] = nil end

    if any_visible then
        slot.last_good_ms = now
    elseif now - (slot.last_good_ms or now) >= TRANSFORM_LOSS_GRACE_MS then
        destroy_car_slot(ghost, index)
        return false
    end
    return any_visible or slot_has_actors(slot)
end

local function peer_label_location(train, cars, avatar)
    local anchor = nil
    if avatar and avatar.world_position and plausible_world(avatar.world_position.x, avatar.world_position.y) then
        anchor = avatar.world_position
    end
    if not anchor then
        for _, car in ipairs(cars) do
            if car.possessed == true then
                local point = car.world_position
                if point and plausible_world(point.x, point.y) then
                    anchor = point
                    break
                end
            end
        end
    end

    -- The train transform is from the sender's controlled pawn. Prefer it over
    -- an arbitrary consist car when older clients omit per-car possession.
    if not anchor then
        local point = vector_from(train.world_position)
        if point and plausible_world(point.x, point.y) then anchor = point end
    end

    -- Last-resort anchor for older payloads with no train transform: prefer a
    -- declared cab, then the first located car. Never use the consist midpoint.
    if not anchor then
        for _, car in ipairs(cars) do
            if car.role == "cab" then
                local point = car.world_position
                if point and plausible_world(point.x, point.y) then
                    anchor = point
                    break
                end
            end
        end
    end
    if not anchor then
        for _, car in ipairs(cars) do
            local point = car.world_position
            if point and plausible_world(point.x, point.y) then
                anchor = point
                break
            end
        end
    end
    if not anchor then return nil end
    return { X = anchor.x, Y = anchor.y, Z = anchor.z + LABEL_Z_OFFSET }
end

local function camera_facing_rotation()
    local now = now_ms()
    if (not valid(player_camera_manager) or not valid(player_controller)) and now >= camera_lookup_retry_ms then
        camera_lookup_retry_ms = now + 1000
        if not valid(player_camera_manager) then
            pcall(function() player_camera_manager = FindFirstOf("PlayerCameraManager") end)
        end
        if not valid(player_controller) then
            pcall(function() player_controller = FindFirstOf("playerController_C") end)
        end
    end
    local rotation = nil
    if valid(player_camera_manager) then
        pcall(function() rotation = rotator_from(player_camera_manager:GetCameraRotation()) end)
    end
    if not rotation and valid(player_controller) then
        pcall(function() rotation = rotator_from(player_controller:GetControlRotation()) end)
    end
    if not rotation then return { Pitch = 0, Yaw = 180, Roll = 0 } end
    -- The text's local +X face points toward the viewer; camera forward points away.
    return { Pitch = -rotation.pitch, Yaw = rotation.yaw + 180.0, Roll = 0 }
end

local function get_text_actor_class()
    if valid(text_actor_class) then return text_actor_class end
    if now_ms() < text_actor_class_retry_ms then return nil end
    text_actor_class_retry_ms = now_ms() + 5000
    local ok, found = pcall(StaticFindObject, "/Script/Engine.TextRenderActor")
    if not ok or not valid(found) then
        local loaded_ok, loaded = pcall(LoadAsset, "/Script/Engine.TextRenderActor")
        if loaded_ok and valid(loaded) then found = loaded end
    end
    if valid(found) then
        text_actor_class = found
        return found
    end
    warn_once("text-class-missing", "Engine.TextRenderActor class was not found; player labels cannot be shown.")
    return nil
end

local function get_text_component(actor)
    local component = member(actor, "TextRender")
    if valid(component) then return component end
    if not valid(text_render_component_class) then
        if now_ms() < text_render_component_class_retry_ms then return nil end
        text_render_component_class_retry_ms = now_ms() + 5000
        local ok, found = pcall(StaticFindObject, "/Script/Engine.TextRenderComponent")
        if ok and valid(found) then text_render_component_class = found end
    end
    for _, candidate in ipairs(components_by_class(actor, text_render_component_class)) do
        if valid(candidate) then return candidate end
    end
    return nil
end

local function get_label_font()
    if valid(label_font) then return label_font end
    if now_ms() < label_font_retry_ms then return nil end
    label_font_retry_ms = now_ms() + 5000
    for _, path in ipairs(LABEL_FONT_ASSETS) do
        label_font = load_asset(path)
        if valid(label_font) then
            print("[BisGhost] using label font " .. path)
            return label_font
        end
    end
    warn_once("label-font-missing", "no Roboto label font could be loaded; Czech diacritics may fallback to replacement glyphs.")
    return nil
end

local function set_label_text(component, text)
    -- UE4SS exposes FText as a callable userdata (not a Lua function).
    -- Passing the raw Lua string to UTextRenderComponent:SetText(FText) can
    -- corrupt the reflected parameter buffer and crash the game.
    local text_ok, text_value = pcall(function() return FText(text) end)
    if not text_ok or text_value == nil then
        warn_once("ftext-construction-failed", "could not construct an FText for the player label.")
        return false
    end
    local ok, err = pcall(function() component:SetText(text_value) end)
    if not ok then
        warn_once("label-text-failed", "TextRenderComponent:SetText failed: " .. tostring(err))
        return false
    end
    return true
end

local function create_label(world, text, location)
    local actor_type = get_text_actor_class()
    if not valid(actor_type) then return nil end
    local rotation = camera_facing_rotation()
    local ok, actor = pcall(function() return world:SpawnActor(actor_type, location, rotation) end)
    if not ok or not valid(actor) then
        warn_once("label-spawn-failed", "could not spawn a TextRenderActor for a player label.")
        return nil
    end
    local component = get_text_component(actor)
    if not valid(component) then
        destroy_actor(actor)
        return nil
    end
    local font = get_label_font()
    if valid(font) then
        pcall(function() component:SetFont(font) end)
        pcall(function() component.Font = font end)
    end
    if not set_label_text(component, text) then
        destroy_actor(actor)
        return nil
    end
    pcall(function() component:SetWorldSize(LABEL_WORLD_SIZE) end)
    pcall(function() component:SetHorizontalAlignment(1) end) -- EHorizTextAligment::Center
    pcall(function() component:SetVerticalAlignment(1) end) -- EVerticalTextAligment::TextCenter
    pcall(function() component:SetTextRenderColor({ R = 255, G = 242, B = 170, A = 255 }) end)
    pcall(function() component:SetVisibility(true, true) end)
    pcall(function() component:SetHiddenInGame(false, true) end)
    pcall(function() component:SetCollisionEnabled(0) end)
    pcall(function() component:SetGenerateOverlapEvents(false) end)
    pcall(function() actor:SetActorEnableCollision(false) end)
    pcall(function() actor:SetActorTickEnabled(false) end)
    pcall(function() actor:SetActorHiddenInGame(false) end)
    return actor
end

local function update_label(world, ghost, text, location, now)
    if not location then
        if valid(ghost.label) and now - (ghost.label_last_good_ms or now) >= TRANSFORM_LOSS_GRACE_MS then
            destroy_actor(ghost.label)
            ghost.label, ghost.label_text = nil, nil
            ghost.label_location, ghost.label_rotation = nil, nil
            ghost.label_announced = false
        end
        return
    end
    if not valid(ghost.label) then
        if now < (ghost.label_retry_ms or 0) then return end
        ghost.label_retry_ms = now + 1000
        ghost.label = create_label(world, text, location)
        ghost.label_text = valid(ghost.label) and text or nil
        ghost.label_location, ghost.label_rotation = nil, nil
        if valid(ghost.label) then ghost.label_retry_ms = 0 end
    end
    if not valid(ghost.label) then return end
    if not ghost.label_announced then
        print("[BisGhost] player label ready for " .. tostring(text))
        ghost.label_announced = true
    end
    local component = get_text_component(ghost.label)
    if not valid(component) then
        destroy_actor(ghost.label)
        ghost.label, ghost.label_text = nil, nil
        ghost.label_location, ghost.label_rotation = nil, nil
        ghost.label_announced = false
        return
    end
    if ghost.label_text ~= text and valid(component) and set_label_text(component, text) then
        ghost.label_text = text
    end
    local rotation = camera_facing_rotation()
    if location_changed(ghost.label_location, location) then
        local ok, result = pcall(function()
            return ghost.label:K2_SetActorLocation(location, false, {}, false)
        end)
        if ok and result ~= false then ghost.label_location = copy_location(location) end
    end
    if rotation_changed(ghost.label_rotation, rotation) then
        local ok, result = pcall(function() return ghost.label:K2_SetActorRotation(rotation, false) end)
        if ok and result ~= false then ghost.label_rotation = copy_rotation(rotation) end
    end
    ghost.label_last_good_ms = now
end

local function update_peer(world, context, key, peer, ghost, now)
    local train = type(peer.train) == "table" and peer.train or {}
    local cars = normalize_consist(peer)
    cars = interpolated_peer_cars(ghost, peer, cars, now)
    cars = limit_peer_motion(ghost, cars, now)
    local avatar = normalize_player_avatar(peer)
    if avatar then
        avatar = smooth_player_avatar(ghost, avatar, now)
        local avatar_ok, avatar_error = pcall(update_player_avatar, world, ghost, avatar, now)
        if not avatar_ok then
            warn_once("avatar-update-" .. key, "failed updating the player avatar for " .. tostring(peer.name or peer.player_id or key) .. ": " .. tostring(avatar_error))
        end
    elseif valid(ghost.avatar_body) then
        if now - (ghost.avatar_last_good_ms or now) >= TRANSFORM_LOSS_GRACE_MS then
            destroy_actor(ghost.avatar_body)
            ghost.avatar_body = nil
            ghost.avatar_body_location, ghost.avatar_body_rotation = nil, nil
        end
    end
    local label_text = tostring(peer.name or peer.player_id or key)
    local label_ok, label_error = pcall(function()
        update_label(world, ghost, label_text, peer_label_location(train, cars, avatar), now)
    end)
    if not label_ok then
        warn_once("label-update-" .. key, "failed updating the player label for " .. label_text .. ": " .. tostring(label_error))
    end

    local displayed = 0
    for index, car in ipairs(cars) do
        local car_ok, visible = pcall(update_car, world, context, ghost, index, car, now)
        if car_ok and visible then
            displayed = displayed + 1
        elseif not car_ok then
            warn_once("car-update-" .. key .. "-" .. index,
                "failed updating car " .. tostring(index) .. " for " .. label_text .. ": " .. tostring(visible))
        end
    end
    local obsolete = {}
    for index, slot in pairs(ghost.cars) do
        if type(index) == "number" and index > #cars
            and now - ((type(slot) == "table" and slot.last_good_ms) or now) >= TRANSFORM_LOSS_GRACE_MS then
            obsolete[#obsolete + 1] = index
        end
    end
    for _, index in ipairs(obsolete) do destroy_car_slot(ghost, index) end

    if displayed > 0 then
        ghost.cars_visible_until_ms = now + 1500
    end

    if displayed > 0 and (ghost.last_displayed ~= displayed or ghost.last_count ~= #cars) then
        print(string.format("[BisGhost] visible consist ready for %s (%d/%d cars)", label_text, displayed, #cars))
    end
    ghost.last_displayed, ghost.last_count = displayed, #cars
end

local function tick()
    local now = now_ms()
    local payload = last_remote_payload
    if now >= next_remote_read_ms then
        local fresh = read_remote()
        now = now_ms()
        next_remote_read_ms = now + REMOTE_READ_INTERVAL_MS
        if type(fresh) == "table" then
            payload = fresh
            last_remote_payload = fresh
            last_payload_ms = now
        end
    end
    if type(payload) ~= "table" or now - last_payload_ms > DATA_LOSS_TIMEOUT_MS then
        if now - last_payload_ms > DATA_LOSS_TIMEOUT_MS then
            clear_ghosts()
            last_remote_payload = nil
        end
        return
    end
    local peers = type(payload.peers) == "table" and payload.peers or {}
    if #peers == 0 and type(payload.players) == "table" then
        for _, player in ipairs(payload.players) do
            if type(player) == "table" and player.self ~= true and player.has_state == true then
                local train = type(player.train) == "table" and player.train or {}
                if train.wagon_count == nil then train.wagon_count = player.consist_count end
                peers[#peers + 1] = {
                    player_id = player.player_id,
                    name = player.name,
                    player_avatar = type(player.player_avatar) == "table" and player.player_avatar or player.train,
                    train = train,
                    consist = type(player.consist) == "table" and player.consist or {},
                }
            end
        end
        if #peers > 0 then
            warn_once("roster-state-fallback", "full peer states are unavailable; drawing trains from multiplayer roster summaries.")
        elseif #(payload.players or {}) > 1 then
            warn_once("peer-state-missing", "the multiplayer roster has other players but no usable peer state yet.")
        end
    end
    if #peers == 0 then
        clear_ghosts({}, now, PEER_LOSS_GRACE_MS)
        return
    end
    local context = cached_world_context
    local world = cached_world
    if (not valid(context) or not valid(world)) and now >= next_world_lookup_ms then
        next_world_lookup_ms = now + 1000
        context = world_ready()
        world = nil
        if valid(context) then
            local world_ok, world_error = pcall(function() world = context:GetWorld() end)
            if not world_ok or not valid(world) then
                warn_once("world-missing", "the local train has no valid UWorld: " .. tostring(world_error))
                world = nil
            end
        end
        if valid(context) and valid(world) then
            cached_world_context, cached_world = context, world
        else
            cached_world_context, cached_world = nil, nil
        end
    end
    if not valid(context) or not valid(world) then
        clear_ghosts({}, now, WORLD_LOSS_GRACE_MS)
        warn_once("waiting-world", "waiting for the loaded train world before spawning peer ghosts.")
        return
    end
    local seen = {}
    for index, peer in ipairs(peers) do
        if type(peer) == "table" then
            local key = tostring(peer.player_id or peer.name or index)
            seen[key] = true
            local ghost = ghosts[key]
            if type(ghost) ~= "table" then
                ghost = { cars = {}, label = nil }
                ghosts[key] = ghost
            end
            ghost.last_seen_ms = now
            ghost.missing_since_ms = nil
            local ok, err = pcall(update_peer, world, context, key, peer, ghost, now)
            if not ok then
                warn_once("peer-update-" .. key, "failed updating peer ghost " .. key .. ": " .. tostring(err))
            else
                ghost.last_success_ms = now
            end
        end
    end
    clear_ghosts(seen, now, PEER_LOSS_GRACE_MS)
end

print("[BisGhost] reading " .. remote_pipe() .. " (multi-part static consist copies + stable world labels; UE Shipping disables DrawDebug)")
-- Actor creation and movement must run on the UE game thread.
LoopInGameThreadWithDelay(INTERVAL_MS, tick)
