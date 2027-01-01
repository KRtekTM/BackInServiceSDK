-- Back in Service telemetry exporter for UE4SS.
-- Reads Blueprint properties by name and streams JSON to the Python bridge over a named pipe.
-- Dump offsets from June 2025 must not be used here.

local SCHEMA = "bis.telemetry.v1"
local INTERVAL_MS = 20
-- What BisGhost adds: the state of the world and the menu with the rooms.
local SHARED = {"BIS_SDK_MULTIPLAYER_WORLD", "BIS_SDK_MULTIPLAYER_MENU"}
local telemetry_endpoint
local cached_actors, cached_trains, cached_timetable, slow_ticks = {}, {}, {}, 0
local last_owned_train

local TRAIN_CLASSES = {
    "BP_Train_Master_TM_NewOVRDRW_V2_C",
    "BP_Train_8172_C",
    "BP_Train_8171_C",
    "BP_train_master_BASE_C",
}

local TRAIN_PROPS = {
    { "Speed", "speed" },
    { "Speedometer", "speedometer" },
    { "current_speed", "current_speed" },
    { "speedLIMIT", "speed_limit" },
    { "Max Speed", "max_speed" },
    { "isReverse?", "reverse" },
    { "is Brake?", "braking" },
    { "parking brake on?", "parking_brake" },
    { "is Door Open?", "door_open" },
    { "IsLeftDoorOpen?", "left_door_open" },
    { "IsRightDoorOpen?", "right_door_open" },
    { "StaniceID", "station_id" },
    { "LastStanice", "last_station" },
    { "konecna1", "terminal_1" },
    { "konecna2", "terminal_2" },
    { "Konecna1", "terminal_1" },
    { "Konecna2", "terminal_2" },
    { "smer1", "direction_smer1" },
    { "pocet_vagonu", "wagon_count" },
    { "Service Ride", "service_ride" },
    { "trakcni_napeti", "traction_voltage" },
    { "hlavni_potrubi", "main_pipe" },
    { "brake_pressure", "brake_pressure" },
    { "pneumaticka_brzda", "pneumatic_brake" },
    { "CamshaftStepping_step", "camshaft_step" },
    { "thrust_state", "thrust_state" },
    { "ARSspeedOK", "ars_speed_ok" },
    { "ARSwarning", "ars_warning" },
    { "isPossess?", "possessed" },
    { "CabinON?", "cabin_on" },
    { "evidencni_cislo", "evc" },
    { "Vevc Given", "vehicle_number" },
    { "Destinace", "destination" },
    { "AbsoluteSpeed", "absolute_speed" },
    { "vykon", "power" },
    { "camshaft_hodnota_stupne", "camshaft_value" },
    { "zpatecka", "reverse_lever" },
    { "napeti_kabiny", "cabin_voltage" },
    { "parkovaci_brzda", "parking_brake_value" },
    { "isHeadLight_ON?", "headlights_on" },
    { "ARSneutral", "ars_neutral" },
    { "ARSfail", "ars_fail" },
    { "Konecna?", "is_terminal" },
    { "desired_speed", "desired_speed" },
    { "Positive Speed", "positive_speed" },
    { "current_spline_length_front", "spline_length_front" },
    { "current_spline_length_back", "spline_length_back" },
    { "Front Whell Distance", "wheel_distance_front" },
    { "Back Whell Distance", "wheel_distance_back" },
    { "Route Code", "route_code" },
    { "Station Type", "station_type" },
}

local function env(name)
    local value = os.getenv(name)
    if value == nil or value == "" then
        return nil
    end
    return value
end

local function telemetry_pipe()
    local override = env("BIS_TELEMETRY_PIPE")
    if override then
        return override
    end
    return "\\\\.\\pipe\\BackInServiceSDK.telemetry"
end

local function json_escape(text)
    text = tostring(text)
    text = text:gsub("\\", "\\\\")
    text = text:gsub("\"", "\\\"")
    text = text:gsub("\n", "\\n")
    text = text:gsub("\r", "\\r")
    text = text:gsub("\t", "\\t")
    return text
end

