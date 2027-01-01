-- The live pictures of the stations on the televisions in the dispatcher's hall. One camera goes
-- from station to station and takes a small picture at a time while the hall is being made.
-- Where the station is not loaded in the game there is nothing to be seen, and the television says so.
local motion = require("ghost_motion")
local ue = require("ghost_unreal")
local transform = require("ghost_map_data").transform
local scheme = require("ghost_dispatch_scheme")
local paint = require("ghost_dispatch_paint")
local T = require("ghost_dispatch_text")
local cameras = {}

cameras.TUNE = {
    wide = 90,
    above = 270, pitch = -12,               -- cm over the platform, degrees
    -- Where it may hang: metres of the map from the middle of the platform and the place between the
    -- tracks, 0 is the one to Skalka, 1 the other. The first one that sees far enough is taken.
    along = {40, 25, 55, 10, -40, -25}, lanes = {0.5, 0.35, 0.65}, sees = 3000,
    from = {ZE = {-40, -25, -10, 10}},      -- a closed grille stands across the other end
    frames = 2,                             -- of one place: the eye gets used to its light in the first one
    -- How much brighter than the game itself would show it: the deep stations are nearly dark from afar.
    bias = 0.5, biases = {HR = 2.3, MU = 2.3, NM = 2.3, JP = 2.3, ZE = 1.5, MA = 1, ST = 2.3, MS = 2.3, FL = 2.3},
    far = 15000,                            -- cm: what is farther in the tunnel is dark anyway
    -- Every picture may hold up the whole game for 0.1 to 0.25 s some frames later, wherever it is
    -- taken; it is not known why. So they are all taken behind the loading screen, twice, for the first
    -- time a station is still being loaded, and then they stay. ``live``, asked for by BIS_TELEVIZE:
    -- "look" goes on with one station in a while, but only when he has looked at the televisions for a
    -- moment, "always" with one after another. Both may hold the game up again.
    live = nil, every_ms = {look = 20000, always = 2000}, look_ms = 1000, passes = 2,
    lift = 2.5,                             -- brighter the second time when a picture is quite dark
    -- By day a station may be much lighter than by night. While so many of the 15 points are nearly
    -- white, or all together are too light, the picture is taken again darker, at most so many times.
    -- One that is darker already may be a bit lighter than that, or it would go on for ever.
    drop = 1.2, drops = 3, white = 225, whites = 4, light = 140, spare = 25,
    -- A station the game has not loaded gives its television to the next one that is there.
    instead = {HR = {"MA", "ST", "MS", "FL"}},
}
-- The televisions from the upper left picture: four and four.
cameras.STATIONS = {"DE", "HR", "MU", "NM", "JP", "ZE", "SR", "SK"}
local CELL_W, CELL_H, COLUMNS, ROWS = 320, 240, 4, 2
local SIGNALS = "BP_svetelna_navestidlo_A_Navestidlo_C"
local STARTS_CM, DEEP_CM, HALVES, AGAIN_MS = {250, 500, 100, 800, -100, 1100}, 700, 7, 30000
local ROOM_CM, LOW_CM = 330, 210           -- so much is free over a platform, but not over a roof in the rock
local PLATFORM_CM, AROUND_CM = 110, 3000   -- a platform over what tells the height, and how far a wall is from it
local filled, rest, darker, since, hidden, drops
local DARK, REST_FRAMES = 12, 20
local actor, component, shot, wall, heights, places, at, next_at, taken, shown, frames, said

function cameras.reset() filled, rest, darker, since, hidden, drops = 0, 0, {}, nil, nil, {} actor, component, shot, wall, heights, places, at, next_at, taken, shown, frames, said = nil, nil, nil, nil, nil, {}, 0, 0, nil, nil, 0, {} end
cameras.reset()

-- From metres of the map to the world of the game.
function cameras.world(x, y)
    local t = transform
    local det = t.ax * t.by - t.ay * t.bx
    x, y = x - t.a0, y - t.b0
    return (x * t.by - y * t.ay) / det, (y * t.ax - x * t.bx) / det
end

