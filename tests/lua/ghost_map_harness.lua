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
    for _, name in ipairs({"SetColorAndOpacity", "SetFont", "SetBrushResourceObject", "SetClipping",
        "SetDesiredSizeInViewport", "SetAlignmentInViewport", "SetPositionInViewport", "SetAnchorsInViewport"}) do item[name] = function() end end
    function item:SetText(text) self.text = text end
    function item:SetVisibility(value) self.visible = value ~= 2 end
    function item:AddToViewport() self.shown = true end
    function item:RemoveFromParent() self.shown = false end
    if kind.path:find("UserWidget", 1, true) then widgets[#widgets + 1] = item; labels = {} end
    if kind.path:find("TextBlock", 1, true) then labels[#labels + 1] = item end
    return item
end
local statics = object("statics")
function statics:GetGameInstance() return object("instance") end
StaticFindObject = function(path)
    if path:find("KismetRenderingLibrary", 1, true) then return rendering end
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
FindFirstOf = function() end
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
assert(window() and map.opened() and opened > 0 and opened == closed)
assert(written("JSI TADY") and written("Tvoje poloha") and written("NEJBLIŽŠÍ STANICE") and written("0 m"))
local flora = 0
for _, item in ipairs(labels) do if item.text == "Flora" then flora = flora + 1 end end
assert(flora == 2, "the station on the map and in the panel")
tick("M")
assert(not window() and not map.opened())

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
    for _, item in ipairs(labels) do if item.visible and item.text == name and item.place and item.place.X < 990 and item.place.X > 0 then return item.place end end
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
assert(not window() and opened == closed)
map.release()
io.write("BisGhost map harness passed\n")
