local ue = require("ghost_unreal")
local widget = require("ghost_widget")
local lang = require("ghost_lang")
local welcome = {}

-- The panel that welcomes a player to a room, in the look of the table of rooms.
-- Its rows grow with their texts, which are longer in some languages.
local FONT = "/Game/GEN3/FONT/overpass-mono-bold_Font.overpass-mono-bold_Font"
local WIDTH, EDGE, COLUMN, GAP, NAME, VALUE = 900, 34, 410, 12, 210, 172
local PANEL = {R = 0.002, G = 0.005, B = 0.008, A = 0.8}
local DARK = {R = 0.02, G = 0.03, B = 0.036, A = 0.9}
local LIT = {R = 0.02, G = 0.19, B = 0.13, A = 0.95}
local WHITE, GREY = {R = 1, G = 1, B = 1, A = 1}, {R = 0.6, G = 0.62, B = 0.65, A = 1}
local AMBER = {R = 1, G = 0.5, B = 0.06, A = 1}
local LEFT, RIGHT, MIDDLE = 0, 2, 2

local function label(make, words, size, color, side)
    local item = make("TextBlock")
    local font, asset = item.Font, ue.object(FONT)
    if asset then font.FontObject = asset end
    font.Size = size
    item:SetFont(font)
    ue.call(item, "SetColorAndOpacity", {SpecifiedColor = color, ColorUseRule = 0})
    ue.call(item, "SetAutoWrapText", true)
    ue.call(item, "SetJustification", side or LEFT)
    ue.call(item, "SetText", FText(words))
    return item
end

local function border(make, color, sides, ends)
    local item = make("Border")
    ue.call(item, "SetBrushColor", color)
    ue.call(item, "SetPadding", {Left = sides, Top = ends, Right = sides, Bottom = ends})
    return item
end

local function add(list, child, above)
    ue.call(list:AddChild(child), "SetPadding", {Left = 0, Top = above or 0, Right = 0, Bottom = 0})
end

local function sized(make, child, width)
    local box = make("SizeBox")
    ue.call(box, "SetWidthOverride", width)
    ue.call(box:AddChild(child), "SetVerticalAlignment", MIDDLE)
    return box
end

local function row(make, name, value)
    local line = make("HorizontalBox")
    line:AddChild(sized(make, label(make, name, 14, GREY), NAME))
    line:AddChild(sized(make, label(make, value, 14, WHITE, RIGHT), VALUE))
    local back = border(make, DARK, 14, 7)
    back:AddChild(line)
    return sized(make, back, COLUMN)
end

local function table_of(make, rows)
    local both, half = make("HorizontalBox"), math.ceil(#rows / 2)
    for side = 0, 1 do
        local list = make("VerticalBox")
        for index = side * half + 1, math.min(#rows, (side + 1) * half) do
            add(list, row(make, tostring(rows[index][1]), tostring(rows[index][2])), index > side * half + 1 and 5 or 0)
        end
        ue.call(both:AddChild(list), "SetPadding", {Left = side * GAP, Top = 0, Right = 0, Bottom = 0})
    end
    return both
end

local function rows_of(room)
    local rows = {}
    for _, one in ipairs(type(room.rule_rows) == "table" and room.rule_rows or {}) do
        if type(one) == "table" and one[1] and one[2] then rows[#rows + 1] = one end
    end
    return rows
end

-- Everything the panel shows; another text means another panel.
function welcome.key(room)
    local parts = {lang.current(), tostring(room.name), tostring(room.admin), tostring(room.admin_name), tostring(room.needs_cab)}
    for _, one in ipairs(rows_of(room)) do parts[#parts + 1] = one[1] .. "=" .. one[2] end
    return table.concat(parts, "\1")
end

function welcome.create(world, room)
    return widget.open(world, function(make)
        local list, named = make("VerticalBox"), type(room.name) == "string" and room.name ~= ""
        if named then add(list, label(make, lang.text("game.sdk.welcome_room"), 17, AMBER)) end
        add(list, label(make, named and room.name or lang.text("game.sdk.welcome"), 30, WHITE), named and 4 or 0)
        local admin = room.admin == true and lang.text("game.sdk.you_are_admin")
            or type(room.admin_name) == "string" and room.admin_name ~= "" and lang.text("game.sdk.admin", {name = room.admin_name})
        if admin then add(list, label(make, admin, 14, GREY), 6) end
        local rows = rows_of(room)
        if #rows > 0 then
            add(list, label(make, lang.text("game.sdk.rules"), 14, AMBER), 20)
            add(list, table_of(make, rows), 10)
        end
        if room.needs_cab == true then
            local note = border(make, LIT, 16, 12)
            note:AddChild(label(make, lang.text("game.notices.needs_cab"), 16, WHITE))
            add(list, note, 18)
        end
        add(list, label(make, lang.text("game.sdk.welcome_key"), 12, GREY), 18)
        local panel = border(make, PANEL, EDGE, 28)
        panel:AddChild(list)
        return sized(make, panel, WIDTH)
    end, {order = 100, front = true, anchor = {X = 0.5, Y = 0.42}, alignment = {X = 0.5, Y = 0.5}})
end

return welcome
