local ue = require("ghost_unreal")
local events = require("ghost_events")
local menu = {}

-- The level selection of the main menu. In a multiplayer room only the
-- administrator picks the time and the events; everybody else gets them from
-- the room.
local MENU_CLASS = "WBP_LevelSelectionMenu_BIS_C"
local ROOM_CONTROLS = {"WBP_ComboBox_mu", "WBP_Slider_hour", "WBP_ComboBox_min"}
local FONT = "/Game/GEN3/FONT/overpass-mono-bold_Font.overpass-mono-bold_Font"
local ADMIN_TEXT = "Jste správce místnosti. Čas a mimořádné události, které zde nastavíte, se použijí pro všechny hráče v místnosti."
local ADMIN_TITLE, GUEST_TITLE = "Start multiplayer jako správce", "Start multiplayer jako hráč"
local GUEST_TEXT = "Čas a mimořádné události určuje správce místnosti, proto je zde nelze změnit."
local screen, note, locked, shown, next_poll, own_title
local visibility = {}

function menu.reset()
    -- The menu belongs to the old world; the engine removes it on travel.
    screen, note, locked, shown, next_poll, own_title = nil, nil, false, nil, 0, nil
    visibility = {}
end

local function find_screen()
    if ue.valid(screen) then return screen end
    screen, note, locked, shown, own_title, visibility = nil, nil, false, nil, nil, {}
    for _, item in ipairs(ue.find_all(MENU_CLASS)) do
        local path = ue.valid(item) and ue.result(item, "GetFullName") or ""
        if path:find("Transient", 1, true) then screen = item end
    end
    return screen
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
    if level ~= "StartMenu" or now < next_poll then return end
    next_poll = now + 250
    local owner = find_screen()
    if not owner then return end
    local room = type(payload.room) == "table" and payload.room or nil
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
    menu.reset()
end

menu.reset()
return menu
