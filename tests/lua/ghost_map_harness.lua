-- The live map in the game: keys, whom it follows, names and the side panel.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path

local function object(name, fields, class)
    local item = fields or {}
    function item:GetClass() return {IsValid = function() return true end, GetFName = function() return {ToString = function() return class or "Class" end} end} end
    function item:IsValid() return not self.dead end
    function item:GetAddress() return tostring(self) end
    function item:GetFName() return {ToString = function() return name end} end
    return item
end

FName = function(name) return {ToString = function() return name end} end
FText = function(text) return text end

-- Drawing --------------------------------------------------------------------
local pictures, opened, closed, triangles = 0, 0, 0, 0
local pen = object("Canvas")
function pen:K2_DrawLine() end
function pen:K2_DrawPolygon() end
function pen:K2_DrawTexture() end
function pen:K2_DrawTriangle(_, list) triangles = triangles + #list end
local rendering = object("rendering")
function rendering:CreateRenderTarget2D() pictures = pictures + 1; return object("picture") end
local released = 0
function rendering:ReleaseRenderTarget2D() released = released + 1 end
function rendering:BeginDrawCanvasToRenderTarget(_, _, canvas) opened = opened + 1; canvas.Canvas = pen end
function rendering:EndDrawCanvasToRenderTarget() closed = closed + 1 end

