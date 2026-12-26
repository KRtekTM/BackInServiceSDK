local ue = require("ghost_unreal")
local events = require("ghost_events")
local menu = {}

-- The main menu. In a multiplayer room its first button starts the multiplayer
-- and leads straight to the level selection. There only the administrator picks
-- the time and the events; everybody else gets them from the room.
local CONTAINER_CLASS = "WBP_MenuContainer_BIS_C"
local MENU_CLASS, FRONT_CLASS = "WBP_LevelSelectionMenu_BIS_C", "WBP_TitleScreenMenu_BIS_C"
local DECLINE = "BndEvt__WBP_DecisionDialog_DecisionButton_No_K2Node_ComponentBoundEvent_2_OnWidgetClicked__DelegateSignature"
local START_TEXT = "START MULTIPLAYER"
local START_WIDTH = 45            -- the green strip under the longer text
local ROOM_CONTROLS = {"WBP_ComboBox_mu", "WBP_Slider_hour", "WBP_ComboBox_min"}
local FONT = "/Game/GEN3/FONT/overpass-mono-bold_Font.overpass-mono-bold_Font"
local ADMIN_TEXT = "Jsi správce místnosti. Čas a mimořádné události, které zde nastavíš, se použijí pro všechny hráče v místnosti."
local ADMIN_TITLE, GUEST_TITLE = "Start multiplayer jako správce", "Start multiplayer jako hráč"
local GUEST_TEXT = "Čas a mimořádné události určuje správce místnosti, proto je zde nelze změnit."
local container, front, own_start, own_width, skipped
local screen, note, locked, shown, next_poll, own_title
local visibility = {}

function menu.reset()
    -- The menu belongs to the old world; the engine removes it on travel.
    screen, note, locked, shown, next_poll, own_title = nil, nil, false, nil, 0, nil
    visibility = {}
    container, front, own_start, own_width, skipped = nil, nil, nil, nil, nil
end

local function find_container()
    if ue.valid(container) then return container end
    container = nil
    for _, item in ipairs(ue.find_all(CONTAINER_CLASS)) do
        local path = ue.valid(item) and ue.result(item, "GetFullName") or ""
        if path:find("Transient", 1, true) then container = item end
    end
    return container
end

-- What the menu is showing now. A screen the player has left stays valid for
-- a while, so searching for its class could find the old one.
local function displayed(layer, class)
    local box = ue.get(container, layer)
    if not ue.valid(box) then return nil end
    for index = (ue.result(box, "GetChildrenCount") or 0) - 1, 0, -1 do
        local item = ue.result(box, "GetChildAt", index)
        if ue.valid(item) and (not class or ue.class_name(item) == class) then return item end
    end
end

local function find_screen()
    local current = displayed("MainLayerRef", MENU_CLASS)
    if current and (not ue.valid(screen) or ue.key(current) ~= ue.key(screen)) then
        screen, note, locked, shown, own_title, visibility = current, nil, false, nil, nil, {}
    end
    return current
end

-- The first button of the front page; ``nil`` gives it back its own text.
local function set_start(text)
    local current = displayed("MainLayerRef", FRONT_CLASS)
    if current and (not ue.valid(front) or ue.key(current) ~= ue.key(front)) then front, own_start, own_width = current, nil, nil end
    if not current or not text and not own_start then return end
    local button = ue.get(front, "PlayTitleScreenButton")
    local label = ue.get(button, "ButtonText")
    local now = ue.valid(label) and ue.result(ue.result(label, "GetText"), "ToString")
    if type(now) ~= "string" then return end
    own_start = own_start or now
    if now ~= (text or own_start) then
        local ok, value = pcall(function() return FText(text or own_start) end)
        if ok then ue.call(label, "SetText", value) end
    end
    local column = ue.result(ue.result(button, "GetParent"), "GetParent")
    local width = ue.valid(column) and ue.get(column, "WidthOverride")
    if type(width) == "number" and width > 0 and (text ~= nil) ~= (own_width ~= nil) then
        ue.call(column, "SetWidthOverride", own_width or width + START_WIDTH)
        own_width = not own_width and width or nil
    end
    if not text then own_start = nil end
end

-- The game first offers the tutorial to those who have not finished it. The
-- answer "no" is given for the player, before the question gets visible.
local function skip_question()
    if not ue.valid(front) then return end
    local dialog = displayed("DialogLayerRef")
    if not dialog or skipped and ue.key(dialog) == skipped then return end
    local source, button = ue.get(dialog, "SourceMenu"), ue.get(front, "ActiveUserWidget")
    local start = ue.get(front, "PlayTitleScreenButton")
    -- Another button of the same page asks too, "do you really want to quit".
    if not (ue.valid(source) and ue.valid(button) and ue.valid(start)) or ue.key(source) ~= ue.key(front)
        or ue.key(button) ~= ue.key(start) then return end
    ue.call(dialog, "SetRenderOpacity", 0)
    if ue.get(dialog, "bDecisionDialogIsReady") ~= true then return end
    if ue.call(dialog, DECLINE, ue.get(dialog, "DecisionButton_No")) then skipped = ue.key(dialog) end
