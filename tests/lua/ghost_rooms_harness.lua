-- The own item in the main menu and the screen with the rooms.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path

local time, second = 100, 1800000000
os.clock = function() return time end
os.time = function() return second end

local Widget = {}
Widget.__index = function(self, key) return rawget(Widget, key) end
local made, serial = {}, 0
local function widget(class, fields)
    serial = serial + 1
    local item = fields or {}
    item.class, item.number, item.children, item.visibility = class, serial, item.children or {}, 0
    return setmetatable(item, Widget)
end
function Widget:IsValid() return not self.dead end
function Widget:GetAddress() return self.number end
function Widget:GetClass() local class = self.class return {IsValid = function() return true end, name = class,
    GetFName = function() return {ToString = function() return class end} end} end
function Widget:GetFName() return {ToString = function() return self.class end} end
function Widget:GetFullName() return "Widget /Engine/Transient." .. self.class end
function Widget:GetChildrenCount() return #self.children end
function Widget:GetChildAt(index) return self.children[index + 1] end
function Widget:GetChildIndex(child) for index, item in ipairs(self.children) do if item == child then return index - 1 end end return -1 end
function Widget:AddChild(child) self.children[#self.children + 1] = child; child.parent, child.Slot = self, widget("Slot") return child.Slot end
function Widget:AddChildToCanvas(child) return self:AddChild(child) end
function Widget:RemoveChild(child) table.remove(self.children, self:GetChildIndex(child) + 1) child.Slot, child.focused, child.parent = nil, false, nil end
function Widget:SetPadding(value) self.Padding = value end
function Widget:SetSize(value) self.Size = value end
function Widget:ClearChildren() self.children = {} end
function Widget:GetParent() return self.parent end
function Widget:RemoveFromParent() self.shown = false if self.parent then self.parent:RemoveChild(self) end end
function Widget:AddToViewport() self.shown = true end
function Widget:GetDesiredSize() return {X = 0.8 * (self.Font.Size or 0) * utf8.len(self.text or ""), Y = 20} end
-- A text of the game is an object that says itself in the language of the game.
function Widget:SetText(text) if type(text) == "table" and text.letters then text = text.letters end self.text = text end
function Widget:GetText()
    local text = self.text or ""
    return type(text) == "table" and text or {letters = text, ToString = function() return text end}
end
local language, GAME = "cs", {cs = "START", en = "START", de = "START", ru = "ЗАПУСК", uk = "СТАРТ"}
local game_start = {ToString = function() return GAME[language] end}
function Widget:SetVisibility(value) self.visibility = value end
function Widget:GetVisibility() return self.visibility end
function Widget:SetKeyboardFocus() if Widget.focus then Widget.focus.focused = false end Widget.focus, self.focused = self, true end
function Widget:SetFocus() self:SetKeyboardFocus() end
function Widget:HasKeyboardFocus() return self.focused == true end
function Widget:HasFocusedDescendants() return self.focused == true end
function Widget:IsHovered() return self.hovered == true end
function Widget:IsPressed() return self.pressed == true end
function Widget:SetBrushColor(value) self.color = value end
function Widget:GetScrollOffset() return self.offset or 0 end
function Widget:SetScrollOffset(value) self.offset = value end
function Widget:SetHeightOverride(value) self.HeightOverride = value end
function Widget:SetWidthOverride(value) self.WidthOverride = value end
for _, name in ipairs({"SetFont", "SetColorAndOpacity", "SetAnchors", "SetPosition",
    "SetVerticalAlignment", "SetAutoWrapText", "SetAlignmentInViewport", "SetPositionInViewport", "SetAnchorsInViewport",
    "SetRenderOpacity", "SetJustification"}) do
    Widget[name] = function() end
end

local game = widget("Game")
local statics = widget("Statics")
function statics:GetGameInstance() return game end
local library = widget("Library")
function library:Create(_, class) made.item = widget(class.name, {ButtonText = widget("TextBlock"), MenuButton = widget("Button")}) return made.item end
StaticFindObject = function(path)
    if path:find("GameplayStatics", 1, true) then return statics end
    if path:find("Default__WidgetBlueprintLibrary", 1, true) then return library end
    return widget(path:match("[^.]+$"))
end
StaticConstructObject = function(class)
    return widget(class.class, {Font = {OutlineSettings = {}}, WidgetStyle = {TextStyle = {Font = {}}}})
end
FText = function(text) return text end
FName = function(name) return {ToString = function() return name end} end
Key = {RETURN = 13, ESCAPE = 27, RIGHT_MOUSE_BUTTON = 2}
local keys = {}
RegisterKeyBind = function(key, action) keys[key] = action end
local actors = {}
FindAllOf = function(name) return actors[name] or {} end
FindFirstOf = function() end
local shared
ModRef = {SetSharedVariable = function(_, key, text) assert(key == "BIS_SDK_MULTIPLAYER_MENU") shared = text end}

local function button(text) return widget("WBP_TitleScreenButton_BIS_C", {ButtonText = widget("TextBlock", {text = text}), MenuButton = widget("Button")}) end
local start, options, quit = button(game_start), button("NASTAVENÍ"), button("UKONČIT")
local tutorial, help, credits = button("VÝCVIK"), button("NÁPOVĚDA"), button("TITULKY")
local column, list = widget("SizeBox", {WidthOverride = 550}), widget("VerticalBox")
-- In the order of the game.
local function fill()
    for number, one in ipairs({start, tutorial, help, options, credits, quit}) do
        list:AddChild(one)
        one.Slot.Padding = number < 6 and {Left = 0, Top = 0, Right = 0, Bottom = 2} or nil
    end
end
column:AddChild(list)
fill()
local choice, main = widget("WBP_LevelSelectionMenu_BIS_C"), widget("Layer")
-- The page keeps a list of what can be reached by the keys, as in the blueprint of the game.
local function front_page()
    local page = widget("WBP_TitleScreenMenu_BIS_C", {PlayTitleScreenButton = start, PlayTutTitleScreenButton = tutorial, HTPTitleScreenButton = help,
        OptionsTitleScreenButton = options, ExtrasTitleScreenButton = credits, QuitTitleScreenButton = quit, selections = 0,
        MenuCanvasPanelWidget = widget("CanvasPanel"), reachable = {start, tutorial, help, options, credits, quit}})
    function page:GetWorld() return game end
    function page:GetOwningPlayer() return game end
    page.back = true
    function page:SetAllowPressBack(value) self.back = value end
    function page:go_level_select() self.selections = self.selections + 1 main.children = {choice} end
    function page:SetMenuAndChildReferences(canvas, design)
        assert(canvas == self.MenuCanvasPanelWidget and design == false)
        self.reachable = {}
        for _, one in ipairs(list.children) do if one.visibility ~= 1 then self.reachable[#self.reachable + 1] = one end end
    end
    return page
end
local front = front_page()
main:AddChild(front)
actors.WBP_MenuContainer_BIS_C = {widget("WBP_MenuContainer_BIS_C", {MainLayerRef = main, DialogLayerRef = widget("Layer")})}

local decode, menu = require("ghost_json"), require("ghost_menu")
local now, state, room, sdk, level = 0, nil, nil, nil, "StartMenu"
local function tick(count)
    for _ = 1, count or 3 do
        now, time = now + 300, time + 0.3
        menu.tick(level, {rooms = state, room = room, sdk = sdk}, now, game)
    end
end
local function said() return decode("{" .. shared .. "}").menu end
local function answer(status, fields)
    state = {status = status, ack = said().id or state and state.ack or 0, text = "", reason = "", loading = false, rows = state and state.rows, own = {name = "Naše směna", max_players = 12, password = true,
            rules = {disable_ai_trains = true, train_collisions = false, shared_passengers = true}, notices = {"joins"}},
        rules = {{id = "disable_ai_trains", name = "Vypnout AI vlaky"}, {id = "train_collisions", name = "Zapnout kolize souprav"},
            {id = "shared_passengers", name = "Společní cestující"}},
        notices = {{id = "joins", name = "Připojení"}, {id = "crashes", name = "Srážky"}}}
    for key, value in pairs(fields or {}) do state[key] = value end
end
local function names() local texts = {} for index, item in ipairs(list.children) do texts[index] = item.ButtonText:GetText():ToString() end return table.concat(texts, "|") end

-- What the keys go through from the top down.
local function reachable()
    local texts = {}
    for index, item in ipairs(front.reachable) do texts[index] = item.ButtonText:GetText():ToString() end
    return table.concat(texts, "|")
end
local REST = "|NÁPOVĚDA|TITULKY|UKONČIT"

-- Every text and control of the open screen.
local root
local real_view = Widget.AddToViewport
function Widget:AddToViewport() self.shown = true root = self end
local function walk(item, found)
    if item.class == "TextBlock" then found[#found + 1] = item end
    for _, child in ipairs(item.children) do walk(child, found) end
    return found
end
local function texts() local all = {} for _, item in ipairs(walk(root.WidgetTree.RootWidget, {})) do all[#all + 1] = tostring(item.text) end return table.concat(all, "|") end
local function control(text)
    for _, item in ipairs(walk(root.WidgetTree.RootWidget, {})) do
        if item.text == text then while item and item.class ~= "Button" do item = item.parent end return assert(item, text) end
    end
    error("not on the screen: " .. text)
end
local function click(text)
    local button = control(text)
    button:SetKeyboardFocus()
    button.pressed = true
    tick(1)
    button.pressed = false
    tick(1)
end
local function fields(item, found)
    found = found or {}
    if item.class == "EditableTextBox" then found[#found + 1] = item end
    for _, child in ipairs(item.children) do fields(child, found) end
    return found
end

-- The item --------------------------------------------------------------------------
tick()
local GAMES = "START|VÝCVIK|NÁPOVĚDA|NASTAVENÍ|TITULKY|UKONČIT"
assert(names() == GAMES and said().open == false, "without the launcher the menu stays as it is")
local ROWS = {
    {key = "a", permanent = true, name = "Ostrý provoz", password = false, players = 0, max_players = 35, cells = {"v provozu", "zapnuty", "povoleny"}, about = "kolize zapnuty, tunely tmavé\nchat zapnutý", compatible = true},
    {key = "r1", permanent = false, name = 'Naše "tajná"', password = true, players = 7, max_players = 12, cells = {"bez provozu", "vypnuty", "bez limitů"}, about = "kolize vypnuty\nchat vypnutý", compatible = true, owner = "<b>Pepa</b>"},
    {key = "r2", permanent = false, name = "Stará", password = false, players = 2, max_players = 9, about = "jiná verze SDK", compatible = false, older = true, owner = "neznámý"},
}
answer("starting", {loading = true})
tick()
local item = made.item
local ROOMS = "HRA JEDNOHO HRÁČE|HRA VÍCE HRÁČŮ|VÝCVIK|NASTAVENÍ" .. REST
assert(names() == ROOMS and reachable() == ROOMS and item.ParentMenuWidget == front, names())
for index, one in ipairs(list.children) do assert((one.Slot.Padding ~= nil) == (index < 7), "a moved button keeps its gaps") end
assert(column.WidthOverride == 595)
state = nil
tick(4)
assert(names():find("HRA VÍCE HRÁČŮ", 1, true), "a short silence of the launcher changes nothing")
tick(6)
assert(item.visibility == 1 and column.WidthOverride == 550 and start.ButtonText.text == game_start, "without the launcher the item goes away")
assert(reachable() == GAMES and names() == GAMES .. "|HRA VÍCE HRÁČŮ", "and the order is the one of the game")
options:SetFocus()
answer("starting", {loading = true})
tick()
assert(item.visibility == 0 and column.WidthOverride == 595 and #list.children == 7 and names() == ROOMS and reachable() == ROOMS)
assert(options.focused, "a moved button is still the lit one")

local function press_item(over)
    item.MenuButton.pressed, item.MenuButton.hovered = true, over
    tick(1)
    item.MenuButton.pressed = false
    tick(1)
end
-- Enter and the controller press nothing, the page only knows what was chosen.
front.LastSelectedUserWidget = item
tick(1)
assert(said().open == true and front.visibility == 1 and front.LastSelectedUserWidget == start)
tick()
click("ZPĚT")
tick()
assert(said().open == false and front.visibility == 0 and item.focused, "the keys go on from the item")
assert(front.back == true, "a click leaves no key to wait for")
-- The game asks whether to quit when Escape is released over its front page.
for _, one in ipairs({{27, item}, {2, item}}) do
    front.LastSelectedUserWidget = one[2]
    tick()
    assert(said().open == true and front.back == false, "the page below our screen has no Escape")
    keys[one[1]]()
    tick()
    assert(said().open == false and front.visibility == 0 and front.back == false, "the key may still be down")
    tick(5)
    assert(front.back == true, "then the page is as before")
end
front.LastSelectedUserWidget = options
tick()
assert(said().open == false, "another item of the game is not ours")
press_item(false)
assert(said().open == false, "a button left before the release was not clicked")
press_item(true)
assert(said().open == true and front.visibility == 1 and root.shown)
tick(1)
assert(texts():find("Přihlašuji se do Steamu…", 1, true))

-- The list --------------------------------------------------------------------------
answer("list", {rows = ROWS, loading = true})
tick()
assert(texts():find("Načítám místnosti…", 1, true) and texts():find("–/35", 1, true))
assert(not texts():find("Zatím žádná", 1, true))
answer("list", {rows = {ROWS[1]}, loading = true})
tick()
assert(not texts():find("MÍSTNOSTI HRÁČŮ", 1, true), "nobody knows yet whether there are any")
answer("list", {rows = {ROWS[1]}})
tick()
assert(texts():find("STÁLÉ MÍSTNOSTI|Ostrý provoz|–|0/35|volná|v provozu|zapnuty|povoleny|MÍSTNOSTI HRÁČŮ|Zatím žádná, založ první.", 1, true), texts())
answer("list", {rows = ROWS})
tick()
assert(texts():find('STÁLÉ MÍSTNOSTI|Ostrý provoz|–|0/35|volná|v provozu|zapnuty|povoleny|MÍSTNOSTI HRÁČŮ|Naše "tajná"|<b>Pepa</b>|7/12|zamčená|bez provozu|vypnuty|bez limitů|Stará|neznámý|2/9|volná|–|–|–', 1, true), texts())
assert(not texts():find("Zatím žádná", 1, true))
-- The headings are bare texts, so neither the mouse nor the keyboard can stop there.
for _, item in ipairs(walk(root.WidgetTree.RootWidget, {})) do
    if item.text == "STÁLÉ MÍSTNOSTI" or item.text == "MÍSTNOSTI HRÁČŮ" then assert(item.parent.class == "ScrollBox") end
end
-- A row is one line; what is too long ends with dots there and is in full under the table.
local long = {key = "r9", permanent = false, name = "Ranní směna přátel pražského metra a šalin", password = true, players = 1, max_players = 4,
    cells = {"bez provozu", "vypnuty", "bez limitů"}, about = "první\ndruhé", compatible = true, owner = "Přezdívka přes celý sloupec"}
answer("list", {rows = {ROWS[1], long}})
tick()
tick()
assert(not texts():find("směna přátel pražského metra a šalin|", 1, true) and not texts():find("Přezdívka přes celý sloupec|", 1, true), texts())
assert(texts():find("Ranní směna přátel pražského metra a ša…|Přezdívka přes…|1/4|zamčená|bez provozu", 1, true), texts())
assert(texts():find("|Ostrý provoz|Stálá místnost  ·  Hráči: 0/35  ·  volná|kolize zapnuty, tunely tmavé|chat zapnutý", 1, true), "the first room is shown first")
control("Ranní směna přátel pražského metra a ša…"):SetKeyboardFocus()
tick()
assert(texts():find("|Ranní směna přátel pražského metra a šalin|Vlastník: Přezdívka přes celý sloupec  ·  Hráči: 1/4  ·  zamčená|první|druhé", 1, true), texts())
control("OBNOVIT"):SetKeyboardFocus()
tick()
assert(texts():find("|první|druhé", 1, true), "a button does not empty the panel")
answer("list", {rows = ROWS})
tick()
-- A refresh keeps the chosen room even when it moves to another line.
control('Naše "tajná"'):SetKeyboardFocus()
local extra = {key = "r0", permanent = false, name = "Větší", password = false, players = 9, max_players = 12, cells = {"v provozu", "vypnuty", "povoleny"}, about = "srážky", compatible = true, owner = "Jana"}
answer("list", {rows = {ROWS[1], extra, ROWS[2], ROWS[3]}})
tick()
assert(control('Naše "tajná"').focused and not control("Větší").focused)
answer("list", {rows = {ROWS[1], extra, ROWS[3]}})
tick()
assert(Widget.focus == control("Stará"), "the chosen one has gone, its neighbour is next")
answer("list", {rows = ROWS})
tick()
click("Stará")
assert(said()["do"] == nil, "a room of another version cannot be chosen")
local OLDER = "Místnost má starší verzi SDK. Její hráči si ho musí aktualizovat."
tick()
assert(texts():find(OLDER, 1, true), "a room with an older SDK says why")
click("OBNOVIT")
tick()
assert(not texts():find(OLDER, 1, true), "a refresh takes it away")
assert(said()["do"] == "refresh" and said().id == second * 1000 + 1)
answer("list", {rows = ROWS})
tick()
assert(said()["do"] == nil, "what the launcher has heard is not repeated")

-- A room with a password
click('Naše "tajná"')
tick(1)
assert(said()["do"] == nil and texts():find('Místnost Naše "tajná" má heslo.', 1, true))
local password = fields(root.WidgetTree.RootWidget)[1]
tick(1)
assert(password.IsPassword == true and password.focused)
password.text = 'a"b\\č'
click("PŘIPOJIT SE")
assert(said()["do"] == "join" and said().key == "r1" and said().password == 'a"b\\č')
tick(1)
assert(texts():find("Připojuji se", 1, true))
click("PŘIPOJIT SE")
answer("joining", {rows = ROWS, chosen = 'Naše "tajná"'})
tick()
assert(texts():find('Připojuji se do místnosti Naše "tajná"…', 1, true) and said()["do"] == nil)
answer("list", {rows = ROWS, reason = "wrong_password", text = "Heslo nesedí."})
tick()
assert(texts():find("Heslo nesedí.", 1, true) and texts():find("má heslo.", 1, true), "the player can try again right there")
assert(password.focused and password.text == "", "the cursor is back in the empty field")
-- Enter in the field sends it as well.
tick(1)
password.text = "metro"
password.focused = false
tick(1)
assert(said()["do"] == nil, "a click next to the field sends nothing")
tick(1)
keys[13]()
tick(1)
assert(said()["do"] == nil, "nor does Enter pressed somewhere else")
password:SetKeyboardFocus()
tick(1)
password.focused = false -- the field gives the focus up
keys[13]()
tick(1)
assert(said().password == "metro")
answer("list", {rows = ROWS, reason = "wrong_password", text = "Heslo nesedí."})
tick()
password.text = "metro 2"
tick(1)
password.focused = false
keys[13]()
tick(1)
assert(said()["do"] == "join" and said().password == "metro 2", "Enter works also after a refusal, without the mouse")
answer("list", {rows = ROWS, reason = "wrong_password", text = "Heslo nesedí."})
tick()
password.text = "metro 3"
tick(1)
password.focused = false
tick(1)
keys[13]() -- the key came later than the look that saw the field without the focus
tick(1)
assert(said()["do"] == "join" and said().password == "metro 3")
answer("list", {rows = ROWS, reason = "wrong_password", text = "Heslo nesedí."})
tick()
control("ZPĚT"):SetKeyboardFocus()
keys[13]()
tick(1)
assert(said()["do"] == nil, "Enter on a button is not Enter in the field")
password:SetKeyboardFocus()
tick(1)
answer("list", {rows = ROWS, reason = "full", text = "Místnost je plná."})
tick()
keys[27]()
tick()
assert(texts():find("VÝBĚR MÍSTNOSTI", 1, true) and texts():find("Místnost je plná.", 1, true))
assert(said()["do"] == nil)
-- A room that has got its password only now
click("Ostrý provoz")
assert(said()["do"] == "join" and said().key == "a" and said().password == nil)
answer("list", {rows = ROWS, reason = "password_needed", text = "Má heslo.", chosen = "Ostrý provoz"})
tick()
assert(texts():find("Místnost Ostrý provoz má heslo.", 1, true))
click("ZPĚT")
tick()
assert(texts():find("VÝBĚR MÍSTNOSTI", 1, true), "going back does not ask again")
-- After a dropout the room may not be in the list.
for _, name in ipairs({false, ""}) do
    click("Ostrý provoz")
    answer("list", {rows = ROWS, reason = "password_needed", text = "Zadej heslo.", chosen = name or nil})
    tick()
    assert(texts():find("Zadej heslo.", 1, true) and not texts():find("nil", 1, true) and not texts():find("Místnost  má", 1, true), texts())
    assert(#fields(root.WidgetTree.RootWidget) == 1, "the password can be written")
    click("ZPĚT")
    tick()
end

-- The own room with a password is locked like any other, only its founder is not asked, not even when it is full.
local mine = {key = "r7", permanent = false, name = "Moje směna", password = true, own = true, players = 4, max_players = 4,
    cells = {"bez provozu", "vypnuty", "bez limitů"}, about = "první\ndruhé", compatible = true, owner = "Adam"}
answer("list", {rows = {ROWS[1], mine, ROWS[3]}})
tick()
assert(texts():find("• Moje směna|Adam|4/4|zamčená|bez provozu", 1, true), texts())
control("• Moje směna"):SetKeyboardFocus()
tick()
assert(texts():find("|• Moje směna|Vlastník: Adam  ·  Hráči: 4/4  ·  zamčená|první|druhé", 1, true), texts())
click("• Moje směna")
assert(said()["do"] == "join" and said().key == "r7" and said().password == nil and #fields(root.WidgetTree.RootWidget) == 0)
answer("list", {rows = ROWS})
tick()

-- An own room -------------------------------------------------------------------------
click("VYTVOŘIT MÍSTNOST")
tick(1)
local form = fields(root.WidgetTree.RootWidget)
assert(texts():find("Tvoji přezdívku ze Steamu uvidí ostatní v seznamu místností i ve hře.", 1, true))
assert(form[1].text == "Naše směna" and form[2].text == "********" and form[2].IsPassword and form[3].text == "12")
click("VYTVOŘIT")
local sent = said()
assert(sent["do"] == "create" and sent.name == "Naše směna" and sent.limit == "12" and sent.rules == "disable_ai_trains shared_passengers" and sent.notices == "joins" and sent.keep_password == true and sent.password == "")
answer("list", {rows = ROWS, reason = "form", text = "Místnost musí mít název."})
tick()
assert(texts():find("Místnost musí mít název.", 1, true))
form[2].text = ""
click("[ ] Zapnout kolize souprav")
click("[×] Připojení")
click("[ ] Srážky")
click("[×] Vypnout AI vlaky")
assert(texts():find("[ ] Společní cestující", 1, true), "not with the trains of the game")
click("[ ] Společní cestující")
assert(texts():find("[ ] Společní cestující", 1, true))
click("[ ] Vypnout AI vlaky")
assert(texts():find("[×] Společní cestující", 1, true), "the choice was only put aside")
click("[×] Vypnout AI vlaky")
click("VYTVOŘIT")
sent = said()
assert(sent.rules == "train_collisions shared_passengers" and sent.notices == "crashes" and sent.keep_password == false and sent.password == "")

-- Inside --------------------------------------------------------------------------------
answer("inside")
room = {admin = true, name = "Naše směna"}
tick(1)
assert(front.selections == 1 and not root.shown and said().open == false and front.visibility == 0, "the level selection comes next")
assert(front.back == true, "and Escape works in it at once")
tick(5)
assert(said()["do"] == nil)
main.children = {front}
tick(5)
assert(said()["do"] == "leave", "back on the front page means out of the room")
assert(start.ButtonText.text == "HRA JEDNOHO HRÁČE", "the first button stays for playing alone")
answer("list")
room = nil
tick()
assert(said()["do"] == nil)

-- Into the metro and back
press_item(true)
click("Ostrý provoz")
answer("inside")
tick()
level = "Metro"
menu.reset()
tick()
assert(said().open == false and said()["do"] == nil)
level, main.children = "StartMenu", {front}
menu.reset()
tick(1)
assert(said()["do"] == "leave", "coming back to the main menu ends the room")
answer("list")
tick()
assert(said()["do"] == nil and #list.children == 8)

-- Sent away
level, root = "Metro", nil
menu.reset()
answer("list", {ended = {id = second * 1000, text = "Správce tě vyhodil."}})
tick()
assert(root.shown and root.WidgetTree.RootWidget.text == "Multiplayer skončil. Správce tě vyhodil.")
tick(60)
assert(not root.shown)
root = nil
tick()
assert(root == nil, "it is told once")
menu.release()
assert(shared == "")

-- The item of the SDK itself ---------------------------------------------------------
local opened, quits = {}, 0
local old_find = StaticFindObject
local system = widget("System")
function system:LaunchURL(address) opened[#opened + 1] = address end
function system:QuitGame() quits = quits + 1 end
StaticFindObject = function(path) return path:find("KismetSystemLibrary", 1, true) and system or old_find(path) end
start.ButtonText.text, column.WidthOverride = game_start, 550 -- another map means another button
list.children, main.children, level, room = {}, {front}, "StartMenu", nil
fill()
front.visibility, shared = 0, '"menu":{}'
answer("list", {rows = ROWS})
local function tell(fields)
    sdk = {ack = said()["do"] and said().id or sdk and sdk.ack or 0, version = "0.3.1", status = "current", size_mb = 0, percent = 0, error = "", dashboard = ""}
    for key, value in pairs(fields or {}) do sdk[key] = value end
end
tell()
tick()
local BOTH_ITEMS = "HRA JEDNOHO HRÁČE|HRA VÍCE HRÁČŮ|VÝCVIK|NASTAVENÍ|KOMUNITNÍ ROZŠÍŘENÍ A SDK" .. REST
assert(names() == BOTH_ITEMS and reachable() == BOTH_ITEMS, names())
made.item.ButtonText.Font = {Size = 40}
tick()
assert(math.abs(column.WidthOverride - (550 + 45 + 8 * 32)) <= 1, "the strip is under the whole name of the SDK")
local function open_sdk()
    made.item.MenuButton.pressed, made.item.MenuButton.hovered = true, true
    tick(1)
    made.item.MenuButton.pressed = false
    tick(2)
end
open_sdk()
assert(texts():find("Máš poslední verzi SDK.", 1, true) and texts():find("|0.3.1|", 1, true) and texts():find("žádná", 1, true), texts())
assert(not texts():find("STÁHNOUT AKTUALIZACI", 1, true), "nothing to update")
tell({status = "offer", new = "0.3.2", size_mb = 38})
tick()
assert(texts():find("0.3.2 · 38 MB", 1, true))
click("STÁHNOUT AKTUALIZACI")
assert(said()["do"] == "update")
state = nil -- the rooms may be silent, as with an own relay
tell({status = "downloading", new = "0.3.2", size_mb = 38, percent = 42})
tick(12)
assert(said()["do"] == nil and texts():find("stahuje se, 42 %", 1, true) and root.shown)
tell({status = "offer", new = "0.3.2", size_mb = 38, error = "damaged"})
tick()
assert(texts():find("Stažený soubor je poškozený. Zkus to znovu.", 1, true))
tell({status = "ready", new = "0.3.2", size_mb = 38})
tick()
click("OTEVŘÍT DASHBOARD")
assert(said()["do"] == "dashboard" and #opened == 0)
tell({status = "ready", new = "0.3.2", dashboard = "http://127.0.0.1:27100/"})
tick()
assert(#opened == 1 and opened[1] == "http://127.0.0.1:27100/" and texts():find("zapnutý", 1, true))
click("OTEVŘÍT DASHBOARD")
tell({status = "ready", new = "0.3.2", dashboard = "http://evil.example/"})
tick()
assert(#opened == 1, "nothing but the own webserver")
click("RESTARTOVAT HRU A DOKONČIT")
assert(said()["do"] == "finish")
tick(8)
assert(quits == 0, "the launcher has to know first")
tell({status = "restarting", new = "0.3.2"})
tick(20)
assert(quits == 1)
tell({status = "website", new = "0.3.2"})
tick()
click("OTEVŘÍT WEB SDK")
assert(opened[#opened] == "https://krtektm.github.io/BackInServiceSDK/" and said()["do"] == nil)
click("ZPĚT")
tick()
assert(front.visibility == 0 and made.item.focused)
front.LastSelectedUserWidget = made.item
tick(2)
assert(front.visibility == 1 and texts():find("|0.3.1|", 1, true), "by the keys as well")
sdk = nil
tick(12)
assert(front.visibility == 0 and made.item.visibility == 1 and column.WidthOverride < 600, "without the launcher the item goes away")
tick()
assert(start.focused and reachable() == GAMES, "nor do the keys stay on it")
-- The SDK alone, as with an own relay, and the rooms that come later.
tell()
tick()
assert(names():gsub("|HRA VÍCE HRÁČŮ", "") == "START|VÝCVIK|NASTAVENÍ|KOMUNITNÍ ROZŠÍŘENÍ A SDK" .. REST, names())
answer("list", {rows = ROWS})
tick()
assert(names() == BOTH_ITEMS and reachable() == BOTH_ITEMS, names())
menu.release()
assert(start.ButtonText.text == game_start and names() == GAMES and reachable() == GAMES, names())
-- Back from the metro there is a new page, and the order is the same.
level = "Metro"
menu.reset()
tick()
level = "StartMenu"
start, tutorial, help, options, credits, quit = button(game_start), button("VÝCVIK"), button("NÁPOVĚDA"), button("NASTAVENÍ"), button("TITULKY"), button("UKONČIT")
column, list = widget("SizeBox", {WidthOverride = 550}), widget("VerticalBox")
column:AddChild(list)
fill()
front = front_page()
main.children = {front}
menu.reset()
answer("list", {rows = ROWS})
tell()
tick()
assert(names() == BOTH_ITEMS and reachable() == BOTH_ITEMS, names())

-- In a room, but on the front page and with no screen open: both items still work.
local rooms_item, sdk_item = list.children[2], list.children[5]
local function press(one)
    one.MenuButton.pressed, one.MenuButton.hovered = true, true
    tick(1)
    one.MenuButton.pressed = false
    tick(1)
    one.MenuButton.hovered = false
end
answer("inside", {rows = ROWS})
room = {admin = true, name = "Naše směna"}
tick()
assert(front.selections == 0 and said().open == false and said()["do"] == nil, "nothing happens by itself")
press(sdk_item)
tick()
assert(said().open == true and front.visibility == 1 and front.selections == 0 and texts():find("|0.3.1|", 1, true), "the SDK opens in a room too")
click("ZPĚT")
tick()
assert(said().open == false and said()["do"] == nil and front.visibility == 0 and front.selections == 0 and sdk_item.focused, "and it does not end the room")
press(rooms_item)
assert(front.selections == 1 and said().open == false and said()["do"] == nil, "the level selection of the room")
tick(5)
assert(front.selections == 1 and said()["do"] == nil, "once")
-- While the levels are chosen nobody listens to the front page.
press(rooms_item)
press(sdk_item)
assert(front.selections == 1 and said().open == false and said()["do"] == nil)
main.children = {front}
tick(5)
assert(said()["do"] == "leave" and front.selections == 1, "back means out of the room, as always")
answer("list", {rows = ROWS})
tick()
-- The same for the keys, which press nothing.
answer("inside", {rows = ROWS})
tick()
front.LastSelectedUserWidget = rooms_item
tick(5)
assert(front.selections == 2 and front.LastSelectedUserWidget == start and said()["do"] == nil)
main.children = {front}
tick(5)
answer("list", {rows = ROWS})
tick()
-- In the metro the items are not there.
answer("inside", {rows = ROWS})
level = "Metro"
menu.reset()
press(rooms_item)
press(sdk_item)
assert(front.selections == 2 and said().open == false and said()["do"] == nil)
-- The game began anew and the launcher is still in the room: the page is a new one.
level = nil
menu.reset()
tick(1)
level, room = "StartMenu", {admin = true, name = "Naše směna"}
start, tutorial, help, options, credits, quit = button(game_start), button("VÝCVIK"), button("NÁPOVĚDA"), button("NASTAVENÍ"), button("TITULKY"), button("UKONČIT")
column, list = widget("SizeBox", {WidthOverride = 550}), widget("VerticalBox")
column:AddChild(list)
fill()
front = front_page()
main.children = {front}
tick()
assert(names() == BOTH_ITEMS and reachable() == BOTH_ITEMS and said()["do"] == nil, names())
press(list.children[2])
assert(front.selections == 1 and said()["do"] == nil)
level = "Metro"
tick()
level, main.children, room = "StartMenu", {front}, nil
tick(1)
assert(said()["do"] == "leave")
front.LastSelectedUserWidget = list.children[2]
tick(2)
assert(front.selections == 1 and said().open == false, "no levels for a room that is being left")
answer("list", {rows = ROWS})
tick()
assert(front.selections == 1 and said().open == true and front.visibility == 1, "the click was not lost")
click("ZPĚT")
tick()
-- Another version of the game without one of those buttons.
menu.release()
front.OptionsTitleScreenButton = nil
tick()
assert(names() == "HRA JEDNOHO HRÁČE|HRA VÍCE HRÁČŮ|VÝCVIK|KOMUNITNÍ ROZŠÍŘENÍ A SDK|NÁPOVĚDA|NASTAVENÍ|TITULKY|UKONČIT", names())
menu.release()

-- One item for one player and one for more, in the language of the game --------------------
local lang = require("ghost_lang")
local BOTH = {cs = "HRA JEDNOHO HRÁČE|HRA VÍCE HRÁČŮ", en = "START SINGLEPLAYER|START MULTIPLAYER", de = "EINZELSPIELER|MULTIPLAYER",
    ru = "ОДИНОЧНАЯ ИГРА|МУЛЬТИПЛЕЕР", uk = "ОДИНОЧНИЙ РЕЖИМ|МУЛЬТИПЛЕЄР"}
local CODES = {"cs", "en", "de", "ru", "uk"}
local function speak(code) language = code lang.hear(code) end
local function shown()
    local texts = {}
    for _, item in ipairs(list.children) do if item.visibility == 0 then texts[#texts + 1] = item.ButtonText:GetText():ToString() end end
    return table.concat(texts, "|", 1, #texts - 5)
end
local function page()
    column, list = widget("SizeBox", {WidthOverride = 550}), widget("VerticalBox")
    column:AddChild(list)
    start = button(game_start)
    fill()
    front = front_page()
    main.children = {front}
end
state, sdk, room = nil, nil, nil
page()
for _, code in ipairs(CODES) do
    speak(code)
    tick(12)
    assert(shown() == GAME[code], "without the item the game has its own text")
    answer("list", {rows = ROWS})
    tick()
    assert(shown() == BOTH[code], code)
    for _, other in ipairs(CODES) do
        speak(other)
        tick()
        assert(shown() == BOTH[other], code .. " " .. other)
    end
    state = nil
    tick(12)
    assert(shown() == GAME.uk and start.ButtonText.text == game_start and column.WidthOverride == 550, "the very text of the game is back")
    speak(code)
    assert(shown() == GAME[code], "so it follows the language")
end
-- The game writes its text again, and the menu is made again with and without a new map.
speak("ru")
answer("list", {rows = ROWS})
tick()
start.ButtonText:SetText(game_start)
tick()
assert(shown() == BOTH.ru)
local old = start
page()
tick()
assert(shown() == BOTH.ru and start ~= old)
menu.reset()
page()
tick()
assert(shown() == BOTH.ru)
menu.release()
assert(start.ButtonText.text == game_start, "unloading gives the text back")
-- A menu whose text is already ours, with nothing kept: it must not be taken for the one of the game.
page()
start.ButtonText.text = "ОДИНОЧНАЯ ИГРА"
speak("uk")
tick()
assert(shown() == BOTH.uk)
state = nil
tick(12)
assert(start.ButtonText.text == "ОДИНОЧНИЙ РЕЖИМ" and column.WidthOverride == 550, "nothing is made up")
-- More letters than the column was made for.
page()
speak("cs")
start.ButtonText.Font = {Size = 40}
answer("list", {rows = ROWS})
tick()
speak("en")
tick()
assert(math.abs(column.WidthOverride - (550 + 45 + 32)) <= 1, "one letter more")
speak("cs")
menu.release()
-- Another version of the game without that button.
page()
front.PlayTitleScreenButton = nil
tick()
assert(start.ButtonText.text == game_start and #list.children == 6)
start = button(game_start)
front.PlayTitleScreenButton, start.ButtonText = start, nil
tick()
assert(start.ButtonText == nil)
menu.release()
io.write("BisGhost rooms harness passed\n")
