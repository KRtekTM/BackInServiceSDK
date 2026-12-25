-- Back in Service ghost multiplayer prototype.
-- Reads remote player state from the Python bridge named pipe and draws markers in the world.
-- This does not spawn a second drivable consist and does not replicate the original game.

local INTERVAL_MS = 50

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

-- DrawDebug during map load crashes UE4SS; wait until a local train actor exists.
local function world_ready()
    local train = FindFirstOf("BP_Train_Master_TM_NewOVRDRW_V2_C")
    if valid(train) then
        return train
    end
    train = FindFirstOf("BP_Train_8171_C")
    if valid(train) then
        return train
    end
    return nil
end

local function plausible_world(x, y)
    return x ~= nil and y ~= nil and (math.abs(x) > 1000 or math.abs(y) > 1000)
end

local function draw_peer(peer, context, lib)
    local train = peer.train or {}
    local world = train.world_position or train.position or {}
    local x = tonumber(world.x)
    local y = tonumber(world.y)
    local z = tonumber(world.z) or 0
    if not plausible_world(x, y) then
        return
    end
    local location = { X = x, Y = y, Z = z + 250 }
    local color = { R = 1.0, G = 0.65, B = 0.05, A = 1.0 }
    pcall(function()
        lib:DrawDebugSphere(context, location, 350.0, 12, color, false, 0.12, 0, 8.0)
    end)
    pcall(function()
        lib:DrawDebugString(context, location, tostring(peer.name or peer.player_id or "hrac"), nil, color, 0.12)
    end)
end

local function tick()
    local payload = read_remote()
    if type(payload) ~= "table" then
        return
    end
    local peers = payload.peers or {}
    if #peers == 0 then
        return
    end
    local context = world_ready()
    local lib = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
    if context == nil or lib == nil then
        return
    end
    for _, peer in ipairs(peers) do
        pcall(draw_peer, peer, context, lib)
    end
end

print("[BisGhost] reading " .. remote_pipe())
-- LoopAsync + ExecuteInGameThread is unsafe around focus changes and GC.
LoopInGameThreadWithDelay(INTERVAL_MS, tick)
