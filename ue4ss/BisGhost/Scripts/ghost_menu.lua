local ue = require("ghost_unreal")
local events = require("ghost_events")
local rooms = require("ghost_rooms")
local places = require("ghost_places")
local lang = require("ghost_lang")
local widget = require("ghost_widget")
local menu = {}

-- The main menu. When the rooms have an item of their own there, the first button says that
-- it is for one player. In a multiplayer room joined elsewhere it starts the multiplayer
-- and leads straight to the level selection. There only the administrator picks
-- the time and the events; everybody else gets them from the room.
local CONTAINER_CLASS = "WBP_MenuContainer_BIS_C"
local MENU_CLASS, FRONT_CLASS = "WBP_LevelSelectionMenu_BIS_C", "WBP_TitleScreenMenu_BIS_C"
local DECLINE = "BndEvt__WBP_DecisionDialog_DecisionButton_No_K2Node_ComponentBoundEvent_2_OnWidgetClicked__DelegateSignature"
local START_WIDTH, START_LETTERS = 45, 17   -- the green strip under a longer text, up to so many letters
local ROOM_CONTROLS = {"WBP_ComboBox_mu", "WBP_Slider_hour", "WBP_ComboBox_min"}
local FONT = "/Game/GEN3/FONT/overpass-mono-bold_Font.overpass-mono-bold_Font"
local container, front, own_width, skipped
local original                    -- a hidden label with the text of the game for the first button
local ours = {}                   -- what the first button may have from here, in every language
for _, key in ipairs({"game.menu.singleplayer", "game.menu.multiplayer"}) do
    for _, text in ipairs(lang.all(key)) do ours[text] = true end
end
local screen, note, locked, shown, next_poll, own_title
local visibility = {}
local picked, decided             -- the administrator's list of events when it was first seen

function menu.reset()
    -- The menu belongs to the old world; the engine removes it on travel.
    screen, note, locked, shown, next_poll, own_title = nil, nil, false, nil, 0, nil
    visibility = {}
    picked, decided = nil, false
    container, front, own_width, skipped = nil, nil, nil, nil
    widget.remove(original)
    original = nil
    rooms.reset()
    places.reset()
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
        picked, decided = nil, false
    end
    return current
end

local function find_front()
    local current = displayed("MainLayerRef", FRONT_CLASS)
    if current and (not ue.valid(front) or ue.key(current) ~= ue.key(front)) then front, own_width = current, nil end
    return current
end

local function text_of(label) return ue.result(ue.result(label, "GetText"), "ToString") end

-- A longer text needs a wider column of buttons. The letters are all equally wide.
local function set_width(current, ...)
    if not current then return end
    local column = ue.result(ue.result(ue.get(front, "PlayTitleScreenButton"), "GetParent"), "GetParent")
    local width = ue.valid(column) and ue.get(column, "WidthOverride")
    if type(width) ~= "number" or width <= 0 then return end
    local more
    for _, label in ipairs({...}) do
        if label then
            local length = utf8.len(text_of(label) or "") or 0
            local wide = tonumber(ue.get(ue.result(label, "GetDesiredSize"), "X")) or 0
            more = math.max(more or START_WIDTH, length > START_LETTERS and START_WIDTH + math.ceil(wide * (1 - START_LETTERS / length)) or 0)
        end
    end
    if not more and not own_width then return end
    own_width = own_width or width
    local wanted = own_width + (more or 0)
    if math.abs(width - wanted) > 0.5 then ue.call(column, "SetWidthOverride", wanted) end
    if not more then own_width = nil end
end

-- The first button of the front page; ``nil`` gives it back the text of the game. That
-- text follows the language of the game, a copy of its letters would not. So the text
-- itself waits in a hidden label, where the engine takes care of it.
local function set_start(current, text, world)
    if not current then return nil end
    local label = ue.get(ue.get(front, "PlayTitleScreenButton"), "ButtonText")
    local now = ue.valid(label) and text_of(label)
    if type(now) ~= "string" then return nil end
    if not text then
        if ours[now] and widget.valid(original) then ue.call(label, "SetText", ue.result(original.label, "GetText")) end
        widget.remove(original)
        original = nil
        return nil
    end
    -- What is not ours is from the game, which may also have written it again.
    if not ours[now] then
        if not widget.valid(original) then
            original = widget.create(world, " ", {size = 8})
            if not original then return nil end
            widget.show(original, false)
        end
        if not ue.call(original.label, "SetText", ue.result(label, "GetText")) then return nil end
    end
    if now ~= text then
        local ok, value = pcall(function() return FText(text) end)
        if not ok or not ue.call(label, "SetText", value) then return nil end
    end
    return label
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
            -- A list stays white when disabled, as if it worked. Without its own white it has the grey of the slider.
            local list = ue.get(control, "ComboBoxString")
            if ue.valid(list) then
                ue.call(list, "SetIsEnabled", not value)
                pcall(function() list.WidgetStyle.ComboButtonStyle.ButtonStyle.Disabled.TintColor.SpecifiedColor.A = value and 0 or 1 end)
            end
        end
        if not value then visibility[name] = nil end
    end
    locked = value
