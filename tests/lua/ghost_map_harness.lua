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
local widgets, labels = {}, {}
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
    for _, name in ipairs({"SetColorAndOpacity", "SetFont", "SetBrushResourceObject", "SetRenderTransformAngle", "SetClipping",
        "SetDesiredSizeInViewport", "SetAlignmentInViewport", "SetPositionInViewport", "SetAnchorsInViewport"}) do item[name] = function() end end
    function item:SetText(text) self.text = text end
    function item:SetVisibility(value) self.visible = value ~= 2 end
    if kind.path:find("InputMappingContext", 1, true) then
        item.keys = {}
        function item:MapKey(action, key) assert(action.bConsumeInput) self.keys[key.KeyName:ToString()] = true end
    end
    function item:AddToViewport() self.shown = true end
    function item:RemoveFromParent() self.shown = false end
    if kind.path:find("UserWidget", 1, true) then widgets[#widgets + 1] = item; labels = {} end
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
FindFirstOf = function(name) return name == "EnhancedInputLocalPlayerSubsystem" and input or nil end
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
            speedLIMIT = 999, evidencni_cislo = "12", ["IsLeftDoorOpen?"] = false, ["IsRightDoorOpen?"] = false})
        -- The body moves, the actor itself is only its root.
        car.train = object("body")
        function car.train:K2_GetComponentLocation() return car.at end
        function car.train:K2_GetComponentRotation() return {Pitch = 0, Yaw = 0, Roll = 0} end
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
local now, ghosts, writing, level_name = 1000, {}, false, "Metromap_03_23"
local function tick(key)
    keys = key and {[key] = true} or {}
    now = now + 300
    map.tick(world, level_name, controller, ghosts, {}, writing, now)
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
local flora = 0
for _, item in ipairs(labels) do if item.text == "Flora" then flora = flora + 1 end end
assert(flora == 2, "the station on the map and in the panel")
tick("M")
assert(not window() and not map.opened())
assert(not taken(), "without the map the keys drive again")
assert(released == 2, "and the memory of both pictures is free")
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
assert(triangles > 0)
tick("M")
controller.Pawn = riding
tick("M")
assert(written("JEDEŠ TADY") and written("SKALKA"), "so does the driver")
local function on_map(name)
    for _, item in ipairs(labels) do if item.visible and item.text == name and item.place and item.place.X < require("ghost_map_panel").MAP_WIDTH and item.place.X > 0 then return item.place end end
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
assert(written("Karel") and written("HRÁČI\nKarel · pěšky"))
ghosts.a = nil
tick() tick()
assert(not written("Karel"), "names of players who left are hidden")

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
io.write("BisGhost map harness passed\n")