local function between(s, part)
    local x0, y0 = scheme.point(s, 0)
    local x1, y1 = scheme.point(s, 1)
    if not x0 or not x1 then return nil end
    return cameras.world(x0 + (x1 - x0) * part, y0 + (y1 - y0) * part)
end

-- The signals stand on the tracks, so they tell how deep the station is. The line climbs, so
-- between two of them it is counted from both.
local function height_at(s)
    if not heights then
        heights = {}
        for _, signal in ipairs(ue.find_all(SIGNALS)) do
            local id = ue.get(signal, "ID")
            local point = ue.valid(signal) and motion.point(ue.result(signal, "K2_GetActorLocation"))
            if type(id) == "number" and point then heights[math.floor(id)] = point.z end
        end
    end
    local before, after
    for _, signal in ipairs(scheme.signals) do
        local z = heights[signal[1]]
        if z then
            if signal[2] <= s and (not before or signal[2] > before[1]) then before = {signal[2], z} end
            if signal[2] >= s and (not after or signal[2] < after[1]) then after = {signal[2], z} end
        end
    end
    if not before or not after then return before and before[2] or after and after[2] end
    if after[1] - before[1] < 1 or s - before[1] < 1 then return before[2] end
    return before[2] + (after[2] - before[2]) * (s - before[1]) / (after[1] - before[1])
end

local function blocked(context, from, to, complex)
    local system, world = ue.object("/Script/Engine.Default__KismetSystemLibrary"), ue.result(context, "GetWorld")
    if not system or not ue.valid(world) then return true end
    return ue.result(system, "LineTraceSingle", world, ue.xyz(from), ue.xyz(to), 0, complex or false, {}, 0, {}, true, {R = 0, G = 0, B = 0, A = 0}, {R = 0, G = 0, B = 0, A = 0}, 0) == true
end

-- The floor of the platform there, or nil. ``complex``: by what is seen, not by what holds a man.
local function floor_at(context, x, y, z, complex, room)
    local function below(top, deep) return blocked(context, top, {x = top.x, y = top.y, z = top.z - deep}, complex) end
    for _, start in ipairs(STARTS_CM) do
        local top = {x = x, y = y, z = z + start}
        if below(top, DEEP_CM) then
            -- How deep it is, by halves.
            local low, high = 0, DEEP_CM
            for _ = 1, HALVES do
                local middle = (low + high) / 2
                if below(top, middle) then high = middle else low = middle end
            end
            local floor = top.z - high
            if not blocked(context, {x = x, y = y, z = floor + 20}, {x = x, y = y, z = floor + room}, complex) then return floor end
        end
    end
end

-- How far it is free from there this way, in cm.
local function sees(context, point, yaw, complex)
    local free = 0
    for _, far in ipairs({300, 800, 1500, cameras.TUNE.sees}) do
        if blocked(context, point, {x = point.x + math.cos(yaw) * far, y = point.y + math.sin(yaw) * far, z = point.z - 60}, complex) then break end
        free = far
    end
    return free
end

-- The best place of a station with this way of looking for its floor.
local function search(context, code, z, complex, room)
    local tune, station = cameras.TUNE, scheme.station(code)
    local best, farthest = nil, 0
    for _, along in ipairs(tune.from[code] or tune.along) do
        for _, lane in ipairs(tune.lanes) do
            local x, y = between(station.s - along, lane)
            local to_x, to_y = between(station.s + (along > 0 and 10 or -10), lane)
            local floor = x and to_x and (room and floor_at(context, x, y, z, complex, room) or not room and z + PLATFORM_CM)
            if floor then
                local yaw = math.atan(to_y - y, to_x - x)
                local point = {x = x, y = y, z = floor + math.min(tune.above, (room or ROOM_CM) - 30)}
                local free = sees(context, point, yaw, complex)
                if free > farthest then
                    best, farthest = {point = point, rotation = {pitch = tune.pitch, yaw = math.deg(yaw), roll = 0}, free = free, complex = complex, guessed = not room}, free
                end
                if free >= tune.sees then return best end
            end
        end
    end
    return best
end

