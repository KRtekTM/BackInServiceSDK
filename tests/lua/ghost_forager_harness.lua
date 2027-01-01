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
    place = function(item, _, point) item.point, item.hidden = point, false end, show = function(item, on) item.hidden = not on end,
    IN_BRNO_CM = 600,
    name_over = function(item, _, _, name, point, distance, reach)
        if distance > (reach or 12000) ^ 2 then if item then item.hidden = true end return item end
        if not item then item = {text = name} texts[#texts + 1] = item end
        item.point, item.hidden = point, false
        return item
    end,
} end
local figures = {}
package.preload.ghost_avatar = function() return {
    create = function(_, pose) local item = {actor = object("figure"), component = object("body"), pose = pose, speed = 0}
        function item.actor:K2_DestroyActor() self.dead = true end
        function item.actor:K2_TeleportTo(point, rotation) self.point, self.rotation = point, rotation return true end
        function item.component:GetSocketLocation() return {X = pose.point.x, Y = pose.point.y, Z = pose.point.z + 120} end
        function item.component:GetSocketRotation() return {Pitch = 0, Yaw = 0, Roll = 80} end
        figures[#figures + 1] = item return item end,
    animate = function(item, _, sitting) item.sitting = sitting end,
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
local room, always, eyes = {admin = true}, nil, {x = 0, y = 0, z = 100}
local offset, extra = 0, false        -- whether the data of Brno are there
local function tick(count, level)
    for _ = 1, count or 1 do
        now, time = now + 20, time + 0.02
        forager.tick(object("world"), context, object("camera"), {room = room, player_id = "me", generated_ms = base + now % 5000 - offset,
            forager = room and {clock_offset_ms = offset, mushroom = "m.png", voices = recordings, brno = extra and {always = always, folder = "brno/", screen = "brno/zpatky-do-fachy.jpg"} or nil}}, level or "Metromap_03_23", eyes, now, 20)
        pressed = nil
    end
end
local function named()
    for _, item in ipairs(texts) do if item.text == "Hóstibař" and not item.removed and not item.hidden then return true end end
    return false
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
do  -- The dispatcher's hall stands by his way and a name is drawn over the walls.
    local house = require("ghost_dispatch_house")
    local where = house.where
    for _, inside in ipairs({"hall", "stairs"}) do
        house.where = function() return inside end
        tick()
        assert(not named() and not figures[1].actor.dead, "only his name goes")
    end
    house.where = where
    tick()
    assert(named(), "and outside it is back")
end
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
assert(forager.export() ~= "" and not shown("nabízí"), "without Brno a mushroom gets no other one")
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
local TALK, LANG = require("ghost_forager_talk"), require("ghost_lang")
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
            for number, words in ipairs(TALK[kind]) do if not item.removed and item.text:find(LANG.text(words), 1, true) then return kind .. number end end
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
-- Some mushrooms lead to Brno ----------------------------------------------
local brno, curtain, landing, ue = require("ghost_brno"), require("ghost_curtain"), require("ghost_landing"), require("ghost_unreal")
local turned = {Pitch = 0, Yaw = 30, Roll = 0}
function pawn:K2_TeleportTo(point) here = point return true end
-- ``floor`` says where there is something to stand on.
local seen_on, unreadable                -- the picture on it, and whether its own cannot be read
local loading = {ToString = function() return "Načítání..." end}     -- the text of the game
local missing, screens, written_on      -- a piece the game does not have
local floor, frozen, falling, blind, deaf = function() return true end, false, false, 0, 0
function context:GetWorld() return object("world") end
pawn.CharacterMovement = object("movement", {DisableMovement = function() frozen = true end, SetMovementMode = function() frozen = false end,
    IsFalling = function() return falling end, StopMovementImmediately = function() end})
function context:SetIgnoreMoveInput(on) deaf = deaf + (on and 1 or -1) end
function context:SetIgnoreLookInput(on) blind = blind + (on and 1 or -1) end
do
    local plain = ue.object
    ue.object = function(path)
        if missing and path:find(missing, 1, true) then return nil end
        if path:find("WidgetLayoutLibrary") then
            return object("layout", {GetViewportSize = function() return {X = 3840, Y = 1080} end, GetViewportScale = function() return 1 end})
        elseif path:find("GameplayStatics") then return object("statics", {GetGameInstance = function() return object("game") end}) end
        if path:find("KismetRenderingLibrary") then
            return object("rendering", {ImportFileAsTexture2D = function(_, _, file) return not unreadable and object(file) or nil end})
        end
        if path:find("KismetTextLibrary") then
            return object("texts", {TextFromStringTable = function(_, table, key)
                assert(table == "/Game/MenuSystemPro/ExampleContent/Text/Menu/ST_Menu.ST_Menu" and key == "MainMenu_Loading")
                if not loading then error("cannot be read") end
                return loading
            end})
        end
        if path ~= "/Script/Engine.Default__KismetSystemLibrary" then return plain(path) end
        return object("system", {LineTraceSingle = function(_, _, from, to) return floor(from, to) end})
    end
end
-- The screen: how many are on the monitor, and what is written on it.
screens, written_on = 0, nil
FText = function(text) return text end
StaticConstructObject = function()
    local part = object("part", {Font = {}, Image = {ImageSize = {}, TintColor = {}, OutlineSettings = {}}})
    function part:AddChildToCanvas() return object("slot") end
    function part:SetFont() end
    function part:SetBrushResourceObject(picture) seen_on = picture end
    function part:SetColorAndOpacity() end
    function part:SetText(text) written_on = text end
    function part:AddToViewport() screens = screens + 1 end
    function part:RemoveFromParent() screens = screens - 1 end
    return part
end
function context:GetControlRotation() return turned end
function context:SetControlRotation(value) turned = value end
local function run(count)
    for _ = 1, count or 1 do
        curtain.tick(now + 20)
        landing.tick(context, brno.safe(), brno.waiting(), now + 20)
        tick()
    end
end
local function free() return not curtain.up() and screens == 0 and not frozen and blind == 0 and deaf == 0 and not brno.waiting() end
local function held() return curtain.up() and screens == (missing and 0 or 1) and frozen and blind == 1 and deaf == 1 end
local function eat()
    run(600)
    assert(shown("nabízí"), "he offers one")
    pressed = "E"
    run(2)
end
-- Until it is over, how long it took in ms.
local function wait(most)
    local from = now
    while brno.waiting() do
        run()
        assert(now - from < most, "it takes too long")
    end
    return now - from
end
here = {X = 0, Y = 0, Z = 84}
run(20)
assert(free() and not brno.leads(true), "without the square nobody goes there")
local built, settled, wanted, inside, gone, made = false, true, 0, false, 0, nil
local broken = false
local seat = {point = {x = 3000000, y = -3000000, z = 10100}, rotation = {pitch = 0, yaw = 90, roll = 0},
    basket = {point = {x = 2999900, y = -3000000, z = 10100}, rotation = {pitch = 0, yaw = 0, roll = 0}}}
local seat_of = {failed = function() return broken end, ready = function() return built end, progress = function() return made and made() end, prepare = function(files) assert(files.folder == "brno/" and curtain.up()) wanted = wanted + 1 end,
    settled = function() return settled end, entered = function() inside = true end, left = function() inside, built = false, false end,
    release = function() gone = gone + 1 built = false end, arrival = {point = {x = 3000200, y = -3000000, z = 10084}, yaw = 180}, forager = seat}
brno.use(seat_of)
extra = true
local led = 0
for _ = 1, 5000 do if brno.leads() then led = led + 1 end end
assert(led > 800 and led < 1200, "about one in five: " .. led)
assert(brno.leads(false, 1) and not brno.leads(false, 2) and brno.leads(true, 2))
local leads = brno.leads
brno.leads = function() return false end
eat()
assert(shown("proměnil v houbu") and not brno.here() and forager.export() ~= "", "mostly it is as before")
brno.leads = leads
always = true
run(230)
assert(forager.export() == "")

-- A square that cannot be made whole is not shown: he is soon back in Prague and has never left it.
broken = true
eat()
run(200)
assert(free() and not brno.here() and not inside and gone == 1 and here.X == 0, "nobody comes to half a square")
broken, wanted, gone = false, 0, 0
wait(1000)
run(600)

-- First his words, then nobody moves until the square stands and is alive.
eat()
assert(wanted == 0 and shown("začíná působit") and brno.waiting() and not curtain.up() and blind == 0, "first he says something")
run(120)
assert(wanted == 1 and held() and not shown("nabízí") and not brno.here() and here.X == 0)
built, settled = true, false
run(30)
assert(inside and brno.here() and here.X == 3000200 and turned.Yaw == 180 and held(), "he is there and sees it later")
assert(written_on == loading, "the text of the game itself, so in the language of the player")
local function is_own() return seen_on ~= nil and seen_on.GetFName().ToString() == "brno/zpatky-do-fachy.jpg" end
assert(is_own(), "the Christmas tram on the way to Brno")
settled = true
wait(1000)
assert(free() and shown("do Brna") and forager.export() == "" and gone == 0)
-- The way home is for him to find out, so neither the news nor the name of Hóstibař tells it.
assert(not shown("Prahy") and not shown("Hóstibař"), "nothing gives away the way back")
eyes = {x = 3001000, y = -3000000, z = 10150}
run(3)
assert(not named(), "from afar he has no name there")
here, eyes = {X = 3000100, Y = -3000000, Z = 10084}, {x = 3000100, y = -3000000, z = 10150}
run(3)
assert(figures[#figures].pose.point.x == 3000000, "he sits there")
assert(figures[#figures].sitting, "at the wheel")
assert(named(), "who has found him sees who it is")
always = false
-- Who refuses and stays is told about the town.
run(600)
assert(shown("nabízí") and shown("„"))
pressed = "Q"
run(300)
local TOLD = require("ghost_forager_talk").brno_tale
local told = {}
for _ = 1, 9000 do
    run()
    for number, words in ipairs(TOLD) do if shown(LANG.text(words)) then told[number] = true end end
end
assert(#told == #TOLD, "every tale gets its turn")
-- After the washing the player answers him aloud, and he speaks only when that is over.
do
    local chore, talk = require("brno_chore"), require("brno_talk")
    local WORDS = require("ghost_forager_talk")
    local state, forgive, answer, takes, asked = chore.state, chore.forgive, talk.answer, 1.2, {}
    local washed
    local function heard(kind) for _, words in ipairs(WORDS[kind]) do if shown(LANG.text(words)) then return true end end end
    chore.state = function() return washed and (washed == "forgiven" and washed or "done") or nil end
    chore.forgive = function() washed = nil end
    talk.answer = function(_, name) asked[#asked + 1] = name return takes end
    local function refuse()
        washed = true
        run(700)
        assert(heard("brno_forgiven") and shown("nabízí"))
        pressed = "Q"
        run()
        assert(not shown("nabízí"))
    end
    refuse()
    assert(asked[1] == "hrac_nechci" and not heard("brno_refused"), "he waits for the end of the answer")
    run(50)
    assert(not heard("brno_refused"))
    run(15)
    assert(heard("brno_refused") and #asked == 1)
    -- Without a recording he answers at once, as before.
    takes = 0
    refuse()
    assert(heard("brno_refused") and #asked == 2)
    -- The police already have the bucket: once, and never the pardon that speaks of it.
    for _ = 1, 4 do
        washed = "forgiven"
        run(700)
        assert(shown(LANG.text("brno.forager.brno_forgiven2")) and not shown(LANG.text("brno.forager.brno_forgiven1")) and not washed)
        pressed = "Q"
        run(20)
        run(700)
        assert(not heard("brno_forgiven"))
        table.remove(asked)
    end
    -- An offer without any punishment is not answered aloud.
    here = {X = 3005000, Y = -3000000, Z = 10084}
    run(700)
    here = {X = 3000100, Y = -3000000, Z = 10084}
    run(700)
    assert(shown("nabízí"))
    pressed = "Q"
    run()
    assert(heard("brno_refused") and #asked == 2)
    chore.state, chore.forgive, talk.answer = state, forgive, answer
end
here = {X = 3005000, Y = -3000000, Z = 10084}
run(300)

-- Prague without a floor: he hangs there unseen, and after a minute he is back in Brno.
here = {X = 3000100, Y = -3000000, Z = 10084}
always = true
floor = function(from) return from.X > 1000000 end
eat()
run(1000)
assert(brno.here() and inside and here.X == 0 and held(), "the square stays until he stands")
assert(seen_on and not is_own(), "the metro on the way to Prague")
assert(written_on == loading, "the same text on the way back")
wait(60000)
assert(free() and brno.here() and inside and here.X == 3000200 and shown("nezabral"))
-- The floor comes later.
here = {X = 3005000, Y = -3000000, Z = 10084}
run(700)
here = {X = 3000100, Y = -3000000, Z = 10084}
eat()
run(200)
assert(held() and here.X == 0 and brno.here())
floor = function() return true end
wait(1500)
assert(free() and shown("zpátky do Prahy") and not brno.here() and not inside and here.X == 0 and turned.Yaw == 30 and forager.export() == "")
eyes = {x = 0, y = 0, z = 100}

-- The second mushroom -------------------------------------------------------
-- Whoever is a mushroom goes to Brno with the next one, whatever he would draw, and comes there as the player.
do
    local random, rolls = math.random, 0
    local function meal() return forager.export():match('^,"mushroom":(%d+)$') end
    math.random = function() rolls = rolls + 1 return 2 end
    always = false
    local function turn()
        eat()
        room.mushroom = true
        run(20)
        assert(meal() and shown("proměnil v houbu") and not brno.waiting() and not worn[#worn].actor.dead, "the first one is as before")
        return meal(), worn[#worn]
    end
    -- No picture of the game shows him in Brno as a mushroom, neither to himself nor to the others.
    local function travel(own)
        while brno.waiting() do
            run()
            assert(not (here.X > 1000000 and (meal() or not own.actor.dead)), "a mushroom in Brno")
        end
    end
    local first, own = turn()
    -- When the way fails before he leaves Prague, he stays what he is and may try again.
    for _ = 1, 2 do
        broken = true
        eat()
        run(200)
        assert(free() and not brno.here() and here.X == 0 and meal() == first and not own.actor.dead and shown("nezabral"))
        broken = false
    end
    extra = false
    run(600)
    assert(not shown("nabízí") and meal() == first, "the data of Brno are missing")
    extra = true
    -- The room is lost on the way.
    eat()
    run(120)
    local kept = room
    room = nil
    run(2)
    assert(free() and not brno.here() and meal() == first)
    room = kept
    eat()
    assert(rolls == 1 and shown("začíná působit") and meal() == first, "it is not drawn again")
    own = worn[#worn]
    run(120)
    -- The others hear it before he moves, and he himself waits for the square as long as it takes.
    room.mushroom = nil
    run(600)
    assert(held() and not meal() and not own.actor.dead and here.X == 0)
    room.mushroom = true
    built = true
    travel(own)
    assert(free() and brno.here() and own.actor.dead and not meal() and shown("do Brna"))
    -- The word of the SDK about the old mushroom comes late and changes nothing.
    run(20)
    room.mushroom = nil
    run(300)
    assert(not meal() and #worn > 0 and worn[#worn].actor.dead)
    here, eyes = {X = 3000100, Y = -3000000, Z = 10084}, {x = 3000100, y = -3000000, z = 10150}
    eat()
    wait(5000)
    assert(free() and not brno.here() and here.X == 0 and not meal() and shown("zpátky do Prahy"), "he stays the player")
    eyes = {x = 0, y = 0, z = 100}
    -- After that a mushroom counts as the first one again.
    local third, other = turn()
    assert(rolls == 2 and third ~= first and other ~= own)
    -- Without a floor in Brno he is back in Prague, already as the player.
    floor = function(from) return from.X < 1000000 end
    eat()
    built = true
    travel(other)
    assert(rolls == 2 and free() and not brno.here() and not inside and here.X == 0 and not meal() and other.actor.dead)
    floor = function() return true end
    room.mushroom = nil
    run(600)
    math.random, always = random, true
end

-- A square that is never finished: after a minute he stands where he was.
gone = 0
unreadable = true
local kept_text = loading
loading = {ToString = function() return "<MISSING STRING TABLE ENTRY>" end}
eat()
local took = wait(62000)
assert(written_on == "LOADING", "a text the game does not have")
assert(seen_on and not is_own(), "the one of the game when ours cannot be read")
unreadable = false
assert(took > 55000 and free() and not brno.here() and here.X == 0 and gone == 1 and shown("nezabral"))
-- Neither does it help when there is no floor under him in Brno.
run(300)
floor = function(from) return from.X < 1000000 end
written_on, loading = nil, nil
eat()
built = true
wait(62000)
assert(written_on == "LOADING", "a text that cannot be read")
assert(free() and not brno.here() and not inside and here.X == 0 and gone == 2)
floor = function() return true end
-- A slow computer makes the square for minutes: he waits as long as it goes on.
run(300)
eat()
local from = now
made = function() return math.min(now - from, 100000) end
took = wait(170000)
assert(took > 155000 and free() and not brno.here() and gone == 3, "a minute after the last piece, " .. took)
made, gone = nil, 2
-- When nobody cares for the trip any more, he is let go.
run(300)
written_on = nil
local whole = ue.object
ue.object = function(path) if not path:find("ST_Menu", 1, true) then return whole(path) end end
eat()
run(120)
assert(held() and written_on == "LOADING", "without the table")
loading, ue.object = kept_text, whole
for _ = 1, 130 do now, time = now + 20, time + 0.02 curtain.tick(now) end
assert(not curtain.up() and screens == 0 and not frozen and blind == 0 and deaf == 0)
-- The room is gone before the square stands.
local kept = room
room = nil
run(2)
assert(free() and not brno.here() and gone == 3)
room = kept
run(300)
-- One picture of the game that takes long (a slow disk, a cold start) is not a forgotten trip: whenever
-- it comes, he arrives, there and back.
do
    local function stop(seconds) now, time = now + seconds * 1000, time + seconds end
    local function unknown() for _ = 1, 130 do now, time = now + 20, time + 0.02 curtain.tick(now) end end
    for _, when in ipairs({"making", "moved", "settling"}) do
        run(300)
        built, settled = false, when ~= "settling"
        local missed = gone
        eat()
        run(120)
        assert(held())
        if when == "making" then stop(5) run(3) assert(held(), "still behind the screen") end
        if when ~= "making" then floor = function(from) return from.X < 1000000 or when == "settling" end end
        built = true
        run(30)
        if when ~= "making" then
            assert(held() and brno.here(), when)
            stop(5)
            run(3)
            assert(held() and brno.here(), "still behind the screen: " .. when)
        end
        floor, settled = function() return true end, true
        wait(2000)
        assert(free() and brno.here() and here.X == 3000200 and gone == missed, "he has come: " .. when)
        here, eyes = {X = 3000100, Y = -3000000, Z = 10084}, {x = 3000100, y = -3000000, z = 10150}
        -- The way back, with the long picture once before and once after he is moved.
        eat()
        while not curtain.up() do run() end
        stop(5)
        run(2)
        assert(held())
        floor = function(from) return from.X > 1000000 end
        run(30)
        assert(here.X < 1000000 and held())
        stop(5)
        run(3)
        assert(held())
        floor = function() return true end
        wait(3000)
        assert(free() and not brno.here() and here.X < 1000000, "he is back: " .. when)
        eyes = {x = 0, y = 0, z = 100}
        gone = missed
    end
    -- He stands in Prague already and the square is gone, then the game stops for longer than any limit:
    -- there is no way back to Brno any more, so he simply stays.
    run(300)
    settled = true
    eat()
    built = true
    wait(5000)
    here, eyes = {X = 3000100, Y = -3000000, Z = 10084}, {x = 3000100, y = -3000000, z = 10150}
    eat()
    while brno.here() do run() end
    local arrival = seat_of.arrival
    seat_of.arrival = nil
    assert(brno.waiting() and held())
    stop(70)
    wait(3000)
    seat_of.arrival = arrival
    assert(free() and not brno.here() and here.X < 1000000, "he stays in Prague")
    eyes = {x = 0, y = 0, z = 100}
    -- Until the last piece of the square is there he sees the screen and stands in Prague, with whatever stops.
    run(300)
    built, settled = false, true
    eat()
    while not held() do run() end
    local steps = 0
    made = function() return steps end
    for piece = 1, 40 do
        steps = piece
        if piece % 10 == 0 then stop(3) end
        for _ = 1, 50 do run() assert(held() and not brno.here() and not inside and here.X < 1000000, "piece " .. piece) end
    end
    -- The making breaks right after a long picture: the screen goes and he is in Prague.
    stop(5)
    broken = true
    local missed = gone
    run(3)
    assert(free() and not brno.here() and not inside and here.X < 1000000 and gone == missed + 1, "nobody comes to half a square")
    broken, made = false, nil
    -- When the screen is really lost, the trip ends at once and not after a minute, on a floor and seeing.
    run(300)
    eat()
    run(120)
    assert(held())
    unknown()
    assert(not curtain.up() and not frozen and blind == 0)
    assert(wait(200) and free() and not brno.here() and here.X < 1000000, "never left")
    -- Moved already, but without a floor there: back to where he came from.
    run(300)
    floor = function(from) return from.X < 1000000 end
    eat()
    built = true
    run(120)
    assert(held() and brno.here())
    unknown()
    wait(200)
    assert(free() and not brno.here() and not inside and here.X < 1000000, "back on the floor he left")
    floor = function() return true end
    -- He stands there and only the last quiet pictures are missing: he stays, and sees.
    run(300)
    built, settled = false, false
    eat()
    built = true
    run(120)
    assert(held() and brno.here())
    unknown()
    wait(200)
    assert(free() and brno.here() and here.X == 3000200, "there")
    settled = true
    -- The same on the way back without a floor in Prague: he stays in Brno.
    here, eyes = {X = 3000100, Y = -3000000, Z = 10084}, {x = 3000100, y = -3000000, z = 10150}
    floor = function(from) return from.X > 1000000 end
    eat()
    run(120)
    assert(held() and here.X < 1000000)
    unknown()
    wait(200)
    assert(free() and brno.here() and here.X == 3000200, "he stays in Brno")
    floor = function() return true end
    -- With few pictures a second it does not hold him much longer either.
    here = {X = 3000100, Y = -3000000, Z = 10084}
    eat()
    while not curtain.up() do run() end
    local pictures = 0
    while curtain.up() do now, time, pictures = now + 200, time + 0.2, pictures + 1 curtain.tick(now) end
    assert(pictures >= 10 and pictures <= 25, "let go after " .. pictures)
    wait(3000)
    if brno.here() then here = {X = 3000100, Y = -3000000, Z = 10084} eat() wait(5000) end
    assert(free() and not brno.here())
    eyes, built, gone = {x = 100, y = 0, z = 150}, false, 3
    run(300)
end
-- Another map in the middle of it, this time without the picture: rather nothing than a grey grid.
missing, unreadable = "BIS_81", true
eat()
run(120)
assert(held())
missing, unreadable = nil, false
forager.reset() landing.reset()
blind, deaf, frozen = 0, 0, false
run(200)
assert(free() and not brno.here())

-- Who leaves the room in Brno comes home too, he would be there no more.
eat()
built = true
wait(5000)
assert(brno.here())
kept = room
room = nil
run(2)
wait(3000)
assert(not brno.here() and here.X == 0 and free())
-- A gap in the messages is no end of the room: he stays, walks and everything goes on after it.
do
    local told
    local said, write = {}, print
    print = function(text) said[#said + 1] = text end
    local function logged(part)
        local count = 0
        for _, text in ipairs(said) do if text:find(part, 1, true) then count = count + 1 end end
        return count
    end
    local real = forager.tick
    -- ``told`` is what comes instead of the usual message.
    forager.tick = function(world_, context_, camera_, payload, ...)
        payload.modes = {multiplayer = true}
        return real(world_, context_, camera_, told or payload, ...)
    end
    -- He walks around, so the player waits for him.
    local function take()
        for _ = 1, 4000 do if not shown("nabízí") then run() end end
        pressed = "E"
        run(2)
        assert(brno.waiting())
    end
    local function go()
        told, room = nil, kept
        here, eyes = {X = 0, Y = 0, Z = 84}, {x = 0, y = 0, z = 100}
        take()
        built = true
        wait(5000)
        assert(brno.here() and not forager.late())
        here, eyes = {X = 3005000, Y = -3000000, Z = 10084}, {x = 3000100, y = -3000000, z = 10150}
        run(300)
    end
    go()
    local RETRYING = {generated_ms = 1, player_id = "me", modes = {multiplayer = true}}
    -- The launcher was busy for 6 s on 2026-12-30: the game knows it after 2.5 s, so 3.5 s are left.
    for _, late in ipairs({{{}, 0.5}, {{}, 1.5}, {{}, 3.5}, {{}, 7.5}, {{}, 22.5}, {RETRYING, 0.02}, {RETRYING, 6}, {RETRYING, 25}}) do
        local seat_ = figures[#figures]
        said = {}
        told = late[1]
        for _ = 1, late[2] * 50 do
            run()
            assert(brno.here() and not brno.waiting() and free() and inside and forager.late(), "he stays, " .. late[2])
            assert(forager.room_seconds() and figures[#figures] == seat_ and not seat_.actor.dead, "and so does Hóstibař")
        end
        here.X = here.X + 100
        told = nil
        run(100)
        assert(brno.here() and free() and not forager.late() and figures[#figures] == seat_ and here.X % 100 == 0)
        assert(#said == 2 and logged("the player stays") == 1 and logged(string.format("known again after %.1f s", late[2])) == 1, table.concat(said, "\n"))
    end
    -- One gap after another is not one long gap.
    for _ = 1, 4 do told = {} run(1000) told = nil run(2) end
    assert(brno.here() and free())
    -- Whoever wants to go home can go also meanwhile.
    here = {X = 3000100, Y = -3000000, Z = 10084}
    told = {}
    eat()
    wait(5000)
    assert(not brno.here() and free() and here.X == 0 and logged("back to Prague, a mushroom") == 1)
    -- The launcher has crashed, or the server does not come back: he waits half a minute.
    for _, never in ipairs({{}, RETRYING}) do
        go()
        told = never
        run(1490)
        assert(brno.here() and not brno.waiting())
        run(15)
        assert(brno.waiting(), "but not for ever")
        assert(logged(never == RETRYING and "back to Prague, the SDK is looking for the room for 30.0 s" or "back to Prague, no message from the SDK for 30.0 s") == 1)
        wait(5000)
        run(5)
        assert(not brno.here() and here.X == 0 and free() and not forager.late())
    end
    -- He was sent away, has left the room or closed the SDK: at once.
    for _, over in ipairs({{generated_ms = 1, modes = {}}, {generated_ms = 1, modes = {telemetry = true, multiplayer = false}}}) do
        go()
        told = {}
        run(100)
        told = over
        run()
        assert(brno.waiting() and not forager.late())
        assert(logged(over.modes.telemetry and "back to Prague, the SDK is in no room any more" or "back to Prague, the SDK has ended") == 1)
        told = {}
        wait(5000)
        assert(not brno.here() and here.X == 0 and free())
    end
    -- In Prague nothing waits, but on the way to Brno it does.
    told = nil
    run(300)
    told = {}
    run()
    assert(not forager.room_seconds() and not forager.late())
    told, eyes = nil, {x = 0, y = 0, z = 100}
    take()
    run(120)
    assert(held())
    told = {}
    run(200)
    assert(held() and forager.late())
    told, built = nil, true
    wait(5000)
    assert(brno.here() and free())
    -- The game itself stood still, in Brno even for longer than the reserve, and the first messages after it are
    -- old: that is no end of the SDK. So he stays there, and the way there and back goes on.
    local function stand(seconds) now, time, told = now + seconds * 1000, time + seconds, {} run(3) assert(forager.late()) end
    here, eyes = {X = 3005000, Y = -3000000, Z = 10084}, {x = 3000100, y = -3000000, z = 10150}
    run(300)
    stand(60)
    assert(brno.here() and not brno.waiting() and free() and inside, "he stays")
    told = nil
    run(100)
    assert(brno.here() and free() and not forager.late())
    here = {X = 3000100, Y = -3000000, Z = 10084}
    take()
    while not curtain.up() do run() end
    stand(25)
    told = nil
    wait(5000)
    assert(not brno.here() and free() and here.X < 1000000, "back in Prague")
    eyes = {x = 0, y = 0, z = 100}
    take()
    while not curtain.up() do run() end
    stand(25)
    assert(held() and not brno.here())
    told, built = nil, true
    wait(5000)
    assert(brno.here() and free())
    room = nil
    told = {generated_ms = 1, modes = {}}
    run()
    wait(5000)
    told, forager.tick, print = nil, real, write
    here, eyes = {X = 0, Y = 0, Z = 84}, {x = 0, y = 0, z = 100}
end
-- The mod ends while he is there.
FindFirstOf = function(class) return class == "playerController_C" and context or nil end
room = kept
run(300)
eat()
built = true
wait(5000)
assert(brno.here())
gone = 0
forager.release()
assert(gone == 1 and not brno.here() and not inside and here.X == 0 and free())
always = nil
run(600)

-- A new map ----------------------------------------------------------------
-- He is held at its beginning until there is a floor, also when he already fell a bit.
local START = {X = 500, Y = 500, Z = 200}
FindAllOf = function(class) return class == "PlayerStart" and {object("start", {K2_GetActorLocation = function() return START end})} or waves end
local function step(count) for _ = 1, count or 1 do now, time = now + 20, time + 0.02 landing.tick(context, nil, false, now) end end
landing.reset()
floor = function() return false end
here, falling = {X = 500, Y = 500, Z = 120}, true
step()
assert(frozen and here.Z == 200, "back to where the map begins")
step(200)
assert(frozen)
floor = function() return true end
step(4)
assert(not frozen)
-- A map without a floor holds nobody for ever, and one with it nobody at all.
landing.reset()
floor = function() return false end
step(490)
assert(frozen)
step(20)
assert(not frozen)
landing.reset()
floor, falling = function() return true end, false
for _ = 1, 10 do step() assert(not frozen) end
-- At an edge there is something only under him: three seconds are enough.
landing.reset()
floor = function(from) return from.X == here.X and from.Y == here.Y end
step(100)
assert(frozen)
step(60)
assert(not frozen)
-- Whoever falls out of the world is put back where he stood; who only jumps down is not.
floor = function() return true end
here = {X = 500, Y = 500, Z = 200}
step(100)
falling, here = true, {X = 600, Y = 500, Z = -200}
step(3)
assert(here.Z == -200, "there is a floor below him")
floor = function() return false end
step()
assert(here.Z > 200 and here.X == 500)
-- In a train he is left alone.
landing.reset()
context.Pawn = object("train", {GetClass = function() return object("BP_Train_8171_C") end, CharacterMovement = pawn.CharacterMovement})
frozen = false
step(20)
assert(not frozen)
context.Pawn, falling, floor = pawn, false, function() return true end
step(20)
here = {X = 0, Y = 0, Z = 84}
tick(600)
-- Outside a room there is nobody.
room = nil
local last = figures[#figures]
tick(2)
assert(last.actor.dead and not shown("Hóstibař") and spoken.mouth.dead)
io.write("BisGhost forager harness passed\n")
