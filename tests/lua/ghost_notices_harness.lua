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
    item.children = {}
    function item:AddChild(child) self.children[#self.children + 1] = child; return object("slot") end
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
FName = function(name) return name end
local key, held
local context = object("controller", {WasInputKeyJustPressed = function(_, wanted) return wanted.KeyName == key end, MyHUD = object("hud", {HUD = object("main", {VerticalBox_0 = box})})})

local notices = require("ghost_notices")
local now = 0
local writing, below = false, nil
local level = "Metromap_03_23"
local function tick(payload) now, time = now + 300, time + 0.3; notices.tick(object("world"), context, payload, now, writing, level, below, held) end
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

-- The text of the SDK in the same corner has one more line as long as the scripts are old.
local overlay, news = require("ghost_overlay"), {modes = {telemetry = true}, news = {scripts = "old"}}
overlay.tick(object("world"), news, now)
below = overlay.below()
tick({room = room, notices = {{id = 41, text = "pod upozorněním"}}})
assert(root.point.Y == 40 and not root.dead and labels[#labels].text:match("pod upozorněním$"))
news.news = nil
overlay.tick(object("world"), news, now)
below = overlay.below()
tick({room = room})
assert(root.point.Y == 20 and labels[#labels].text:match("pod upozorněním$"), "and back up")
overlay.reset()
below = nil

-- Until the player sits in a cab, nobody else sees the train ----------------
notices.reset()
time = time + 30
-- The words of the rules come from the SDK, see rule_states in room_list.py.
local RULES = {{"AI vlaky", "bez provozu"}, {"Kolize", "zapnuty"}, {"Limity ARS", "bez limitů"}}
local waiting = {admin = false, admin_name = "Eva", needs_cab = true, rules = {"a", "b", "c"}, rule_rows = RULES}
local rules = {disable_ai_trains = true}
-- The panel in the middle: its texts in the order in which they are read.
local function panel()
    local found, texts = root, {}
    if not (found and found.WidgetTree and found.WidgetTree.RootWidget and #found.WidgetTree.RootWidget.children > 0) then return nil end
    local function walk(item)
        if item.text then texts[#texts + 1] = item.text end
        for _, child in ipairs(item.children) do walk(child) end
    end
    walk(found.WidgetTree.RootWidget)
    return table.concat(texts, "|"), found
end
local function ticks(count, payload) for _ = 1, count do tick(payload) end end
root = nil
tick({room = waiting, config = rules})
assert(not panel(), "not while the world is still settling")
ticks(12, {room = waiting, config = rules})
local text, middle = panel()
assert(text == "VÍTEJ V MULTIPLAYERU|Správce: Eva|JAK SE TU HRAJE|AI vlaky|bez provozu|Kolize|zapnuty|Limity ARS|bez limitů|"
    .. "Ostatní hráči uvidí tvoji soupravu, až usedneš do její kabiny.\nAktivní soupravu poznáš na dashboardu.|F1: zavřít nebo znovu ukázat", text)
assert(middle.anchors.Minimum.X == 0.5 and middle.anchors.Maximum.Y > 0.3)
tick({room = waiting, config = rules, notices = {{id = 50, text = "Hráč Eva se připojil."}}})
assert(labels[#labels].text == "Hráč Eva se připojil.", "the messages of the room stay on their own")
assert(not middle.dead)
ticks(50, {room = waiting, config = rules})
assert(middle.dead, "it must not cover the view for long")
root = nil
ticks(50, {room = waiting, config = rules})
assert(not panel(), "only once in a world")
notices.reset()
ticks(12, {room = waiting, config = rules})
text, middle = panel()
assert(text and not middle.dead)
tick({room = room})
assert(middle.dead, "gone as soon as the train is shared")
time = time + 9
tick({room = room})

-- A player already sitting in a cab is told how the room is set -------------
notices.reset()
root = nil
room.rules, room.rule_rows = {"a"}, {{"AI vlaky", "v provozu"}, {"Limity ARS", "povoleny"}}
ticks(9, {room = room})
assert(not panel(), "not while the world is still settling")
ticks(3, {room = room})
text, middle = panel()
assert(text == "VÍTEJ V MULTIPLAYERU|JAK SE TU HRAJE|AI vlaky|v provozu|Limity ARS|povoleny|F1: zavřít nebo znovu ukázat", text)
room.rules, room.rule_rows = {"b"}, {{"AI vlaky", "v provozu"}, {"Limity ARS", "bez limitů"}}
tick({room = room})
text = panel()
assert(text:find("bez limitů", 1, true) and middle.dead and not root.dead, "it follows a change while it is shown")
middle = root
local lang = require("ghost_lang")
local current = lang.current
lang.current = function() return "de" end
tick({room = room})
assert(middle.dead and not root.dead, "another language means another panel")
lang.current = current
tick({room = room})
middle = root
writing = true
tick({room = room})
assert(middle.visibility == 2 and not middle.dead, "the menu of the radio is at the same place")
writing = false
tick({room = room})
assert(middle.visibility == 3)
ticks(50, {room = room})
assert(middle.dead)
root = nil
tick({})
ticks(20, {room = room})
assert(not panel(), "a short dropout does not welcome the driver again")
tick({})
room.rules = {"c"}
ticks(20, {room = room})
assert(panel(), "a room set differently does")
tick({})

-- F1 brings the same panel back, with what holds now, and puts it away --------
local function press(payload) key = "F1" tick(payload) key = nil end
ticks(70, {room = room})
root = nil
press({room = room})
text, middle = panel()
assert(text and text:find("JAK SE TU HRAJE|AI vlaky|v provozu", 1, true), "F1 shows how the room is set")
assert(middle.anchors.Minimum.X == 0.5, "at the same place")
room.admin_name, room.rule_rows = "Karel", {{"AI vlaky", "bez provozu"}}
tick({room = room})
text = panel()
assert(text:find("Správce: Karel|JAK SE TU HRAJE|AI vlaky|bez provozu", 1, true) and middle.dead, "what holds now " .. text)
middle = root
press({room = room})
assert(middle.dead, "F1 again puts it away")
root = nil
ticks(60, {room = room})
assert(not panel(), "and it stays away")
press({room = room})
middle = root
ticks(48, {room = room})
assert(not middle.dead)
ticks(4, {room = room})
assert(middle.dead, "or it goes after the usual time")
for name, set in pairs({writing = function(on) writing = on end, map = function(on) held = on end, dialog = function(on) context.bShowMouseCursor = on end}) do
    root = nil
    set(true)
    press({room = room})
    assert(not panel(), "not over the " .. name)
    set(false)
    ticks(3, {room = room})
    assert(not panel(), "and not after it " .. name)
end
press({})
assert(not panel(), "nothing outside a room")
level = "StartMenu"
press({room = room})
assert(not panel(), "nothing in the main menu")
level = "Metromap_03_23"
-- In the first seconds it comes at once, and not a second time by itself.
notices.reset()
press({room = room})
middle = root
assert(panel() and not middle.dead)
press({room = room})
root = nil
ticks(30, {room = room})
assert(middle.dead and not panel())
room.admin_name, room.rule_rows = nil, {{"AI vlaky", "v provozu"}, {"Limity ARS", "bez limitů"}}
tick({})

-- The main menu is a world, too, but nobody has entered the game there -------
notices.reset()
level = "StartMenu"
root = nil
for _ = 1, 20 do tick({room = room, config = rules}) end
assert(not panel(), "no welcome in the main menu")
tick({room = room, config = rules, notices = {{id = 60, text = "Hráč Eva se připojil."}}})
assert(labels[#labels].text == "Hráč Eva se připojil.", "the messages of the room are shown there")
time = time + 9
notices.reset()
level = "Metromap_03_23"
root = nil
for _ = 1, 20 do tick({room = room, config = rules}) end
assert(panel(), "it waits for the world of the game")
notices.reset()
ticks(20, {room = {admin = true, admin_name = "Já", name = "Večerní {name} %1", rules = room.rules, rule_rows = room.rule_rows}})
assert(panel():find("VÍTEJ V MÍSTNOSTI|Večerní {name} %1|Správce místnosti jsi ty.|JAK SE TU HRAJE|AI vlaky|v provozu", 1, true) == 1, panel())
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
