local motion = require("ghost_motion")
local ue = require("ghost_unreal")
local lang = require("ghost_lang")
local widget = require("ghost_widget")
local mushroom = require("ghost_mushroom")
local forager = require("ghost_forager")
local set = require("ghost_fireworks_set")
local sky = require("ghost_fireworks_sky")
local fireworks = {}

-- Fireworks in the grass of the Hostivař depot, not far from Hóstibař. Whoever
-- presses the button starts them for the whole room: the SDK tells the others
-- when it was in the time of the room and every game shows it by itself.
local LEVEL = "Metromap_03_23"
local PLACE = {point = {x = -312110, y = 881500, z = 9535.5}, rotation = {pitch = 0, yaw = 26.565, roll = 0}, scale = {x = 1, y = 1, z = 1}}
local COUNTDOWN_S = 3
-- The same numbers are in fireworks.py and in _analysis/build_fireworks.py.
local LOCK_S, SOUND_S = 80, 20.5
local COURSES, LONGER_S = 3, 0.1   -- every course has its sound, each a little longer
local SOUND_CM_S, HEARD_CM = 34300, 90000
local SET_CM, SET_KEEP_CM, SKY_CM, SKY_KEEP_CM = 15000, 17000, 80000, 90000
local BELOW_CM = 700          -- somebody deeper than this is in a tunnel
local OFFER_CM, FORGET_CM = 190, 260
local REMOTE_CM = 5000        -- how far the hand-held radio reaches the device
local FIRE, REFUSE = "E", "Q"
local VOLUME = 0.9
local STOCK_S = 0.004         -- of every frame until everything is prepared

local own, scene, words, words_kind, refused, speakers, running, remote, shots
local stocked, KEYS = false, {}

local function key(name)
    KEYS[name] = KEYS[name] or {KeyName = FName(name)}
    return KEYS[name]
end

local function at(x, y, z) return ue.compose_pose(PLACE, {x = x, y = y, z = z}, {pitch = 0, yaw = 0, roll = 0}, PLACE.scale).point end
local BOXES, DEVICE, ASIDE, AHEAD

local function say(world, kind, text)
    if words and (words_kind ~= kind or not widget.valid(words)) then
        widget.remove(words)
        words = nil
    end
    words_kind = kind
    if not kind then return end
    if words then
        widget.set_text(words, text)
    else
        words = widget.create(world, text, {size = 24, order = 101, centered = true, anchor = {X = 0.5, Y = 0.5}, alignment = {X = 0.5, Y = 0.5}})
    end
end

local function put_away()
    if not scene then return end
    ue.destroy(scene.actor)
    ue.destroy(scene.shine)
    ue.destroy(scene.wall)
    scene = nil
end

function fireworks.reset()
    widget.remove(words)
    scene, words, words_kind, refused, speakers, running, remote, shots = nil, nil, nil, false, {}, nil, nil, nil
    stocked = false
    sky.reset()
end

-- For the SDK, which passes it to the others.
function fireworks.export()
    return own and string.format(',"fireworks":%d', own) or ""
end

-- When the running show began in the time of the room, in ms. The own launch
-- counts at once; the SDK then says which one is valid in the whole room.
function fireworks.started(told, mine, room_ms)
    local start = type(told) == "number" and told or mine
    if start and room_ms - start < LOCK_S * 1000 and room_ms - start > -5000 then return start end
end