-- Whether anything at all is around: a station that is not loaded has no walls.
local function something(context, point)
    for _, way in ipairs({{1, 0, 0}, {-1, 0, 0}, {0, 1, 0}, {0, -1, 0}, {0, 0, 1}, {0, 0, -1}}) do
        if blocked(context, point, {x = point.x + way[1] * AROUND_CM, y = point.y + way[2] * AROUND_CM, z = point.z + way[3] * AROUND_CM}, true) then return true end
    end
    return false
end

-- Where the camera of a station hangs, or nil when no platform is there now.
function cameras.place(context, code)
    local station = scheme.station(code)
    local z = height_at(station.s)
    if not z then return nil end
    -- Where nothing at all is around there is nothing to look for.
    local x, y = between(station.s, 0.5)
    if not x or not something(context, {x = x, y = y, z = z + PLATFORM_CM + 100}) then return nil, z end
    -- A floor that holds a man under a high ceiling, a low one, a floor that is only seen, and at last by the height alone.
    for _, how in ipairs({{false, ROOM_CM}, {false, LOW_CM}, {true, ROOM_CM}, {true, LOW_CM}, {true}}) do
        local pose = search(context, code, z, how[1], how[2])
        if pose and (how[2] or something(context, pose.point)) then return pose, z end
    end
    return nil, z
end

local function cell(index) return (index - 1) % COLUMNS * CELL_W, (index - 1) // COLUMNS * CELL_H end

