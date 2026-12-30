-- The time choice in the main menu and the "no AI trains" option.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path

local object
function object(name, fields, class)
    local item = fields or {}
    function item:GetClass() return object(class or "Class") end
    function item:IsValid() return not self.dead end
    function item:GetAddress() return tostring(self) end
    function item:GetFName() return {ToString = function() return name end} end
    function item:GetFullName() return "Widget /Engine/Transient." .. name end
    return item
end

local actors = {}
FindAllOf = function(name) return actors[name] or {} end
FindFirstOf = function(name) return (actors[name] or {})[1] end
local events_table = object("events")
function events_table:GetRowNames() return {"5", "9", "12"} end
StaticFindObject = function(path) return path:find("DT_Mimoradnosti", 1, true) and events_table or object(path) end
FName = function(name) return {ToString = function() return name end} end
FText = function(text) return text end

-- The hidden label that keeps the text of the game.
package.preload.ghost_widget = function() return {valid = function(item) return item ~= nil end, show = function() end, remove = function() end, create = function()
    local kept = object("kept")
    function kept:SetText(value) self.text = value end
    function kept:GetText() return self.text end
    return {label = kept}
end} end

-- Menu -----------------------------------------------------------------------
local label
StaticConstructObject = function()
    label = object("note", {Font = {}})
    function label:SetFont() end
    function label:SetJustification() end
    function label:SetAutoWrapText() end
    function label:SetText(text) self.text = text end
    function label:SetVisibility(value) self.visibility = value end
    function label:RemoveFromParent() self.removed = true end
    return label
end
local function control()
    local item = object("control", {enabled = true, visibility = 0})
    function item:SetIsEnabled(value) self.enabled = value end
    function item:GetIsEnabled() return self.enabled end
    function item:SetVisibility(value) self.visibility = value end
    function item:GetVisibility() return self.visibility end
    function item:SetRenderOpacity(value) self.opacity = value end
    return item
end
local canvas = object("canvas")
function canvas:AddChildToCanvas()
    local slot = object("slot")
    for _, name in ipairs({"SetAnchors", "SetAlignment", "SetPosition", "SetSize"}) do slot[name] = function() end end
    return slot
end
local hour, minute, choice = control(), control(), control()
local chosen = {FName("12")}
function chosen:Empty() for index = #self, 1, -1 do self[index] = nil end end
local function chosen_names()
    local names = {}
    for index = 1, #chosen do names[index] = chosen[index]:ToString() end
    return table.concat(names, ",")
end
minute.ComboBoxString = control()
local list = minute.ComboBoxString
local grey = {A = 1}
list.WidgetStyle = {ComboButtonStyle = {ButtonStyle = {Disabled = {TintColor = {SpecifiedColor = grey}}}}}
local level_menu = object("menu", {WBP_ComboBox_mu = choice, ["Aktivni Mimoradnosti"] = chosen, WBP_Slider_hour = hour, WBP_ComboBox_min = minute,
    MenuCanvasPanel = canvas, WidgetTree = object("tree")}, "WBP_LevelSelectionMenu_BIS_C")
local function layer(...)
    local item = object("layer", {children = {...}})
    function item:GetChildrenCount() return #self.children end
    function item:GetChildAt(index) return self.children[index + 1] end
    return item
end
local container = object("container", {MainLayerRef = layer(level_menu), DialogLayerRef = layer()})
actors.WBP_MenuContainer_BIS_C = {container}

local title = object("title", {text = "START"})
function title:GetText() return {ToString = function() return self.text end} end
function title:SetText(text) self.text = text end
level_menu.MenuTitle = title

