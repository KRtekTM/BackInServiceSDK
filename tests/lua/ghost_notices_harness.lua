-- Messages on the screen: those from the room, and those of the game.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path

local function object(name, fields)
    local item = fields or {}
    function item:IsValid() return not self.dead end
    function item:GetAddress() return tostring(self) end
    return item
end
FText = function(text) return text end
StaticFindObject = function(path)
    return object(path, {GetGameInstance = function() return object("game") end})
end
local labels, root = {}, nil
StaticConstructObject = function(kind)
    local item = object("widget", {Font = {OutlineSettings = {}}})
    function item:SetFont() end
    function item:SetJustification(value) self.centered = value end
    function item:SetAnchorsInViewport(value) self.anchors = value end
    function item:SetText(text) self.text = text; labels[#labels + 1] = self end
    function item:AddToViewport() self.shown = true; root = self end
    function item:SetVisibility(value) self.visibility = value end
    function item:SetAlignmentInViewport() end
    function item:SetPositionInViewport(point) self.point, self.anchors = point, nil end
    function item:RemoveFromParent() self.dead = true end
    return item
end
local time = 100
os.clock = function() return time end
local rows = {}
local box = object("box")
function box:GetChildrenCount() return #rows end
function box:GetChildAt(index) return rows[index + 1] end
local function row(text)
    return object("row", {MAIN_TEXT = object("label", {GetText = function() return {ToString = function() return text end} end})})
end
local context = object("controller", {MyHUD = object("hud", {HUD = object("main", {VerticalBox_0 = box})})})

local notices = require("ghost_notices")
local now = 0
local writing = false
local level = "Metromap_03_23"
local function tick(payload) now, time = now + 300, time + 0.3; notices.tick(object("world"), context, payload, now, writing, level) end
local room = {admin = false}

-- From the room --------------------------------------------------------------
tick({room = room})
assert(#labels == 0, "nothing to show, nothing created")
tick({room = room, notices = {{id = 10, text = "Hráč Eva se připojil."}}})
tick({room = room, notices = {{id = 10, text = "Hráč Eva se připojil."}, {id = 11, text = "Novým správcem místnosti je hráč Eva."}}})
local label = labels[#labels]
assert(label.text == "Hráč Eva se připojil.\nNovým správcem místnosti je hráč Eva.")
assert(root.visibility == 3 and root.point.X < 10 and root.point.Y < 30)
time = time + 9
tick({room = room, notices = {{id = 10, text = "Hráč Eva se připojil."}, {id = 11, text = "x"}}})
assert(root.visibility == 2, "a message disappears and does not come back")
local many = {}
for index = 1, 9 do many[index] = {id = 20 + index, text = "č. " .. index} end
tick({room = room, notices = many})
assert(labels[#labels].text:match("^č. 4\n") and labels[#labels].text:match("č. 9$"))
-- A message that came during a loading screen is shown in the new map.
notices.reset()
tick({room = room, notices = {{id = 40, text = "po načtení"}}})
assert(labels[#labels].text:match("po načtení$"))

-- Until the player sits in a cab, nobody else sees the train ----------------
notices.reset()
time = time + 30
local waiting = {admin = false, needs_cab = true}
local rules = {disable_ai_trains = true, train_collisions = true, ars_limits = false, shared_passengers = true, radio_actions = true, buy_equipment = true}
local function reminder()
    for index = #labels, 1, -1 do
        if labels[index].text:match("^Vítej v multiplayeru%..*\n\nOstatní hráči uvidí tvoji soupravu, až usedneš do její kabiny") then return labels[index], index end
    end
end
tick({room = waiting, config = rules})
assert(not reminder(), "not while the world is still settling")
for _ = 1, 12 do tick({room = waiting, config = rules}) end
local text, position = reminder()
assert(text.text:find("\n\nAI vlaky: vypnuté\nKolize souprav: zapnuté\nLimity ARS: vypnuté\nSpoleční cestující: zapnutí\nPřímé interakce vysílačkou: zapnuté\nOsobní vybavení: k nákupu v obchodě\n\n", 1, true), text.text)
local middle = root
assert(text and text.centered == 1 and middle.anchors.Minimum.X == 0.5 and middle.anchors.Maximum.Y > 0.3)
tick({room = waiting, config = rules, notices = {{id = 50, text = "Hráč Eva se připojil."}}})
assert(labels[#labels].text == "Hráč Eva se připojil.", "the messages of the room stay on their own")
assert(not middle.dead)
for _ = 1, 50 do tick({room = waiting, config = rules}) end
assert(middle.dead, "it must not cover the view for long")
for _ = 1, 50 do tick({room = waiting, config = rules}) end
assert(select(2, reminder()) == position, "only once in a world")
notices.reset()
for _ = 1, 12 do tick({room = waiting, config = rules}) end
middle = root
assert(select(2, reminder()) ~= position and not middle.dead)
tick({room = room})
assert(middle.dead, "gone as soon as the train is shared")
time = time + 9
tick({room = room})

-- A player already sitting in a cab is told how the room is set -------------
notices.reset()
local before = #labels
for _ = 1, 9 do tick({room = room, config = {disable_ai_trains = false, train_collisions = false}}) end
assert(#labels == before, "not while the world is still settling")
for _ = 1, 3 do tick({room = room, config = {disable_ai_trains = false, train_collisions = false}}) end
assert(labels[#labels].text == "Vítej v multiplayeru.\n\nAI vlaky: jezdí\nKolize souprav: vypnuté\nLimity ARS: zapnuté\nSpoleční cestující: vypnutí\nPřímé interakce vysílačkou: vypnuté\nOsobní vybavení: má každý")
middle = root
tick({room = room, config = {disable_ai_trains = false, train_collisions = false, ars_limits = false}})
assert(labels[#labels].text:find("Limity ARS: vypnuté", 1, true) and root == middle, "it follows a change while it is shown")
writing = true
tick({room = room, config = {disable_ai_trains = false, train_collisions = false}})
assert(middle.visibility == 2 and not middle.dead, "the menu of the radio is at the same place")
writing = false
tick({room = room, config = {disable_ai_trains = false, train_collisions = false}})
assert(middle.visibility == 3)
for _ = 1, 50 do tick({room = room, config = {disable_ai_trains = false, train_collisions = false}}) end
assert(middle.dead)
before = #labels
tick({})
for _ = 1, 20 do tick({room = room, config = {disable_ai_trains = false, train_collisions = false}}) end
assert(#labels == before, "a short dropout does not welcome the driver again")
tick({})
for _ = 1, 20 do tick({room = room, config = rules}) end
assert(#labels == before + 1, "a room set differently does")
tick({})

-- The main menu is a world, too, but nobody has entered the game there -------
notices.reset()
level = "StartMenu"
before = #labels
for _ = 1, 20 do tick({room = room, config = rules}) end
assert(#labels == before, "no welcome in the main menu")
tick({room = room, config = rules, notices = {{id = 60, text = "Hráč Eva se připojil."}}})
assert(labels[#labels].text == "Hráč Eva se připojil.", "the messages of the room are shown there")
time = time + 9
notices.reset()
level = "Metromap_03_23"
before = #labels
for _ = 1, 20 do tick({room = room, config = rules}) end
assert(#labels == before + 1 and labels[#labels].text:match("^Vítej v multiplayeru%."), "it waits for the world of the game")
notices.reset()
time = time + 9

-- From the game --------------------------------------------------------------
assert(notices.export() == "")
rows = {object("profile"), row("starší hláška")}
notices.reset()
tick({room = room})
assert(notices.export() == "", "what was there before is not news")
rows[#rows + 1] = row('Zásah "ARS"\r\nZtrácíte 500 bodů')
tick({room = room})
tick({room = room})
local text = notices.export()
assert(text:match('^,"messages":%[{"id":%d+,"text":"Zásah \\u0022ARS\\u0022\\u000d\\u000aZtrácíte 500 bodů"}%]$'), text)
table.remove(rows, 2)
rows[#rows + 1] = row("Vlak narazil!")
tick({room = room})
assert(select(2, notices.export():gsub('"id"', "")) == 2)
rows[#rows + 1] = row("mimo místnost")
tick({})
tick({room = room})
assert(not notices.export():find("mimo", 1, true), "outside a room the messages stay private")
io.write("BisGhost notices harness passed\n")
