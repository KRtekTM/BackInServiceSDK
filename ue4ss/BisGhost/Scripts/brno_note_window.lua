-- The window at the big egg in Brno: how it shines, the colour of its words and the message.
-- The mouse picks the looks, the message is written without clicking anywhere first, Enter
-- or the button sends it. The egg itself shows at once what is picked, so the window stands
-- beside the middle of the screen.
local ue = require("ghost_unreal")
local widget = require("ghost_widget")
local lang = require("ghost_lang")
local can = require("ghost_can")
local egg = require("brno_egg")
local window = {}

local FONT = "/Game/GEN3/FONT/overpass-mono-bold_Font.overpass-mono-bold_Font"
local WIDTH, EDGE, GAP, PICTURE_W, PICTURE_H = 640, 28, 10, 126, 140
local PANEL = {R = 0.002, G = 0.005, B = 0.008, A = 0.85}
local DARK = {R = 0.02, G = 0.03, B = 0.036, A = 0.9}
local OVER = {R = 0.05, G = 0.075, B = 0.085, A = 0.95}
local LIT = {R = 0.02, G = 0.19, B = 0.13, A = 0.95}
local WHITE, GREY = {R = 1, G = 1, B = 1, A = 1}, {R = 0.6, G = 0.62, B = 0.65, A = 1}
local AMBER = {R = 1, G = 0.5, B = 0.06, A = 1}
local VISIBLE, FILL, CENTER, MIDDLE, DO_NOT_LOCK = 0, 0, 2, 2, 0
local FOCUS_MS, SETTLE_MS = 300, 250

local LOOKS = {stripes = "brno.note.look_stripes", white = "brno.note.look_white", red = "brno.note.look_red", off = "brno.note.look_off"}
local INKS = {red = "brno.note.ink_red", white = "brno.note.ink_white"}

local open                      -- the only window

-- While a window has the keyboard, the game gets no keys; so UE4SS watches these.
local pressed = {}
for name, action in pairs({RETURN = "enter", ESCAPE = "back"}) do
    pcall(function() RegisterKeyBind(Key[name], function() pressed[action] = open ~= nil end) end)
end

local function padding(slot, left, top, right, bottom) ue.call(slot, "SetPadding", {Left = left, Top = top, Right = right, Bottom = bottom}) end
local function set_font(font, size)
    local asset = ue.object(FONT)
    if asset then font.FontObject = asset end
    font.Size = size
end
local function label(make, words, size, color, centered)
    local item = make("TextBlock")
    local font = item.Font
    set_font(font, size)
    item:SetFont(font)
    ue.call(item, "SetColorAndOpacity", {SpecifiedColor = color, ColorUseRule = 0})
    ue.call(item, "SetAutoWrapText", true)
    if centered then ue.call(item, "SetJustification", 1) end
    ue.call(item, "SetText", FText(words))
    return item
end
local function border(make, color, sides, ends)
    local item = make("Border")
    ue.call(item, "SetBrushColor", color)
    ue.call(item, "SetPadding", {Left = sides, Top = ends, Right = sides, Bottom = ends})
    return item
end
local function sized(make, child, width, height)
    local box = make("SizeBox")
    ue.call(box, "SetWidthOverride", width)
    if height then ue.call(box, "SetHeightOverride", height) end
    ue.call(box:AddChild(child), "SetVerticalAlignment", height and FILL or MIDDLE)
    return box
end

-- The button itself is not seen, only what is in it. It never takes the keyboard from the message.
local function button(make, content, width, height, act)
    local box = make("Button")
    pcall(function() box.IsFocusable = false end)
    pcall(function()
        for _, name in ipairs({"NormalPadding", "PressedPadding"}) do
            local edge = box.WidgetStyle[name]
            edge.Left, edge.Top, edge.Right, edge.Bottom = 0, 0, 0, 0
        end
    end)
    ue.call(box, "SetBackgroundColor", {R = 0, G = 0, B = 0, A = 0})
    local back = border(make, DARK, 8, 8)
    ue.call(back, "SetVerticalAlignment", CENTER)
    back:AddChild(content)
    local slot = box:AddChild(back)
    padding(slot, 0, 0, 0, 0)
    ue.call(slot, "SetHorizontalAlignment", FILL)
    ue.call(slot, "SetVerticalAlignment", FILL)
    return {box = box, back = back, act = act, color = DARK}, sized(make, box, width, height)
