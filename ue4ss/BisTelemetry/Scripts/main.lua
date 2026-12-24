-- Back in Service telemetry exporter for UE4SS.
-- Reads Blueprint properties by name and writes JSON for the Python bridge.
-- Dump offsets from June 2025 must not be used here.

local SCHEMA = "bis.telemetry.v1"
local INTERVAL_MS = 50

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

local function sdk_home()
    local override = env("BIS_TELEMETRY_HOME")
    if override then
        return override
    end
    local local_app = env("LOCALAPPDATA")
    if local_app then
        return local_app .. "\\BackInServiceSDK"
    end
    return ".\\BackInServiceSDK"
end

local function telemetry_path()
    local override = env("BIS_TELEMETRY_FILE")
    if override then
        return override
    end
    return sdk_home() .. "\\telemetry.json"
end

local function ensure_dir(path)
    os.execute('mkdir "' .. path .. '" >nul 2>nul')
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
        if value.ToString then
            return value:ToString()
        end
        return nil
    end)
    if converted and converted ~= "" and converted ~= "None" then
        return converted
    end
    converted = try_call(function()
        return tostring(value)
    end)
    if converted and converted ~= "" and converted ~= "userdata" then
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

local function pick_train()
    local fallback = nil
    for _, class in ipairs(TRAIN_CLASSES) do
        local actors = find_all(class)
        for _, actor in ipairs(actors) do
            if valid(actor) then
                if fallback == nil then
                    fallback = actor
                end
                if as_bool(read_prop(actor, "isPossess?")) then
                    return actor
                end
            end
        end
        if fallback ~= nil then
            return fallback
        end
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

local function read_train(train)
    local data = { class_name = class_name(train) }
    for _, pair in ipairs(TRAIN_PROPS) do
        local raw = read_prop(train, pair[1])
        local field = pair[2]
        if field == "destination" or field == "evc" or field == "station_id"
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
    local location = read_prop(train, "train_location")
    if location ~= nil then
        data.position = {
            x = as_number(try_call(function() return location.X or location.x end)),
            y = as_number(try_call(function() return location.Y or location.y end)),
            z = as_number(try_call(function() return location.Z or location.z end)),
        }
    end
    local rotation = read_prop(train, "Move_Train_rotator")
    if rotation ~= nil then
        data.rotation = {
            x = as_number(try_call(function() return rotation.Pitch or rotation.pitch or rotation.X end)),
            y = as_number(try_call(function() return rotation.Yaw or rotation.yaw or rotation.Y end)),
            z = as_number(try_call(function() return rotation.Roll or rotation.roll or rotation.Z end)),
        }
    end
    return data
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
    local home = sdk_home()
    ensure_dir(home)
    local path = telemetry_path()
    local tmp = path .. ".tmp"
    local file = io.open(tmp, "w")
    if file == nil then
        return false
    end
    file:write(encode(payload))
    file:close()
    os.remove(path)
    os.rename(tmp, path)
    return true
end

local function snapshot()
    local notes = {}
    local train = pick_train()
    local timetable = find_first("timetable_C")
    local clock = find_first("GLOBAL_TIME_C")
    local connected = valid(train) or valid(timetable) or valid(clock)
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
        timetable = read_timetable(timetable),
        clock = read_clock(clock),
        notes = notes,
    }
end

local function tick()
    ExecuteInGameThread(function()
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
    end)
end

print("[BisTelemetry] writing " .. telemetry_path())
LoopAsync(INTERVAL_MS, function()
    tick()
    return false
end)
