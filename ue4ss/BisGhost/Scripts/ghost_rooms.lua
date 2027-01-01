local ue = require("ghost_unreal")
local lang = require("ghost_lang")
local widget = require("ghost_widget")
local rooms = {}

-- The multiplayer rooms in the main menu: a new item under the first one opens a screen with
-- the rooms of all players and a form for an own one. The launcher does the work, see
-- game_rooms.py: it gets the clicks through the telemetry stream and sends back what to
-- draw. A chosen room leads to the level selection of the game.
local SHARED_KEY = "BIS_SDK_MULTIPLAYER_MENU"
local FONT = "/Game/GEN3/FONT/overpass-mono-bold_Font.overpass-mono-bold_Font"
local VISIBLE, COLLAPSED, NO_HIT = 0, 1, 3
local ORDER = 100                -- the menu of the game lies lower and would take the mouse
local LOOK_MS, KEEP_S, COMMAND_S, TOAST_S, BACK_S, ENTER_S = 100, 2, 15, 15, 0.6, 0.7
local KEY_S = 1.5                 -- the longest press of Escape that is still only a step back
-- From the middle of the screen, in the units of the menu.
local LEFT, WIDTH, ROW_HEIGHT, LINE_HEIGHT, GAP, ROW_LEFT = -700, 1400, 46, 38, 5, 16
-- One room is one line. What does not fit into its column ends with "…"; the panel under
-- the table has it in full, with all the rules of the chosen room.
local COLUMNS = {{"name", 526, "game.rooms.column_name", 16}, {"owner", 184, "game.rooms.column_owner", 14}, {"count", 98, "game.rooms.column_count", 17},
    {"lock", 112, "game.rooms.column_lock", 14}, {"trains", 148, "game.rooms.column_trains", 14}, {"collisions", 136, "game.rooms.column_collisions", 14},
    {"limits", 148, "game.rooms.column_limits", 14}}
local COLUMN_GAP, TABLE_TOP, TABLE_HEIGHT, DETAIL_TOP, DETAIL_HEIGHT = 14, 254, 406, 676, 158
local PANEL = {R = 0.002, G = 0.005, B = 0.008, A = 0.8}
local DARK = {R = 0.02, G = 0.03, B = 0.036, A = 0.9}
local LIT = {R = 0.02, G = 0.19, B = 0.13, A = 0.95}
local PICKED = {R = 0.015, G = 0.1, B = 0.075, A = 0.95}
local WHITE, GREY = {R = 1, G = 1, B = 1, A = 1}, {R = 0.35, G = 0.37, B = 0.4, A = 1}
local GREY_TEXT = {R = 0.6, G = 0.62, B = 0.65, A = 1}
local AMBER = {R = 1, G = 0.5, B = 0.06, A = 1}
local SAVED = "********"         -- stands for the password that only the launcher knows

local WEBSITE = "https://krtektm.github.io/BackInServiceSDK/"
local DASHBOARD_S, QUIT_S = 10, 1.5

local state, state_at             -- the newest news from the launcher
local sdk, sdk_at                 -- and what it says about the SDK itself
local sdk_item, sdk_down          -- the own item for that
local dashboard_until, quit_at    -- waiting for the webserver; the game is about to close
local command, counter = nil, os.time() * 1000
local front, item, down           -- the front page of the game and the own item on it
local game_order, refocus         -- its buttons as the game had them; the one that is to be lit again
local view, screen, wanted_key    -- which screen is open, its widgets, the chosen room
local next_look, last_shared
local told                        -- the last answer of the launcher the player has seen
local played, chose, front_since  -- how far the player in a room got
local toast, toast_until, toast_id

-- In its menu the game gets no keys, only the widgets do; so UE4SS watches these.
-- Escape and the right mouse button lead back, like everywhere in that menu.
local pressed = {}
for name, action in pairs({RETURN = "enter", ESCAPE = "back", RIGHT_MOUSE_BUTTON = "back"}) do
    pcall(function() RegisterKeyBind(Key[name], function() pressed[action] = view ~= nil end) end)
end

local function clock() return os.clock() end

local function quote(text)
    return '"' .. text:gsub('[%c"\\]', function(char) return string.format("\\u%04x", char:byte()) end) .. '"'
end

-- With the language, as nothing else tells it in the menu and the launcher sends the names and the rules.
local function share()
    local heard = math.max(state and tonumber(state.ack) or 0, sdk and tonumber(sdk.ack) or 0)
    if command and (heard >= command.id or clock() - command.at > COMMAND_S) then command = nil end
    local text = '"menu":{"open":' .. tostring(view ~= nil) .. lang.export() .. (command and command.text or "") .. "}"
    if ModRef and text ~= last_shared then
        ue.call(ModRef, "SetSharedVariable", SHARED_KEY, text)
        last_shared = text
    end
end

local function send(action, fields)
    counter = math.max(counter + 1, os.time() * 1000)
    local text = string.format(',"id":%d,"do":"%s"', counter, action)
    for name, value in pairs(fields or {}) do
        text = text .. ',"' .. name .. '":' .. (type(value) == "string" and quote(value) or tostring(value))
    end
    command = {id = counter, text = text, at = clock(), action = action}
    share()
end

local function waiting() return command ~= nil and (command.action == "join" or command.action == "create") end
local function joining() return waiting() or state ~= nil and state.status == "joining" end

-- Widgets -------------------------------------------------------------------------

