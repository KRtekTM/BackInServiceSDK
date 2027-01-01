-- The live picture in the mushrooms of "Brno teleportem". The SDK says when to make pictures of
-- what stands before the mushroom here (portal.py: somebody stands at the other one) and puts the
-- pictures from there into a folder. As long as somebody stands at the other one, the last picture
-- stays, however old it is; when nobody does, the display is switched off.
local ue, own = require("ghost_unreal"), require("ghost_portal_self")
local portal = {}

local LIBRARY = "/Script/Engine.Default__KismetRenderingLibrary"
local WRITER = "/Script/ImageWriteQueue.Default__ImageWriteBlueprintLibrary"
local FINAL_COLOR, RGBA8, JPG = 2, 3, 1
local LOOK_MS, SILENT_MS, REST_MS = 60, 4000, 3000
-- Every picture holds the game for a moment, so there are only as many as nobody minds: the rest after one
-- is so many times longer than what it held. Who turns or walks notices it more than who stands and looks.
portal.TUNE = {
    still = 50, moving = 150, longest_ms = 20000, first_ms = 2000,
    settle = 3,         -- frames between taking and saving, so that saving does not wait for the taking
    after = 8,          -- frames after saving in which it may still hold the game
    late = 90,          -- frames in which a picture written meanwhile must be there
    calm_ms = 700, turned = 0.5, moved = 3,     -- degrees, cm
}
-- True when the game is to wait for every picture as it is being saved; it stays so until the game ends.
portal.waits = false
local eye, shown, shown_at, look_at, count, given_up
local costs, usual, last_tick, gap, seen, moved_at

function portal.reset()
    own.reset()
    eye, shown, shown_at, look_at, count, given_up = nil, nil, nil, 0, 0, false
    costs, usual, last_tick, gap, seen, moved_at = {}, nil, nil, 0, nil, 0
end
portal.reset()

local function library() return ue.object(LIBRARY) end

local function close()
    local old = eye
    eye = nil
    if not old then return end
    if ue.valid(old.lens) then pcall(function() old.lens.TextureTarget = nil end) end
    if ue.valid(old.target) then ue.call(library(), "ReleaseRenderTarget2D", old.target) end
    ue.destroy(old.actor)
end

local function open(world, spot, take)
    local o, at = spot.place.origin, spot.build.places.portal.camera
    local pose = {point = {x = o.x + at.point.x, y = o.y + at.point.y, z = o.z + at.point.z}, rotation = {pitch = at.pitch, yaw = at.yaw, roll = 0}}
    local actor = ue.spawn(world, "SceneCapture2D", pose)
    local lens = ue.get(actor, "CaptureComponent2D")
    local target = ue.valid(lens) and ue.result(library(), "CreateRenderTarget2D", world, take.width, take.height, RGBA8, {R = 0, G = 0, B = 0, A = 1}, false, false)
    if not ue.valid(target) then ue.destroy(actor) return nil end
    ue.straighten(actor, pose)
    local ok = pcall(function()
        lens.bCaptureEveryFrame, lens.bCaptureOnMovement = false, false
        lens.bAlwaysPersistRenderingState = true
        lens.CaptureSource, lens.FOVAngle = FINAL_COLOR, at.fov
        lens.TextureTarget = target
    end)
    -- The pictures are far apart, so the eye must not need several of them to get used to the light.
    pcall(function()
        local look = lens.PostProcessSettings
        look.bOverride_AutoExposureSpeedUp, look.AutoExposureSpeedUp = true, 100
        look.bOverride_AutoExposureSpeedDown, look.AutoExposureSpeedDown = true, 100
        lens.PostProcessBlendWeight = 1
    end)
    -- ``warm``: the first picture of all is only for the eye.
    eye = {actor = actor, lens = lens, target = target, spot = spot, world = world, warm = 1}
    if not ok then close() end
    return eye
end

local function size_of(path)
    local file = io.open(path, "rb")
    if not file then return 0 end
    local size = file:seek("end")
    file:close()
    return size
