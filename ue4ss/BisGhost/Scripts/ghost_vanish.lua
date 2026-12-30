-- A train that vanishes together with its driver. The room decides whose, see vanish.py;
-- here the people inside are first put on the platform of the nearest station, in their
-- own game and under the loading screen, and only then is the train taken away. The same
-- way goes a driver whose own real train is to go: out of the cab, to the station, and the
-- game removes the train by its own function, so its signals and sections stay right.
local motion = require("ghost_motion")
local ue = require("ghost_unreal")
local own = require("ghost_own")
local ride = require("ghost_ride")
local landing = require("ghost_landing")
local curtain = require("ghost_curtain")
local vanish = {}

-- Where a platform is: the middle of each station, measured in the map of the game. The
-- height is that of the middle of somebody who stands there.
local STATIONS = {
    {id = "dejvicka", x = 123500, y = -149235, z = 7751},
    {id = "hradcanska", x = 74635, y = -58930, z = 4756},
    {id = "malostranska", x = 8734, y = -20680, z = 2369},
    {id = "staromestska", x = -54494, y = 53353, z = 2359},
    {id = "mustek", x = -122409, y = 109066, z = 3288},
    {id = "muzeum", x = -170475, y = 158057, z = 4629},
    {id = "namesti_miru", x = -237116, y = 227682, z = 6789},
    {id = "jiriho_z_podebrad", x = -212167, y = 324975, z = 9169},
    {id = "flora", x = -209244, y = 431459, z = 12219},
    {id = "zelivskeho", x = -220101, y = 541293, z = 10405},
    {id = "strasnicka", x = -293830, y = 661972, z = 9168},
    {id = "skalka", x = -366978, y = 812246, z = 9088},
}
local LEAVE_CAB = "InpActEvt_IA_control_K2Node_EnhancedInputActionEvent_31"   -- the same in both kinds of trains
local HALF_CM = 86                  -- from the middle of a standing player to his feet
local LOW_CM, HIGH_CM = 60, 180     -- the floor may be so much lower or higher; the track is lower still
local BENCH_CM = 110
local FLAT_CM, REACH_CM = 12, 45    -- how even the floor around him has to be
local STEP_CM, RINGS = 120, 5       -- places next to each other
local APART_CM = 80
local LOOKS_A_FRAME = 6
local STATION_MS, STEADY = 15000, 3 -- how long a station may take to be read from the disk
local LONGEST_MS = 90000            -- then he is let go where he is, at the nearest station
local EXIT_MS, EXIT_AGAIN_MS = 8000, 3000
local CALM, CALM_MS, SETTLE_MS = 12, 45, 8000
local ENDED_MS, AWAY_MS = 1000, 3000
vanish.WAIT_MS = 10000            -- as long as VANISH_S in vanish.py, when the SDK itself says nothing
local AGAIN_MS, TIMES = 5000, 3
local trip                  -- the way that is just under way
local done = {}             -- the orders for the own train that were carried out: number -> how often, when next
local released = {}         -- whose train may go, because the player is not in it any more
local words = {}            -- the last texts from the SDK, which may be what has just ended
local keys, minted = {}, 0
local said

function vanish.reset() trip, released, keys, done = nil, {}, {}, {} end

function vanish.waiting() return trip ~= nil end

-- What the player is to read now, once.
function vanish.news()
    local text = said
    said = nil
    return text
end

-- Which train the own one is. The number of an actor can come again in the next run of
-- the game, so the time belongs to it.
function vanish.key(context)
    local loco = own.loco(context)
    if not loco then return nil end
    local name = ue.name(loco)
    if not name or not name:match("^[%w_%-]+$") then return nil end
    local id = tostring(ue.key(loco)) .. name
    if not keys[id] then
        minted = minted + 1
        keys[id] = string.format("%d-%d-%s", os.time(), minted, name)
    end
    return keys[id]
end

function vanish.export(context)
    local key = vanish.key(context)
    return key and ',"train_key":"' .. key .. '"' or ""
