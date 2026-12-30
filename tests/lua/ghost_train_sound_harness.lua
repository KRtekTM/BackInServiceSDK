-- The trains of other players are heard: motors, horn and doors.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path
FName = function(name) return name end

local function object(name, fields)
    local item = fields or {}
    function item:IsValid() return not self.dead end
    function item:GetAddress() return tostring(self) end
    function item:GetFullName() return "Object /Game/" .. name end
    return item
end

local engines, voices, attached = {}, {}, true
local templates, assets = {}, {}
local function asset(path)
    assets[path] = assets[path] or object(path, {name = path:match("([^/%.]+)$")})
    return assets[path]
end
local function template(path)
    local name = path:match(":(.+)_GEN_VARIABLE$")
    templates[name] = templates[name] or object(path, {VolumeMultiplier = 0.8, Sound = asset("/Game/" .. name),
        RelativeLocation = {X = 900, Y = 0, Z = 50}, AttenuationOverrides = {bAttenuate = true, bSpatialize = true, DistanceAlgorithm = 0,
            AttenuationShape = 0, FalloffDistance = 1234, dBAttenuationAtMax = -60, NonSpatializedRadiusStart = 0, StereoSpread = 200,
            bEnableReverbSend = true, AttenuationShapeExtents = {X = 150}}})
    return templates[name]
end
local language = "cs"
local library = object("library", {GetCurrentLanguage = function() return {ToString = function() return language end} end})
StaticFindObject = function(path)
    if path:find("KismetInternationalization", 1, true) then return library end
    return path:find("_GEN_VARIABLE", 1, true) and template(path) or asset(path)
