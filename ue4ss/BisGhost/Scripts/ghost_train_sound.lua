-- What the train of another player sounds like. The game has one actor per car that
-- mixes the motors, the wheels and the wind from a few numbers; the
-- copies get the same one, so they sound and fade with distance as any train there.
local ue = require("ghost_unreal")
local train = require("ghost_train")
local motion = require("ghost_motion")
local tunnel = require("ghost_horn")
local sound = {}

local ENGINE = "/Game/Blueprints/SoundEngine/SoundEngine_ECS.SoundEngine_ECS_C"
local DOOR = "/Game/Train_Template/Blueprints/Doors/8171_BP_Door_Double_LEVE1.8171_BP_Door_Double_LEVE1_C:door_pass_sound_GEN_VARIABLE"
local HORN_END = "/Game/Monosynth/source/horn/houkacka_end.houkacka_end"
-- The game's own ranges: motors 145 m, doors 11 m, horn 40 m, hiss 16 m. The last two are
-- made for the driver, who is close; on a platform the cab is up to 100 m away.
local MAX_ENGINES = 10
local START_CM, KEEP_CM = 14500, 16000
local DOOR_CM, HISS_CM = 2500, 5000
-- The horn has a range of its own, see ghost_horn; the engine only says from where it is.
local FAR = {horn = 1000000, hiss = 4500, speaker = 1500}
local BELOW_CM = 46                  -- where the game has the motors in a car
local ENGINE_MS = 50
-- Announcements: clear inside, on the platform weaker and through closed doors faint.
local GONG = "/Game/GEN3/STANICE/HLASENI/GONG.GONG"
-- A train out of service is announced in Czech or in English, the game has both. Everything
-- else is only in Czech.
local ENGLISH = {["1002"] = "1004", ["1003"] = "1005"}
local CZECH = {["1004"] = "1002", ["1005"] = "1003"}
local TWICE_MS = 30000
local SAY_CM, SAY_LATE_MS, SAY_LOOK_MS = 3000, 1500, 100
local INSIDE, OPEN, CLOSED = 1, 0.55, 0.2
local HALF_LENGTH_CM, HALF_WIDTH_CM, ABOVE_CM, BELOW_CM = 1020, 160, 350, 100
local SILENT_MS = 1000
local HORN_LOOP_MS = 250
local HORN_LOOK_MS = 200             -- how often a horn out of reach is looked for again
local HORN_END_MS = 1500             -- how long its end sounds
local CLEAR_HZ, DULL_HZ = 19000, 900
local FORWARD, UNIT = {pitch = 0, yaw = 0, roll = 0}, {x = 1, y = 1, z = 1}
local STOPPING, STOPPED = 100, 5     -- cm/s
-- Acceleration of the game's trains that the volume of the motors is made from.
local BRAKING, PULLING = -40, 22.5
-- What says how far a sound is heard. The rest of the settings are not numbers.
local RANGE = {"bAttenuate", "bSpatialize", "DistanceAlgorithm", "AttenuationShape", "FalloffDistance", "dBAttenuationAtMax",
    "NonSpatializedRadiusStart", "StereoSpread", "bEnableReverbSend"}