end

local function stop(why)
    print("[BisGhost] Portal: no more pictures from here, " .. why)
    given_up = true
    close()
end

-- What one picture holds the game, in ms: the middle of the last three, so one hitch of the game itself says nothing.
local function cost()
    local sorted = {table.unpack(costs)}
    table.sort(sorted)
    return sorted[(#sorted + 1) // 2]
end

-- How long to rest after a picture: when he stands still, and when he moves.
function portal.rests(fps)
    local held, least = cost(), 1000 / math.max(0.5, math.min(5, tonumber(fps) or 3))
    if not held then return math.max(least, portal.TUNE.first_ms), math.max(least, portal.TUNE.first_ms) end
    local function rest(times) return math.min(portal.TUNE.longest_ms, math.max(least, held * times)) end
    return rest(portal.TUNE.still), rest(portal.TUNE.moving)
end

-- The game writes the picture meanwhile and nobody waits for it. False when it cannot be asked to.
local function order(folder)
    local writer = not portal.waits and ue.object(WRITER)
    if not writer then return false end
    os.remove(folder .. "out/draft.jpg")
    local began = os.clock()
    local asked = ue.call(writer, "ExportToDisk", eye.target, folder .. "out/draft.jpg",
        {Format = JPG, CompressionQuality = 90, bOverwriteFile = true, bAsync = true})
    eye.saving = (os.clock() - began) * 1000
    return asked
end

-- Whole is only what ends as a JPEG does, and while the game still writes it, it cannot be renamed.
local function arrived(folder)
    local path = folder .. "out/draft.jpg"
    local file = io.open(path, "rb")
    if not file then return false end
    local size = file:seek("end")
    local last = size > 100 and file:seek("set", size - 2) and file:read(2)
    file:close()
    if last ~= "\xff\xd9" or not os.rename(path, string.format("%sout/%08d.jpg", folder, count + 1)) then return false end
    count = count + 1
    return true
end

local function save(world, folder)
    local began = os.clock()
    ue.call(library(), "ExportRenderTarget", world, eye.target, folder .. "out", "draft.png")
    eye.saving = (os.clock() - began) * 1000
    count = count + 1
    -- It gets its name only when it is whole.
    if size_of(folder .. "out/draft.png") == 0 then return stop("the game wrote no file") end
    os.rename(folder .. "out/draft.png", string.format("%sout/%08d.png", folder, count))
    return true
end

-- The longest frame since the picture was taken tells what it held, whoever in the game waited for it.
local function judge(take, now)
    local held = math.max(eye.worst - (usual or eye.worst), eye.taking, eye.saving)
    -- The first one also makes everything ready.
    if not eye.first then costs[#costs + 1] = held end
    if #costs > 3 then table.remove(costs, 1) end
    eye.first, eye.at, eye.still, eye.moving = false, now, portal.rests(take.fps)
    if count <= 5 or count % 20 == 0 then
        print(string.format("[BisGhost] Portal: picture %d%s, taking %.0f ms, saving %.0f ms, longest frame %.0f ms (usual %.0f), next in %.1f to %.1f s",
            count, portal.waits and ", waited for" or "", eye.taking, eye.saving, eye.worst, usual or 0, eye.still / 1000, eye.moving / 1000))
    end
end

local function shoot()
    local began = os.clock()
    ue.call(eye.lens, "CaptureScene")
    eye.taking = math.max(eye.taking or 0, (os.clock() - began) * 1000)
    eye.step, eye.frames = "taken", portal.TUNE.settle
end

local function make(world, folder, spot, take, now)
    if given_up then return end
    if eye and (eye.spot ~= spot or not ue.valid(eye.lens) or not ue.valid(eye.target)) then close() end
    if not eye then
        if not open(world, spot, take) then return stop("no camera") end
        eye.first, eye.at, eye.still, eye.moving = true, now, 0, 0
        return
    end
    if not eye.step then
        if now - eye.at < (now - moved_at < portal.TUNE.calm_ms and eye.moving or eye.still) then
            usual = usual and usual + (math.min(gap, usual * 2) - usual) * 0.05 or gap > 0 and gap or nil
            return
        end
        eye.worst, eye.taking = 0, nil
        return shoot()
    end
    eye.worst, eye.frames = math.max(eye.worst, gap), eye.frames - 1
    if eye.step == "ordered" then
        if arrived(folder) then
            eye.step, eye.frames = "saved", portal.TUNE.after
            return
        end
        if eye.frames > 0 then return end
        print("[BisGhost] Portal: no picture was written meanwhile, so the game waits for them")
        portal.waits = true
    end
    if eye.frames > 0 then return end
    if eye.step == "saved" then
        eye.step = nil
        return judge(take, now)
    end
    if eye.warm > 0 then
        eye.warm = eye.warm - 1
        return shoot()
    end
    if order(folder) then
        eye.step, eye.frames = "ordered", portal.TUNE.late
        return
    end
    portal.waits = true
    if save(world, folder) then eye.step, eye.frames = "saved", portal.TUNE.after end
end

-- ``live``: somebody stands at the other mushroom.
local function show(world, folder, spot, live, now)
    if now < look_at then return end
    look_at = now + LOOK_MS
    local file = io.open(folder .. "in/number.txt", "r")
    local number, name = (file and file:read("l") or ""):match("^(%d+) (%d+%.jpg)$")
    if file then file:close() end
    if number and number ~= (shown and shown.number) then
        local texture = ue.result(library(), "ImportFileAsTexture2D", world, folder .. "in/" .. name)
        if ue.valid(texture) then
            spot.build.portal(texture)
            shown, shown_at = {number = number, spot = spot}, now
        end
    elseif shown_at and live then
        shown_at = now
    elseif shown_at and now - shown_at > SILENT_MS then
        spot.build.portal(nil)
        shown_at = nil
    end
end

local function watch(point, look, now)
    gap, last_tick = last_tick and now - last_tick or 0, now
    local now_seen = point and look and {point.x, point.y, point.z, tonumber(look.Yaw) or 0, tonumber(look.Pitch) or 0}
    if not now_seen then moved_at = now return end
    for index, value in ipairs(now_seen) do
        local far = seen and math.abs(value - seen[index]) or math.huge
        if index > 3 then far = math.min(far, math.abs(360 - far)) end
        if far > (index > 3 and portal.TUNE.turned or portal.TUNE.moved) then seen, moved_at = now_seen, now break end
    end
end

-- ``spots`` are the two mushrooms: place and builder of each. ``point`` and ``look``: where his eyes are and look.
-- ``context``: the player of this game, ``mushroom``: he is one now.
function portal.tick(world, given, spots, now, point, look, context, mushroom)
    local spot = type(given) == "table" and type(given.folder) == "string" and spots[given.side]
    if not spot or not spot.build.done or not spot.build.shown or not spot.build.places.portal then
        own.release()
        if eye then close() end
        if shown and shown_at then
            if shown.spot.build.done then shown.spot.build.portal(nil) end
            shown_at = nil
        end
        if not (type(given) == "table" and given.side) then shown, given_up, costs, usual, last_tick, seen = nil, false, {}, nil, nil, nil end
        return
    end
    watch(point, look, now)
    show(world, given.folder, spot, given.live == true, now)
    -- As long as the lens is there, so that the figure does not come and go.
    own.tick(world, context, look, (type(given.take) == "table" or eye ~= nil) and not given_up, mushroom, now)
    if type(given.take) == "table" then
        make(world, given.folder, spot, given.take, now)
        portal.asked = now
    elseif eye and now - (portal.asked or 0) > REST_MS then close() end
end

function portal.release() own.release() close() portal.reset() end
function portal.working() return eye ~= nil end
function portal.taking() return eye ~= nil and eye.step == "taken" end

return portal
