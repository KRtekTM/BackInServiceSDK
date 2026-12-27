-- Fireworks in the depot: their models, the offer to start them and the show.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path

FName = function(name) return name end
local function object(name, fields)
    local item = fields or {}
    function item:IsValid() return not self.dead end
    function item:GetAddress() return tostring(self) end
    function item:GetFName() return {ToString = function() return name end} end
    return item
end

local texts = {}
package.preload.ghost_widget = function() return {
    create = function(_, text) local item = {text = text}; texts[#texts + 1] = item; return item end,
    remove = function(item) if item then item.removed = true end end,
    valid = function(item) return item ~= nil and not item.removed end,
    set_text = function(item, text) item.text = text return true end,
} end
local seconds, offering = 1000000, false
package.preload.ghost_forager = function() return {
    room_seconds = function() return seconds end, offering = function() return offering end,
} end

-- Everything of the engine that the show asks for.
local waves, made, lost = {}, {}, {}
local function component(kind)
    local item = object(kind, {AttenuationOverrides = {}})
    for _, name in ipairs({"SetCollisionEnabled", "SetCollisionProfileName", "SetCastShadow", "SetMeshSectionVisible", "SetMobility",
        "SetCastShadows", "SetIntensityUnits", "SetAttenuationRadius", "SetLightColor", "SetReceivesDecals"}) do item[name] = function() end end
    function item:SetIntensity(value) self.power = value end
    function item:CreateMeshSection_LinearColor(section, vertices, triangles)
        self.sections = self.sections or {}
        self.sections[section] = #triangles
        assert(#vertices > 0)
    end
    function item:CreateDynamicMaterialInstance(_, parent) return object("dynamic", {parent = parent,
        SetTextureParameterValue = function() end, SetVectorParameterValue = function(self, _, color)
            assert(color.A >= 0 and color.A <= 1 and color.R == color.R)
            self.color = color end}) end
    function item:SetSound(wave) self.wave = wave end
    function item:SetVolumeMultiplier(value) self.loud = value end
    function item:Play() self.playing = (self.playing or 0) + 1 end
    function item:FadeOut() self.faded = true end
    return item
end
local function actor(kind)
    local item = object(kind, {RootComponent = component("root"), PointLightComponent = component("light")})
    function item:K2_DestroyActor() self.dead = true end
    function item:K2_TeleportTo(point) assert(point.X == point.X and math.abs(point.X) < 1e7) self.point = point return true end
    function item:SetActorScale3D(size) assert(size.X > 0) self.size = size.X end
    function item:SetActorHiddenInGame(hidden) self.hidden = hidden end
    function item:SetActorEnableCollision(on) self.solid = on end
    function item:SetActorTickEnabled() end
    function item:AddComponentByClass(class) self.part = component(class.kind or "part") return self.part end
    made[#made + 1] = item
    return item
end
local world = object("world", {SpawnActor = function(_, class) return actor(class.kind) end})
local importer = object("importer", {ImportAudioFromFile = function(_, path, format)
    local number = tonumber(path:match("^show(%d)$"))
    assert(number and format == 2)
    lost[number] = (lost[number] or 0) + 1
    if number == 2 and lost[number] == 1 then return end   -- once it gets lost
    waves[#waves + 1] = object("wave", {Duration = 20.4 + 0.1 * number, asked = 0,
        -- The game ignores a move of a sound that has not really begun to play.
        GetPlaybackTime = function(self) self.asked = self.asked + 1 return self.asked > 1 and (self.at or 0.05) or 0 end,
        RewindPlaybackTime = function(self, at) assert(self.asked > 1) self.at = at end})
end})
waves[1] = object("radio", {Duration = 20.5})
local objects = {}
StaticFindObject = function(path)
    objects[path] = objects[path] or object(path, {kind = path:match("[^.]+$"),
        CreateRuntimeAudioImporter = function() return importer end,
        ImportFileAsTexture2D = function() return object("texture") end})
    return objects[path]
end
FindAllOf = function(class) return class == "ImportedSoundWave" and waves or {} end

local set = require("ghost_fireworks_set")
for name, make in pairs(set.SHAPES) do
    local mesh = make()
    local v, list, wrong = mesh.vertices, mesh.triangles, 0
    assert(#v == #mesh.normals and #v == #mesh.uvs and #v == #mesh.tangents and #list % 3 == 0, name)
    for index = 1, #list, 3 do
        local a, b, c, n = v[list[index] + 1], v[list[index + 1] + 1], v[list[index + 2] + 1], mesh.normals[list[index] + 1]
        local x1, y1, z1, x2, y2, z2 = c.X - a.X, c.Y - a.Y, c.Z - a.Z, b.X - a.X, b.Y - a.Y, b.Z - a.Z
        if n.X * (y1 * z2 - z1 * y2) + n.Y * (z1 * x2 - x1 * z2) + n.Z * (x1 * y2 - y1 * x2) < -1e-6 then wrong = wrong + 1 end
    end
    -- Only thin fuses may twist a little in their bends.
    assert(wrong < #list / 3 * 0.04, name .. " is inside out")
    for _, uv in ipairs(mesh.uvs) do assert(uv.X >= 0 and uv.X <= 1 and uv.Y >= 0 and uv.Y <= 1, name) end
end
assert(#set.digits(12).triangles == 12 and #set.digits(nil).triangles == 12)

local sky = require("ghost_fireworks_sky")
local show = require("ghost_fireworks_show")
local function told(shots)
    local out = {}
    for _, shot in ipairs(shots) do
        out[#out + 1] = string.format("%s %.6f %d %.6f %.6f %.6f %.6f %s %s", shot.kind, shot.at, shot.box, shot.high, shot.aside, shot.ahead, shot.size, shot.color, shot.into)
    end
    return table.concat(out, "\n")
end
local known, courses, length = {}, {}, 0
for number = 0, 400 do
    local launch = 1800000000000 + number * 7919
    local shots, course = show.make(launch)
    local text = told(shots)
    assert(text == told((show.make(launch + 0.0))), "the same launch is the same show everywhere")
    assert(not known[text], "every show is another one")
    known[text], courses[course] = true, (courses[course] or 0) + 1
    assert(sky.begin(launch) == course)
    length = math.max(length, sky.length())
    assert(sky.length() > 10 and sky.length() < 15.01, "the show takes 10 to 15 seconds: " .. sky.length())
    for _, shot in ipairs(shots) do
        assert(sky.KINDS[shot.kind] or shot.kind == "bangers", shot.kind)
        assert(set.BOXES[shot.box] and shot.at - sky.rise(shot) > -0.6, "nothing leaves long before the countdown ends")
        -- Trees and roofs are lower than the bursts, and shots go almost straight up.
        if shot.high > 0 then assert(shot.high >= 25 and math.abs(shot.aside) + math.abs(shot.ahead) <= shot.high * 0.5 + 1e-6) end
    end
end
assert(#courses == 3 and math.min(courses[1], courses[2], courses[3]) > 90, "all courses have their turn")
for name, kind in pairs(sky.KINDS) do
    local cuts = sky.times(name)
    assert(#cuts == kind.slots + 1 and cuts[1] == 0 and math.abs(cuts[#cuts] - kind.life) < 1e-6, name)
    for index = 2, #cuts do assert(cuts[index] > cuts[index - 1], name .. " goes on in time") end
    local low = 0
    for part = 1, kind.slots do
        for _, v in ipairs(sky.shape(name .. " trail", part, 17).vertices) do
            assert(v.X == v.X and v.X * v.X + v.Y * v.Y < 1.3 and v.Z < 1.3, name .. " stays in its size")
            low = math.min(low, v.Z)
        end
    end
    assert(name == "mine" or low < (name == "salute" and -0.1 or -0.2), name .. " falls")
    for part = 1, 4 do assert(#sky.shape(name .. " heads", part, 17).vertices > 0) end
end

-- The game ------------------------------------------------------------------
local fireworks = require("ghost_fireworks")
local pressed
local here = {X = -311640 + 60, Y = 881735, Z = 9620}
local pawn = object("pawn", {K2_GetActorLocation = function() return here end})
function pawn:GetClass() return object("BP_FirstPersonCharacter_C") end
local context = object("controller", {Pawn = pawn, bShowMouseCursor = false})
function context:WasInputKeyJustPressed(name) return pressed == name.KeyName end
local now, start = 0, nil
local look = {boxes = "b", boxes_normal = "n", boxes_orm = "o", light = "l", sparks = "p", smoke = "s", sound1 = "show1", sound2 = "show2", sound3 = "show3"}
local function tick(count, level, without)
    for _ = 1, count or 1 do
        now, seconds = now + 20, seconds + 0.02
        look.start = start
        fireworks.tick(world, context, {fireworks = not without and look or nil}, level or "Metromap_03_23", {x = here.X, y = here.Y, z = here.Z}, now)
        pressed = nil
    end
end
local function shown(part)
    for _, item in ipairs(texts) do if not item.removed and item.text:find(part, 1, true) then return item end end
end
local function visible()
    local count = 0
    for _, item in ipairs(made) do if item.hidden == false and not item.dead then count = count + 1 end end
    return count
end
tick(3, "StartMenu")
assert(#made == 0 and not shown("Ohňostroj"))
tick(3200)
assert(shown("odpálit") and visible() == 0 and fireworks.export() == "")
local speakers = {}
for _, item in ipairs(made) do if item.part and item.part.wave then speakers[#speakers + 1] = item.part end end
local function played()
    local count = 0
    for _, speaker in ipairs(speakers) do count = count + (speaker.playing or 0) end
    return count
end
local function skipped_to()
    for _, speaker in ipairs(speakers) do if speaker.wave.at then return speaker.wave.at end end
end
assert(#speakers == 3 and played() == 0)
for number, speaker in ipairs(speakers) do assert(speaker.wave == waves[number + 1], "its own sounds, not those of the radio") end
offering = true
tick()
assert(not shown("odpálit"), "Hóstibař speaks first")
offering = false
tick(2)
pressed = "Q"
tick(3)
assert(not shown("odpálit"))
here.X = here.X + 1000
tick(2)
here.X = here.X - 1000
tick(2)
pressed = "E"
tick(2)
local launch = tonumber(fireworks.export():match('^,"fireworks":(%d+)$'))
assert(launch and math.abs(launch - seconds * 1000) < 100 and shown("Odpočet běží") and played() == 1)
start = launch
local most = 0
for _ = 1, math.floor((3 + length) * 50) do
    tick()
    most = math.max(most, visible())
end
assert(most > 8, "a lot is seen at once")
pressed = "E"
tick(500)
assert(visible() > 0 and shown("Znovu půjdou odpálit") and played() == 1 and fireworks.export():find(tostring(launch)), "not again so soon")
tick(2525)
assert(visible() == 0 and shown("Znovu půjdou odpálit"), "the smoke is gone before the next show")
tick(150)
assert(shown("k odpálení") and fireworks.export() == "")

-- The hand-held radio does the same from a distance, under the same lock.
local home = here.X
start = nil
here.X = -311640 + 4500
tick(2)
assert(fireworks.reached() == 0 and not shown("odpálit"))
here.X = -311640 + 5300
tick(2)
assert(not fireworks.reached() and not fireworks.fire(), "too far")
here.X = -311640 + 4500
tick(2)
assert(fireworks.fire() and not fireworks.fire())
launch = tonumber(fireworks.export():match('^,"fireworks":(%d+)$'))
assert(math.abs(launch - seconds * 1000) < 100)
tick(2)
assert(shown("Dívej se nahoru") and fireworks.reached() >= 79 and not fireworks.fire())
tick(50 * 81)
assert(fireworks.reached() == 0 and fireworks.export() == "")
here.X = home

-- Another player started it 5 seconds ago: it is seen and heard from the middle.
start = math.floor(seconds * 1000) - 5000
tick(3)
assert(fireworks.reached() == 75 and not fireworks.fire(), "nor while the show of somebody else goes on")
assert(visible() > 0 and played() == 3 and math.abs(skipped_to() - 5) < 0.2 and not shown("odpálit"))
-- From far away the sound comes later than the light.
tick(50 * 80)
here = {X = -312110 + 34300, Y = 881500, Z = 9620}
start = math.floor(seconds * 1000)
tick(40)
assert(played() == 3)
tick(15)
assert(played() == 4)
-- In a tunnel nothing is heard.
here.Z = 5000
for _, speaker in ipairs(speakers) do speaker.faded = false end
tick(2)
assert(speakers[1].faded or speakers[2].faded or speakers[3].faded)
-- Leaving the room takes everything away.
tick(2, nil, true)
assert(visible() == 0)
fireworks.release()
for _, item in ipairs(made) do assert(item.dead, "something stayed in the world") end
print("BisGhost fireworks harness passed")