local function is_array(value)
    if type(value) ~= "table" then
        return false
    end
    local count = 0
    for key, _ in pairs(value) do
        if type(key) ~= "number" then
            return false
        end
        count = count + 1
    end
    return count == #value
end

local function encode(value)
    local kind = type(value)
    if value == nil then
        return "null"
    end
    if kind == "boolean" then
        return value and "true" or "false"
    end
    if kind == "number" then
        if value ~= value or value == math.huge or value == -math.huge then
            return "null"
        end
        return tostring(value)
    end
    if kind == "string" then
        return "\"" .. json_escape(value) .. "\""
    end
    if kind == "table" then
        if is_array(value) then
            local parts = {}
            for i = 1, #value do
                parts[#parts + 1] = encode(value[i])
            end
            return "[" .. table.concat(parts, ",") .. "]"
        end
        local parts = {}
        for key, item in pairs(value) do
            parts[#parts + 1] = "\"" .. json_escape(key) .. "\":" .. encode(item)
        end
        return "{" .. table.concat(parts, ",") .. "}"
    end
    return "\"" .. json_escape(tostring(value)) .. "\""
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

local function try_call(fn)
    local ok, result = pcall(fn)
    if ok then
        return result
    end
    return nil
end

local function as_text(value)
    if value == nil then
        return nil
    end
    local kind = type(value)
    if kind == "string" then
        if value == "" or value == "None" then
            return nil
        end
        return value
    end
    if kind == "number" or kind == "boolean" then
        return tostring(value)
    end
    local converted = try_call(function()
        if value.GetPlainNameString then
            return value:GetPlainNameString()
        end
        return nil
    end)
    if converted and converted ~= "" and converted ~= "None" and not tostring(converted):find("Userdata:") then
        return converted
    end
    converted = try_call(function()
        if value.ToString then
            return value:ToString()
        end
        return nil
    end)
    if converted and converted ~= "" and converted ~= "None" and not tostring(converted):find("Userdata:") then
        return converted
    end
    converted = try_call(function()
        return tostring(value)
    end)
    if converted and converted ~= "" and converted ~= "userdata" and not converted:find("Userdata:") then
        return converted
    end
    return nil
end

local function as_number(value)
    if value == nil then
        return nil
    end
    if type(value) == "number" then
        return value
    end
    if type(value) == "boolean" then
        return value and 1 or 0
    end
    local text = as_text(value)
    if text == nil then
        return nil
    end
    return tonumber(text)
end

local function as_bool(value)
    if value == nil then
        return nil
    end
    if type(value) == "boolean" then
        return value
    end
    if type(value) == "number" then
        return value ~= 0
    end
    local text = as_text(value)
    if text == nil then
        return nil
    end
    text = string.lower(text)
    if text == "true" or text == "1" then
        return true
    end
    if text == "false" or text == "0" then
        return false
    end
    return nil
end

local function timespan_text(value)
    if value == nil then
        return nil
    end
    local hours = try_call(function() return value.Hours or value.hours end)
    local minutes = try_call(function() return value.Minutes or value.minutes end)
    local seconds = try_call(function() return value.Seconds or value.seconds end)
    if hours ~= nil and minutes ~= nil and seconds ~= nil then
        return string.format("%02d:%02d:%02d", hours, minutes, seconds)
    end
    local ticks = as_number(try_call(function() return value.Ticks or value end))
    if ticks ~= nil and ticks > 100000 then
        local total_seconds = math.floor(ticks / 10000000)
        local h = math.floor(total_seconds / 3600) % 24
        local m = math.floor(total_seconds / 60) % 60
        local s = total_seconds % 60
        return string.format("%02d:%02d:%02d", h, m, s)
    end
    return as_text(value)
end

local function read_prop(obj, name)
    return try_call(function()
        return obj[name]
    end)
end

local function class_name(obj)
    return try_call(function()
        local cls = obj:GetClass()
        if cls and cls.GetFName then
            return cls:GetFName():ToString()
        end
        if obj.GetFullName then
            return obj:GetFullName()
        end
        return nil
    end)
end

local function find_all(class)
    local found = try_call(function()
        return FindAllOf(class)
    end)
    if type(found) ~= "table" then
        return {}
    end
    return found
end

local function find_first(class)
    local obj = try_call(function()
        return FindFirstOf(class)
    end)
    if valid(obj) then
        return obj
    end
    local all = find_all(class)
    for _, candidate in ipairs(all) do
        if valid(candidate) then
            return candidate
        end
    end
    return nil
end

local vec3_from, plausible_world, actor_world

local function possessed_pawn(controller)
    if not valid(controller) then return nil end
    local pawn = read_prop(controller, "AcknowledgedPawn")
    if not valid(pawn) then pawn = read_prop(controller, "Pawn") end
    return valid(pawn) and pawn or nil
end

local function train_spline_world(train)
    local spline = read_prop(train, "current_splineBP_actor_front")
    local distance = as_number(read_prop(train, "Front Whell Distance"))
    if not valid(spline) or distance == nil then
        return nil
    end
    local loc = try_call(function()
        local component = spline.Spline
        if component ~= nil and component.GetLocationAtDistanceAlongSpline then
            return component:GetLocationAtDistanceAlongSpline(distance, 1)
        end
        return nil
    end)
    local point = vec3_from(loc)
    if plausible_world(point) then
        return point
    end
    return nil
end

local function dist2(a, b)
    if a == nil or b == nil or a.x == nil or b.x == nil or a.y == nil or b.y == nil then
        return nil
    end
    local dx = a.x - b.x
    local dy = a.y - b.y
    return dx * dx + dy * dy
end

local function pick_train(pawn)
    local nearest = nil
    local nearest_d = nil
    local fallback = nil
    if valid(pawn) then
        local class = class_name(pawn)
        for _, candidate in ipairs(TRAIN_CLASSES) do
            if class == candidate then last_owned_train = pawn; return pawn end
        end
    end
    if valid(last_owned_train) then return last_owned_train end
    local player = valid(pawn) and actor_world(pawn)
    for _, actor in ipairs(cached_actors) do
        if valid(actor) then
            fallback = fallback or actor
            if as_bool(read_prop(actor, "isPossess?")) then last_owned_train = actor; return actor end
            local d = dist2(train_spline_world(actor) or actor_world(actor), player)
            if d and (not nearest_d or d < nearest_d) then
                nearest, nearest_d = actor, d
            end
        end
    end
    if nearest ~= nil and nearest_d ~= nil and nearest_d <= (250000.0 * 250000.0) then
        return nearest
    end
    return fallback
end

local function map_to_dict(map, value_as_time)
    local out = {}
    if map == nil then
        return out
    end
    try_call(function()
        if map.ForEach then
            map:ForEach(function(key, value)
                local name = as_text(key)
                if name then
                    if value_as_time then
                        out[name] = timespan_text(value) or as_text(value)
                    else
                        out[name] = as_text(value) or tostring(as_number(value) or "")
                    end
                end
            end)
            return
        end
        for key, value in pairs(map) do
            local name = as_text(key)
            if name then
                if value_as_time then
                    out[name] = timespan_text(value) or as_text(value)
                else
                    out[name] = as_text(value) or tostring(as_number(value) or "")
                end
            end
        end
    end)
    return out
end

local function actor_name(obj)
    return try_call(function()
        if obj.GetFName then
            return obj:GetFName():ToString()
        end
        if obj.GetFullName then
            return obj:GetFullName()
        end
        return nil
    end)
end

vec3_from = function(value)
    if value == nil then
        return nil
    end
    local x = as_number(try_call(function() return value.X or value.x end))
    local y = as_number(try_call(function() return value.Y or value.y end))
    local z = as_number(try_call(function() return value.Z or value.z end))
    if x == nil or y == nil then
        return nil
    end
    return { x = x, y = y, z = z }
end

plausible_world = function(point)
    return point ~= nil and (math.abs(point.x) > 1000 or math.abs(point.y) > 1000)
end

actor_world = function(actor)
    local loc = try_call(function()
        if actor.K2_GetActorLocation then
            return actor:K2_GetActorLocation()
        end
        return nil
    end)
    local point = vec3_from(loc)
    if plausible_world(point) then
        return point
    end
    loc = try_call(function()
        if actor.GetActorLocation then
            return actor:GetActorLocation()
        end
        return nil
    end)
    point = vec3_from(loc)
    if plausible_world(point) then
        return point
    end
    return nil
end

local function rotation_from(rot)
    local x = rot and as_number(try_call(function() return rot.Pitch or rot.pitch or rot.X end)) or nil
    local y = rot and as_number(try_call(function() return rot.Yaw or rot.yaw or rot.Y end)) or nil
    local z = rot and as_number(try_call(function() return rot.Roll or rot.roll or rot.Z end)) or nil
    if x == nil and y == nil and z == nil then
        return nil
    end
    return { x = x or 0, y = y or 0, z = z or 0 }
end

local function actor_rotation(actor)
    return rotation_from(try_call(function() return actor:K2_GetActorRotation() end))
end

-- The torch is an item held by the walking character. The game switches it by
-- taking it out and putting it away, and its light flickers while it starts, so
-- the light is told as it is right now: percent, pitch, and yaw from the view.
local TORCH_CLASS, TORCH_INTENSITY = "FLASHLIGHT_IITEM_BP_C", 200
local function read_torch(pawn, facing)
    local holder = read_prop(pawn, "Equip")
    local item = valid(holder) and read_prop(holder, "ChildActor")
    if not valid(item) or class_name(item) ~= TORCH_CLASS then return nil end
    local lamp = read_prop(item, "SpotLight")
    if not valid(lamp) then return nil end
    local light = as_number(read_prop(lamp, "Intensity")) or 0
    local aim = rotation_from(try_call(function() return lamp:K2_GetComponentRotation() end))
    if not aim or not facing or not (light > 0 or as_bool(read_prop(pawn, "equipped"))) then return nil end
    local function tenths(value) return math.floor(value * 10 + 0.5) / 10 end
    return {
        light = tenths(math.max(0, math.min(100, light * 100 / TORCH_INTENSITY))),
        pitch = tenths((aim.x + 180) % 360 - 180),
        yaw = tenths((aim.y - facing.y + 180) % 360 - 180),
    }
end

-- The place of a crouched player is told as if he stood there: the middle of
-- the character is 84 cm above the feet then.
local function standing(pawn, point)
    local half = as_number(read_prop(read_prop(pawn, "CapsuleComponent"), "CapsuleHalfHeight"))
    if not point or not half then return point end
    return { x = point.x, y = point.y, z = point.z - half + 84 }
end

local function read_player_avatar(pawn)
    if not valid(pawn) then
        return nil
    end
    local pawn_class = class_name(pawn)
    local is_train = false
    local is_character = pawn_class == "BP_FirstPersonCharacter_C"
    for _, train_class in ipairs(TRAIN_CLASSES) do
        if pawn_class == train_class then
            is_train = true
            break
        end
    end
    local mode = is_train and "cab" or (is_character and "onfoot" or "unknown")
    local rotation = actor_rotation(pawn)
    local crouching = is_character and as_bool(read_prop(pawn, "bIsCrouched")) or nil
    local train = nil
    if is_train then
        train = read_prop(pawn, "Move_Train_rotator")
        rotation = rotation or (train and {
            x = as_number(try_call(function() return train.Pitch or train.pitch or train.X end)),
            y = as_number(try_call(function() return train.Yaw or train.yaw or train.Y end)),
            z = as_number(try_call(function() return train.Roll or train.roll or train.Z end)),
        } or nil)
    end
    return {
        name = actor_name(pawn),
        class_name = pawn_class,
        mode = mode,
        is_in_train = is_train and true or as_bool(read_prop(pawn, "isInTrain")),
        is_sitting = is_train and nil or as_bool(read_prop(pawn, "IsSitting")),
        is_crouching = crouching,
        position = crouching and standing(pawn, actor_world(pawn)) or actor_world(pawn),
        rotation = rotation,
        torch = is_character and read_torch(pawn, rotation) or nil,
    }
end

-- The speed blinking on the ARS panel for the next section, in km/h. The game
-- keeps last_blink_speed after the blinking ends, so the timeline decides.
local function next_speed_limit(train)
    local blinking = read_prop(train, "ARS_blinking")
    if valid(blinking) and try_call(function() return blinking:IsPlaying() end) == true then
        return as_number(read_prop(train, "last_blink_speed"))
    end
    return nil
end

local function read_train(train)
    local data = { class_name = class_name(train), name = actor_name(train) }
    for _, pair in ipairs(TRAIN_PROPS) do
        local raw = read_prop(train, pair[1])
        local field = pair[2]
        if field == "destination" or field == "evc" or field == "vehicle_number" or field == "station_id"
            or field == "last_station" or field == "terminal_1" or field == "terminal_2"
            or field == "route_code" then
            data[field] = as_text(raw)
        elseif field == "wagon_count" or field == "camshaft_step" or field == "thrust_state"
            or field == "station_type" then
            local number = as_number(raw)
            if number ~= nil then
                data[field] = math.floor(number)
            end
        elseif field == "reverse" or field == "braking" or field == "parking_brake"
            or field == "door_open" or field == "left_door_open" or field == "right_door_open"
            or field == "direction_smer1" or field == "service_ride" or field == "ars_speed_ok"
            or field == "ars_warning" or field == "possessed" or field == "cabin_on"
            or field == "reverse_lever" or field == "headlights_on" or field == "ars_neutral"
            or field == "ars_fail" or field == "is_terminal" then
            data[field] = as_bool(raw)
        else
            local number = as_number(raw)
            if field == "speed" or field == "current_speed" or field == "speedometer"
                or field == "absolute_speed" or field == "desired_speed" or field == "positive_speed"
                or field == "max_speed" then
                data[field] = number ~= nil and (number * 0.036) or nil
                if field == "speed" then
                    data.speed_cm_s = number
                end
            else
                data[field] = number
            end
        end
    end
    if data.left_door_open ~= nil or data.right_door_open ~= nil then
        data.door_open = data.left_door_open or data.right_door_open
    end
    local location = vec3_from(read_prop(train, "train_location"))
    if location ~= nil then
        data.position = location
    end
    data.world_position = train_spline_world(train) or actor_world(train) or location
    data.consist_id = data.evc or data.name
    data.next_speed_limit = next_speed_limit(train)
    local spline = read_prop(train, "current_splineBP_actor_front")
    if valid(spline) then
        data.spline_name = actor_name(spline)
        data.spline_class = class_name(spline)
    end
    local rotation = read_prop(train, "Move_Train_rotator")
    if rotation ~= nil then
        data.rotation = {
            x = as_number(try_call(function() return rotation.Pitch or rotation.pitch or rotation.X end)),
            y = as_number(try_call(function() return rotation.Yaw or rotation.yaw or rotation.Y end)),
            z = as_number(try_call(function() return rotation.Roll or rotation.roll or rotation.Z end)),
        }
    end
    local body = read_prop(train, "train")
    if valid(body) then
        data.render_position = vec3_from(try_call(function() return body:K2_GetComponentLocation() end))
        data.render_rotation = rotation_from(try_call(function() return body:K2_GetComponentRotation() end))
    else
        data.render_position = actor_world(train)
        data.render_rotation = actor_rotation(train)
    end
    return data
end

local function read_all_trains(possessed)
    local trains = {}
    local possessed_name = valid(possessed) and actor_name(possessed) or nil
    local seen = {}
    for _, actor in ipairs(cached_actors) do
        local name = valid(actor) and actor_name(actor)
        if name and not seen[name] then
            seen[name] = true
            local speed = as_number(read_prop(actor, "Speed"))
            trains[#trains + 1] = {
                class_name = class_name(actor), name = name, possessed = name == possessed_name,
                destination = as_text(read_prop(actor, "Destinace")),
                speed = speed and (speed * 0.036) or nil,
                world_position = actor_world(actor),
            }
        end
    end
    return trains
end

local function read_timetable(actor)
    if not valid(actor) then
        return {}
    end
    return {
        station_name = as_text(read_prop(actor, "stanice_name")),
        starting_station = as_text(read_prop(actor, "starting_station")),
        terminal_current = as_text(read_prop(actor, "konecna_current")),
        direction_smer1 = as_bool(read_prop(actor, "smer1")),
        arrival_time = timespan_text(read_prop(actor, "prijezd_time")),
        departure_time = timespan_text(read_prop(actor, "odjezd_time")),
        delay_score = as_number(read_prop(actor, "Body")),
        arrivals = map_to_dict(read_prop(actor, "prijezdyKEYS"), true),
        departures = map_to_dict(read_prop(actor, "odjezdyKEYS"), true),
        delays = map_to_dict(read_prop(actor, "zpozdeni"), false),
    }
end

local function read_clock(actor)
    if not valid(actor) then
        return {}
    end
    return {
        current_time = timespan_text(read_prop(actor, "Current Time")),
        metro_open = as_bool(read_prop(actor, "isMetroOpen?")),
    }
end

local function write_snapshot(payload)
    local file = io.open(telemetry_endpoint, "wb")
    if file == nil then
        return false
    end
    local text = encode(payload)
    if ModRef then
        for _, key in ipairs(SHARED) do
            local added = try_call(function() return ModRef:GetSharedVariable(key) end)
            if type(added) == "string" and added ~= "" then text = text:sub(1, -2) .. "," .. added .. "}" end
        end
    end
    file:write(text)
    file:close()
    return true
end

local function snapshot()
    local notes = {}
    if slow_ticks == 0 then
        cached_actors = {}
        for _, class in ipairs(TRAIN_CLASSES) do
            for _, actor in ipairs(find_all(class)) do cached_actors[#cached_actors + 1] = actor end
        end
    end
    local controller = find_first("playerController_C")
    local pawn = possessed_pawn(controller)
    local train = pick_train(pawn)
    local timetable = find_first("timetable_C")
    local clock = find_first("GLOBAL_TIME_C")
    local player_name = valid(controller) and as_text(read_prop(controller, "player_name")) or nil
    local player_stats = valid(controller) and {
        level = as_number(read_prop(controller, "Level")),
        experience = as_number(read_prop(controller, "experience")),
        money = as_number(read_prop(controller, "money")),
    } or nil
    local player_avatar = read_player_avatar(pawn)
    local connected = valid(train) or valid(timetable) or valid(clock)
    if slow_ticks == 0 then
        cached_trains = read_all_trains(train)
        cached_timetable = read_timetable(timetable)
    end
    slow_ticks = (slow_ticks + 1) % 8
    if not valid(train) then
        notes[#notes + 1] = "No possessed or matching train actor found."
    end
    if not valid(timetable) then
        notes[#notes + 1] = "timetable_C actor not found."
    end
    if not valid(clock) then
        notes[#notes + 1] = "GLOBAL_TIME_C actor not found."
    end
    notes[#notes + 1] = "speed/current_speed/speedometer are km/h converted from cm/s by * 0.036."
    return {
        schema = SCHEMA,
        source = "ue4ss",
        timestamp_ms = math.floor(os.time() * 1000),
        connected = connected,
        train = valid(train) and read_train(train) or {},
        multiplayer_train_owned = valid(last_owned_train),
        train_actor_address = valid(train) and try_call(function() return train:GetAddress() end) or 0,
        -- Reading the Vagons TArray from Lua crashes UE4SS; Python fills consist from live memory.
        consist = {},
        trains = connected and cached_trains or {},
        timetable = valid(timetable) and cached_timetable or {},
        clock = read_clock(clock),
        player_name = player_name,
        player_stats = player_stats,
        player_avatar = player_avatar,
        notes = notes,
    }
end

local function tick()
    local ok, payload = pcall(snapshot)
    if not ok then
        payload = {
            schema = SCHEMA,
            source = "ue4ss",
            timestamp_ms = math.floor(os.time() * 1000),
            connected = false,
            train = {},
            timetable = {},
            clock = {},
            notes = { "Exporter error: " .. tostring(payload) },
        }
    end
    write_snapshot(payload)
end

telemetry_endpoint = telemetry_pipe()
if RegisterLoadMapPreHook then RegisterLoadMapPreHook(function()
    cached_actors, cached_trains, cached_timetable, slow_ticks = {}, {}, {}, 0
    last_owned_train = nil
end) end
-- LoopAsync + ExecuteInGameThread is unsafe around focus changes and GC.
LoopInGameThreadWithDelay(INTERVAL_MS, tick)
-- Last on purpose: the launcher takes this line as proof that the mod started.
print("[BisTelemetry] streaming " .. telemetry_endpoint)