end

-- An administrator who comes to a room where others play takes its events over, until
-- they pick something else. What cannot be read counts as their own choice.
local function keeps_events(owner, payload)
    local state = type(payload.world) == "table" and payload.world or {}
    local playing = false
    for _, peer in pairs(type(payload.peers) == "table" and payload.peers or {}) do
        playing = playing or type(peer) == "table" and type(peer.world_id) == "string" and peer.world_id == state.world_id
    end
    if decided or not playing or type(state.events) ~= "table" then return false end
    local index = ue.result(ue.get(ue.get(owner, "WBP_ComboBox_mu"), "ComboBoxString"), "GetSelectedIndex")
    picked = picked or index
    decided = type(index) ~= "number" or index ~= picked
    return not decided
end

function menu.tick(level, payload, now, world)
    if level ~= "StartMenu" then
        rooms.tick(level, payload, now, world)
        return
    end
    local room = type(payload.room) == "table" and payload.room or nil
    local page, choosing
    -- The level selection gets its look at once, not only with the next poll.
    if now < next_poll and ue.valid(container) then
        local opened = displayed("MainLayerRef", MENU_CLASS)
        if opened and (not ue.valid(screen) or ue.key(opened) ~= ue.key(screen)) then next_poll = now end
    end
    if now >= next_poll and find_container() then
        page, choosing = find_front(), displayed("MainLayerRef", MENU_CLASS) ~= nil
    end
    -- Who went back to the front page has chosen nothing.
    if page and not choosing then places.forget() end
    places.watch()
    rooms.tick(level, payload, now, world, page, choosing)
    if room and ue.valid(container) then skip_question() end
    if now < next_poll then return end
    next_poll = now + 250
    if not find_container() then return end
    -- A room chosen in the game has an item of its own.
    local start = rooms.offered() and "game.menu.singleplayer" or room and type(payload.rooms) ~= "table" and "game.menu.multiplayer"
    set_width(page, set_start(page, start and lang.text(start) or nil, world) or false, rooms.offered() or false, rooms.offered_sdk() or false)
    local owner = find_screen()
    if not owner then return end
    places.tick(owner, payload.menu_tile, world, now, type(payload.dispatch) == "table")
    local guest = room ~= nil and room.admin ~= true
    set_locked(owner, guest)
    -- The level takes this list along when it starts.
    if guest then picked, decided = nil, false end
    local kept = guest or room ~= nil and keeps_events(owner, payload)
    if kept then events.follow(payload.world) else events.choose() end
    local list = kept and events.wanted(payload.world)
    if list then events.write(owner, "Aktivni Mimoradnosti", list) end
    local name = room and type(room.name) == "string" and " – " .. room.name or ""
    if name ~= "" and type(room.password) == "boolean" then
        name = name .. " (" .. lang.text(room.password and "game.menu.locked_room" or "game.menu.open_room") .. ")"
    end
    set_title(owner, room and lang.text(room.admin == true and "game.menu.admin_title" or "game.menu.guest_title") .. name or nil)
    set_note(owner, room and lang.text(guest and "game.menu.guest" or kept and "game.menu.running" or "game.menu.admin") or nil)
end

-- Leaves the menu as the game made it.
function menu.release()
    places.release()
    if ue.valid(screen) then
        set_locked(screen, false)
        set_title(screen, nil)
        if ue.valid(note) then ue.call(note, "RemoveFromParent") end
    end
    rooms.release()
    if ue.valid(container) then
        local page = find_front()
        set_start(page, nil)
        set_width(page)
    end
    menu.reset()
end

menu.reset()
return menu