-- What else is heard in the driven car: the bits of the sender (``CAB_SOUNDS`` of live.py),
-- the component of the game, its recording when it has more of them and how it starts and ends.
-- Those that last sound as long as their bit is there.
local AIR = "/Game/Monosynth/source/air/"
local CAB_CM, CRASH_CM = 2500, 5000
local CAB = {
    {bit = 1, name = "ARSalert", lasts = true},
    {bit = 2, name = "bzucak_aler", lasts = true, rise = 0.3, fall = 0.3},
    {bit = 4, name = "hasler_bern", lasts = true},
    {bit = 8, name = "air", wave = "/Game/Monosynth/source/SemiTruckAirBrakes_BW_20363.SemiTruckAirBrakes_BW_20363", loud = 3, lasts = true, rise = 1, fall = 0.5},
    {bit = 16, name = "air", wave = AIR .. "Sound_air_suction_loop.Sound_air_suction_loop", loud = 1, lasts = true, rise = 1, fall = 0.5},
    {bit = 32, name = "air", wave = AIR .. "Sound_air_release_loop.Sound_air_release_loop", loud = 1, lasts = true, rise = 1, fall = 0.5},
    {bit = 4096, name = "air", wave = AIR .. "Sound_air_suction_loop.Sound_air_suction_loop", loud = 2, lasts = true, rise = 1, fall = 0.5},
    {bit = 64, name = "crash_sound", range = CRASH_CM},
    {bit = 128, name = "lever_sound"},
    {bit = 256, name = "pneumatic_lever_sound", wave = AIR .. "pneumatic_lever_click.pneumatic_lever_click"},
    {bit = 2048, name = "pneumatic_lever_sound", wave = AIR .. "pneumatic_lever_click_inverse.pneumatic_lever_click_inverse", from = 0.05},
    {bit = 512, name = "button_press", from = 0.2},
    {bit = 1024, name = "sitdown_sound", from = 0.2, start = 0.3},
}
-- The game has a place at every switch where the wheels rattle; each car does it when it
-- gets there, a wagon only when it moves.
local SWITCH, SWITCH_DEPOT = "Rint_vyhysound_C", "/Game/Monosynth/vyhybka_tracks_depo.vyhybka_tracks_depo"
local SWITCH_CM, SWITCH_LOOK_MS, SWITCH_AGAIN_MS = 4500, 50, 60000
local SWITCH_SIDE_CM, SWITCH_HEIGHT_CM = 200, 300

local retry, heard, places = {}, {}, {}

local function due(key, now)
    if now < (retry[key] or 0) then return false end
    retry[key] = now + 5000
    return true
end

local function clamp(value, low, high) return math.max(low, math.min(high, value)) end

-- The sender's [speed cm/s, volume of the motors, braking, turning, horn, hiss, cab]. A sender
-- with an older version has only the speed; the rest follows from its changes.
function sound.read(ghost, numbers, now)
    local speed = numbers and tonumber(numbers[1])
    if not speed or speed == 1e9 then ghost.noise = nil return end
    local old = ghost.noise
    local noise = {speed = math.abs(speed), at = now, change = 0}
    local function value(index)
        local number = tonumber(numbers[index])
        return number ~= 1e9 and number or nil
    end
    noise.load, noise.brake, noise.turning, noise.horn = value(2), value(3), value(4), value(5) == 1
    noise.hiss, noise.cab = value(6), math.tointeger(value(7))
    if not noise.load then
        -- Measured over a third of a second, a single step would only be noise.
        local from = old and old.from or noise
        noise.from, noise.change = from, old and old.change or 0
        if now - from.at >= 300 then
            noise.change = noise.change * 0.5 + 0.5 * clamp((noise.speed - from.speed) * 1000 / (now - from.at), BRAKING, PULLING)
            noise.from = {speed = noise.speed, at = now}
        end
        noise.load = clamp(math.abs((noise.change - BRAKING) / (PULLING - BRAKING) * 2 - 1), 0.25, 1)
        noise.brake = noise.change
    end
    ghost.noise = noise
end

-- Everybody hears it in the language of their own game, whichever one the driver has.
local function translated(code)
    local library = ue.object("/Script/Engine.Default__KismetInternationalizationLibrary")
    local language = library and ue.result(library, "GetCurrentLanguage")
    pcall(function() language = language:ToString() end)
    if type(language) == "string" and language:sub(1, 2) == "en" then return ENGLISH[code] or code end
    return CZECH[code] or code
end

-- ``said`` is the name of the recording in the game and when it began. What plays while
-- the player comes into the game is left out, it would start from its beginning.
function sound.hear(ghost, said, now)
    local code, began = type(said) == "table" and said[1], type(said) == "table" and said[2] or 0
    if ghost.said ~= nil and began ~= ghost.said and type(code) == "string" then
        local own = translated(code)
        local both = ghost.language
        -- The same in the other language right after it would be heard twice.
        if not (both and both.own == own and both.code ~= code and now - both.at < TWICE_MS) then
            ghost.saying = {code = own, at = now}
        end
        if ENGLISH[code] or CZECH[code] then ghost.language = {own = own, code = code, at = now} end
    end
    ghost.said = began
end