-- Widgets --------------------------------------------------------------------
local widgets, labels, images = {}, {}, {}
StaticConstructObject = function(kind)
    local item = object("widget", {Font = {OutlineSettings = {}}, visible = true})
    function item:AddChildToCanvas(child)
        local slot = object("slot")
        function slot:SetPosition(place) child.place = place end
        function slot:SetSize() end
        function slot:SetAutoSize() end
        function slot:SetAlignment() end
        return slot
    end
    for _, name in ipairs({"SetColorAndOpacity", "SetFont", "SetRenderTransformAngle", "SetClipping",
        "SetDesiredSizeInViewport", "SetAlignmentInViewport", "SetPositionInViewport", "SetAnchorsInViewport"}) do item[name] = function() end end
    function item:SetBrushResourceObject(picture) self.picture = picture end
    function item:SetText(text) self.text = text end
    function item:SetVisibility(value) self.visible = value ~= 2 end
    if kind.path:find("InputMappingContext", 1, true) then
        item.keys = {}
        function item:MapKey(action, key) assert(action.bConsumeInput) self.keys[key.KeyName:ToString()] = true end
    end
    function item:AddToViewport() self.shown = true end
    function item:RemoveFromParent() self.shown = false end
    if kind.path:find("UserWidget", 1, true) then widgets[#widgets + 1] = item; labels, images = {}, {} end
    if kind.path:find("Image", 1, true) then images[#images + 1] = item end
    if kind.path:find("TextBlock", 1, true) then labels[#labels + 1] = item end
    return item
end
local screen, shape = {X = 1920, Y = 1080}, 1
local layout = object("layout")
function layout:GetViewportSize() return screen end
function layout:GetViewportScale() return shape end
local statics = object("statics")
function statics:GetGameInstance() return object("instance") end
StaticFindObject = function(path)
    if path:find("KismetRenderingLibrary", 1, true) then return rendering end
    if path:find("WidgetLayoutLibrary", 1, true) then return layout end
    if path:find("GameplayStatics", 1, true) then return statics end
    return object(path, {path = path})
end

local function written(text)
    for _, item in ipairs(labels) do if item.visible and item.text == text then return item end end
end
local function window() return widgets[#widgets] and widgets[#widgets].shown == true end

-- World ----------------------------------------------------------------------
local world = object("world")
local level = object("level", {OwningWorld = world})
local cars = {}
FindAllOf = function(name) return name == "BP_train_master_BASE_C" and cars or {} end
-- The lists of keys of the game.
local applied, mapped = {}, {}
local input = object("input")
function input:HasMappingContext(list) return applied[list] ~= nil end
function input:AddMappingContext(list, priority) applied[list] = priority end
function input:RemoveMappingContext(list) applied[list] = nil end
local clock = object("clock", {["Current Time"] = {Ticks = (7 * 3600 + 5 * 60 + 59) * 10000000}})
FindFirstOf = function(name) return name == "EnhancedInputLocalPlayerSubsystem" and input or name == "GLOBAL_TIME_C" and clock or nil end
local function taken() for list, priority in pairs(applied) do return priority > 0 and list.keys end end
local data = require("ghost_map_data")
local trains = require("ghost_map_trains")

-- The place in the game for a place on the map.
local function game_place(x, y)
    local t = data.transform
    local dx, dy, d = x - t.a0, y - t.b0, t.ax * t.by - t.ay * t.bx
    return {X = (dx * t.by - dy * t.ay) / d, Y = (dy * t.ax - dx * t.bx) / d, Z = 0}
end
local function station(name) for _, item in ipairs(data.stations) do if item[3] == name then return item end end end
local function actor(place, fields)
    local item = object("actor", fields)
    item.at = place
    function item:GetOuter() return level end
    function item:K2_GetActorLocation() return self.at end
    function item:K2_GetActorRotation() return {Pitch = 0, Yaw = 0, Roll = 0} end
    return item
end
local function train(name, destination)
    local at = game_place(station(name)[1], station(name)[2])
    local loco
    for index = 0, 2 do
        local car = actor({X = at.X - index * 2050, Y = at.Y, Z = 0}, {Speed = 1500, Destinace = destination, StaniceID = station(name).id,
            speedLIMIT = 999, evidencni_cislo = "3925.638805", ["Vevc Given"] = tostring(1014 + index), ["IsLeftDoorOpen?"] = false, ["IsRightDoorOpen?"] = false})
        -- The body moves, the actor itself is only its root.
        car.train = object("body")
        function car.train:K2_GetComponentLocation() return car.at end
        function car.train:K2_GetComponentRotation() return {Pitch = 0, Yaw = 0, Roll = 0} end
        local made = at
        function car:K2_GetActorLocation() return made end
        loco = loco or car
        car.Loco = loco
        cars[#cars + 1] = car
    end
    return loco
end

local walker = actor(game_place(station("Flora")[1], station("Flora")[2]))
local keys = {}
local controller = object("controller", {Pawn = walker, bShowMouseCursor = false})
function controller:GetControlRotation() return {Pitch = 0, Yaw = 0, Roll = 0} end
function controller:WasInputKeyJustPressed(key) return keys[key.KeyName:ToString()] == true end

local down = {}
function controller:IsInputKeyDown(key) return down[key.KeyName:ToString()] == true end

local map = require("ghost_map")
local function panel_width() return require("ghost_map_panel").MAP_WIDTH end
local now, ghosts, writing, level_name = 1000, {}, false, "Metromap_03_23"
local room
local function tick(key)
    keys = key and {[key] = true} or {}
    now = now + 300
    map.tick(world, level_name, controller, ghosts, {}, writing, now, room, "me")
    keys = {}
end

-- Opening --------------------------------------------------------------------
tick()
assert(not window() and pictures == 0, "nothing is made until the map is wanted")
writing = true
tick("M")
assert(not window(), "a letter of a radio message is not a key")
writing, level_name = false, "StartMenu"
tick("M")
assert(not window(), "there is no map outside the line")
level_name = "Metromap_03_23"
tick("M")
assert(taken().NumPadTwo and taken().NumPadEight and not taken().NumPadOne, "in the cab 2 and 8 are power and brake")
assert(window() and map.opened() and opened > 0 and opened == closed)
assert(written("JSI TADY") and written("Tvoje poloha") and written("NEJBLIŽŠÍ STANICE") and written("0 m"))
do -- the messages of the radio have their place inside the map, above the keys and left of the side panel
    local at = map.text_place()
    assert(at.alignment.Y == 1 and at.position.Y < 928 / 2 - 46 and at.position.Y > 928 / 2 - 46 - 30 and at.position.X == -165)
end
assert(written("7:05") and written("7:05").place.X > panel_width(), "the time of the game on the right of the heading")
clock["Current Time"] = {Ticks = (86400 + 23 * 3600 + 59 * 60) * 10000000}
tick()
assert(written("23:59") and not written("7:05"), "it goes on, a day more does not matter")
clock.dead, clock = true, nil
tick()
assert(window() and not written("23:59"), "without the clock of the game there is no time")
clock = object("clock", {["Current Time"] = {Ticks = 0}})
tick()
assert(written("0:00"))
do -- the square in Brno is far from any station
    local home = walker.at
    walker.at = {X = 948100, Y = -949400, Z = 10140}
    tick() tick()
    assert(written("MÍSTO") and written("Brno, náměstí Svobody") and not written("NEJBLIŽŠÍ STANICE"))
    walker.at = home
    tick() tick()
    assert(written("NEJBLIŽŠÍ STANICE") and not written("MÍSTO"))
end
do -- the street Kaprova is above Staroměstská
    local home = walker.at
    walker.at = {X = -950000, Y = -950000, Z = 10100}
    tick() tick()
    assert(written("MÍSTO") and written("Kaprova") and written("NEJBLIŽŠÍ STANICE") and written("Staroměstská"))
    walker.at = home
    tick() tick()
    assert(written("NEJBLIŽŠÍ STANICE") and not written("MÍSTO") and not written("Kaprova"))
end
local flora = 0
for _, item in ipairs(labels) do if item.text == "Flora" then flora = flora + 1 end end
assert(flora == 2, "the station on the map and in the panel")
tick("M")
assert(not window() and not map.opened() and not map.text_place())
assert(not taken(), "without the map the keys drive again")
assert(pictures == 4 and released == 4, "and the memory of both pictures and both signs is free")
local panel = require("ghost_map_panel")
for _, item in ipairs({{3840, 1080, 1, 2165, 928}, {5120, 1440, 1440 / 1080, 2165, 928}, {2560, 1080, 1, 2165, 928}, {1920, 1080, 1, 1728, 928}, {1280, 720, 720 / 1080, 1728, 928}, {1024, 768, 1, 1250, 660}, {0, 0, 0, 1728, 928}}) do
    screen, shape = {X = item[1], Y = item[2]}, item[3]
    panel.fit(world)
    assert(math.abs(panel.MAP_WIDTH + 330 - item[4]) <= 1 and math.abs(panel.MAP_HEIGHT + 98 - item[5]) <= 1, item[1] .. "x" .. item[2])
end
screen, shape = {X = 3840, Y = 1080}, 1

-- A walking player in a moving train, then its driver. -----------------------
local riding = train("Dejvická", "SKALKA")
local other = train("Skalka", "DEJVICKÁ")
controller.Pawn = actor({X = riding.at.X + 300, Y = riding.at.Y + 50, Z = 90})
now = now + 3000
tick("M")
assert(written("JEDEŠ TADY") and written("SKALKA") and written("54 km/h") and written("Dejvická"), "a passenger sees his train")
assert(written("3") and written("zavřené") and written("—"), "999 is no limit")
assert(written("1014") and not written("3925") and not written("3925.638805"), "the number painted on the front")
riding.VEVC_front = object("sign", {Text = {ToString = function() return "1033" end}})
tick()
assert(written("1033") and not written("1014"), "what is really there goes first")
riding.VEVC_front = nil
tick()
do
    local function number(cars) return trains.about({kind = "player", cars = {}, ghost = {metadata = cars, motion = {}, peer = {train = {evc = "3925.1"}}}}).number end
    assert(number({a = {index = 1, number = "1014"}, b = {index = 2, number = "2001"}, c = {index = 4, number = "1017", possessed = true}}) == "1017")
    assert(number({b = {index = 2, number = "2001"}, a = {index = 1, number = "1014"}}) == "1014" and number({a = {index = 1}}) == nil)
end
assert(triangles > 0)
tick("M")
controller.Pawn = riding
tick("M")
assert(written("JEDEŠ TADY") and written("SKALKA"), "so does the driver")
local function on_map(name)
    for _, item in ipairs(labels) do if item.visible and item.text == name and item.place and item.place.X < require("ghost_map_panel").MAP_WIDTH and item.place.X > 0 then return item.place end end
end

-- His name goes with the train, not with the place where the game made it.
room = {you = "Eva"}
tick()
local named = on_map("Eva (ty)")
assert(named)
for _, car in ipairs(cars) do if car.Loco == riding then car.at = {X = car.at.X + 300000, Y = car.at.Y, Z = 0} end end
for _ = 1, 10 do tick() end
local moved_name = on_map("Eva (ty)")
assert(moved_name and math.abs(moved_name.X - named.X) < 60 and math.abs(moved_name.Y - named.Y) < 60, "the name stayed where the train was made")
for _, car in ipairs(cars) do if car.Loco == riding then car.at = {X = car.at.X - 300000, Y = car.at.Y, Z = 0} end end
for _ = 1, 10 do tick() end
room = nil

-- He leaves the cab and stays in his train.
do
    local class = riding.GetClass
    function riding:GetClass() return object("BP_Train_8171_C") end
    room = {you = "Eva"}
    tick() tick()
    assert(written("řídí 81-71"))
    controller.Pawn = actor({X = riding.at.X + 300, Y = riding.at.Y + 50, Z = 90})
    tick() tick()
    assert(written("ve své soupravě 81-71") and not written("veze se"))
    riding.GetClass, controller.Pawn, room = class, riding, nil
    for _ = 1, 10 do tick() end     -- the view comes to rest
end

-- The view goes with the train.
local before = {X = on_map("Dejvická").X, Y = on_map("Dejvická").Y}
for _, car in ipairs(cars) do if car.Loco == riding then car.at = {X = car.at.X + 5000, Y = car.at.Y, Z = 0} end end
tick() tick()
local after = on_map("Dejvická")
assert(math.abs(after.X - before.X) + math.abs(after.Y - before.Y) > 20, "the station moves away, not the train")

-- Other trains and the whole map ---------------------------------------------
tick("Period") tick()
assert(written("SLEDUJEŠ SOUPRAVU") and written("DEJVICKÁ"))
tick("Period") tick()
assert(written("JEDEŠ TADY") and written("SKALKA"), "after the last train comes the player again")
tick("Comma") tick()
assert(written("SLEDUJEŠ SOUPRAVU"))
for index = #cars, 1, -1 do if cars[index].Loco == other then cars[index].dead = true; table.remove(cars, index) end end
now = now + 3000
tick() tick()
assert(written("JEDEŠ TADY"), "a train that is gone is not followed")
tick("Home") tick()
assert(written("CELÁ MAPA"))
for _, item in ipairs(data.stations) do assert(item.part or written(item[3]), item[3] .. " is missing on the whole map") end
assert(written("Depo Hostivař"))
tick("Home") tick()
assert(written("JEDEŠ TADY"))
local drawn = opened
for _ = 1, 60 do tick("MouseScrollDown") end
for _ = 1, 60 do tick("PageUp") end
assert(opened > drawn and map.opened(), "zoom has its ends")

-- The numeric keyboard --------------------------------------------------------
tick("M") tick("M") tick()
local function hold(name, times)
    down = {[name] = true}
    for index = 1, times do tick(index == 1 and name or nil) end
    down = {}
    tick()
end
local start = {X = on_map("Dejvická").X, Y = on_map("Dejvická").Y}
hold("NumPadSix", 2)
local moved = on_map("Dejvická")
assert(written("VOLNÝ POHLED") and moved.X < start.X - 50 and math.abs(moved.Y - start.Y) < 1, "to the right")
hold("NumPadFour", 2)
hold("NumPadEight", 2)
moved = on_map("Dejvická")
assert(math.abs(moved.X - start.X) < 1 and moved.Y > start.Y + 50, "up")
hold("NumPadTwo", 2)
assert(math.abs(on_map("Dejvická").Y - start.Y) < 1)
-- A map moved away stays there although the train goes on.
hold("NumPadSix", 1)
moved = {X = on_map("Dejvická").X}
for _, car in ipairs(cars) do car.at = {X = car.at.X + 3000, Y = car.at.Y, Z = 0} end
tick() tick()
assert(math.abs(on_map("Dejvická").X - moved.X) < 1)
tick("NumPadFive") tick()
assert(written("CELÁ MAPA"), "5 does the same as Home")
tick("NumPadFive") tick()
assert(written("JEDEŠ TADY") and on_map("Dejvická"), "and back to the player")
for _ = 1, 20 do tick("Subtract") end
tick("NumPadFive") tick("NumPadFive") tick()
assert(written("JEDEŠ TADY") and not on_map("Skalka"), "back is close even after zooming out")
hold("NumPadFour", 400)
tick("NumPadFive") tick()
hold("NumPadSix", 1)
assert(written("VOLNÝ POHLED") and written("Skalka"), "the whole map can be moved as well")
tick("Home") tick()
assert(written("CELÁ MAPA"))
tick("NumPadFive") tick()
assert(written("JEDEŠ TADY") and not on_map("Skalka"), "and 5 goes back to the close view")
local function gap() local a, b = on_map("Dejvická"), on_map("Hradčanská") return a and b and math.abs(a.X - b.X) + math.abs(a.Y - b.Y) end
for _ = 1, 9 do tick("Subtract") end
local small = gap()
tick("Add") tick()
assert(gap() > small * 1.2)
hold("Subtract", 4)
assert(gap() < small, "a held key goes on")
local second = train("Flora", "SKALKA")
now = now + 3000
tick() tick("Decimal") tick()
assert(written("SLEDUJEŠ SOUPRAVU"))
tick("NumPadZero") tick()
assert(written("JEDEŠ TADY"))
-- The game set its lists of keys again.
applied = {}
now = now + 1000
tick()
assert(taken().NumPadEight)

-- Escape closes the map, and the game does not get it. ----------------------------
assert(taken().Escape)
writing = true
tick("Escape")
assert(window(), "it belongs to the line for writing")
writing = false
now = now - 250
tick("Escape")
assert(window(), "also the press that has just closed it")
tick()
down = {Escape = true}
tick("Escape")
assert(not window() and not map.opened() and taken().Escape, "the game would open its menu")
tick()
assert(taken().Escape, "still held")
down = {}
tick()
assert(not taken(), "then the keys drive again")
tick("M")
assert(window() and taken().NumPadTwo)
down = {Escape = true}
tick("Escape")
controller.bShowMouseCursor = true
tick()
assert(not taken(), "a menu gets all its keys")
controller.bShowMouseCursor, down = false, {}
tick("M") tick()
assert(window())

-- Names of the river ------------------------------------------------------------
local river = require("ghost_map_river")
local vltava = data.river_names[1]
assert(vltava.name == "Vltava" and #vltava.crossings > 0)
for _, zoom in ipairs({0.06, 0.18, 0.5, 2}) do
    river.reset()
    -- All of the river at once, so that no word is cut by the window.
    local names = 0
    do
        local letters, height = river.letters(0, 0, zoom, 1e6, 1e6, {})
        assert(height >= 17 and height <= 34)
        for number, letter in ipairs(letters) do
            assert(math.abs(letter.angle) <= 115, "never upside down")
            if letter.text ~= "V" and letters[number - 1] then
                local before = letters[number - 1]
                local apart = math.sqrt((letter.x - before.x) ^ 2 + (letter.y - before.y) ^ 2)
                assert(apart > height * 0.5 and apart < height * 1.3, "letters one after another")
                assert(math.abs((letter.angle - before.angle + 180) % 360 - 180) <= 24.1, "along a smooth bend")
            end
        end
        names = names + #letters / 6
    end
    assert(names >= 1 and names % 1 == 0, "the river has a name at every zoom")
end
river.reset()
local free_letters = river.letters(vltava.points[1], vltava.points[2], 0.5, 1e5, 1e5, {})
river.reset()
local blocked = river.letters(vltava.points[1], vltava.points[2], 0.5, 1e5, 1e5, {{x = 0, y = 0, left = -1e6, right = 1e6, top = -1e6, bottom = 1e6}})
assert(#free_letters >= 6 and #blocked == 0, "not over the names of stations")
river.reset()

-- Players --------------------------------------------------------------------
local motion = require("ghost_motion")
local at = game_place(station("Hradčanská")[1], station("Hradčanská")[2])
local track = motion.new and motion.new() or {samples = {}}
ghosts.a = {name = "Karel", motion = track, metadata = {}, on_foot = true, world_place = {point = {x = at.X, y = at.Y, z = 0}}}
tick("Home") tick()
-- A line of the panel, the same name stands also on the map.
local function row(text)
    for _, item in ipairs(labels) do
        if item.visible and item.text == text and item.place and item.place.X > require("ghost_map_panel").MAP_WIDTH then return item end
    end
end
assert(written("Karel") and written("HRÁČI") and row("Karel") and row("pěšky"))
-- In a room the player is in the list too, the first one. The crown belongs to who made
-- the room, the star to who runs it now; one player can have both.
local function shown_signs(line)
    local out = {}
    for _, item in ipairs(images) do
        if item.visible and item.place and item.picture and item.place.Y == line.place.Y + 1 then out[#out + 1] = item.picture end
    end
    return out
end
assert(#shown_signs(row("Karel")) == 0)
room = {you = "Eva", sdk = "25714832.0.3.140", founder_id = "me", admin_id = "me"}
controller.Pawn = walker
tick() tick()
local mine, his = row("Eva (ty)"), row("Karel")
assert(mine and his and mine.place.Y < his.place.Y and written("Eva (ty)"), "and by the mark on the map")
assert(#shown_signs(mine) == 2 and #shown_signs(his) == 0 and mine.place.X > his.place.X, "both signs before the name")
local function under(line)
    local at = {}
    for _, item in ipairs(labels) do
        if item.visible and item.text ~= "" and item.place and item.place.X > require("ghost_map_panel").MAP_WIDTH then at[item.place.Y - line.place.Y] = item.text end
    end
    return at[18], at[34], at[2]
end
do
    local way, place, version = under(mine)
    assert(way == "veze se" and place == "Flora" and version == "0.3.140")
    way, place, version = under(his)
    assert(way == "pěšky" and place == "Hradčanská" and version == "starší SDK")
    -- Where they are and how they travel.
    local karel = ghosts.a
    local function look(wanted)
        tick() tick()
        local way, place = under(row("Karel"))
        assert(way == wanted, way)
        return place
    end
    local function at_map(x, y) local p = game_place(x, y) return {point = {x = p.X, y = p.Y, z = 0}} end
    local flora, jirak = station("Flora"), station("Jiřího z Poděbrad")
    karel.world_place, karel.in_train = at_map((flora[1] + jirak[1]) / 2, (flora[2] + jirak[2]) / 2 + 40), true
    assert(look("veze se") == "Flora – Jiřího z Poděbrad")
    karel.ride = {with = "me", car = "x"}
    assert(look("veze se (Eva)") == "Flora – Jiřího z Poděbrad")
    karel.ride = {with = "gone", car = "x"}
    look("veze se")
    -- Out of the cab into the train that is still his, and into one of the game far from it.
    karel.ride = nil
    local spot = karel.world_place.point
    karel.metadata = {a = {index = 1, class = "BP_Train_8171_C"}, b = {index = 2, class = "BP_Train_8171_vagon_C"}}
    local function stands(dx)
        local poses = {}
        for index, key in ipairs({"a", "b"}) do
            poses[key] = {point = {x = spot.x + dx + index * 2050, y = spot.y, z = 0}, rotation = {pitch = 0, yaw = 0, roll = 0}}
        end
        karel.motion = {samples = {{at = now, poses = poses}}}
    end
    stands(-2050)
    assert(look("ve své soupravě 81-71") == "Flora – Jiřího z Poděbrad")
    stands(60000)
    look("veze se")
    karel.motion, karel.metadata = {samples = {}}, {}
    karel.ride, karel.in_train, karel.world_place = nil, nil, at_map(4654, 548)
    assert(look("pěšky") == "Depo Hostivař")
    karel.on_foot, karel.in_cab, karel.metadata, karel.world_place = false, true, {a = {class = "BP_Train_8171_vagon_C"}}, at_map(-4300, -2235)
    assert(look("řídí 81-71") == "obrat Dejvická")
    karel.metadata = {a = {class = "BP_Train_Master_TM_NewOVRDRW_V2_C"}}
    karel.world_place = at_map(4600, 1000)
    assert(look("řídí Ečs") == "Skalka – Depo Hostivař")
    karel.on_foot, karel.in_cab, karel.metadata, karel.world_place = true, nil, {}, {point = {x = 948100, y = -949400, z = 10140}}
    assert(look("pěšky") == "Brno, náměstí Svobody", "the same as he sees himself")
    karel.world_place = {point = {x = -951000, y = -949000, z = 10100}}
    assert(look("pěšky") == "Kaprova")
    karel.world_place = {point = {x = -308758, y = 884734, z = 10260}}
    assert(look("pěšky") == "Dispečink", "the dispatcher's hall in the depot")
    karel.world_place = {point = {x = -310658, y = 884534, z = 9600}}
    assert(look("pěšky") == "Depo Hostivař", "the yard by the house, where the trains go")
    karel.world_place = {point = {x = -51728, y = 47437, z = 0}}
    assert(look("pěšky") == "Staroměstská", "the hall below the street")
    karel.name = string.rep("X", 40)
    tick() tick()
    assert(row(string.rep("X", 22) .. "…"), "a long name ends before the version")
    karel.name = "Dlouhá přezdívka hráče"
    tick() tick()
    assert(row("Dlouhá přezdívka hráče"), "an ordinary one is whole")
    karel.name, karel.world_place = "Karel", {point = {x = at.X, y = at.Y, z = 0}}
    -- More of them than there is room for take turns, everybody is shown.
    for index = 1, 20 do ghosts["b" .. index] = {name = "N" .. index, motion = {samples = {}}, metadata = {}, on_foot = true, world_place = karel.world_place} end
    local seen, lowest = {}, 0
    for _ = 1, 400 do
        tick()
        for _, item in ipairs(labels) do
            local name = item.visible and item.text and item.place and item.place.X > 1500 and item.text:match("^(N%d+)$")
            if name then seen[name] = true lowest = math.max(lowest, item.place.Y + 58) end
        end
    end
    local count = 0
    for _ in pairs(seen) do count = count + 1 end
    assert(count == 20 and lowest <= 928 - 46 - 144 + 1, count .. " players, down to " .. lowest)
    for index = 1, 20 do ghosts["b" .. index] = nil end
    tick() tick()
    assert(written("HRÁČI") and not written("N1"))
end
room = {you = "Eva", sdk = "25714832.0.3.140", founder_id = "me", admin_id = "a"}
tick() tick()
assert(#shown_signs(mine) == 1 and #shown_signs(his) == 1 and shown_signs(mine)[1] ~= shown_signs(his)[1], "somebody else runs it now")
room = {you = "Eva", sdk = "25714832.0.3.140"}
tick() tick()
assert(#shown_signs(mine) == 0 and #shown_signs(his) == 0, "an older version says nothing about them")
room = nil
tick() tick()
assert(row("Karel") and not written("Eva (ty)"))
ghosts.a = nil
tick() tick()
assert(not written("Karel"), "names of players who left are hidden")

-- A train of another player in a bend, from near and from far away -----------------
-- 45 km/h round a circle of 300 m; the messages come unevenly and some get lost.
math.randomseed(7)
for _, case in ipairs({{33, 5}, {95, 30}, {330, 40}}) do
    local gap, jitter = case[1], case[2]
    local speed, radius, spacing = 1250, 30000, 2050
    local function sample(at)
        local poses = {}
        for car = 1, 4 do
            local turn = (speed * at / 1000 - car * spacing) / radius
            poses[car] = {point = {x = radius * math.cos(turn), y = radius * math.sin(turn), z = 0}, rotation = {pitch = 0, yaw = math.deg(turn) + 90, roll = 0}}
        end
        return {at = at, poses = poses}
    end
    local samples, sent, last, slow, fast, short, long = {}, 0, nil, 1e9, 0, 1e9, 0
    for clock = 1000, 21000, 33 do
        while sent + gap <= clock do
            sent = sent + gap
            if math.random() > 0.03 then samples[#samples + 1] = sample(sent + (math.random() - 0.5) * jitter) end
            if #samples > 6 then table.remove(samples, 1) end
        end
        local poses = trains.steady("bend" .. gap, samples, clock)
        local a, b = poses[1].point, poses[2].point
        if last and clock > 5000 then
            local moved = math.sqrt((a.x - last.x) ^ 2 + (a.y - last.y) ^ 2) / 0.033 / speed
            slow, fast = math.min(slow, moved), math.max(fast, moved)
            local apart = math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
            short, long = math.min(short, apart), math.max(long, apart)
        end
        last = a
    end
    print(string.format("map in a bend, a message in %d ms: speed %.2f to %.2f, cars %.1f to %.1f m apart", gap, slow, fast, short / 100, long / 100))
    assert(short > 2030 and long < 2055, "the train keeps its length")
    assert(slow > 0.7 and fast < 1.3, "and neither stops nor jumps")
end

-- Closing by the game ---------------------------------------------------------
controller.bShowMouseCursor = true
tick()
assert(not window(), "a menu of the game takes the place of the map")
tick("M")
assert(not window())
controller.bShowMouseCursor = false
now = now + 1000
tick("M")
assert(window())
widgets[#widgets].dead = true
tick()
assert(not map.opened(), "the game threw the window away")
now = now + 1000
tick("M")
assert(window())
-- A broken drawing closes the map, the canvas is given back.
function pen:K2_DrawTexture() error("broken") end
print = function() end
tick()
assert(not window() and opened == closed and not taken())
map.release()
-- Brno is on the map where it really lies, though it stands near the tracks in the game.
do
    local place = require("ghost_map_trains").place
    local x, y = place({x = 950000, y = -950000, z = 10000})
    local x2, y2 = place({x = 950000, y = -940000, z = 10000})
    local muzeum = station("Muzeum")
    local far = math.sqrt((x - muzeum[1]) ^ 2 + (y - muzeum[2]) ^ 2) / 0.834 / 1000
    assert(far > 180 and far < 190 and x > muzeum[1] and y > muzeum[2], "south-east, " .. far .. " km")
    assert(math.abs(math.sqrt((x2 - x) ^ 2 + (y2 - y) ^ 2) - 83.4) < 0.2, "a step there is a step on the map")
end
-- The street is above its door, a metre there is a metre to the east or south.
do
    local trains, where = require("ghost_map_trains"), require("ghost_map_place")
    local door_x, door_y = trains.place({x = -51728, y = 47437, z = 0})
    local x, y = trains.place({x = -950000, y = -950000, z = 10000})
    assert(math.abs(x - door_x) < 0.01 and math.abs(y - door_y) < 0.01)
    local x2, y2 = trains.place({x = -940000, y = -945000, z = 10000})
    assert(math.abs(x2 - x - 100) < 0.01 and math.abs(y2 - y - 50) < 0.01)
    assert(where.street({x = -889000, y = -950000}) == nil and where.street({x = 950000, y = -950000}) == nil and where.street({x = -51728, y = 47437}) == nil)
end
io.write("BisGhost map harness passed\n")