end
local function add_component(actor, class, _, transform)
    assert(class.name == "AudioComponent")
    local item = object("voice", {actor = actor, point = transform.Translation, plays = 0, AttenuationOverrides = {AttenuationShapeExtents = {}}})
    local function begin(self)
        assert(self.bOverrideAttenuation and (self.AttenuationOverrides.FalloffDistance == (self.far or 1234)) and self.AttenuationOverrides.AttenuationShapeExtents.X == (self.far == 1500 and 1000 or 150),
            "heard all over the city")
        self.on, self.plays = true, self.plays + 1
    end
    function item:SetSound(wave)
        self.wave = wave.name
        self.far = wave.name:find("houkacka") and 1000000 or wave.name == "hiss" and 4500 or (wave.name == "GONG" or wave.name:find("^say")) and 1500 or nil
    end
    function item:SetVolumeMultiplier(value) self.volume = value end
    function item:SetPitchMultiplier(value) self.pitch = value end
    function item:SetFloatParameter(name, value) self[name] = value end
    function item:Play(from) self.from = from begin(self) end
    function item:FadeIn() begin(self) end
    function item:FadeOut() self.on = false end
    function item:Stop() self.on = false end
    voices[#voices + 1] = item
    return item
end
local world = object("world")
function world:SpawnActor(class)
    assert(class.name == "SoundEngine_ECS_C")
    local actor = object("engine", {ticks = 0, RootComponent = object("root"), static_noise = object("noise")})
    function actor.static_noise:Play() actor.hums = true end
    function actor:SetActorEnableCollision() end
    function actor.RootComponent:SetMobility() end
    function actor.RootComponent:K2_SetRelativeLocationAndRotation() end
    function actor:K2_AttachToActor(parent) self.parent = parent return attached end
    function actor:K2_DestroyActor() self.dead = true end
    function actor:custom_tick() self.ticks = self.ticks + 1 end
    engines[#engines + 1] = actor
    return actor
end

local sound = require("ghost_train_sound")
local now = 100000
local ghost = {id = "a"}
local function car(index, distance)
    return {ghost = ghost, distance = distance ^ 2,
        slot = {actor = object("car", {RootComponent = object("root"), AddComponentByClass = add_component}), pose = {point = {x = 0, y = 0, z = 0}, rotation = {pitch = 0, yaw = 0, roll = 0}}, odds = {}},
        details = {class = "BP_Train_8171_C", possessed = index == 1, left_door = false, right_door = false}}
end
local cars = {}
for index = 1, 12 do cars[index] = car(index, index * 500) end
local numbers = {1200, 0.7, -12.5, 0.3, 0}
local listener = {x = 0, y = 400, z = 100}
local function tick(ms, quiet)
    for _ = 1, math.ceil((ms or 16) / 16) do
        now = now + 16
        if not quiet then sound.read(ghost, numbers, now) end
        sound.tick(world, cars, now, listener)
    end
end
local function running()
    local count = 0
    for _, engine in ipairs(engines) do if not engine.dead then count = count + 1 end end
    return count
end
local function on(wave)
    local count = 0
    for _, item in ipairs(voices) do if item.on and item.wave == wave then count = count + 1 end end
    return count
end

tick(16)
assert(running() == 1, "one new engine in a frame")
tick(480)
assert(running() == 10, "only the nearest cars")
local engine = cars[1].slot.engine
assert(engine.Speed == 1200 and engine.AdjustVolume == 0.7 and engine.brake_pwr == -12.5 and engine.Turning == 0.3)
assert(engine.parent == cars[1].slot.actor and not cars[11].slot.engine)
assert(engine.Type == 1 and engine.hums, "the 81-71 hums, Ečs does not")
local before = engine.ticks
tick(1600)
assert(engine.ticks - before <= 1600 / 50 and engine.ticks - before > 15, "not in every frame")
assert(#voices == 0, "doors that were closed all the time are silent")

local tunnel, asked = require("ghost_horn"), 0
local loud, highest, echo = 1, 20000, 0
local heard = tunnel.heard
tunnel.heard = function(source, ahead, point)
    asked = asked + 1
    assert(source.x == 900 and ahead.x == 1900 and point == listener, "it is at the front")
    return loud, highest, echo
end

-- The horn: its beginning, the held part, its end. Only the driven cab has it.
numbers[5] = 1
tick(16)
assert(#voices == 2 and on("houkacka_entry") == 1 and on("houkacka_loop") == 0 and voices[1].point.X == 900 and voices[1].volume == 0.8)
assert(voices[1].actor == cars[1].slot.actor)
tick(1000)
assert(on("houkacka_entry") == 0 and on("houkacka_loop") == 1 and voices[2].plays == 1)
numbers[5] = 0
tick(16)
assert(on("houkacka_loop") == 0 and on("houkacka_end") == 1)
numbers[5] = 1
tick(100)
numbers[5] = 0
tick(16)
assert(on("houkacka_end") == 1 and voices[2].plays == 1 and #voices == 2, "a short tap, by the same two speakers")

-- The connection drops while it hoots: silence, and the engines too.
numbers[5] = 1
tick(500)
assert(on("houkacka_loop") == 1)
tick(1200, true)
assert(on("houkacka_loop") == 0 and running() == 0)
numbers[5] = 0
tick(500)
assert(running() == 10)

-- How it sounds is said by ghost_horn; it stays as long as anything of it is heard.
loud = nil
tick(2000)
asked = 0
local played = voices[1].plays
numbers[5] = 1
tick(1000)
assert(voices[1].plays == played and asked >= 4 and asked <= 6, "not looked for in every frame")
loud, highest, echo = 0.5, 3000, 0
tick(200)
assert(voices[1].plays == played + 1 and voices[1].bEnableLowPassFilter and voices[1].LowPassFilterFrequency == 3000)
assert(voices[1].volume == 0.4 and #voices == 2, "no echo in the open")
tick(300)
assert(on("houkacka_loop") == 1 and voices[2].LowPassFilterFrequency == 3000)
loud = 0.25
tick(16)
assert(voices[2].volume == 0.2, "it follows the train")
numbers[5] = 0
tick(16)
assert(on("houkacka_loop") == 0 and on("houkacka_end") == 1)
tick(3000)

-- In the tunnel it comes three times more, always weaker.
loud, highest, echo = 1, 20000, 0.2
numbers[5] = 1
tick(100)
numbers[5] = 0
tick(50)
assert(#voices == 2 and voices[1].bEnableLowPassFilter == false)
tick(100)
assert(#voices == 4 and math.abs(voices[3].volume - 0.8 * 0.2) < 1e-9 and voices[3].wave == "houkacka_entry")
tick(1000)
assert(#voices == 8 and voices[7].volume < voices[5].volume and voices[5].volume < voices[3].volume and voices[7].wave == "houkacka_end")
tick(2000)
asked = 0
tick(500)
assert(asked == 0, "over")
loud, highest, echo = 1, 20000, 0

-- Doors: one sound for both leaves, near cars only.
local function leaf(x) return {door = {door = "left_door", pose = {point = {x = x, y = -135, z = 0}}}} end
for _, item in ipairs(cars) do item.slot.odds = {leaf(-600), leaf(-600), leaf(600), leaf(610)} end
for _, item in ipairs(cars) do item.details.left_door = true end
tick(100)
assert(on("door_pass_sound") == 8, "two doors of the four cars up to 25 m")
assert(voices[#voices].OZ == 0 and voices[#voices].from == 0)
local count = #voices
for _, item in ipairs(cars) do item.details.left_door = false end
tick(100)
assert(#voices == count and voices[count].OZ == 1 and voices[count].from == 1 and voices[count].plays == 2)

-- The air of the brakes, once when the train stops.
numbers[1] = 60
tick(100)
assert(on("hiss") == 0)
numbers[1] = 0
tick(100)
assert(on("hiss") == 10, "cars up to 50 m")
count = #voices
tick(1000)
assert(#voices == count and voices[count].plays == 1)

-- A newer sender says itself when the air sounds: at a stop and, higher, at the start.
numbers[6] = 0
tick(100)
for _, item in ipairs(voices) do if item.wave == "hiss" then item.on = false end end
numbers[6] = 2
tick(100)
assert(on("hiss") == 10 and voices[count].pitch == 2 and voices[count].plays == 2, "the brake lets go before the train moves")
tick(1000)
numbers[6] = 0
tick(100)
assert(voices[count].plays == 2)
numbers[6] = 1.1
tick(100)
assert(voices[count].plays == 3 and voices[count].pitch == 1.1)
numbers[1] = 60
tick(100)
numbers[1] = 0
tick(100)
assert(voices[count].plays == 3, "not twice for one stop")
numbers[6] = nil

-- The driver hoots at the other end of the platform and is heard there.
cars[1].details.possessed, cars[6].details.possessed, cars[6].distance = false, true, 9000 ^ 2
numbers[5] = 1
tick(400)
assert(on("houkacka_loop") == 1, "90 m away")
numbers[5] = 0
tick(16)
cars[1].details.possessed, cars[6].details.possessed, cars[6].distance = true, false, 3000 ^ 2

-- Announcements: the recording of the listener's own game, in the car next to them.
local waves = {["1003"] = object("wave", {name = "say1003"}), ["401"] = object("wave", {name = "say401"})}
local manager = object("manager", {importedSounds = {}})
function manager.importedSounds:ForEach(each)
    for code, wave in pairs(waves) do
        each({get = function() return {ToString = function() return code end} end}, {get = function() return wave end})
    end
end
FindFirstOf = function(name) return name == "BP_HLASIC_MANAGER_C" and manager or nil end
local function speaker() for _, item in ipairs(voices) do if item.wave == "GONG" or item.wave:find("^say") then return item end end end
sound.hear(ghost, {"1003", 5000}, now)
tick(100)
assert(not speaker(), "what plays when the player comes is left out")
sound.hear(ghost, {"1003", 5000}, now)
tick(100)
assert(not speaker(), "and the same message again starts nothing")
sound.hear(ghost, {"GONG", 9000}, now)
tick(100)
local said = speaker()
assert(said and said.on and said.wave == "GONG" and said.plays == 1 and said.actor == cars[1].slot.actor)
local closed = said.volume
cars[1].details.right_door = true
tick(200)
local open = said.volume
listener = {x = 300, y = 50, z = 100}
tick(200)
assert(closed < open and open < said.volume and said.volume == 0.8, "behind closed doors, at open ones, inside")
sound.hear(ghost, {"401", 10500}, now)
tick(100)
assert(said.wave == "say401" and said.plays == 2 and on("say401") == 1, "one after another by one speaker")
sound.hear(ghost, {"unknown", 12000}, now)
tick(100)
assert(said.plays == 2, "a recording this game does not have")
-- Heard on time only, and not from far away.
sound.hear(ghost, {"1003", 13000}, now - 5000)
tick(100)
for _, item in ipairs(cars) do item.distance = item.distance + 1e9 end
sound.hear(ghost, {"1003", 14000}, now)
tick(100)
for _, item in ipairs(cars) do item.distance = item.distance - 1e9 end
tick(100)
assert(said.plays == 2)
-- Everybody in the language of their own game: Czech here, then English. When the driver's
-- game says it in both, it is heard once.
local function heard_as(code, wait)
    local listening = {said = 0}
    sound.hear(listening, {code, 1}, now)
    return listening.saying and listening.saying.code, listening
end
assert(heard_as("1005") == "1003" and heard_as("1004") == "1002" and heard_as("1003") == "1003" and heard_as("401") == "401")
language = "en-GB"
assert(heard_as("1003") == "1005" and heard_as("1002") == "1004" and heard_as("1005") == "1005" and heard_as("401") == "401")
language = "de"
local own, listening = heard_as("1005")
assert(own == "1003", "what is not in the language is in Czech")
listening.saying = nil
sound.hear(listening, {"1003", 2}, now + 11000)
assert(not listening.saying, "not twice")
sound.hear(listening, {"1003", 3}, now + 20000)
assert(listening.saying and listening.saying.code == "1003", "but the same one said again is")
language = "cs"

-- An older version announces nothing, a newer one that has not yet does later.
local other = {}
sound.hear(other, nil, now)
assert(not other.saying)
sound.hear(other, {"401", 20000}, now)
assert(other.saying and other.saying.code == "401")
listener = {x = 0, y = 400, z = 100}

-- A train that is gone takes its sounds along, whether removed or only too far.
local gone = table.remove(cars, 1)
engine = gone.slot.engine
tick(16)
assert(engine.dead and not gone.slot.engine)
numbers[5], cars[1].details.possessed = 1, true
tick(400)
assert(on("houkacka_loop") == 1)
engine = cars[1].slot.engine
sound.drop(cars[1].slot)
assert(engine.dead and on("houkacka_loop") == 0)
table.remove(cars, 1)

-- An older version sends the speed only: louder when it speeds up, brakes known too.
ghost.noise, numbers = nil, {0, 1e9, 1e9, 1e9, 1e9}
tick(1000)
assert(ghost.noise.load < 0.3 and ghost.noise.brake == 0 and not ghost.noise.horn)
for _ = 1, 200 do numbers[1] = numbers[1] + 0.32 tick(16) end
assert(ghost.noise.load > 0.8 and ghost.noise.brake > 15)
for _ = 1, 100 do numbers[1] = numbers[1] - 0.6 tick(16) end
assert(ghost.noise.load > 0.8 and ghost.noise.brake < -30)
-- And one without any speed is silent, as before.
numbers = nil
tick(16)
assert(running() == 0)

-- An engine that cannot be hung on its car would roar at one place.
numbers, attached = {0, 0.3, 0, 0, 0}, false
tick(500)
assert(running() == 0 and #engines < 60)

-- The Ečs asks for no hum.
attached, cars = true, {car(1, 500)}
cars[1].details.class = "BP_Train_Master_TM_NewOVRDRW_V2_C"
now = now + 6000
tick(100)
assert(cars[1].slot.engine and not cars[1].slot.engine.hums and cars[1].slot.engine.Type == nil)

-- What else sounds in the driven cab: loops last with their bit, clicks come once.
sound.reset()
attached, cars, voices, ghost.noise = true, {car(1, 500), car(2, 1000)}, {}, nil
numbers = {0, 0.3, 0, 0, 0, 0, 1 + 128}
tick(100)
assert(on("ARSalert") == 1 and on("lever_sound") == 0, "a click from before the player came is left out")
assert(voices[1].actor == cars[1].slot.actor, "in the driven car only")
tick(1000)
assert(voices[1].plays == 1, "it rings on, it does not start again")
numbers[7] = 0
tick(50)
assert(on("ARSalert") == 0)
numbers[7] = 128
tick(300)
assert(on("lever_sound") == 1 and voices[2].plays == 1)
numbers[7] = 0
tick(50)
numbers[7] = 128 + 1024 + 2048
tick(300)
assert(voices[2].plays == 2 and on("ecs_sitdown_sound1") + on("sitdown_sound") == 1 and on("pneumatic_lever_click_inverse") == 1)
-- The air: another recording with another loudness.
numbers[7] = 16
tick(100)
assert(on("Sound_air_suction_loop") == 1 and voices[#voices].volume == 1)
numbers[7] = 4096
tick(100)
assert(on("Sound_air_suction_loop") == 1 and voices[#voices].volume == 2)
numbers[7] = 32
tick(100)
assert(on("Sound_air_suction_loop") == 0 and on("Sound_air_release_loop") == 1)
-- Nothing rings on when the player is gone, too far or an older version is there.
numbers[7] = 1 + 32
tick(100)
cars[1].distance = 6000 ^ 2
tick(100)
assert(on("ARSalert") == 0 and on("Sound_air_release_loop") == 0)
cars[1].distance = 500 ^ 2
tick(100)
assert(on("ARSalert") == 1)
tick(1200, true)
assert(on("ARSalert") == 0 and on("Sound_air_release_loop") == 0, "the connection dropped")
numbers[7] = 1e9
tick(100)
assert(on("ARSalert") == 0)

-- The rattle of the switches: each car when it gets to the place, on its own track only.
local function switch(x, y, z, depot)
    return object("switch", {["depo?"] = depot, K2_GetActorLocation = function() return {X = x, Y = y, Z = z} end})
end
local looked = 0
FindAllOf = function(name)
    assert(name == "Rint_vyhysound_C")
    looked = looked + 1
    return {switch(3000, 0, 0, false), switch(3000, 450, 0, false), switch(9000, 0, 0, true), switch(500, 0, -800, false)}
end
sound.reset()
cars, voices, numbers = {car(1, 500)}, {}, {1500, 0.3, 0, 0, 0, 0, 0}
local pose = cars[1].slot.pose
tick(200)
assert(#voices == 0 and looked == 1)
pose.point.x = 1900
tick(100)
assert(#voices == 0)
pose.point.x = 2100
tick(100)
assert(on("vyhybka_tracks") == 1 and voices[1].speed == 1500 and voices[1].plays == 1)
pose.point.x = 3500
tick(100)
assert(voices[1].plays == 1, "once for a car")
pose.point.x = 8500
tick(100)
assert(on("vyhybka_tracks_depo") == 1 and voices[1].plays == 2 and #voices == 1, "the depot has another one")
numbers[1], pose.point.x = 40, 5000
tick(100)
pose.point.x = 3500
tick(100)
assert(voices[1].plays == 2, "not when it is only standing there")
-- Turned round and coming from the other side; one that appears over a switch is silent.
numbers[1], pose.point.x, pose.rotation.yaw = 900, 5000, 180
tick(100)
pose.point.x = 3900
tick(100)
assert(voices[1].plays == 3 and voices[1].speed == 900)
local late = car(2, 600)
late.slot.pose.point.x = 3000
cars[2] = late
tick(200)
assert(not (late.slot.voices or {}).switch)
tick(130000)
assert(looked == 2, "looked for again only once")
FindAllOf = nil
sound.reset()
print("BisGhost train sound harness passed")