local function make(class, outer)
    local kind = ue.object("/Script/UMG." .. class)
    local ok, object = pcall(StaticConstructObject, kind, outer)
    assert(ok and ue.valid(object), class)
    return object
end

local function set_text(label, text)
    local ok, value = pcall(function() return FText(text) end)
    if ok then ue.call(label, "SetText", value) end
end

local function make_text(text, size, color)
    local label = make("TextBlock", screen.tree)
    local font, asset = label.Font, ue.object(FONT)
    if asset then font.FontObject = asset end
    font.Size = size
    label:SetFont(font)
    ue.call(label, "SetColorAndOpacity", {SpecifiedColor = color or WHITE, ColorUseRule = 0})
    set_text(label, text)
    return label
end

local function place(child, x, y, width, height)
    local slot = screen.canvas:AddChildToCanvas(child)
    slot:SetAnchors({Minimum = {X = 0.5, Y = 0}, Maximum = {X = 0.5, Y = 0}})
    slot:SetPosition({X = LEFT + x, Y = y})
    slot:SetSize({X = width, Y = height})
    return slot
end

-- A row that can be clicked. The button itself is not seen, only what is in it.
local function make_control(content, action)
    local box = make("Button", screen.tree)
    pcall(function()
        for _, name in ipairs({"NormalPadding", "PressedPadding"}) do
            local padding = box.WidgetStyle[name]
            padding.Left, padding.Top, padding.Right, padding.Bottom = 0, 0, 0, 0
        end
    end)
    ue.call(box, "SetBackgroundColor", {R = 0, G = 0, B = 0, A = 0})
    local back = make("Border", screen.tree)
    ue.call(back, "SetBrushColor", DARK)
    ue.call(back, "SetPadding", {Left = ROW_LEFT, Top = 0, Right = 12, Bottom = 0})
    ue.call(back, "SetVerticalAlignment", 2)
    back:AddChild(content)
    local slot = box:AddChild(back)
    ue.call(slot, "SetPadding", {Left = 0, Top = 0, Right = 0, Bottom = 0})
    ue.call(slot, "SetHorizontalAlignment", 0)
    ue.call(slot, "SetVerticalAlignment", 0)
    return {box = box, back = back, action = action, color = DARK}
end

