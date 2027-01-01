-- Náměstí Svobody for ghost_brno.lua: makes the square, keeps it alive while the player
-- is on it and clears it away again. What stands there is made by brno_build.lua, what
-- lives there by brno_life.lua; the clock of the game leads both.
local place = require("brno_place")
local build = require("brno_build")
local life = require("brno_life")
local easy = require("brno_easy")
local motion = require("ghost_motion")
local ue = require("ghost_unreal")
local landing = require("ghost_landing")
local asset, keep = require("brno_asset"), require("brno_keep")
local brno = require("ghost_brno")
local chore = require("brno_chore")
local arrival, spots = require("brno_arrival"), require("brno_arrival_places")
local square = {arrival = nil, forager = nil}

local DAY_S = 86400
local BUILD_S = 0.08          -- of a frame for the work; nobody sees anything meanwhile
local SETTLED_MS = 500
local SKY_MS = 500
local AWAY_CM = 60000
local CLEAR_MS = 1500
local here, look, leave_at
local first                    -- where a player comes who is alone
local shift, target, day, read_at, ticks_before      -- the clock
local sky, indoors, sky_at     -- the sky of the game and how it was set in Prague
local seen, seen_at            -- what lived there at last, and since when nothing was added

local function forget()
    here, look, leave_at = false, nil, nil
    shift, target, day, read_at, ticks_before = nil, nil, nil, nil, nil
    seen, seen_at = nil, 0
    sky, indoors, sky_at = nil, nil, 0
    life.hurry(false)
    square.arrival, square.forager, first = nil, nil, nil
end

function square.reset()
    life.reset()
    chore.reset()
    build.reset()
    asset.reset()
    keep.reset()
    place.controller = nil
    forget()
end

function square.release()
    life.release()
    if build.frame or build.failed then build.clear() end
    build.failed = nil
    keep.release()
    forget()
end

local function there(at, lift)
    local o = place.origin
    return {point = {x = o.x + at.point.x, y = o.y + at.point.y, z = o.z + at.point.z + (lift or 0)}, rotation = {pitch = 0, yaw = at.yaw, roll = 0}, yaw = at.yaw}
end

-- ``files`` are the assets from brno.py: folder, sounds and lines.
function square.prepare(files)
    if look or type(files.folder) ~= "string" then return end
    square.release()
    look, place.folder = files, files.folder
    local ok, places = pcall(place.data, "mista")
    if not ok then
        print("[BisGhost] Brno: " .. tostring(places))
        look = nil
        return
    end
    first = there(places.prilet, 5)
    square.arrival = first
    local driver = there(places.ridic)
    local r = math.rad(driver.yaw)
    driver.point.x, driver.point.y = driver.point.x - math.cos(r) * 12, driver.point.y - math.sin(r) * 12
    driver.basket = there({point = places.nuse.point, yaw = places.nuse.yaw + 180})
    square.forager = driver
    build.frame_s = BUILD_S
    easy.decide(files.easy, files.weak)
    build.start()
end

-- True when some part of it could not be made; then nobody goes there.
function square.failed() return build.failed ~= nil end
-- Changes as long as the square is being made, on a slow computer for minutes.
function square.progress() return build.steps end

-- Everybody in the room has his own place to come to, see brno_arrival.lua.
function square.choose(payload)
    if not look or build.done ~= true then return end
    local list = {first}
    for index = 2, #spots do list[index] = there({point = spots[index], yaw = spots[index].yaw}, 5) end
    square.arrival = list[arrival.pick(list, payload)]
end

-- He may come only when there is really a floor under the place of the arrival.
function square.ready(context) return look ~= nil and build.done == true and landing.floor(context, square.arrival.point, 300) end

-- Under the ground the game puts the sun and the sky out, and only the gates of the depot
-- light them again; the hour in its sky stays the one from the beginning. The square is
-- always outside and its sky goes with the clock. What was before comes back in Prague,
-- but never the dark: Hóstibař, where the player returns to, stands outside as well.
local OUTSIDE = {["Sun Light Intensity"] = 2, ["Moon Light Intensity"] = 0.05, ["Sky Light Intensity"] = 0.5}
local HOUR, HOUR_STEP = "Time of Day", 0.5      -- 1200 is noon
local function daylight(now, seconds)
    if now < sky_at then return end
    sky_at = now + SKY_MS
    if not ue.valid(sky) then sky = ue.find_first("Ultra_Dynamic_Sky_C") end
    if not sky then return end
    if not indoors then
        indoors = {hidden = ue.get(sky, "bHidden") == true}
        for name in pairs(OUTSIDE) do indoors[name] = ue.get(sky, name) end
        indoors[HOUR] = ue.get(sky, HOUR)
    end
    local hour = seconds / 36
    if math.abs((ue.get(sky, HOUR) or 0) - hour) > HOUR_STEP then pcall(function() sky[HOUR] = hour end) end
    if ue.get(sky, "bHidden") == true then ue.call(sky, "SetActorHiddenInGame", false) end
    for name, value in pairs(OUTSIDE) do
        if ue.get(sky, name) ~= value then pcall(function() sky[name] = value end) end
    end