local menu = require("ghost_menu")
local now = 0
local function open_menu(room) now = now + 300; menu.tick("StartMenu", {room = room, world = {events = {"9", "5", "77"}}}, now) end
open_menu(nil)
assert(hour.enabled and minute.enabled and choice.enabled and not label, "outside a room the menu stays as it is")
assert(title.text == "START")
open_menu({admin = false, admin_name = "Karel"})
assert(not hour.enabled and not minute.enabled and not choice.enabled)
assert(chosen_names() == "5,9", "the level takes the known events of the room")
assert(hour.visibility == 3 and minute.visibility == 3 and not list.enabled and grey.A == 0)
assert(title.text == "Hra více hráčů: hráč")
minute:SetIsEnabled(true)
open_menu({admin = false, admin_name = "Karel"})
assert(not minute.enabled, "the menu must not unlock the minutes by itself")
assert(label.text == "Čas a mimořádné události určuje správce místnosti, proto je zde nelze změnit." and label.visibility == 3)
open_menu({admin = true})
chosen:Empty()
open_menu({admin = true})
assert(chosen_names() == "", "the administrator's own choice stays")
assert(hour.enabled and minute.enabled and choice.enabled and label.text:find("Jsi správce místnosti", 1, true) == 1)
assert(hour.visibility == 0 and minute.visibility == 0 and list.enabled and grey.A == 1)
assert(title.text == "Hra více hráčů: správce")
open_menu({admin = true, name = "Večerní směna"})
assert(title.text == "Hra více hráčů: správce – Večerní směna")
open_menu({admin = true, name = "Večerní směna", password = false})
assert(title.text == "Hra více hráčů: správce – Večerní směna (bez hesla)")
open_menu({admin = true, name = "Večerní směna", password = true})
assert(title.text == "Hra více hráčů: správce – Večerní směna (s heslem)")

-- The founder comes back to a room where the others play: its events stay until they pick others.
local events, index = require("ghost_events"), 1
choice.ComboBoxString = control()
function choice.ComboBoxString:GetSelectedIndex() return index end
local function come_back(admin, map)
    now = now + 300
    menu.tick("StartMenu", {room = {admin = admin}, peers = {{world_id = map}}, world = {world_id = "Metromap", events = {"9", "5"}}}, now)
end
come_back(true, "StartMenu")
assert(chosen_names() == "" and not events.inherited("Metromap"), "nobody plays there")
come_back(true, "Metromap")
assert(chosen_names() == "5,9" and events.inherited("Metromap") and not events.inherited("Other"))
assert(choice.enabled and label.text:find("ostatní už hrají", 1, true))
index = 0
chosen:Empty()
come_back(true, "Metromap")
come_back(true, "Metromap")
assert(chosen_names() == "" and not events.inherited("Metromap"), "picked by the administrator")
assert(label.text:find("které zde nastavíš", 1, true))
come_back(false, "Metromap")
assert(chosen_names() == "5,9" and events.inherited("Metromap"), "who becomes the administrator while loading keeps them")
open_menu(nil)
assert(not events.inherited("Metromap"))
assert(hour.enabled and label.visibility == 1 and title.text == "START")
open_menu({admin = false})
menu.release()
assert(hour.enabled and minute.enabled and label.removed and title.text == "START", "unloading must unlock the menu")

-- The first page: its first button starts the multiplayer, past the tutorial.
local function button(text)
    local item = object("button", {ButtonText = object("text", {text = text})})
    function item.ButtonText:GetText() local now = self.text return {ToString = function() return now end} end
    function item.ButtonText:SetText(value) self.text = type(value) == "table" and value.ToString() or value end
    local column = object("column", {WidthOverride = 550})
    function column:SetWidthOverride(value) self.WidthOverride = value end
    local list_ = object("list")
    function list_:GetParent() return column end
    function item:GetParent() return list_ end
    item.column = column
    return item