end

-- It could not be done safely, so the train stays and the others see it again.
local function keep_train(context)
    local loco = own.loco(context)
    if loco then keys[tostring(ue.key(loco)) .. (ue.name(loco) or "")] = nil end
end

local function nearest(point)
    local list = {}
    for _, station in ipairs(STATIONS) do
        list[#list + 1] = {station = station, distance = (station.x - point.x) ^ 2 + (station.y - point.y) ^ 2}
    end
    table.sort(list, function(a, b) return a.distance < b.distance end)
    return list
end

local function put(context, pawn, point)
    ue.call(ue.get(pawn, "CharacterMovement"), "StopMovementImmediately")
    local turn = ue.result(context, "GetControlRotation")
    local ok, moved = ue.call(pawn, "K2_TeleportTo", ue.xyz(point), {Pitch = 0, Yaw = turn and turn.Yaw or 0, Roll = 0})
    return ok and moved ~= false
end

-- How high the floor of the platform is there, or nothing: a track, a wall, a bench.
local function floor_at(context, x, y, expected)
    local from, low, high = expected + HIGH_CM + 20, 20, HIGH_CM + LOW_CM + 20
    if not landing.floor(context, {x = x, y = y, z = from}, high) or landing.floor(context, {x = x, y = y, z = from}, low) then return nil end
    while high - low > 1 do
        local middle = (low + high) / 2
        if landing.floor(context, {x = x, y = y, z = from}, middle) then high = middle else low = middle end
    end
    return from - high
end

local function flat(context, x, y, floor)
    for _, a in ipairs({{REACH_CM, 0}, {-REACH_CM, 0}, {0, REACH_CM}, {0, -REACH_CM}}) do
        local above = {x = x + a[1], y = y + a[2], z = floor + HALF_CM}
        if landing.floor(context, above, HALF_CM - FLAT_CM) or not landing.floor(context, above, HALF_CM + FLAT_CM) then return false end
    end
    -- Not on top of a bench: the platform would be just below beside it, a track is lower.
    for _, a in ipairs({{STEP_CM, 0}, {-STEP_CM, 0}, {0, STEP_CM}, {0, -STEP_CM}}) do
        local above = {x = x + a[1], y = y + a[2], z = floor + HALF_CM}
        if landing.floor(context, above, HALF_CM + BENCH_CM) and not landing.floor(context, above, HALF_CM + FLAT_CM) then return false end
    end
    return true
end

local offsets = {}
for i = -RINGS, RINGS do for j = -RINGS, RINGS do offsets[#offsets + 1] = {i * STEP_CM, j * STEP_CM, i * i + j * j, #offsets} end end
table.sort(offsets, function(a, b) return a[3] < b[3] or a[3] == b[3] and a[4] < b[4] end)

local function taken(ghosts, point)
    for _, ghost in pairs(ghosts) do
        local there = ghost.world_place and ghost.world_place.point
        if there and motion.distance_squared(there, point) < APART_CM ^ 2 then return true end
    end
    return false
end

-- Several passengers of one train go at the same time and do not see each other's choice:
-- everybody skips as many places as there are players before him in the alphabet.
local function rank(ghosts, player_id)
    local before = 0
    for id in pairs(ghosts) do if id < (player_id or "") then before = before + 1 end end
    return before % 12
end

local function begin(kind, now, order, id, name)
    trip = {kind = kind, began = now, order = order, id = id, name = name, steady = 0, calm = 0, tried = 0}
end

local function walker(context)
    local pawn = ue.get(context, "Pawn")
    return ue.valid(pawn) and not ue.valid(ue.get(pawn, "Loco")) and pawn or nil
end

-- The game's own way out of the cab, the one of its key, and when it does not answer, the
-- same steps one by one: the body off the train, the player into it, the controls and the HUD.
local function step_out(context, now)
    local pawn = ue.get(context, "Pawn")
    if not trip.asked then
        trip.asked = now
        if ue.get(pawn, LEAVE_CAB) ~= nil then ue.call(pawn, LEAVE_CAB, {}, 0, 0, nil) end
        return
    end
    if trip.forced or now - trip.asked < EXIT_AGAIN_MS then return end
    trip.forced = true
    local body = ue.get(pawn, "AttachPawn")
    if not ue.valid(body) then return end
    ue.call(ue.get(pawn, "Radial_Wheel_AC"), "Hide Radial Wheel")
    ue.call(pawn, "reset_camera")
    ue.call(pawn, "move_camera", true)
    ue.call(body, "K2_DetachFromActor", 1, 1, 1)
    if not ue.call(context, "Possess", body) then return end
    ue.call(body, "EnableInput", context)
    pcall(function()
        pawn.AttachPawn = nil
        pawn["isPossess?"], pawn["isReady?"], pawn["isDetach?"] = false, false, false
    end)
    local hud = ue.get(pawn, "HUDtrain")
    if ue.valid(hud) then ue.call(hud, "RemoveFromParent") pcall(function() pawn.HUDtrain = nil end) end
    ue.call(ue.get(pawn, "AC_Interact_Basic_CAB"), "stop_interactive")
    ue.call(ue.get(pawn, "CAB_interact_system"), "stop_tracing")
end

local function filled(text, station)
    local name = station and type(words.stations) == "table" and words.stations[station.id] or ""
    return type(text) == "string" and (text:gsub("{station}", function() return name end)) or nil
end

local function finish(text, station)
    said = filled(text, station)
    trip = nil
    curtain.close()
end

-- Whoever is in the own train, sitting or standing.
local function in_own(context, now)
    local pawn = ue.get(context, "Pawn")
    if not ue.valid(pawn) then return nil end
    if ue.valid(ue.get(pawn, "Loco")) then return true end
    return ride.inside(own.cars(now), pawn)
end

local function delete_own(context)
    local loco = own.loco(context)
    if loco then ue.call(loco, "deleteTrain") end
end

-- Finds him a place; true once he stands on it.
local function settle(context, pawn, ghosts, player_id, now)
    if not trip.list then
        local from = motion.point(ue.result(pawn, "K2_GetActorLocation"))
        if not from then return false end
        trip.list = nearest(from)
    end
    if not trip.station then
        trip.tried = trip.tried + 1
        local next_one = trip.list[trip.tried]
        if not next_one then trip.tried = 0 return false end
        trip.station, trip.since, trip.steady, trip.index, trip.skip, trip.spare = next_one.station, now, 0, 1, rank(ghosts, player_id), nil
        put(context, pawn, trip.station)
        trip.held = trip.station
        return false
    end
    local at = trip.station
    -- The station is only now being read from the disk.
    if trip.steady < STEADY then
        trip.steady = floor_at(context, at.x, at.y, at.z - HALF_CM) and trip.steady + 1 or 0
        if trip.steady < STEADY and now - trip.since < STATION_MS / 3 then return false end
        trip.steady = STEADY
    end
    for _ = 1, LOOKS_A_FRAME do
        local offset = offsets[trip.index]
        if not offset then
            if trip.spare and put(context, pawn, trip.spare) then trip.stands = trip.spare return true end
            trip.spare, trip.index = nil, 1
            if now - trip.since >= STATION_MS then trip.station = nil end
            return false
        end
        trip.index = trip.index + 1
        local x, y = at.x + offset[1], at.y + offset[2]
        local floor = floor_at(context, x, y, at.z - HALF_CM)
        local point = floor and {x = x, y = y, z = floor + HALF_CM + 2}
        if point and flat(context, x, y, floor) and not taken(ghosts, point) then
            if trip.skip > 0 then
                trip.skip, trip.spare = trip.skip - 1, trip.spare or point
            elseif put(context, pawn, point) then
                trip.stands = point
                return true
            end
        end
    end
    return false
end

local function go_on(world, context, ghosts, player_id, now)
    curtain.keep()
    local dt = trip.last and now - trip.last or 0
    trip.last = now
    if not trip.dark then
        trip.dark = now
        -- Whoever drives is not frozen: his body hangs on the train until he is out.
        curtain.open(world, context, now, nil, trip.kind == "own")
        return
    end
    if not curtain.covered(now) then return end
    local pawn = walker(context)
    if not pawn then
        if trip.kind ~= "own" or now - (trip.asked or now) > EXIT_MS then
            print("[BisGhost] the driver could not leave the cab, the train stays")
            if trip.kind == "own" then keep_train(context) end
            if trip.id then released[trip.id] = true end
            trip = nil
            curtain.close()
            return
        end
        step_out(context, now)
        return
    end
    -- The last steps of the game come up to a second after the change of the body.
    trip.out = trip.out or now
    if trip.asked and now - trip.out < 1000 then return end
    if not trip.stands then
        landing.freeze(pawn)
        local late = now - trip.dark > LONGEST_MS and trip.list
        if late then
            trip.station = trip.list[1].station
            trip.stands = trip.station
            put(context, pawn, trip.stands)
        end
        if late or settle(context, pawn, ghosts, player_id, now) then
            trip.stood, trip.steady = now, 0
            if trip.id then released[trip.id] = true end
            if trip.kind == "own" then delete_own(context) trip.deleted = now end
        end
        return
    end
    landing.freeze(pawn)
    trip.calm = dt < CALM_MS and landing.floor(context, trip.stands, HALF_CM * 2) and trip.calm + 1 or 0
    if trip.calm < CALM and now - trip.stood < SETTLE_MS then return end
    print(string.format("[BisGhost] moved to %s in %.1f s", trip.station.id, (now - trip.began) / 1000))
    landing.free(pawn)
    finish(trip.order.text, trip.station)
end

-- ``busy`` while something else moves the player: a mushroom, or a map being loaded.
function vanish.tick(world, context, payload, ghosts, now, busy)
    local told = type(payload.vanish) == "table" and payload.vanish or nil
    if told then words = told else words.trains = nil end
    local order = told and type(told.own) == "table" and told.own or nil
    local before = order and type(order.no) == "number" and (done[order.no] or {times = 0, at = 0})
    if before and before.times < TIMES and now >= before.at and not busy and (not trip or trip.kind ~= "own") then
        local key = vanish.key(context)
        if key and order.key == key then
            local inside = in_own(context, now)
            if inside ~= nil then done[order.no] = {times = before.times + 1, at = now + AGAIN_MS} end
            if inside then
                begin("own", now, order, trip and trip.id)
            elseif inside == false then
                delete_own(context)
                if before.times == 0 then said = filled(order.short) end
            end
        elseif key then
            done[order.no] = {times = TIMES, at = 0}       -- another train, it stays
        end
    end
    if trip then go_on(world, context, ghosts, payload.player_id, now) end
end

-- Whether the train of ``id`` has to wait for the player, who is inside. ``unseen`` is how
-- long nothing has come from the driver, ``away`` that he is in another map.
function vanish.holds(id, ghost, payload, unseen, away, now, busy)
    if released[id] then return false end
    if trip then return trip.id == id end
    if ride.host() ~= id then return false end
    local order = type(words.trains) == "table" and words.trains[id] or nil
    if not order then
        local ended = payload.generated_ms and type(payload.room) ~= "table"
        if unseen > (ended and ENDED_MS or away and AWAY_MS or vanish.WAIT_MS) then
            order = {text = (words.room or ""):gsub("{name}", function() return ghost.name or "" end)}
        end
    end
    if order and not busy then begin("ride", now, order, id) end
    return true
end

-- The driver is here again.
function vanish.back(id) released[id] = nil end

-- Whether the room has said that this train is gone.
function vanish.told(id)
    return type(words.trains) == "table" and words.trains[id] ~= nil
end

function vanish.release()
    if trip then
        local pawn = walker(ue.find_first("playerController_C"))
        if pawn then landing.free(pawn) end
        curtain.close()
    end
    vanish.reset()
end

return vanish