-- The models stand there all the time; one part of them is made in a frame.
local STEPS = {"boxes", "tubes", "device"}
local function stand(world, look, distance, now)
    if scene and not ue.valid(scene.actor) then put_away() end
    if distance > (scene and SET_KEEP_CM or SET_CM) then return put_away() end
    if not scene then
        local actor, component = mushroom.empty(world, PLACE)
        if not actor then return end
        scene = {actor = actor, component = component, step = 0, retry = 0}
        return
    end
    if now < scene.retry then return end
    local ok = true
    if scene.step < #STEPS then
        ok = mushroom.put_on(world, look, scene.actor, scene.component, scene.step, set.SHAPES[STEPS[scene.step + 1]](), "boxes", now)
    elseif scene.step == 3 then
        -- Nobody walks through it.
        local actor, component = mushroom.empty(world, PLACE)
        local wall = set.SHAPES.wall()
        ok = actor and ue.call(component, "CreateMeshSection_LinearColor", 0, wall.vertices, wall.triangles, wall.normals, wall.uvs, {}, {}, {}, {},
            wall.tangents, true, false)
        if ok then
            scene.wall = actor
            ue.call(component, "SetMeshSectionVisible", 0, false)
            ue.call(component, "SetCollisionProfileName", FName("BlockAll"), true)
            ue.call(component, "SetCollisionEnabled", 3)
            ue.call(actor, "SetActorEnableCollision", true)
        else
            ue.destroy(actor)
        end
    elseif scene.step == 4 then
        local actor, component = mushroom.empty(world, PLACE)
        if actor then
            scene.shine, scene.shine_component = actor, component
            ue.call(component, "SetCastShadow", false)
        else
            ok = false
        end
    elseif scene.step == 5 or scene.step == 6 then
        local digits = scene.step == 6
        local material, picture = sky.material(), sky.picture(world, look, "light")
        local shining = material and picture and sky.draw(scene.shine_component, digits and 1 or 0, digits and set.digits(nil) or set.SHAPES.lamps())
            and sky.shine(scene.shine_component, digits and 1 or 0, material, picture)
        ok = shining ~= nil and shining ~= false
        if ok then scene[digits and "digits" or "lamps"] = shining end
    else
        return
    end
    if ok then scene.step = scene.step + 1 else scene.retry = now + 1500 end
end

-- What the device shows: green when it can fire, then the countdown and the time.
local function show_device(since)
    if not scene or not scene.digits then return end
    local number, lamp
    if not since then
        lamp = "ready"
    elseif since < COUNTDOWN_S then
        number, lamp = math.ceil(COUNTDOWN_S - since), since % 0.5 < 0.25 and "armed" or "dark"
    elseif since < COUNTDOWN_S + sky.length() then
        number, lamp = math.floor(since - COUNTDOWN_S), "fire"
    else
        number, lamp = math.ceil(LOCK_S - since), "wait"
    end
    if scene.number ~= number or not scene.counted then
        scene.number, scene.counted = number, true
        sky.draw(scene.shine_component, 1, set.digits(number))
    end
    if scene.lamp ~= lamp then
        scene.lamp = lamp
        local r, g, b = 0.1, 3, 0.25
        if lamp == "armed" or lamp == "dark" then r, g, b = 4, 1.6, 0.1 elseif lamp ~= "ready" then r, g, b = 4, 0.08, 0.04 end
        sky.color(scene.lamps, r, g, b, lamp == "dark" and 0.1 or 1)
        sky.color(scene.digits, lamp == "ready" and 0.1 or 4, lamp == "ready" and 3 or 0.10, 0.05, 1)
    end
end