local function silence(slot)
    if not slot.engine then return end
    ue.destroy(slot.engine)
    slot.engine, slot.engine_at = nil, nil
end

local function start_engine(world, slot, details, now)
    if not due("engine", now) then return end
    local class = ue.object(ENGINE)
    local actor = class and ue.result(world, "SpawnActor", class, ue.xyz(slot.pose.point), ue.pyr(slot.pose.rotation))
    if not ue.valid(actor) then return end
    retry.engine = nil
    ue.call(actor, "SetActorEnableCollision", false)
    if not ue.attach(actor, slot.actor, {point = {x = 0, y = 0, z = -BELOW_CM}}) then
        -- It would stay behind and roar at one place.
        ue.destroy(actor)
        retry.engine = now + 5000
        return
    end
    if details.class ~= "BP_Train_Master_TM_NewOVRDRW_V2_C" then
        -- The 81-71 also hums while it stands. The game asks for the type sooner than
        -- it can be set here.
        pcall(function() actor.Type = 1 end)
        ue.call(ue.get(actor, "static_noise"), "Play", 0)
    end
    slot.engine = actor
    return true
end

local function run(slot, noise)
    pcall(function()
        slot.engine.Speed, slot.engine.AdjustVolume = noise.speed, noise.load
        slot.engine.Turning, slot.engine.brake_pwr = noise.turning or 0, noise.brake or 0
    end)
    ue.call(slot.engine, "custom_tick")
end

-- A sound of the car, set as ``template`` in the game's own one. It is a part of the
-- car, so it moves with it and ends with it.
local function voice(slot, key, template, point)
    slot.voices = slot.voices or {}
    local component = slot.voices[key]
    if component ~= nil then return ue.valid(component) and component or nil end
    if not ue.valid(template) then return nil end
    local class = ue.object("/Script/Engine.AudioComponent")
    component = class and ue.result(slot.actor, "AddComponentByClass", class, false,
        {Rotation = ue.IDENTITY.Rotation, Translation = ue.xyz(point), Scale3D = ue.IDENTITY.Scale3D}, false)
    if not ue.valid(component) then slot.voices[key] = false return nil end
    local ready = pcall(function()
        local from, to = template.AttenuationOverrides, component.AttenuationOverrides
        for _, name in ipairs(RANGE) do to[name] = from[name] end
        to.AttenuationShapeExtents.X = from.AttenuationShapeExtents.X
        if key == "speaker" then to.AttenuationShapeExtents.X = 1000 end
        to.FalloffDistance = FAR[key:match("^%a+")] or from.FalloffDistance
        component.bOverrideAttenuation = true
    end)
    -- Without its range it would be heard all over the city.
    slot.voices[key] = ready and component or false
    if not ready then return nil end
    ue.call(component, "SetSound", ue.get(template, "Sound"))
    ue.call(component, "SetVolumeMultiplier", tonumber(ue.get(template, "VolumeMultiplier")) or 1)
    return component
end

local function place_of(template)
    return motion.point(ue.get(template, "RelativeLocation")) or {x = 0, y = 0, z = 0}
end

-- Where the horn is, and a place before it. The driver is in the front cab.
local function front_of(slot, place)
    local car = {point = slot.pose.point, rotation = slot.pose.rotation, scale = UNIT}
    return ue.compose_pose(car, place, FORWARD, UNIT).point,
        ue.compose_pose(car, {x = place.x + 1000, y = place.y, z = place.z}, FORWARD, UNIT).point
end

-- One hoot or one echo of it: the beginning, the held part and the end.
local function hoot(slot, layer, name, entry, loop, now, highest)
    local first, second = voice(slot, "horn" .. name, entry, place_of(entry)), voice(slot, "horn_loop" .. name, loop, place_of(loop))
    local function dull(component)
        pcall(function()
            -- The functions of the engine for this do nothing; it is read when it starts to play.
            component.bEnableLowPassFilter = highest < CLEAR_HZ
            component.LowPassFilterFrequency = highest
        end)
    end
    local change = layer.queue[1]
    if change and now >= change.at then
        table.remove(layer.queue, 1)
        dull(first)
        if change.down then
            layer.began = now
            ue.call(first, "SetSound", ue.get(entry, "Sound"))
            ue.call(first, "Play", 0)
        else
            if layer.loop then ue.call(second, "FadeOut", 0.15, 0, 0) end
            layer.began, layer.loop, layer.ended = nil, nil, now
            ue.call(first, "SetSound", ue.object(HORN_END))
            ue.call(first, "Play", 0)
        end
    elseif layer.began and not layer.loop and now - layer.began >= HORN_LOOP_MS then
        layer.loop = true
        dull(second)
        ue.call(first, "FadeOut", 0.22, 0, 0)
        ue.call(second, "FadeIn", 0.15, 1, 0, 0)
    end
    return first, second
