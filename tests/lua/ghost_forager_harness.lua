-- Hóstibař: his way, the offered mushroom and the player turned into one.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path

local time = 100
os.clock = function() return time end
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
    place = function(item, _, point) item.point = point end, show = function() end,
} end
local figures = {}
package.preload.ghost_avatar = function() return {
    create = function(_, pose) local item = {actor = object("figure"), component = object("body"), pose = pose, speed = 0}
        function item.actor:K2_DestroyActor() self.dead = true end
        function item.actor:K2_TeleportTo(point, rotation) self.point, self.rotation = point, rotation return true end
        function item.component:GetSocketLocation() return {X = pose.point.x, Y = pose.point.y, Z = pose.point.z + 120} end
        function item.component:GetSocketRotation() return {Pitch = 0, Yaw = 0, Roll = 80} end
        figures[#figures + 1] = item return item end,
    animate = function() end,
} end
package.preload.ghost_forager_route = function() return {{0, 0, 0, 10}, {1000, 0, 100, 0}, {1000, 1000, 0, 5}, {0, 1000, -50, 0}} end

local mushroom = require("ghost_mushroom")
-- Every surface has to face outward, or it would be seen through.
for name, mesh in pairs({mushroom = mushroom.shape(), basket = mushroom.basket_shape(), harvest = mushroom.harvest_shape(1)}) do
    local v, list = mesh.vertices, mesh.triangles
    assert(#v == #mesh.normals and #v == #mesh.uvs and #v == #mesh.tangents and #list % 3 == 0 and #v < 6000, name)
    for index = 1, #list, 3 do
        local a, b, c, n = v[list[index] + 1], v[list[index + 1] + 1], v[list[index + 2] + 1], mesh.normals[list[index] + 1]
        local x1, y1, z1, x2, y2, z2 = c.X - a.X, c.Y - a.Y, c.Z - a.Z, b.X - a.X, b.Y - a.Y, b.Z - a.Z
        assert(n.X * (y1 * z2 - z1 * y2) + n.Y * (z1 * x2 - x1 * z2) + n.Z * (x1 * y2 - y1 * x2) > -1e-6, name .. " is inside out")
    end
end
local high = 0
for _, point in ipairs(mushroom.shape().vertices) do high = math.max(high, point.Z) end
assert(high > 165 and high < 180, "as tall as a person")

-- Made in small pieces it is the same shape.
local pieces = 0
repeat mushroom.work() pieces = pieces + 1 until mushroom.ready("mushroom")
assert(pieces >= 4 and mushroom.ready("basket") and mushroom.ready("harvest2"), "in more frames")
mushroom.work = function() end

local worn = {}
mushroom.empty = function() local actor = object("model", {RootComponent = object("root", {K2_SetRelativeLocationAndRotation = function() end})})
    function actor:K2_AttachToComponent(_, bone) self.bone = bone return true end
    function actor:K2_DestroyActor() self.dead = true end
    return actor, object("mesh") end
local parts, lowered, size = {}, nil, nil
mushroom.add = function(_, _, _, _, section, name) parts[section + 1] = name return true end
mushroom.create = function()
    local item = {actor = object("own"), component = object("mesh")}
    function item.actor:K2_DestroyActor() self.dead = true end
    function item.actor:SetOwner(owner) self.owner = owner end
    function item.actor:K2_SetActorRelativeLocation(at) lowered = at.Z end
    function item.actor:K2_SetActorRelativeRotation() end
    function item.component:SetRelativeScale3D(scale) size = scale end
    function item.component:SetOwnerNoSee(value) self.hidden = value end
    worn[#worn + 1] = item
    return item
end

local imports, LENGTHS = {}, {}
local repaired
-- The sounds of the game: a file is a wave a while after it was asked for.
local waves, coming, speakers, recordings, spoken = {object("music", {Duration = 1.5})}, {}, {}, nil, nil
local real_empty = mushroom.empty
mushroom.empty = function(...)
    local actor, mesh = real_empty(...)
    function actor:K2_TeleportTo(point) self.point = point return true end
    function actor:AddComponentByClass()
        local item = object("speaker", {AttenuationOverrides = {}})
        function item:SetSound(sound) self.sound = sound end
        function item:SetVolumeMultiplier(value) self.loud = value end
        function item:Play() for _, other in ipairs(speakers) do assert(not other.playing, "two lines at once") end self.playing, spoken = true, self end
        function item:FadeOut() self.playing = nil end
        item.mouth = actor
        speakers[#speakers + 1] = item
        return item
    end
    return actor, mesh
end
StaticFindObject = function(path)
    return object(path, {CreateRuntimeAudioImporter = function() return object("importer", {ImportAudioFromFile = function(_, file)
        assert(#coming == 0, "one after another")
        imports[file] = (imports[file] or 0) + 1
        -- The first one gets lost.
        if (file ~= "broken" or repaired) and not (file == "refused2" and imports[file] == 1) then coming[1] = {file = file, at = time + 0.5} end
    end}) end})
end
FindAllOf = function()
    if coming[1] and time >= coming[1].at then
        local file = table.remove(coming).file
        -- The game copies its announcement, nearly as long as this line, at the same time.
        waves[#waves + 1] = object("wave", {Duration = LENGTHS[file] - 0.0047, file = "announcement"})
        waves[#waves + 1] = object("wave", {Duration = LENGTHS[file] + 0.00004, file = file})
    end
    return waves
end

local forager = require("ghost_forager")
local places = forager.schedule(require("ghost_forager_route"))
assert(places.total > 45 and places.total < 80)
local before
for tick = 0, math.ceil(places.total * 20) do
    local pose = forager.at(places, tick / 20)
    if before then
        local dx, dy = pose.point.x - before.x, pose.point.y - before.y
        assert(math.sqrt(dx * dx + dy * dy) < 6, "he walks, he does not jump")
    end
    before = pose.point
end
local pose, standing = forager.at(places, 3 * places.total + 4)
assert(standing and math.abs(pose.point.x) < 1e-6)
pose, standing = forager.at(places, 12)
assert(not standing and pose.point.x > 100 and math.abs(pose.rotation.yaw) < 20)

-- The game ------------------------------------------------------------------
local pressed
local here = {X = 0, Y = 0, Z = 84}
local pawn = object("pawn", {RootComponent = object("capsule")})
function pawn:GetClass() return object("BP_FirstPersonCharacter_C") end
function pawn:K2_GetActorLocation() return here end
pawn.CapsuleComponent = object("capsule", {CapsuleHalfHeight = 83.8})
local context = object("controller", {Pawn = pawn, bShowMouseCursor = false})
function context:WasInputKeyJustPressed(name) return pressed == name.KeyName end
local now, base = 0, math.floor(places.total) * 1000
base = math.floor(1000 * places.total * 30000 + 0.5)
local room = {admin = true}
local offset = 0
local function tick(count, level)
    for _ = 1, count or 1 do
        now, time = now + 20, time + 0.02
        forager.tick(object("world"), context, object("camera"), {room = room, player_id = "me", generated_ms = base + now % 5000 - offset,
            forager = room and {clock_offset_ms = offset, mushroom = "m.png", voices = recordings}}, level or "Metromap_03_23", {x = 0, y = 0, z = 100}, now, 20)
        pressed = nil
    end
end
local function shown(part)
    for _, item in ipairs(texts) do if not item.removed and item.text:find(part, 1, true) then return item end end
end
tick(1, "StartMenu")
assert(#figures == 0 and not shown("Hóstibař"))
offset = 7200000 -- a clock of this computer two hours wrong changes nothing
tick(6)
assert(#figures == 1 and math.abs(figures[1].pose.point.x) < 1e-6, "he stands where the room says")
assert(table.concat(parts, " ") == "basket harvest1 harvest2")
assert(shown("nabízí") and shown("Hóstibař").text)
pressed = "Q"
tick()
assert(not shown("nabízí"))
tick(5)
assert(not shown("nabízí"), "refused until the player leaves")
tick(260)
assert(not shown("„") and not shown("nabízí"), "he says goodbye and is quiet")
here = {X = 5000, Y = 0, Z = 84}
tick(3)
here = {X = 0, Y = 0, Z = 84}
tick(3)
assert(shown("nabízí") and forager.export() == "")
pressed = "E"
tick(2)
assert(not shown("nabízí") and shown("proměnil v houbu"))
assert(forager.export():match('^,"mushroom":%d+$'))
assert(#worn == 1 and worn[1].actor.owner == pawn and worn[1].component.hidden == true)
room.mushroom = true
tick(600)
assert(forager.export() ~= "" and not shown("nabízí"), "a mushroom gets no other one")
assert(not shown("proměnil v houbu"))
-- A crouched player squats, and the mushroom stays on the ground.
assert(lowered == -85.8 and size.Z == 1)
pawn.bIsCrouched, pawn.CapsuleComponent.CapsuleHalfHeight = true, 50
tick(20)
assert(lowered == -52 and math.abs(size.Z - 0.55) < 1e-6 and size.X > 1)
pawn.bIsCrouched, pawn.CapsuleComponent.CapsuleHalfHeight = false, 83.8
tick(20)
assert(lowered == -85.8 and size.Z == 1)
-- A new map does not turn the player back.
forager.reset()
time = time + 60
room.mushroom = nil
tick(20)
room.mushroom = true
tick(300)
assert(forager.export() ~= "" and #worn == 2)
-- Joining the room again does.
room.mushroom = nil
tick(230)
assert(forager.export() == "" and worn[2].actor.dead)
-- With recordings he says aloud what is written, one line at a time.
assert(#speakers == 0, "without them there is only the text")
local TALK = require("ghost_forager_talk")
here = {X = 5000, Y = 0, Z = 84}
recordings, LENGTHS.broken = {offer9 = {file = "broken", seconds = 1.5}}, 1.5
for _, kind in ipairs({"offer", "refused"}) do
    for number = 1, #TALK[kind] do
        LENGTHS[kind .. number] = 2 + number / 10 + (kind == "offer" and 0 or 0.0061)
        recordings[kind .. number] = {file = kind .. number, seconds = LENGTHS[kind .. number]}
    end
end
tick(2600)
assert(#waves == 15 and not spoken and imports.refused2 == 2 and imports.broken == 4, "all are loaded in advance")
local function written()
    for _, item in ipairs(texts) do
        for _, kind in ipairs({"offer", "refused"}) do
            for number, words in ipairs(TALK[kind]) do if not item.removed and item.text:find(words, 1, true) then return kind .. number end end
        end
    end
end
local heard = {}
for _ = 1, 12 do
    here = {X = 0, Y = 0, Z = 84}
    tick(3)
    assert(shown("nabízí") and spoken.playing and spoken.sound.file == written() and spoken.loud > 0.9)
    heard[written()] = true
    assert(math.abs(spoken.mouth.point.Z - 165) < 1)
    pressed = "Q"
    tick(2)
    heard[written()] = true
    assert(written():find("refused") and spoken.playing and spoken.sound.file == written())
    tick(260)
    assert(not written() and not spoken.playing)
    here = {X = 5000, Y = 0, Z = 84}
    tick(3)
end
for kind, count in pairs({offer = #TALK.offer, refused = #TALK.refused}) do
    for number = 1, count do assert(heard[kind .. number], "every line gets its turn") end
end
-- Whoever leaves without an answer hears a goodbye, and gets another offer later.
here = {X = 0, Y = 0, Z = 84}
tick(3)
assert(shown("nabízí"))
here = {X = 600, Y = 0, Z = 84}
tick(2)
assert(not shown("nabízí") and written():find("refused") and spoken.playing and spoken.sound.file == written())
tick(260)
assert(not written())
here = {X = 0, Y = 0, Z = 84}
tick(3)
assert(shown("nabízí"))
-- One who is suddenly far away does not.
here = {X = 5000, Y = 0, Z = 84}
tick(3)
assert(not written() and not spoken.playing)
-- What could not be loaded is tried again later.
repaired = true
tick(3500)
assert(imports.broken > 4 and waves[#waves].file == "broken", "asked again: " .. imports.broken)
-- Outside a room there is nobody.
room = nil
local last = figures[#figures]
tick(2)
assert(last.actor.dead and not shown("Hóstibař") and spoken.mouth.dead)
io.write("BisGhost forager harness passed\n")