-- The game has a plugin that reads a sound from a file. It answers later, so the
-- new sound is found by its length; the player of sounds keeps it from then on.
local function find_sound(world, path, number, now)
    local speaker = speakers[number]
    if speaker and not ue.valid(speaker.actor) then speaker = nil end
    if speaker and speaker.wave then return true end
    if not speaker then
        local importers = ue.object("/Script/RuntimeAudioImporter.Default__RuntimeAudioImporterLibrary")
        local class = ue.object("/Script/Engine.AudioComponent")
        if not importers or not class or type(path) ~= "string" then return true end
        local actor = mushroom.empty(world, PLACE)
        if not actor then return false end
        local identity = {Rotation = {X = 0, Y = 0, Z = 0, W = 1}, Translation = {X = 0, Y = 0, Z = 0}, Scale3D = {X = 1, Y = 1, Z = 1}}
        local component = ue.result(actor, "AddComponentByClass", class, false, identity, false)
        speaker = {actor = actor, component = component, old = {}, retry = now + 400, tries = 0}
        speakers[number] = speaker
        for _, wave in ipairs(ue.find_all("ImportedSoundWave")) do speaker.old[ue.key(wave)] = true end
        speaker.importer = ue.result(importers, "CreateRuntimeAudioImporter")
        ue.call(speaker.importer, "ImportAudioFromFile", path, 2)
        return false
    end
    if speaker.tries > 20 then
        -- An import can get lost while the map is still being loaded.
        if speaker.again == 3 then return true end
        speaker.again, speaker.tries, speaker.retry = (speaker.again or 0) + 1, 0, now + 400
        speaker.importer = ue.result(ue.object("/Script/RuntimeAudioImporter.Default__RuntimeAudioImporterLibrary"), "CreateRuntimeAudioImporter")
        ue.call(speaker.importer, "ImportAudioFromFile", path, 2)
        return false
    end
    if now < speaker.retry then return false end
    speaker.retry, speaker.tries = now + 400, speaker.tries + 1
    for _, wave in ipairs(ue.find_all("ImportedSoundWave")) do
        if not speaker.old[ue.key(wave)] and math.abs((ue.get(wave, "Duration") or 0) - SOUND_S - LONGER_S * (number - 1)) < 0.02 then
            speaker.wave, speaker.old, speaker.importer = wave, nil, nil
            ue.call(speaker.component, "SetSound", wave)
            pcall(function()
                speaker.component.bOverrideAttenuation = true
                speaker.component.AttenuationOverrides.bAttenuate = false
                speaker.component.AttenuationOverrides.bSpatialize = true
            end)
            return true
        end
    end
    return false
end

-- One after another, so that each is known by its length.
local function find_sounds(world, look, now)
    for number = 1, COURSES do
        if not find_sound(world, look["sound" .. number], number, now) then return end
    end
end

local function sound(start, since, distance, course)
    local heard = since and since - distance / SOUND_CM_S
    local on = heard and heard >= 0 and heard < SOUND_S - 0.3 and distance < HEARD_CM
    for number, speaker in pairs(speakers) do
        if speaker.playing and (not on or number ~= course) then
            ue.call(speaker.component, "FadeOut", 0.4, 0, 0)
            speaker.playing = nil
        end
    end
    local speaker = on and speakers[course]
    if not speaker or not speaker.wave then return end
    local loud = VOLUME * (1 - distance / HEARD_CM) / (1 + distance / 9000)
    if speaker.playing ~= start then
        speaker.playing = start
        ue.call(speaker.component, "SetVolumeMultiplier", loud)
        ue.call(speaker.component, "Play", 0)
        speaker.loud, speaker.late = loud, heard > 0.25 and 40 or 0
        return
    end
    -- Who comes late hears the rest. The wave can be moved only when it already plays.
    if speaker.late > 0 then
        speaker.late = speaker.late - 1
        local at = ue.result(speaker.wave, "GetPlaybackTime") or 0
        if math.abs(at - heard) < 0.25 then speaker.late = 0
        elseif at > 0 then ue.call(speaker.wave, "RewindPlaybackTime", heard) end
    end
    if math.abs(loud - (speaker.loud or 0)) > 0.01 then
        speaker.loud = loud
        ue.call(speaker.component, "SetVolumeMultiplier", loud)
    end
end

local function walking(context)
    local pawn = ue.get(context, "Pawn")
    if ue.class_name(pawn) ~= "BP_FirstPersonCharacter_C" then return nil end
    return motion.point(ue.result(pawn, "K2_GetActorLocation"))
end

-- The device from a distance: nil out of reach, or after how many seconds it can fire.
function fireworks.reached() return remote and remote.wait end

-- The same as pressing its button, with the same lock.
function fireworks.fire()
    if not remote or remote.wait > 0 then return false end
    own = math.floor(remote.seconds * 1000)
    remote.wait = LOCK_S
    return true
end

local function reach(context, since, seconds)
    local point = scene and scene.step >= 3 and walking(context) or nil
    remote = point and motion.distance_squared(point, DEVICE) <= REMOTE_CM ^ 2
        and {seconds = seconds, wait = since and math.max(1, math.ceil(LOCK_S - since)) or 0} or nil
end