end

local function horn(slot, details, pressed, now, point)
    local state = slot.horn
    if not state and not (pressed and point and slot.pose and now >= (slot.horn_look or 0)) then return end
    local entry, loop = train.component(details.class, "houkacka_entry"), train.component(details.class, "houkacka_loop")
    local memory = state or {layers = {}}
    if point and slot.pose then
        local source, ahead = front_of(slot, place_of(entry))
        memory.loud, memory.highest, memory.echo = tunnel.heard(source, ahead, point, now, memory)
    end
    if not state then
        if not memory.loud then slot.horn_look = now + HORN_LOOK_MS return end
        state, slot.horn = memory, memory
        state.layers[1] = {name = "", loud = 1, delay = 0, queue = {}}
        for index = 1, memory.echo > 0 and #tunnel.ECHOES or 0 do
            local delay, loud = tunnel.echo(index)
            state.layers[index + 1] = {name = tostring(index), loud = loud, delay = delay, queue = {}, echo = true}
        end
    end
    pressed = pressed == true
    local changed = pressed ~= (state.pressed or false)
    state.pressed = pressed
    local busy = pressed
    for _, layer in ipairs(state.layers) do
        if changed then layer.queue[#layer.queue + 1] = {at = now + layer.delay, down = pressed} end
        if layer.began or layer.queue[1] and now >= layer.queue[1].at then
            local first, second = hoot(slot, layer, layer.name, entry, loop, now, state.highest or DULL_HZ)
            layer.first, layer.second = first or layer.first, second or layer.second
        end
        busy = busy or layer.queue[1] ~= nil or layer.began ~= nil or now - (layer.ended or 0) < HORN_END_MS
        local loud = (state.loud or 0) * layer.loud * (layer.echo and state.echo or 1)
        for component, template in pairs({[layer.first or 1] = entry, [layer.second or 2] = loop}) do
            if type(component) ~= "number" then
                ue.call(component, "SetVolumeMultiplier", (tonumber(ue.get(template, "VolumeMultiplier")) or 1) * loud)
            end
        end
    end
    if not busy then slot.horn = nil end
end

local function doors(slot, details, distance)
    for _, side in ipairs({"left_door", "right_door"}) do
        local open = details[side] == true
        local before = slot[side .. "_heard"]
        slot[side .. "_heard"] = open
        if before ~= nil and before ~= open and distance < DOOR_CM ^ 2 then
            local seen, template = {}, ue.object(DOOR)
            for _, leaf in ipairs(slot.odds) do
                local point = leaf.door and leaf.door.door == side and leaf.door.pose.point
                local key = point and math.floor(point.x / 100)
                -- Both leaves of a door make one sound.
                if key and not (seen[key] or seen[key - 1] or seen[key + 1]) then
                    seen[key] = true
                    local component = voice(slot, side .. key, template, point)
                    ue.call(component, "SetFloatParameter", FName("OZ"), open and 0 or 1)
                    ue.call(component, "Play", open and 0 or 1)
                end
            end
        end
    end
end

-- The air of the brakes when the train comes to a stop and, higher, when the parking
-- brake lets it go. The sender says when; without that only the stop is known.
local function hiss(slot, details, noise, distance)
    local pitch
    if noise.hiss then
        pitch, slot.hiss = noise.hiss ~= (slot.hiss or noise.hiss) and noise.hiss > 0 and noise.hiss or nil, noise.hiss
    else
        if noise.speed > STOPPING then slot.moved = true end
        if slot.moved and noise.speed <= STOPPED then slot.moved, pitch = nil, 0.8 + 0.6 * math.random() end
    end
    if not pitch then return end
    if distance > HISS_CM ^ 2 then return end
    local template = train.component(details.class, "hiss")
    local component = voice(slot, "hiss", template, place_of(template))
    ue.call(component, "SetPitchMultiplier", pitch)
    ue.call(component, "Play", 0)
end

local function cab(slot, details, mask, distance)
    local before = slot.cab
    slot.cab = mask
    if not before and mask == 0 then return end
    slot.cab_on = slot.cab_on or {}
    for _, item in ipairs(CAB) do
        local on, near = mask & item.bit ~= 0, distance < (item.range or CAB_CM) ^ 2
        local key = "cab_" .. item.name .. item.bit
        local start = on and near and (item.lasts and not slot.cab_on[key]
            or not item.lasts and before and before & item.bit == 0)
        if start then
            local template = train.component(details.class, item.name)
            local component = voice(slot, key, template, place_of(template))
            local wave = item.wave and ue.object(item.wave)
            if component and (wave or not item.wave) then
                slot.cab_on[key] = item.lasts or nil
                if wave then ue.call(component, "SetSound", wave) end
                if item.loud then ue.call(component, "SetVolumeMultiplier", item.loud) end
                if item.start then ue.call(component, "SetFloatParameter", FName("start"), item.start) end
                if item.rise then ue.call(component, "FadeIn", item.rise, 1, 0, 0)
                else ue.call(component, "Play", item.from or 0) end
            end
        elseif slot.cab_on[key] and not (on and near) then
            slot.cab_on[key] = nil
            local component = slot.voices[key]
            if item.fall then ue.call(component, "FadeOut", item.fall, 0, 0) else ue.call(component, "Stop") end
        end
    end
end

local function switch_places(now)
    -- Again after a while, a part of the map may have come later.
    if places.list and (places.again or now - places.at < SWITCH_AGAIN_MS) then return places.list end
    if not due("switches", now) then return places.list or {} end
    local list = {}
    for _, actor in ipairs(ue.find_all(SWITCH)) do
        local point = ue.valid(actor) and motion.point(ue.result(actor, "K2_GetActorLocation"))
        if point then list[#list + 1] = {point = point, depot = ue.get(actor, "depo?") == true} end
    end
    places.again = places.list ~= nil and #list > 0
    places.list, places.at = #list > 0 and list or nil, now
    return list
end

local function rattle(slot, details, noise, now, distance)
    if distance > SWITCH_CM ^ 2 or not slot.pose then slot.over = nil return end
    if now < (slot.over_at or 0) then return end
    slot.over_at = now + SWITCH_LOOK_MS
    local pose, before, over = slot.pose, slot.over, {}
    local a = math.rad(pose.rotation.yaw)
    local cos, sin = math.cos(a), math.sin(a)
    local reached
    for index, place in ipairs(switch_places(now)) do
        local dx, dy = place.point.x - pose.point.x, place.point.y - pose.point.y
        if math.abs(dx * cos + dy * sin) <= HALF_LENGTH_CM and math.abs(dy * cos - dx * sin) <= SWITCH_SIDE_CM
            and math.abs(place.point.z - pose.point.z) <= SWITCH_HEIGHT_CM then
            over[index] = true
            if before and not before[index] then reached = place end
        end
    end
    slot.over = over
    if not reached or noise.speed <= 80 then return end
    local template = train.component(details.class, "vyhybka_tracks")
    local component = voice(slot, "switch", template, place_of(template))
    if not component then return end
    ue.call(component, "SetSound", reached.depot and ue.object(SWITCH_DEPOT) or ue.get(template, "Sound"))
    ue.call(component, "SetFloatParameter", FName("speed"), noise.speed)
    ue.call(component, "Play", 0)
end

-- The game keeps all its recordings loaded and plays copies of them, so the original is
-- free. It can sound only in one place at a time, which is the car next to the listener.
local function recording_of(code)
    if code == "GONG" then return ue.object(GONG) end
    local found
    pcall(function()
        local manager = FindFirstOf("BP_HLASIC_MANAGER_C")
        if not ue.valid(manager) then return end
        manager.importedSounds:ForEach(function(name, wave)
            if name:get():ToString() == code then found = wave:get() end
        end)
    end)
    return ue.valid(found) and found or nil
end

-- How loud the announcements in the car are for somebody at ``point``.
local function loudness(slot, details, point)
    local pose = slot.pose
    local a, dx, dy, dz = math.rad(pose.rotation.yaw), point.x - pose.point.x, point.y - pose.point.y, point.z - pose.point.z
    local along, across = dx * math.cos(a) + dy * math.sin(a), dy * math.cos(a) - dx * math.sin(a)
    if math.abs(along) <= HALF_LENGTH_CM and math.abs(across) <= HALF_WIDTH_CM and dz <= ABOVE_CM and dz >= -BELOW_CM then return INSIDE end
    return (details.left_door == true or details.right_door == true) and OPEN or CLOSED
end

local function announce(candidate, point, now)
    local ghost, slot, details = candidate.ghost, candidate.slot, candidate.details
    local saying, template = ghost.saying, train.component(details.class, "Hlasic")
    if saying then
        ghost.saying = nil
        if now - saying.at > SAY_LATE_MS or candidate.distance > SAY_CM ^ 2 then return end
        local wave = recording_of(saying.code)
        local component = wave and voice(slot, "speaker", template, place_of(template))
        if not component then return end
        -- Its car may have been another one a while ago.
        if ue.valid(ghost.speaker) then ue.call(ghost.speaker, "Stop") end
        ghost.speaker, ghost.speaker_slot, ghost.speaker_at = component, slot, 0
        ue.call(component, "SetSound", wave)
    end
    local own = ghost.speaker_slot
    if own and point and own.pose and now >= ghost.speaker_at and ue.valid(ghost.speaker) then
        ghost.speaker_at = now + SAY_LOOK_MS
        ue.call(ghost.speaker, "SetVolumeMultiplier", (tonumber(ue.get(template, "VolumeMultiplier")) or 1)
            * loudness(own, details, point))
    end
    if saying then ue.call(ghost.speaker, "Play", 0) end
end

-- ``cars`` are sorted by distance, ``point`` is where the player listens.
function sound.tick(world, cars, now, point)
    local engines, spawned, present, announced = 0, false, {}, {}
    for _, candidate in ipairs(cars) do
        local slot, details = candidate.slot, candidate.details
        if slot then
            present[slot] = true
            local noise = candidate.ghost.noise
            -- Nothing new from the player: their train may not roar or hoot on.
            if noise and now - noise.at > SILENT_MS then noise = nil end
            local limit = slot.engine and KEEP_CM or START_CM
            if noise and engines < MAX_ENGINES and candidate.distance < limit ^ 2 then
                engines = engines + 1
                if slot.engine and not ue.valid(slot.engine) then slot.engine = nil end
                if not slot.engine and not spawned then spawned = start_engine(world, slot, details, now) end
                if slot.engine and now >= (slot.engine_at or 0) then
                    slot.engine_at = now + ENGINE_MS
                    run(slot, noise)
                end
            else
                silence(slot)
            end
            horn(slot, details, noise ~= nil and noise.horn and details.possessed, now, point)
            doors(slot, details, candidate.distance)
            if not announced[candidate.ghost] then
                announced[candidate.ghost] = true
                announce(candidate, point, now)
            end
            cab(slot, details, details.possessed and noise and noise.cab or 0, candidate.distance)
            if noise then
                hiss(slot, details, noise, candidate.distance)
                rattle(slot, details, noise, now, candidate.distance)
            end
        end
    end
    -- Cars too far to be drawn are not among them any more.
    for slot in pairs(heard) do
        if not present[slot] then sound.drop(slot) end
    end
    heard = present
end

function sound.drop(slot)
    silence(slot)
    for _, component in pairs(slot.voices or {}) do
        if ue.valid(component) then ue.call(component, "Stop") end
    end
    slot.horn_look, slot.cab, slot.cab_on, slot.over, slot.over_at = nil, nil, nil, nil, nil
    slot.horn, slot.moved, slot.hiss, slot.left_door_heard, slot.right_door_heard = nil, nil, nil, nil, nil
    heard[slot] = nil
end

function sound.reset()
    retry, heard, places = {}, {}, {}
end

return sound
