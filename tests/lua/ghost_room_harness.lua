-- The time choice in the main menu and the "no AI trains" option.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path

local function object(name, fields)
    local item = fields or {}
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
actors.WBP_LevelSelectionMenu_BIS_C = {object("menu", {WBP_ComboBox_mu = choice, ["Aktivni Mimoradnosti"] = chosen, WBP_Slider_hour = hour, WBP_ComboBox_min = minute,
    MenuCanvasPanel = canvas, WidgetTree = object("tree")})}

local title = object("title", {text = "START"})
function title:GetText() return {ToString = function() return self.text end} end
function title:SetText(text) self.text = text end
actors.WBP_LevelSelectionMenu_BIS_C[1].MenuTitle = title

local menu = require("ghost_menu")
local now = 0
local function open_menu(room) now = now + 300; menu.tick("StartMenu", {room = room, world = {events = {"9", "5", "77"}}}, now) end
open_menu(nil)
assert(hour.enabled and minute.enabled and choice.enabled and not label, "outside a room the menu stays as it is")
assert(title.text == "START")
open_menu({admin = false, admin_name = "Karel"})
assert(not hour.enabled and not minute.enabled and not choice.enabled)
assert(chosen_names() == "5,9", "the level takes the known events of the room")
assert(hour.visibility == 3 and minute.visibility == 3 and not list.enabled and list.opacity == 0.5)
assert(title.text == "Start multiplayer jako hráč")
minute:SetIsEnabled(true)
open_menu({admin = false, admin_name = "Karel"})
assert(not minute.enabled, "the menu must not unlock the minutes by itself")
assert(label.text == "Čas a mimořádné události určuje správce místnosti, proto je zde nelze změnit." and label.visibility == 3)
open_menu({admin = true})
chosen:Empty()
open_menu({admin = true})
assert(chosen_names() == "", "the administrator's own choice stays")
assert(hour.enabled and minute.enabled and choice.enabled and label.text:find("Jste správce místnosti", 1, true) == 1)
assert(hour.visibility == 0 and minute.visibility == 0 and list.enabled and list.opacity == 1)
assert(title.text == "Start multiplayer jako správce")
open_menu(nil)
assert(hour.enabled and label.visibility == 1 and title.text == "START")
open_menu({admin = false})
menu.release()
assert(hour.enabled and minute.enabled and label.removed and title.text == "START", "unloading must unlock the menu")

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