local function add_control(list, content, action)
    local control = make_control(content, action)
    list[#list + 1] = control
    return control
end

local function add_button(text, x, y, width, action)
    local control = add_control(screen.controls, make_text(text, 18), action)
    place(control.box, x, y, width, ROW_HEIGHT)
    return control
end

-- The label starts at ``from``, the field at ``x``.
local function add_field(label, x, y, width, value, secret, from)
    place(make_text(label, 18), from or 0, y + 9, x - (from or 0), ROW_HEIGHT)
    local field = make("EditableTextBox", screen.tree)
    field.IsPassword = secret == true
    pcall(function()
        local asset = ue.object(FONT)
        if asset then field.WidgetStyle.TextStyle.Font.FontObject = asset end
        field.WidgetStyle.TextStyle.Font.Size = 16
    end)
    pcall(function()
        for _, name in ipairs({"ForegroundColor", "FocusedForegroundColor"}) do
            local color = field.WidgetStyle[name]
            color.ColorUseRule = 0
            color.SpecifiedColor.R, color.SpecifiedColor.G, color.SpecifiedColor.B, color.SpecifiedColor.A = 0, 0, 0, 1
        end
    end)
    place(field, x, y, width, ROW_HEIGHT)
    set_text(field, value)
    screen.fields[#screen.fields + 1] = field
    return field
end

local function read(field)
    local text = ue.result(ue.result(field, "GetText"), "ToString")
    return type(text) == "string" and text or ""
end

local function drop_screen()
    if screen and ue.valid(screen.root) then ue.call(screen.root, "RemoveFromParent") end
    screen = nil
end

-- The front page of the game asks whether to quit when Escape is released over it. That may be the
-- same press that has just closed our screen, and nothing in the menu says that a key is still down.
local back_at
local function allow_back(value)
    back_at = nil
    if ue.valid(front) then ue.call(front, "SetAllowPressBack", value) end
end

local function close(by_key)
    drop_screen()
    allow_back(not by_key)
    if by_key then back_at = clock() + KEY_S end
    if ue.valid(front) then
        ue.call(front, "SetVisibility", VISIBLE)
        refocus = view == "sdk" and sdk_item or item
    end
    view, wanted_key = nil, nil
    share()
end

local open

local function back(escape)
    if joining() then send("leave") end
    if view == "list" or view == "sdk" then close(escape) else open("list") end
end

local function new_screen(title)
    drop_screen()
    screen = {controls = {}, rows = {}, fields = {}, long = {}}
    local statics = ue.object("/Script/Engine.Default__GameplayStatics")
    screen.root = make("UserWidget", ue.result(statics, "GetGameInstance", front))
    screen.tree = make("WidgetTree", screen.root)
    screen.root.WidgetTree = screen.tree
    screen.canvas = make("CanvasPanel", screen.tree)
    screen.tree.RootWidget = screen.canvas
    local panel = make("Border", screen.tree)
    ue.call(panel, "SetBrushColor", PANEL)
    place(panel, -40, 65, WIDTH + 80, 865)
    place(make_text(title, 30), 0, 90, WIDTH, 60)
    screen.status = make_text(" ", 17)
    ue.call(screen.status, "SetAutoWrapText", true)
    screen.status_slot = place(screen.status, 0, 148, WIDTH, 60)
end

-- The list --------------------------------------------------------------------------

local function submit_password()
    if joining() then return end
    send("join", {key = wanted_key, password = read(screen.password)})
end

local function choose(row)
    if joining() then return end
    if row.compatible == false then
        screen.note = row.older == true and lang.text("game.rooms.older_sdk") or nil
        return
    end
    wanted_key = row.key
    -- The launcher knows the password of the own room.
    if row.password == true and row.own ~= true then
        open("password", row.name)
    else
        send("join", {key = row.key})
    end
end

local function row_values(row)
    local cells = type(row.cells) == "table" and row.cells or {}
    return {
        name = (row.own and "• " or "") .. tostring(row.name),
        lock = row.password == true and lang.text("game.rooms.locked") or lang.text("game.rooms.unlocked"),
        count = (state.loading and "–" or tostring(row.players)) .. "/" .. tostring(row.max_players),
        about = tostring(row.about),
        owner = type(row.owner) == "string" and row.owner or "–",
        trains = tostring(cells[1] or "–"), collisions = tostring(cells[2] or "–"), limits = tostring(cells[3] or "–"),
    }
end

-- How wide a text really is, the game knows only after it has drawn it.
local function shorten()
    for index = #screen.long, 1, -1 do
        local cell = screen.long[index]
        local size = ue.result(cell.label, "GetDesiredSize")
        local wide = size and size.X or 0
        if wide > cell.width then
            local letters = utf8.len(cell.text) or 1
            letters = math.max(1, math.min(letters - 1, math.floor(letters * cell.width / wide)))
            cell.text = cell.text:sub(1, (utf8.offset(cell.text, letters + 1) or #cell.text + 1) - 1)
            set_text(cell.label, cell.text .. "…")
        elseif wide > 0 then
            table.remove(screen.long, index)
        end
    end
end

-- The panel under the table; it has its place, so nothing moves with another room.
local function show_detail()
    local list, row = type(state.rows) == "table" and state.rows or {}, nil
    for _, control in ipairs(screen.rows) do
        if ue.result(control.box, "HasKeyboardFocus") == true then screen.shown_key = control.key end
    end
    for _, one in ipairs(list) do if one.key == screen.shown_key then row = one end end
    row = row or list[1]
    local lines = {" ", " ", " ", " "}
    if row then
        local values = row_values(row)
        lines[1] = values.name
        lines[2] = (row.permanent == true and lang.text("game.rooms.permanent_room") or lang.text("game.rooms.owned_by", {name = values.owner})) .. "  ·  "
            .. lang.text("game.rooms.players", {number = values.count}) .. "  ·  " .. values.lock
        local at = 3
        for rules in values.about:gmatch("[^\n]+") do lines[at], at = rules, at + 1 end
    end
    for index, label in ipairs(screen.detail) do
        if label.text ~= lines[index] then
            label.text = lines[index]
            set_text(label.widget, lines[index])
        end
    end
end

-- Only a text: the arrows and the mouse take nothing but the buttons of the rows.
local function add_line(text, size, color, above)
    ue.call(screen.scroll:AddChild(make_text(text, size, color)), "SetPadding", {Left = 0, Top = above, Right = 0, Bottom = 8})
end

local function fill_rows()
    local list = type(state.rows) == "table" and state.rows or {}
    local parts, sections = {tostring(state.loading)}, {}
    for index, row in ipairs(list) do
        local values = row_values(row)
        parts[index + 1] = table.concat({tostring(row.key), values.owner, values.name, values.lock, values.count, values.trains, values.collisions,
            values.limits, tostring(row.compatible)}, "\1")
    end
    local text = table.concat(parts, "\2")
    if text == screen.rows_text then return end
    local offset, focused, focused_at = ue.result(screen.scroll, "GetScrollOffset")
    for index, control in ipairs(screen.rows) do
        if ue.result(control.box, "HasKeyboardFocus") == true then focused, focused_at = control.key, index end
    end
    screen.rows_text, screen.rows, screen.long = text, {}, {}
    ue.call(screen.scroll, "ClearChildren")
    local chosen
    local function section(permanent)
        if sections[permanent] then return end
        sections[permanent] = true
        add_line(permanent and lang.text("game.rooms.permanent") or lang.text("game.rooms.of_players"), 16, AMBER, permanent and 0 or 14)
    end
    for _, row in ipairs(list) do
        section(row.permanent == true)
        local line, values = make("HorizontalBox", screen.tree), row_values(row)
        for _, column in ipairs(COLUMNS) do
            local cell = make("SizeBox", screen.tree)
            cell:SetWidthOverride(column[2])
            cell:SetHeightOverride(LINE_HEIGHT)
            ue.call(cell, "SetClipping", 1)
            local text = values[column[1]]
            local label = make_text(text, column[4], row.compatible == false and GREY or column[4] < 16 and GREY_TEXT or nil)
            ue.call(cell:AddChild(label), "SetVerticalAlignment", 2)
            line:AddChild(cell)
            screen.long[#screen.long + 1] = {label = label, text = text, width = column[2] - COLUMN_GAP}
        end
        local control = add_control(screen.rows, line, function() choose(row) end)
        control.off, control.key = row.compatible == false, row.key
        if focused and focused == row.key then chosen = control end
        ue.call(screen.scroll:AddChild(control.box), "SetPadding", {Left = 0, Top = 0, Right = 0, Bottom = GAP})
    end
    if #list > 0 and not state.loading and not sections[false] then
        section(false)
        add_line(lang.text("game.rooms.nobody"), 16, GREY_TEXT, 0)
    end
    if #list > 0 and (focused or not screen.filled) then
        screen.filled, screen.focus = true, (chosen or screen.rows[math.min(focused_at or 1, #list)]).box
    end
    if type(offset) == "number" then ue.call(screen.scroll, "SetScrollOffset", offset) end
end

-- The form of an own room -------------------------------------------------------------

local function show_choice(control)
    -- Common passengers need stations without the trains of the game.
    control.off = control.id == "shared_passengers" and not screen.choices.disable_ai_trains.on
    set_text(control.label, (control.on and not control.off and "[×] " or "[ ] ") .. control.name)
    ue.call(control.label, "SetColorAndOpacity", {SpecifiedColor = control.off and GREY or WHITE, ColorUseRule = 0})
end

-- Two columns of choices; the ids of the chosen ones go to the launcher.
local function add_choices(title, y, list, chosen)
    place(make_text(title, 18, AMBER), 0, y, WIDTH, 40)
    local group = {}
    for index, choice in ipairs(type(list) == "table" and list or {}) do
        local label, control = make_text(" ", 16), nil
        control = add_control(screen.controls, label, function()
            if control.off then return end
            control.on = not control.on
            for _, other in ipairs(group) do show_choice(other) end
        end)
        control.id, control.name, control.label, control.on = choice.id, tostring(choice.name), label, chosen(choice.id)
        place(control.box, (index - 1) % 2 * 710, y + 34 + (index - 1) // 2 * 50, 690, 44)
        group[index], screen.choices[choice.id] = control, control
    end
    for _, control in ipairs(group) do show_choice(control) end
    return group
end

local function chosen_ids(group)
    local ids = {}
    for _, control in ipairs(group) do
        if control.on then ids[#ids + 1] = control.id end
    end
    return table.concat(ids, " ")
end

local function submit_room()
    if joining() then return end
    local password = read(screen.password)
    send("create", {name = read(screen.name), limit = read(screen.limit),
        rules = chosen_ids(screen.rules), notices = chosen_ids(screen.notices),
        password = password ~= SAVED and password or "", keep_password = screen.saved and password == SAVED})
end

local VIEWS = {}

function VIEWS.list()
    new_screen(lang.text("game.rooms.choose"))
    screen.scroll = make("ScrollBox", screen.tree)
    local x = ROW_LEFT
    for _, column in ipairs(COLUMNS) do
        place(make_text(lang.text(column[3]), 14, GREY_TEXT), x, TABLE_TOP - 30, column[2], 28)
        x = x + column[2]
    end
    place(screen.scroll, 0, TABLE_TOP, WIDTH, TABLE_HEIGHT)
    local back_of_detail = make("Border", screen.tree)
    ue.call(back_of_detail, "SetBrushColor", DARK)
    place(back_of_detail, 0, DETAIL_TOP, WIDTH, DETAIL_HEIGHT)
    screen.detail = {}
    for index, look in ipairs({{17, WHITE, 10}, {14, GREY_TEXT, 46}, {14, WHITE, 84}, {14, WHITE, 116}}) do
        local label = make_text(" ", look[1], look[2])
        place(label, ROW_LEFT, DETAIL_TOP + look[3], WIDTH - 2 * ROW_LEFT, 34)
        screen.detail[index] = {widget = label, text = " "}
    end
    add_button(lang.text("game.rooms.create_room"), 0, 850, 400, function() if not joining() then open("create") end end)
    add_button(lang.text("game.rooms.refresh"), 420, 850, 260, function() if not joining() then screen.note = nil send("refresh") end end)
    add_button(lang.text("game.rooms.back"), 1140, 850, 260, back)
    fill_rows()
    show_detail()
end

function VIEWS.password(name)
    new_screen(lang.text("game.rooms.password_title"))
    -- After a dropout the room may not be in the list, and nobody knows its name.
    local known = type(name) == "string" and name ~= ""
    place(make_text(known and lang.text("game.rooms.has_password", {name = name}) or tostring(state.text or ""), 20), 0, 240, WIDTH, 50)
    screen.password = add_field(lang.text("game.rooms.password"), 260, 310, 520, "", true)
    screen.enter = submit_password
    add_button(lang.text("game.rooms.join"), 0, 850, 400, submit_password)
    add_button(lang.text("game.rooms.back"), 1140, 850, 260, back)
end

function VIEWS.create()
    local own = type(state.own) == "table" and state.own or {}
    new_screen(lang.text("game.rooms.own_title"))
    screen.name = add_field(lang.text("game.rooms.name"), 200, 215, 490, tostring(own.name or ""))
    screen.saved = own.password == true
    screen.password = add_field(lang.text("game.rooms.password"), 830, 215, 370, screen.saved and SAVED or "", true, 710)
    place(make_text(lang.text("game.rooms.optional"), 14, GREY), 1215, 228, 185, 40)
    screen.limit = add_field(lang.text("game.rooms.most_players"), 200, 273, 120, tostring(own.max_players or 35))
    place(make_text(lang.text("game.rooms.limit"), 14, GREY), 340, 286, 300, 40)
    screen.choices = {}
    local rules, notices = type(own.rules) == "table" and own.rules or {}, {}
    for _, kind in ipairs(type(own.notices) == "table" and own.notices or {}) do notices[kind] = true end
    screen.rules = add_choices(lang.text("game.rooms.rules"), 335, state.rules, function(id) return rules[id] == true end)
    screen.notices = add_choices(lang.text("game.rooms.notices"), 585, state.notices, function(id) return notices[id] == true end)
    place(make_text(lang.text("game.rooms.shown_name"), 14, GREY_TEXT), 0, 812, WIDTH, 30)
    screen.enter = submit_room
    add_button(lang.text("game.rooms.create"), 0, 850, 400, submit_room)
    add_button(lang.text("game.rooms.back"), 1140, 850, 260, back)
end

-- The SDK itself: its version, the update and the dashboard. The launcher does it, see sdk_menu.py.

local function open_address(address)
    ue.call(ue.object("/Script/Engine.Default__KismetSystemLibrary"), "LaunchURL", address)
end

-- What the row "Stav" says, the line under the title, and the button if the state has one.
local BUTTONS = {website = "game.sdk.website.button", offer = "game.sdk.offer.button", ready = "game.sdk.ready.button"}
local STATES = {current = true, website = true, offer = true, downloading = true, ready = true, restarting = true}
local ERRORS = {download = true, damaged = true, disk = true, write = true, start = true, back = true, dashboard = true}
local function sdk_text(part, values) return lang.text("game.sdk." .. (STATES[sdk.status] and sdk.status or "current") .. "." .. part, values) end

local function sdk_act()
    if sdk.status == "website" then open_address(WEBSITE)
    elseif sdk.status == "offer" then send("update")
    elseif sdk.status == "ready" then send("finish") end
end

local function show_control(control, text)
    control.off = text == nil
    ue.call(control.box, "SetVisibility", text and VISIBLE or COLLAPSED)
    if text and control.text ~= text then
        control.text = text
        set_text(control.label, text)
    end
end

local function show_sdk()
    local percent = {percent = tonumber(sdk.percent) or 0}
    local size = tonumber(sdk.size_mb) or 0
    local values = {tostring(sdk.version or "–"),
        type(sdk.new) == "string" and (size > 0 and lang.text("game.sdk.new_size", {version = sdk.new, size = size}) or sdk.new) or lang.text("game.sdk.none"),
        sdk_text("state", percent),
        type(sdk.dashboard) == "string" and sdk.dashboard ~= "" and lang.text("game.sdk.dashboard_on") or lang.text("game.sdk.dashboard_off")}
    for index, label in ipairs(screen.values) do
        if label.text ~= values[index] then
            label.text = values[index]
            set_text(label.widget, values[index])
        end
    end
    show_control(screen.act, BUTTONS[sdk.status] and lang.text(BUTTONS[sdk.status]))
end

function VIEWS.sdk()
    new_screen(lang.text("game.sdk.title"))
    screen.values = {}
    local function row(name, y, color)
        local back = make("Border", screen.tree)
        ue.call(back, "SetBrushColor", DARK)
        place(back, 0, y, WIDTH, ROW_HEIGHT)
        place(make_text(name, 16, GREY_TEXT), ROW_LEFT, y + 10, WIDTH / 2, ROW_HEIGHT)
        local value = make_text(" ", 16, color)
        ue.call(value, "SetJustification", 2)
        place(value, WIDTH / 2, y + 10, WIDTH / 2 - ROW_LEFT, ROW_HEIGHT)
        screen.values[#screen.values + 1] = {widget = value, text = " "}
    end
    place(make_text(lang.text("game.sdk.update"), 16, AMBER), 0, 236, WIDTH, 34)
    row(lang.text("game.sdk.own_version"), 272)
    row(lang.text("game.sdk.new_version"), 272 + ROW_HEIGHT + GAP, AMBER)
    row(lang.text("game.sdk.state"), 272 + 2 * (ROW_HEIGHT + GAP))
    place(make_text(lang.text("game.sdk.telemetry"), 16, AMBER), 0, 452, WIDTH, 34)
    row(lang.text("game.sdk.dashboard"), 488)
    local label = make_text(" ", 18)
    screen.act = add_control(screen.controls, label, sdk_act)
    screen.act.label = label
    place(screen.act.box, 0, 850, 480, ROW_HEIGHT)
    add_button(lang.text("game.sdk.open_dashboard"), 500, 850, 400, function()
        if not dashboard_until then
            dashboard_until = clock() + DASHBOARD_S
            send("dashboard")
        end
    end)
    add_button(lang.text("game.sdk.back"), 1140, 850, 260, back)
    show_sdk()
end

local function follow_sdk()
    if dashboard_until and command == nil then
        if type(sdk.dashboard) == "string" and sdk.dashboard:match("^http://127%.0%.0%.1:%d+/$") then
            dashboard_until = nil
            open_address(sdk.dashboard)
        elseif sdk.error == "dashboard" or clock() > dashboard_until then
            dashboard_until = nil
        end
    end
    if sdk.status ~= "restarting" then
        quit_at = nil
    elseif not quit_at then
        quit_at = clock() + QUIT_S -- long enough to read why
    elseif clock() > quit_at then
        quit_at = math.huge
        local world = ue.result(front, "GetWorld")
        ue.call(ue.object("/Script/Engine.Default__KismetSystemLibrary"), "QuitGame", world, ue.result(front, "GetOwningPlayer"), 0, false)
    end
end

function open(name, ...)
    view = name
    local ok, problem = pcall(VIEWS[name], ...)
    ok = ok and ue.call(screen.root, "AddToViewport", ORDER)
    if not ok then
        print("[BisGhost] rooms screen failed: " .. tostring(problem))
        close()
        return
    end
    ue.call(front, "SetVisibility", COLLAPSED)
    allow_back(false)
    pressed.enter, pressed.back = false, false
    screen.focus = screen.fields[1] or (screen.rows[1] or screen.controls[1]).box
    share()
end

local function status_line()
    if view == "sdk" then
        local problem = ERRORS[sdk.error] and lang.text("game.sdk.error." .. sdk.error)
        return problem or sdk_text("line"), problem and AMBER or nil
    end
    if view == "list" and screen.note and not joining() then return screen.note, AMBER end
    if type(state.text) == "string" and state.text ~= "" and not joining() then return state.text, AMBER end
    if joining() then
        local name = state.chosen
        return type(name) == "string" and name ~= "" and lang.text("game.rooms.joining", {name = name}) or lang.text("game.rooms.joining_some")
    end
    if state.status == "starting" then return lang.text("game.rooms.signing_in") end
    if view == "list" then return state.loading and lang.text("game.rooms.loading") or lang.text("game.rooms.help") end
    return " "
end

-- A click is a button that was held and is not any more, with the mouse still over it.
-- Returns whether it was clicked and whether it is held now.
local function released(button, down)
    local held = ue.result(button, "IsPressed") == true
    return down and not held and (ue.result(button, "IsHovered") == true or ue.result(button, "HasKeyboardFocus") == true), held
end

local function paint(control)
    local over, hot = ue.result(control.box, "IsHovered") == true, ue.result(control.box, "HasKeyboardFocus") == true
    if over and not hot and not control.off then
        -- Like in the menu of the game there is one lit item, unless somebody is writing.
        hot = true
        if view == "list" then ue.call(control.box, "SetKeyboardFocus") end
    end
    hot = hot and not control.off
    local color = hot and LIT or control.on and not control.off and PICKED or DARK
    if control.color ~= color then
        ue.call(control.back, "SetBrushColor", color)
        control.color = color
    end
end

-- True when something was clicked; the screen may be a different one then.
local function click(list)
    for _, control in ipairs(list) do
        local clicked
        clicked, control.down = released(control.box, control.down)
        if clicked then
            control.action()
            return true
        end
    end
end

-- Enter takes the focus from the field, and we may hear of the key only some looks later.
local function typing()
    for _, field in ipairs(screen.fields) do
        if ue.result(field, "HasFocusedDescendants") == true or ue.result(field, "HasKeyboardFocus") == true then
            screen.typed_at, screen.last_field = clock(), field
        end
    end
    for _, control in ipairs(screen.controls) do
        if ue.result(control.box, "HasKeyboardFocus") == true then return false end
    end
    return screen.typed_at ~= nil and clock() - screen.typed_at < ENTER_S
end

local function use_screen(look)
    if not ue.valid(screen.root) or not ue.valid(front) then
        close()
        return
    end
    local enter, escape = pressed.enter, pressed.back
    pressed.enter, pressed.back = false, false
    if escape then
        back(true)
        return
    end
    if enter and screen.enter and typing() then
        screen.enter()
        return
    end
    if click(screen.controls) or click(screen.rows) or not look then return end
    if screen.focus then
        -- Not sooner: what has not been drawn yet does not take the focus.
        if ue.valid(screen.focus) then ue.call(screen.focus, "SetKeyboardFocus") end
        screen.focus = nil
    end
    if view == "sdk" then show_sdk() end
    for _, list in ipairs({screen.controls, screen.rows}) do
        for _, control in ipairs(list) do paint(control) end
    end
    typing()
    if view ~= "sdk" and (state.reason == "password_needed" or state.reason == "wrong_password") and view == "list" and not joining() and state.ack ~= told then
        -- The room has got a password since the list was read.
        open("password", state.chosen)
    elseif view ~= "sdk" and not joining() and state.ack ~= told and view ~= "list" and type(state.text) == "string" and state.text ~= "" then
        -- Refused: Enter took the focus from the field, the player goes on writing there.
        if state.reason == "wrong_password" then set_text(screen.password, "") end
        screen.focus = screen.last_field or screen.fields[1]
    end
    if view ~= "sdk" and not joining() then told = state.ack end
    if view == "list" then
        fill_rows()
        shorten()
        show_detail()
    end
    local text, color = status_line()
    if text ~= screen.status_text then
        screen.status_text = text
        ue.call(screen.status, "SetColorAndOpacity", {SpecifiedColor = color or WHITE, ColorUseRule = 0})
        set_text(screen.status, text)
    end
end

-- The front page ---------------------------------------------------------------------

-- The player starts something first, then come the options and only then all the rest.
local FIRST = {"PlayTitleScreenButton", "rooms", "PlayTutTitleScreenButton", "OptionsTitleScreenButton", "sdk"}

local function make_item(start)
    if not ue.valid(ue.result(start, "GetParent")) then return end
    local library = ue.object("/Script/UMG.Default__WidgetBlueprintLibrary")
    local made = ue.result(library, "Create", ue.result(front, "GetWorld"), ue.result(start, "GetClass"), ue.result(front, "GetOwningPlayer"))
    if not ue.valid(made) then return end
    pcall(function() made.ParentMenuWidget = front end)
    -- While the menu is still coming in, the game keeps the keys off its buttons.
    local allowed = ue.get(start, "bAllowNavigation")
    if type(allowed) == "boolean" then ue.call(made, "SetAllowNavigation", allowed) end
    return made
end

local function own(child)
    return ue.valid(item) and ue.key(child) == ue.key(item) or ue.valid(sdk_item) and ue.key(child) == ue.key(sdk_item)
end

-- The gaps around a button belong to its place in the column, and that is lost by moving it.
local function read_place(child)
    local slot = ue.get(child, "Slot")
    local padding, size, found = ue.get(slot, "Padding"), ue.get(slot, "Size"), {}
    local left, top, right, bottom = ue.get(padding, "Left"), ue.get(padding, "Top"), ue.get(padding, "Right"), ue.get(padding, "Bottom")
    if type(left) == "number" and type(top) == "number" and type(right) == "number" and type(bottom) == "number" then
        found.SetPadding = {Left = left, Top = top, Right = right, Bottom = bottom}
    end
    local value, rule = ue.get(size, "Value"), ue.get(size, "SizeRule")
    if type(value) == "number" and type(rule) == "number" then found.SetSize = {Value = value, SizeRule = rule} end
    for _, side in ipairs({"HorizontalAlignment", "VerticalAlignment"}) do
        local way = ue.get(slot, side)
        if type(way) == "number" then found["Set" .. side] = way end
    end
    return found
end

-- The keys and the controller go through a list of the page, not by what is where. The
-- page makes it from the buttons that can be seen, in their order.
local function follow_order()
    local canvas = ue.get(front, "MenuCanvasPanelWidget")
    if ue.valid(canvas) then ue.call(front, "SetMenuAndChildReferences", canvas, false) end
end

-- Our order of the buttons, or without ``ours`` the one of the game.
local function arrange(ours)
    local start = ue.get(front, "PlayTitleScreenButton")
    local list = ue.result(start, "GetParent")
    if not ue.valid(list) then return end
    local now, there, wanted, taken = {}, {}, {}, {}
    for index = 0, (ue.result(list, "GetChildrenCount") or 0) - 1 do
        local child = ue.result(list, "GetChildAt", index)
        if ue.valid(child) then now[#now + 1], there[ue.key(child)] = child, true end
    end
    if not game_order then
        game_order = {}
        for _, child in ipairs(now) do if not own(child) then game_order[#game_order + 1] = child end end
    end
    local function take(child, new)
        if not ue.valid(child) then return end
        local key = ue.key(child)
        if (there[key] or new) and not taken[key] then wanted[#wanted + 1], taken[key] = child, true end
    end
    for _, name in ipairs(ours and FIRST or {}) do
        if name == "rooms" then take(item, true)
        elseif name == "sdk" then take(sdk_item, true)
        else take(ue.get(front, name)) end
    end
    for _, child in ipairs(game_order) do take(child) end
    for _, child in ipairs(now) do take(child) end
    local from = 1
    while from <= #wanted and now[from] and ue.key(now[from]) == ue.key(wanted[from]) do from = from + 1 end
    local places, usual = {}, read_place(start)
    for index = from, #now do
        local child = now[index]
        places[ue.key(child)] = read_place(child)
        -- A button that is taken out for a while loses the focus.
        if ue.result(child, "HasKeyboardFocus") == true or ue.result(child, "HasFocusedDescendants") == true then refocus = child end
        ue.call(list, "RemoveChild", child)
    end
    for index = from, #wanted do
        local child = wanted[index]
        local slot = ue.result(list, "AddChild", child)
        for method, value in pairs(places[ue.key(child)] or usual) do ue.call(slot, method, value) end
    end
    follow_order()
end

-- The launcher fell silent: its item goes away, and with the last one also our order.
local function hide_item(one)
    if not ue.valid(one) or not ue.valid(front) then return end
    if ue.result(one, "HasKeyboardFocus") == true or refocus and ue.valid(refocus) and ue.key(refocus) == ue.key(one) then
        refocus = ue.get(front, "PlayTitleScreenButton")
    end
    ue.call(one, "SetVisibility", COLLAPSED)
    arrange(state ~= nil or sdk ~= nil)
end

-- Lights a button the way the game does it, so that the keys go on from there.
local function light(button)
    ue.call(button, "UnhighlightAllAndHighlightSelf", false)
    ue.call(button, "SetFocus")
end

-- The mouse presses the button inside. Enter and the controller do not, the page only
-- notes which of its items was chosen last.
local function chosen(one, held)
    local clicked
    clicked, held = released(ue.get(one, "MenuButton"), held)
    local last = ue.get(front, "LastSelectedUserWidget")
    if not clicked and not (ue.valid(last) and ue.key(last) == ue.key(one)) then return false, held end
    pcall(function() front.LastSelectedUserWidget = front.PlayTitleScreenButton end)
    return true, false
end

-- Our two items among those of the game. Returns the screen whose item was chosen.
local function use_items(page, look)
    local start, changed = ue.get(front, "PlayTitleScreenButton"), false
    if state and not ue.valid(item) and page then
        item, down = make_item(start), false
        changed = ue.valid(item)
    end
    if sdk and not ue.valid(sdk_item) and page then
        sdk_item, sdk_down = make_item(start), false
        changed = changed or ue.valid(sdk_item)
    end
    for _, one in ipairs({state and item or false, sdk and sdk_item or false}) do
        if look and one and ue.valid(one) and ue.result(one, "GetVisibility") == COLLAPSED then
            ue.call(one, "SetVisibility", VISIBLE)
            changed = true
        end
    end
    if changed then arrange(true) end
    if look or changed then
        -- The language can change while the item is there, and moving a button empties its text.
        for one, key in pairs({[state and item or false] = "game.menu.multiplayer", [sdk and sdk_item or false] = "game.sdk.item"}) do
            local label, title = one and ue.valid(one) and ue.get(one, "ButtonText"), lang.text(key)
            if label and ue.result(ue.result(label, "GetText"), "ToString") ~= title then set_text(label, title) end
        end
    end
    local clicked
    if state and ue.valid(item) then
        clicked, down = chosen(item, down)
        if clicked then return "list" end
    end
    if sdk and ue.valid(sdk_item) then
        clicked, sdk_down = chosen(sdk_item, sdk_down)
        if clicked then return "sdk" end
    end
end

local function show_toast(world)
    local ended = state and type(state.ended) == "table" and state.ended
    if ended and type(ended.id) == "number" and type(ended.text) == "string" and ended.id > (toast_id or 0) then
        toast_id = ended.id
        if not view and ended.id > (os.time() - 60) * 1000 then
            widget.remove(toast)
            toast = widget.create(world, lang.text("game.rooms.ended", {text = ended.text}),
                {size = 20, order = 103, front = true, centered = true, anchor = {X = 0.5, Y = 0.2}, alignment = {X = 0.5, Y = 0.5}})
            toast_until = clock() + TOAST_S
        end
    end
    if toast and clock() > toast_until then widget.remove(toast) toast = nil end
end

-- The labels of the own items when the front page has them.
function rooms.offered() return state ~= nil and ue.valid(item) and ue.get(item, "ButtonText") or nil end
function rooms.offered_sdk() return sdk ~= nil and ue.valid(sdk_item) and ue.get(sdk_item, "ButtonText") or nil end

-- ``page`` is the front page and ``choosing`` says that the level selection is open;
-- both only in the main menu, and only now and then.
function rooms.tick(level, payload, now, world, page, choosing)
    if back_at and clock() >= back_at then allow_back(true) end
    local news = type(payload.rooms) == "table" and payload.rooms or nil
    if news then
        state, state_at = news, clock()
    elseif state and clock() - state_at > KEEP_S then
        state = nil
        if view and view ~= "sdk" then close() end
        hide_item(item)
    end
    if type(payload.sdk) == "table" then
        sdk, sdk_at = payload.sdk, clock()
    elseif sdk and clock() - sdk_at > KEEP_S then
        sdk, dashboard_until, quit_at = nil, nil, nil
        if view == "sdk" then close() end
        hide_item(sdk_item)
    end
    local look = now >= next_look
    if look then next_look = now + LOOK_MS end
    if look and world then show_toast(world) end
    local inside = state ~= nil and state.status == "inside"
    if not inside then played, chose, front_since = false, false, nil end
    if level ~= "StartMenu" then
        played = inside and level ~= nil
        if look then share() end
        return
    end
    if page and (not ue.valid(front) or ue.key(page) ~= ue.key(front)) then
        if view then close() end
        front, item, sdk_item, game_order, refocus = page, nil, nil, nil, nil
    end
    if refocus and page and not view and not (inside and (played or chose)) then
        -- Not sooner: what has not been drawn yet does not take the focus.
        if ue.valid(refocus) then light(refocus) end
        refocus = nil
    end
    if inside then
        if view and view ~= "sdk" and ue.valid(front) then
            close()
            refocus = nil
            ue.call(front, "go_level_select")
        elseif played and command == nil then
            send("leave") -- back from the metro
        elseif choosing then
            chose, front_since = true, nil
        elseif chose and page and command == nil then
            front_since = front_since or clock()
            if clock() - front_since > BACK_S then send("leave") end
        elseif not played and not chose and ue.valid(front) then
            -- In a room, but on the front page: whatever led here, no item may be dead.
            -- Who is just leaving gets the list as soon as the room is left.
            if view then
                use_screen(look)
            else
                local chosen = use_items(page, look)
                if chosen == "list" then ue.call(front, "go_level_select") elseif chosen then open(chosen) end
            end
            if sdk then follow_sdk() end
        end
    elseif (state or sdk) and ue.valid(front) then
        if view then
            use_screen(look)
        else
            local chosen = use_items(page, look)
            if chosen then open(chosen) end
        end
        if sdk then follow_sdk() end
    end
    if look then share() end
end

-- The menu belongs to the old world; the engine removes it on travel.
function rooms.reset()
    if view or back_at then allow_back(true) end
    front, item, down, view, screen, wanted_key = nil, nil, false, nil, nil, nil
    game_order, refocus = nil, nil
    sdk_item, sdk_down, dashboard_until, quit_at = nil, false, nil, nil
    toast, next_look = nil, 0
end

function rooms.release()
    if view then close() end
    if ue.valid(front) and (ue.valid(item) or ue.valid(sdk_item)) then
        arrange(false)
        for _, one in ipairs({item or false, sdk_item or false}) do
            if one and ue.valid(one) then ue.call(one, "RemoveFromParent") end
        end
        follow_order()
        if refocus then light(ue.valid(refocus) and not own(refocus) and refocus or ue.get(front, "PlayTitleScreenButton")) end
    end
    widget.remove(toast)
    rooms.reset()
    if ModRef then ue.call(ModRef, "SetSharedVariable", SHARED_KEY, "") end
    last_shared = nil
end

rooms.reset()
return rooms