end
local function front_page() return object("front", {PlayTitleScreenButton = button("START"), QuitTitleScreenButton = button("UKONČIT")}, "WBP_TitleScreenMenu_BIS_C") end
local answers = 0
local function question(page)
    local dialog = object("dialog", {SourceMenu = page, bDecisionDialogIsReady = false, opacity = 1}, "WBP_DecisionDialog_BIS_C")
    function dialog:SetRenderOpacity(value) self.opacity = value end
    dialog["BndEvt__WBP_DecisionDialog_DecisionButton_No_K2Node_ComponentBoundEvent_2_OnWidgetClicked__DelegateSignature"] = function() answers = answers + 1 end
    container.DialogLayerRef = layer(dialog)
    return dialog
end
local page = front_page()
local start = page.PlayTitleScreenButton
container.MainLayerRef, page.ActiveUserWidget = layer(page), start
open_menu(nil)
question(page)
open_menu(nil)
assert(start.ButtonText.text == "START" and answers == 0, "without a room the game asks as usual")
open_menu({admin = true})
open_menu({admin = true})
assert(start.ButtonText.text == "HRA VÍCE HRÁČŮ" and start.column.WidthOverride == 595)
local dialog = question(page)
open_menu({admin = true})
assert(answers == 0 and dialog.opacity == 0, "the question is hidden until it can be answered")
dialog.bDecisionDialogIsReady = true
open_menu({admin = true})
open_menu({admin = true})
assert(answers == 1, "the answer is given once")
page.ActiveUserWidget = page.QuitTitleScreenButton
dialog = question(page)
dialog.bDecisionDialogIsReady = true
open_menu({admin = true})
assert(answers == 1 and dialog.opacity == 1, "the question of the quit button belongs to the player")
container.DialogLayerRef = layer()
-- Coming back makes a new page while the old one still exists.
page = front_page()
container.MainLayerRef = layer(page)
open_menu({admin = false})
assert(page.PlayTitleScreenButton.ButtonText.text == "HRA VÍCE HRÁČŮ")
open_menu(nil)
assert(page.PlayTitleScreenButton.column.WidthOverride == 550)
assert(page.PlayTitleScreenButton.ButtonText.text == "START", "leaving the room gives the button its text back")
open_menu({admin = false})
menu.release()
assert(page.PlayTitleScreenButton.ButtonText.text == "START")

-- AI trains ------------------------------------------------------------------
local world = object("world")
local function placed(name, x, fields)
    local item = object(name, fields)
    function item:GetOuter() return object("level", {OwningWorld = world}) end
    item.train = object("body")
    function item.train:K2_GetComponentLocation() return {X = x, Y = 0, Z = 0} end
    function item:deleteTrain() self.dead = true end
    return item
end
local function number(text) return {ToString = function() return text end} end
local function train(x, evc, ai) return placed("train", x, {["isNAI?"] = ai, evidencni_cislo = number(evc)}) end
local spawner = placed("spawner", 0, {NAIspawner = true, spawner_enabled = true, spawner_obsazen = true, started = 0})
function spawner:zahajeni_provozu() self.started = self.started + 1 end
local depot_spawner = placed("depot", 0, {NAIspawner = false, spawner_enabled = true})
local far, ridden, ridden_wagon, own = train(90000, "1", true), train(500, "2", true), train(2500, "2", true), train(800, "3", false)
actors.trainSpawner_C, actors.BP_train_master_BASE_C = {spawner, depot_spawner}, {far, ridden, ridden_wagon, own}
actors.GLOBAL_TIME_C = {object("clock", {["isMetroOpen?"] = true})}

local ai = require("ghost_ai")
local viewer = {x = 0, y = 0, z = 0}
ai.tick(world, false, viewer, 0)
assert(spawner.spawner_enabled and not far.dead)
ai.tick(world, true, viewer, 10)
assert(not spawner.spawner_enabled and depot_spawner.spawner_enabled)
assert(far.dead and not own.dead, "only computer-driven trains go")
assert(not ridden.dead and not ridden_wagon.dead, "the train the player rides in stays whole")
ai.tick(world, false, viewer, 20)
assert(spawner.spawner_enabled and spawner.spawner_obsazen == false and spawner.started == 1)
io.write("BisGhost room harness passed\n")