end

local function create_note(owner)
    local class = ue.object("/Script/UMG.TextBlock")
    local canvas, tree = ue.get(owner, "MenuCanvasPanel"), ue.get(owner, "WidgetTree")
    if not class or not ue.valid(canvas) or not ue.valid(tree) then return nil end
    local ok, label = pcall(StaticConstructObject, class, tree)
    if not ok or not ue.valid(label) then return nil end
    pcall(function()
        local font, asset = label.Font, ue.object(FONT)
        if asset then font.FontObject = asset end
        font.Size = 16
        label:SetFont(font)
        label:SetJustification(1)
        label:SetAutoWrapText(true)
    end)
    -- Between "Mimořádné události" and "Hodina", where the menu has a gap.
    local slot = ue.result(canvas, "AddChildToCanvas", label)
    if not ue.valid(slot) then return nil end
    ue.call(slot, "SetAnchors", {Minimum = {X = 0.5, Y = 0.5}, Maximum = {X = 0.5, Y = 0.5}})
    ue.call(slot, "SetAlignment", {X = 0.5, Y = 0.5})
    ue.call(slot, "SetPosition", {X = 0, Y = 242})
    ue.call(slot, "SetSize", {X = 930, Y = 72})
    return label
end

local function set_note(owner, text)
    if text == shown then return end
    if text and not ue.valid(note) then note = create_note(owner) end
    if ue.valid(note) then
        if text then
            local ok, value = pcall(function() return FText(text) end)
            if not ok or not ue.call(note, "SetText", value) then return end
        end
        ue.call(note, "SetVisibility", text and 3 or 1)
        shown = text
    end
end

-- The green bar on top; ``nil`` gives it back the title of the game.
local function set_title(owner, text)
    local title = ue.get(owner, "MenuTitle")
    if not ue.valid(title) or not text and not own_title then return end
    local current = ue.result(ue.result(title, "GetText"), "ToString")
    if type(current) ~= "string" then return end
    own_title = own_title or current
    if current ~= (text or own_title) then
        local ok, value = pcall(function() return FText(text or own_title) end)
        if ok then ue.call(title, "SetText", value) end
    end
    if not text then own_title = nil end
end

-- Checked on every poll: the menu may enable its controls again by itself.
local function set_locked(owner, value)
    if not value and not locked then return end
    for _, name in ipairs(ROOM_CONTROLS) do
        local control = ue.get(owner, name)
        if value and visibility[name] == nil then visibility[name] = ue.result(control, "GetVisibility") or 0 end
        if locked ~= value or ue.result(control, "GetIsEnabled") == value then
            ue.call(control, "SetIsEnabled", not value)
            -- Neither the mouse nor an already open list reaches a locked control.
            ue.call(control, "SetVisibility", value and 3 or visibility[name] or 0)
            -- A list stays white when disabled, as if it worked.
            local list = ue.get(control, "ComboBoxString")
            if ue.valid(list) then
                ue.call(list, "SetIsEnabled", not value)
                ue.call(list, "SetRenderOpacity", value and 0.5 or 1)
            end
        end
        if not value then visibility[name] = nil end
    end
    locked = value
end

function menu.tick(level, payload, now)
    if level ~= "StartMenu" then return end
    local room = type(payload.room) == "table" and payload.room or nil
    if room and ue.valid(container) then skip_question() end
    if now < next_poll then return end
    next_poll = now + 250
    if not find_container() then return end
    set_start(room and START_TEXT or nil)
    local owner = find_screen()
    if not owner then return end
    local guest = room ~= nil and room.admin ~= true
    set_locked(owner, guest)
    -- The level takes this list along when it starts.
    local list = guest and events.wanted(payload.world)
    if list then events.write(owner, "Aktivni Mimoradnosti", list) end
    set_title(owner, room and (room.admin == true and ADMIN_TITLE or GUEST_TITLE) or nil)
    set_note(owner, room and (room.admin == true and ADMIN_TEXT or GUEST_TEXT) or nil)
end

-- Leaves the menu as the game made it.
function menu.release()
    if ue.valid(screen) then
        set_locked(screen, false)
        set_title(screen, nil)
        if ue.valid(note) then ue.call(note, "RemoveFromParent") end
    end
    if ue.valid(container) then set_start(nil) end
    menu.reset()
end

menu.reset()
return menu