end

local function dusk(away)
    if indoors and ue.valid(sky) then
        local dark = true
        for name in pairs(OUTSIDE) do dark = dark and (indoors[name] or 0) == 0 end
        if dark and not away then
            for name, value in pairs(OUTSIDE) do indoors[name] = value end
            indoors.hidden = false
        end
        if indoors[HOUR] then pcall(function() sky[HOUR] = indoors[HOUR] end) end
        for name in pairs(OUTSIDE) do if indoors[name] then pcall(function() sky[name] = indoors[name] end) end end
        if indoors.hidden then ue.call(sky, "SetActorHiddenInGame", true) end
    end
    sky, indoors, sky_at = nil, nil, 0
end

function square.entered()
    here, leave_at = true, nil
    chore.release()         -- he always comes with empty hands
    build.here = true
    build.prague(false)
    life.hurry(true)
end

-- Everything that lives there has come and looks as it should at this hour.
function square.settled(now)
    local count = life.count()
    if count ~= seen or build.changing() then seen, seen_at = count, now return false end
    if now - seen_at < SETTLED_MS or life.waits(now) then return false end
    life.hurry(false)
    return true
end

-- The player is gone first, the square after him. ``away`` when the game took him elsewhere
-- than to Hóstibař.
function square.left(away)
    here, build.here = false, false
    chore.release()         -- the bucket stays in Brno, although the square goes away later
    life.hush()
    build.prague(true)
    dusk(away)
    leave_at = CLEAR_MS
end

-- The clock of the game goes in steps of a second. Only at the moment of such a step it
-- is known exactly, so between them the time of the computer counts and a difference is
-- caught up so slowly that nobody who walks by it ever stops or jumps.
local CATCH_UP, JUMP_S = 0.03, 1.5
local function clock(now)
    if not ue.valid(build.clock) then build.clock = ue.find_first("GLOBAL_TIME_C") end
    local ticks = ue.get(ue.get(build.clock, "Current Time"), "Ticks")
    if type(ticks) == "number" then
        local fresh = ticks / 1e7 - now / 1000
        if not shift or math.abs(fresh - shift) > JUMP_S then shift, target = fresh, fresh
        elseif ticks ~= ticks_before then target = fresh end
        ticks_before, day = ticks, ticks / 1e7 // DAY_S
    end
    if not shift then return nil end
    local most = CATCH_UP * math.min(100, now - (read_at or now)) / 1000
    shift, read_at = shift + math.max(-most, math.min(most, target - shift)), now
    return (now / 1000 + shift) % DAY_S
end
square.clock = clock

local SPARKS = {sparks = "pictures/sparks.png", smoke = "pictures/smoke.png"}
-- ``payload`` is what the SDK sends.
function square.tick(world, context, eye, quiet, payload, now)
    if leave_at and leave_at <= CLEAR_MS then leave_at = now + CLEAR_MS elseif leave_at and now >= leave_at then square.release() end
    if not build.frame then return end
    build.frame()
    if not here or not build.done then return end
    local seconds = clock(now)
    if not seconds then return end
    daylight(now, seconds)
    local pawn = ue.get(context, "Pawn")
    local player = ue.valid(pawn) and motion.point(ue.result(pawn, "K2_GetActorLocation"))
    if not player then return end
    local o = place.origin
    if math.abs(player.x - o.x) > AWAY_CM or math.abs(player.y - o.y) > AWAY_CM then brno.lost() return end
    local turn = motion.rotation(ue.result(context, "GetControlRotation"))
    local ahead = turn and ue.rotate(ue.quaternion(turn), {x = 1, y = 0, z = 0})
    build.room_seconds = function() return seconds end
    if not look.pictures then
        look.pictures = {}
        for name, file in pairs(SPARKS) do look.pictures[name] = place.folder .. file end
    end
    life.tick({world = world, context = context, camera = ue.get(context, "PlayerCameraManager"), base = o, folder = place.folder, eye = eye, ahead = ahead, player = player, pawn = pawn, seconds = seconds, day = day,
        dark = build.dark, model = build.model, look = look.pictures, sounds = look.sounds or {}, lines = look.lines or {}, bell = look.bell, around = look.around, organ = look.organ, quiet = quiet, payload = payload, now = now})
end

function square.state() return build.state() .. "\n" .. life.state() end

forget()
return square