-- The name of the station and the time in the corner, or that there is no picture.
local function strokes(index, code, clock, dark)
    local x, y = cell(index)
    local station = scheme.station(code)
    local list = {}
    if dark then
        list[1] = {"rect", x = x, y = y, w = CELL_W, h = CELL_H, color = "14181A"}
        list[2] = {"text", x = x + CELL_W / 2, y = y + CELL_H / 2 - 10, text = T.no_signal, color = "C8D0D0", size = 20, align = "middle"}
    end
    list[#list + 1] = {"text", x = x + 12, y = y + 10, text = station.code .. " " .. station.number, color = "FFFFFF", size = 18, align = "left"}
    list[#list + 1] = {"text", x = x + CELL_W - 12, y = y + CELL_H - 28, text = clock, color = "FFFFFF", size = 16, align = "right"}
    return list
end

-- ``televise`` puts the picture of all of them on the televisions; ``still`` is shown at first.
function cameras.start(world, still, televise)
    cameras.release()
    wall, shot = paint.target(world, CELL_W * COLUMNS, CELL_H * ROWS), paint.target(world, CELL_W, CELL_H)
    actor = wall and shot and ue.spawn(world, "SceneCapture2D", {point = {x = 0, y = 0, z = 0}, rotation = {pitch = 0, yaw = 0, roll = 0}})
    component = actor and ue.get(actor, "CaptureComponent2D")
    if not ue.valid(component) then
        cameras.release()
        return false
    end
    ue.call(component, "SetMobility", 2)
    local ok = pcall(function()
        component.bCaptureEveryFrame, component.bCaptureOnMovement = false, false
        component.bAlwaysPersistRenderingState = true
        component.CaptureSource = 2             -- the finished picture, as on a screen
        component.FOVAngle = cameras.TUNE.wide
        component.TextureTarget = shot
    end)
    pcall(function() component.MaxViewDistanceOverride = cameras.TUNE.far end)
    -- The light of every station is another one, and the camera has just come from the one before.
    pcall(function()
        local look = component.PostProcessSettings
        look.bOverride_AutoExposureSpeedUp, look.AutoExposureSpeedUp = true, 100
        look.bOverride_AutoExposureSpeedDown, look.AutoExposureSpeedDown = true, 100
        look.bOverride_AutoExposureBias, look.AutoExposureBias = true, cameras.TUNE.bias
        look.bOverride_MotionBlurAmount, look.MotionBlurAmount = true, 0
        component.PostProcessBlendWeight = 1
    end)
    if not ok or not paint.copy(world, wall, still, 0, 0, CELL_W * COLUMNS, CELL_H * ROWS) or not televise(wall) then
        cameras.release()
        return false
    end
    return true
end

local function still_there(context, pose)
    if pose.guessed then return something(context, pose.point) end
    return blocked(context, pose.point, {x = pose.point.x, y = pose.point.y, z = pose.point.z - DEEP_CM}, pose.complex)
end

-- The brightest of some points of the last picture, 0 to 255, or nil when it cannot be told, and
-- whether there is too much light in it, and that in words. The game waits for the graphics card here, so only behind the loading screen.
local function brightness(world)
    local library, best = ue.object("/Script/Engine.Default__KismetRenderingLibrary"), nil
    local tune, sum, count, white = cameras.TUNE, 0, 0, 0
    for _, x in ipairs({0.2, 0.35, 0.5, 0.65, 0.8}) do
        for _, y in ipairs({0.3, 0.55, 0.8}) do
            local color = ue.result(library, "ReadRenderTargetPixel", world, shot, math.floor(x * CELL_W), math.floor(y * CELL_H))
            for _, part in ipairs({"R", "G", "B"}) do
                local value = color and tonumber(ue.get(color, part))
                if value then best = math.max(best or 0, value) end
            end
            local r, g, b = tonumber(ue.get(color, "R")), tonumber(ue.get(color, "G")), tonumber(ue.get(color, "B"))
            if r and g and b then
                local light = 0.3 * r + 0.59 * g + 0.11 * b
                sum, count, white = sum + light, count + 1, white + (light >= tune.white and 1 or 0)
            end
        end
    end
    return best, count > 0 and (white >= tune.whites or sum / count > tune.light + (drops[shown] and tune.spare or 0)),
        count > 0 and string.format("light %.0f, %d of %d nearly white", sum / count, white, count) or "light unknown"
end

-- Every camera is under the ground, but where a ceiling is not drawn yet the sky was seen, and the sun
-- fell on the platform. The dome is hidden for the camera alone. The air, the clouds and the light can
-- only go for the whole game, so just for the pictures: nobody sees out of the hall meanwhile.
local LIGHTS = {"DirectionalLightComponent", "SkyLightComponent", "SkyAtmosphereComponent", "VolumetricCloudComponent", "ExponentialHeightFogComponent"}
local function no_sky()
    if not hidden then
        hidden = {}
        for _, sky in ipairs(ue.find_all("Ultra_Dynamic_Sky_C")) do
            if ue.valid(sky) then
                ue.call(component, "HideActorComponents", sky, true)
                for _, class in ipairs(LIGHTS) do
                    for _, one in ipairs(ue.components(sky, class)) do hidden[#hidden + 1] = {part = one} end
                end
            end
        end
        print(string.format("[BisGhost] televisions: %d lights and airs of the sky are left out", #hidden))
    end
    -- The game may show some of them again meanwhile.
    for _, item in ipairs(hidden) do
        if ue.valid(item.part) and ue.get(item.part, "bVisible") == true then
            item.seen = true
            ue.call(item.part, "SetVisibility", false, false)
        end
    end
end
-- What was there comes back. To be called also before he goes out.
function cameras.sky()
    for _, item in ipairs(hidden or {}) do
        if item.seen and ue.valid(item.part) then ue.call(item.part, "SetVisibility", true, false) end
        item.seen = nil
    end
end

local function shoot()
    no_sky()
    pcall(function()
        component.PostProcessSettings.AutoExposureBias = (cameras.TUNE.biases[shown] or cameras.TUNE.bias)
            + (darker[shown] and cameras.TUNE.lift or 0) - (drops[shown] or 0) * cameras.TUNE.drop
        component.bCameraCutThisFrame = true
    end)
    if not ue.call(component, "CaptureScene") then return false end
    frames = cameras.TUNE.frames - 1
    return true
end

-- Goes on with the picture that is just being taken; false when there is none.
local function go_on(world, folder, clock, look)
    if not taken then return false end
    if frames > 0 then
        frames = frames - 1
        ue.call(component, "CaptureScene")
        return true
    end
    -- Taken a frame ago, so it is really there.
    local bright, glaring, words
    if look then bright, glaring, words = brightness(world) end
    if words then print(string.format("[BisGhost] television %s: %s", shown, words)) end
    if glaring and (drops[shown] or 0) < cameras.TUNE.drops then
        drops[shown] = (drops[shown] or 0) + 1
        print(string.format("[BisGhost] television %s is too light, darker by %.1f", shown, drops[shown] * cameras.TUNE.drop))
        if shoot() then return true end
    end
    if bright and bright < DARK then
        if not darker[shown] then print(string.format("[BisGhost] television %s is dark (%.0f)", shown, bright)) end
        darker[shown] = true
    end
    local x, y = cell(taken)
    paint.copy(world, wall, shot, x, y, CELL_W, CELL_H, strokes(taken, shown, clock), folder)
    taken = nil
    return true
end

-- The first frame of the picture of the next television.
local function take(world, context, folder, clock, now)
    at = at % #cameras.STATIONS + 1
    local code, known = cameras.STATIONS[at], nil
    for index = 0, #(cameras.TUNE.instead[code] or {}) do
        local one = index == 0 and code or cameras.TUNE.instead[code][index]
        known, shown = places[one], one
        if not known or not known.pose and now >= known.again then
            local pose, height = cameras.place(context, one)
            known = {pose = pose, again = now + AGAIN_MS}
            places[one] = known
            local told = string.format("[BisGhost] television %s: height %s, %s", one, height and string.format("%.0f", height) or "unknown",
                pose and string.format("%.0f %.0f %.0f, sees %d cm%s%s", pose.point.x, pose.point.y, pose.point.z, pose.free, pose.complex and ", by what is seen" or "", pose.guessed and ", guessed" or "") or "no platform found")
            if said[one] ~= told then
                said[one] = told
                print(told)
            end
        end
        -- Only guessed by the height is half a station that the game has not loaded whole; then rather the next one.
        if known.pose and not (known.pose.guessed and index < #(cameras.TUNE.instead[code] or {})) then break end
    end
    if known.pose and still_there(context, known.pose) then
        ue.call(actor, "K2_TeleportTo", ue.xyz(known.pose.point), ue.pyr(known.pose.rotation))
        ue.call(actor, "K2_SetActorRotation", ue.pyr(known.pose.rotation), true)
        if shoot() then taken = at end
    else
        if known.pose then places[shown] = nil end      -- it was there and is not any more
        paint.copy(world, wall, nil, 0, 0, 0, 0, strokes(at, cameras.STATIONS[at], clock, true), folder)
    end
end

-- All televisions one after another, behind the loading screen. True when they are done and what a
-- picture holds up some frames later is over too.
function cameras.fill(world, context, folder, clock, now)
    if not wall or not ue.valid(wall) or not ue.valid(component) then return true end
    if go_on(world, folder, clock, true) then return false end
    if filled < cameras.TUNE.passes * #cameras.STATIONS then
        filled = filled + 1
        take(world, context, folder, clock, now)
        return false
    end
    cameras.sky()
    rest = rest + 1
    if rest < REST_FRAMES then return false end
    -- When he comes again there are new pictures, and one round is enough.
    filled, rest = (cameras.TUNE.passes - 1) * #cameras.STATIONS, 0
    next_at = now + (cameras.TUNE.every_ms[cameras.TUNE.live] or 0)
    return true
end

-- ``clock``: what the clock of the game shows. ``looks``: he looks at the televisions.
function cameras.tick(world, context, folder, clock, now, looks)
    local every = cameras.TUNE.every_ms[cameras.TUNE.live]
    if not every or not wall or not ue.valid(wall) or not ue.valid(component) then return end
    if go_on(world, folder, clock) then
        if not taken then cameras.sky() end
        return
    end
    since = looks and (since or now) or nil
    if now < next_at or cameras.TUNE.live == "look" and (not since or now - since < cameras.TUNE.look_ms) then return end
    next_at = now + every
    take(world, context, folder, clock, now)
end

function cameras.release()
    cameras.sky()
    if ue.valid(actor) then ue.destroy(actor) end
    for _, picture in ipairs({wall or false, shot or false}) do if picture then paint.drop(picture) end end
    cameras.reset()
end

return cameras