local function talk(world, context, since, seconds)
    local point = scene and scene.step >= 3 and walking(context) or nil
    local far = point and math.sqrt((point.x - DEVICE.x) ^ 2 + (point.y - DEVICE.y) ^ 2) or math.huge
    if point and math.abs(point.z - DEVICE.z) > 300 then far = math.huge end
    local near = far < (words and FORGET_CM or OFFER_CM)
    if not near then refused = false end
    if since and since < COUNTDOWN_S and own and point then
        return say(world, far < 1500 and "started" or "far", far < 1500 and lang.text("game.fireworks.started") or lang.text("game.fireworks.started_far"))
    end
    if not near or refused or forager.offering() or ue.get(context, "bShowMouseCursor") == true then return say(world, nil) end
    if since then
        if since < COUNTDOWN_S + sky.length() then return say(world, nil) end
        return say(world, "wait", lang.text("game.fireworks.wait", {seconds = math.max(1, math.ceil(LOCK_S - since))}))
    end
    if ue.result(context, "WasInputKeyJustPressed", key(REFUSE)) == true and words then
        refused = true
        return say(world, nil)
    end
    if words and words_kind == "ready" and ue.result(context, "WasInputKeyJustPressed", key(FIRE)) == true then
        own = math.floor(seconds * 1000)
        return say(world, "started", lang.text("game.fireworks.started"))
    end
    say(world, "ready", lang.text("game.fireworks.ready"))
end

function fireworks.tick(world, context, payload, level, viewer, now)
    local look = type(payload.fireworks) == "table" and payload.fireworks or nil
    local seconds = look and level == LEVEL and viewer and forager.room_seconds()
    remote, shots = nil, nil
    if not seconds then
        if scene or words then
            put_away()
            say(world, nil)
            sky.dark()
            running = nil
        end
        sound(nil, nil, 0)
        return
    end
    if not BOXES then
        BOXES, DEVICE = {}, at(set.DEVICE_X, 0, 86)
        for index, box in ipairs(set.BOXES) do BOXES[index] = at(box.x, box.y, box.z) end
        local middle, side, front = at(0, 0, 0), at(0, 1, 0), at(1, 0, 0)
        ASIDE = {x = side.x - middle.x, y = side.y - middle.y}
        AHEAD = {x = front.x - middle.x, y = front.y - middle.y}
    end
    local distance = math.sqrt(motion.distance_squared(viewer, PLACE.point))
    if viewer.z < PLACE.point.z - BELOW_CM then distance = math.huge end
    local start = fireworks.started(look.start, own, seconds * 1000)
    local since = start and seconds - start / 1000 or nil
    if own and seconds * 1000 - own > LOCK_S * 1000 then own = nil end
    stand(world, look, distance, now)
    if distance < SKY_CM then
        -- The models of the set come first, then what flies.
        if not scene or scene.step > 6 then
            if not stocked then
                -- As many parts as fit into a short while.
                local limit, wait = os.clock() + STOCK_S, nil
                repeat stocked, wait = sky.prepare(world, look, PLACE.point, now) until stocked or wait or os.clock() >= limit
            end
            if stocked then find_sounds(world, look, now) end
        end
    elseif distance > SKY_KEEP_CM and not since then
        if stocked then
            sky.release()
            stocked = false
        end
    end
    local course = start and sky.begin(start) or 1
    if since then
        local first, last = sky.span()
        shots = {since = since - COUNTDOWN_S - first, over = since - COUNTDOWN_S - last}
    end
    show_device(since)
    -- The smoke stays a while after the last shot.
    local seen = since and distance < SKY_KEEP_CM and since < COUNTDOWN_S + sky.length() + sky.SMOKE_S
    if seen then sky.tick(since - COUNTDOWN_S, BOXES, ASIDE, AHEAD, viewer, now) elseif running then sky.dark() end
    running = seen
    sound(start, since, distance, course)
    talk(world, context, since, seconds)
    reach(context, since, seconds)
end

-- Seconds since the first and since the last shot of the show, nil without one, and where
-- it is. Below zero they are still to come.
function fireworks.shots()
    if shots then return PLACE.point, shots.since, shots.over end
    return PLACE.point
end

function fireworks.release()
    put_away()
    for _, speaker in pairs(speakers) do ue.destroy(speaker.actor) end
    sky.release()
    fireworks.reset()
end

fireworks.reset()
return fireworks