end

local function build(make, world, folder, list, limit)
    local function add(child, above) padding(list:AddChild(child), 0, above, 0, 0) end
    local function row(items)
        local line = make("HorizontalBox")
        for index, item in ipairs(items) do padding(line:AddChild(item), index > 1 and GAP or 0, 0, 0, 0) end
        return line
    end
    local inside = WIDTH - 2 * EDGE
    add(label(make, lang.text("brno.note.title"), 24, WHITE), 0)
    add(label(make, lang.text("brno.note.look"), 14, AMBER), 16)
    local wide, line = (inside - 3 * GAP) / 4, {}
    for _, look in ipairs(egg.LOOKS) do
        local content = make("VerticalBox")
        local texture = can.picture(world, folder .. "varle_" .. look .. ".png")
        local image = make("Image")
        if texture then ue.call(image, "SetBrushFromTexture", texture, false) else ue.call(image, "SetOpacity", 0) end
        content:AddChild(sized(make, image, PICTURE_W, PICTURE_H))
        padding(content:AddChild(label(make, lang.text(LOOKS[look]), 13, WHITE, true)), 0, 6, 0, 0)
        local control, item = button(make, content, wide, PICTURE_H + 64, function() open.look = look end)
        control.look, open.controls[#open.controls + 1], line[#line + 1] = look, control, item
    end
    add(row(line), 8)
    add(label(make, lang.text("brno.note.ink"), 14, AMBER), 18)
    line = {}
    for _, ink in ipairs(egg.INKS) do
        local c = egg.INK[ink]
        local color = ink == "white" and {R = 0.8, G = 0.92, B = 1, A = 1} or {R = c[1], G = c[2], B = c[3], A = 1}
        local control, item = button(make, label(make, lang.text(INKS[ink]), 16, color, true), (inside - GAP) / 2, 46, function() open.ink = ink end)
        control.ink, open.controls[#open.controls + 1], line[#line + 1] = ink, control, item
    end
    add(row(line), 8)
    open.count = label(make, lang.text("brno.note.writing", {length = 0, limit = limit}), 14, AMBER)
    add(open.count, 18)
    local field = make("EditableTextBox")
    pcall(function() set_font(field.WidgetStyle.TextStyle.Font, 18) end)
    pcall(function()
        for _, name in ipairs({"ForegroundColor", "FocusedForegroundColor"}) do
            local color = field.WidgetStyle[name]
            color.ColorUseRule = 0
            color.SpecifiedColor.R, color.SpecifiedColor.G, color.SpecifiedColor.B, color.SpecifiedColor.A = 0, 0, 0, 1
        end
    end)
    open.field = field
    add(sized(make, field, inside, 46), 8)
    open.help = label(make, lang.text("brno.note.empty"), 12, GREY)
    add(open.help, 8)
    line = {}
    for _, one in ipairs({{"brno.note.send", "enter"}, {"brno.note.close", "back"}}) do
        local control, item = button(make, label(make, lang.text(one[1]), 16, WHITE, true), (inside - GAP) / 2, 46, function() pressed[one[2]] = true end)
        open.controls[#open.controls + 1], line[#line + 1] = control, item
    end
    add(row(line), 18)
end

function window.close()
    if not open then return end
    widget.remove(open.item)
    -- Without this the keys would never move the player again.
    if ue.valid(open.controller) then
        pcall(function() open.controller.bShowMouseCursor = open.cursor end)
        ue.call(ue.object("/Script/UMG.Default__WidgetBlueprintLibrary"), "SetInputMode_GameOnly", open.controller, true)
    end
    open = nil
end

-- ``start`` is what the egg shows now: {look, ink}.
function window.open(world, context, folder, start, limit, now)
    window.close()
    open = {controller = context, controls = {}, look = egg.look(start.look), ink = egg.words(start.ink), limit = limit, opened = now, asked = -math.huge,
        cursor = ue.get(context, "bShowMouseCursor") == true}
    open.item = widget.open(world, function(make)
        local list = make("VerticalBox")
        build(make, world, folder, list, limit)
        local panel = border(make, PANEL, EDGE, EDGE - 4)
        panel:AddChild(list)
        return sized(make, panel, WIDTH)
    end, {order = 102, front = true, anchor = {X = 0.5, Y = 0.5}, alignment = {X = -0.4, Y = 0.5}})
    if not open.item or not ue.valid(open.field) then window.close() return false end
    ue.call(open.item.root, "SetVisibility", VISIBLE)
    pressed.enter, pressed.back = false, false
    ue.call(ue.object("/Script/UMG.Default__WidgetBlueprintLibrary"), "SetInputMode_UIOnlyEx", context, open.field, DO_NOT_LOCK, true)
    pcall(function() context.bShowMouseCursor = true end)
    return true
end

function window.is_open() return open ~= nil end
-- What is picked, for the egg to show it at once.
function window.picked() return open end

local function trimmed(text) return (text:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")) end
local function written()
    local text = ue.result(ue.result(open.field, "GetText"), "ToString")
    return type(text) == "string" and text or ""
end
local function count(text) return utf8.len(text) or #text end

-- A click is a button that was held and is not any more, with the mouse still over it.
local function click(control)
    local held, over = ue.result(control.box, "IsPressed") == true, ue.result(control.box, "IsHovered") == true
    local clicked = control.down and not held and over
    control.down = held
    if clicked then control.act() end
    local picked = control.look and control.look == open.look or control.ink and control.ink == open.ink
    local color = picked and LIT or over and OVER or DARK
    if color ~= control.color then
        control.color = color
        ue.call(control.back, "SetBrushColor", color)
    end
    return held or clicked
end

local function say(item, name, text, color)
    if open[name] == text then return end
    open[name] = text
    ue.call(item, "SetText", FText(text))
    ue.call(item, "SetColorAndOpacity", {SpecifiedColor = color, ColorUseRule = 0})
end

-- Every frame while it is open. Gives the message, "" for none, when it is to be sent; then or
-- after Esc the window is closed. The look and the colour come as the second and third result.
function window.use(now)
    if not widget.valid(open.item) or not ue.valid(open.field) then window.close() return end
    for _, control in ipairs(open.controls) do click(control) end
    local enter, back = pressed.enter, pressed.back
    pressed.enter, pressed.back = false, false
    if back then window.close() return end
    if ue.result(open.field, "HasFocusedDescendants") == true or ue.result(open.field, "HasKeyboardFocus") == true then
        open.typed = now
        -- The E that opened the window may still fall into the field.
        if now - open.opened < SETTLE_MS and written():lower() == "e" then ue.call(open.field, "SetText", FText("")) end
    elseif now - open.asked > FOCUS_MS then
        -- After Enter or a click next to the field the keyboard goes back to it.
        open.asked = now
        ue.call(open.field, "SetKeyboardFocus")
    end
    local text = trimmed(written())
    local long = count(text) > open.limit
    say(open.count, "count_text", lang.text("brno.note.writing", {length = count(text), limit = open.limit}), long and WHITE or AMBER)
    say(open.help, "help_text", long and lang.text("brno.note.too_long", {limit = open.limit}) or lang.text("brno.note.empty"), long and AMBER or GREY)
    if enter and not long then
        local look, ink = open.look, open.ink
        window.close()
        return text, look, ink
    end
end

return window
