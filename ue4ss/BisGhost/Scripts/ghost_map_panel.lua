local ue = require("ghost_unreal")
local lang = require("ghost_lang")
local canvas = require("ghost_map_canvas")
local panel = {}

-- The window around the map in the look of the game's own menus: black, a green
-- bar with the title, white letters of the same font and keys in their frames.
local BOLD = "/Game/GEN3/FONT/overpass-mono-bold_Font.overpass-mono-bold_Font"
local LIGHT = "/Game/GEN3/FONT/overpass-mono-light_Font.overpass-mono-light_Font"
local BAR, FOOT, SIDE = 52, 46, 330
-- The window takes this part of the screen, but is never wider than 21:9.
local PART_X, PART_Y, LEAST_X, LEAST_Y, WIDEST = 0.9, 0.86, 1250, 640, 21 / 9
local WIDTH, HEIGHT
local LEGEND, LINE_HEIGHT, SIGN = 144, 24, 15
-- Three lines for a player. When there are more than fit, they take turns.
local PLAYER_HEIGHT, TURN_MS = 58, 6000
local HIT_TEST_INVISIBLE, HIDDEN, CLIP = 3, 2, 1
local LETTER = 0.6                       -- width of a letter against the size of the font
-- The game has no italic letters of its own, these are of the engine.
local ITALIC = "/Engine/EngineFonts/Roboto.Roboto"
local WATER = canvas.color("8CC8EA")
local WHITE, GREY, GREEN, BLACK, LINE = canvas.color("FFFFFF"), canvas.color("A9B0A9"), canvas.color("044404", 0.85), canvas.color("050605", 0.7), canvas.color("8A8F8A")
local KEYS = {{"M / ESC", "game.map.close"}, {"NUM 8 4 6 2", "game.map.move"}, {"+ -", "game.map.zoom"}, {"0 ,", "game.map.next_train"}, {"5", "game.map.whole_or_back"}}
local MINE = canvas.color(canvas.ME)
panel.LETTER = LETTER

local function construct(class, outer)
    local kind = ue.object("/Script/UMG." .. class)
    if not kind or not ue.valid(outer) then return nil end
    local ok, object = pcall(StaticConstructObject, kind, outer)
    return ok and ue.valid(object) and object or nil
end

local function put(window, parent, class, x, y, width, height)
    local item = construct(class, window.tree)
    local slot = item and ue.result(parent, "AddChildToCanvas", item)
    if not ue.valid(slot) then error("the map window could not be built", 0) end
    ue.call(slot, "SetPosition", {X = x, Y = y})
    if width then ue.call(slot, "SetSize", {X = width, Y = height}) else ue.call(slot, "SetAutoSize", true) end
    return item, slot
end

local function block(window, x, y, width, height, ink)
    local item = put(window, window.root, "Image", x, y, width, height)
    ue.call(item, "SetColorAndOpacity", ink)
    return item
end

local function label(window, parent, x, y, size, ink, options)
    options = options or {}
    local item, slot = put(window, parent, "TextBlock", x, y)
    if options.middle or options.right then ue.call(slot, "SetAlignment", {X = options.right and 1 or 0.5, Y = 0}) end
    local font, asset = item.Font, ue.object(options.light and LIGHT or BOLD) or ue.object(BOLD)
    if asset then font.FontObject = asset end
    font.Size = size
    -- The game is seen behind the letters.
    if not options.plain then
        font.OutlineSettings.OutlineSize = 2
        font.OutlineSettings.OutlineColor = {R = 0, G = 0, B = 0, A = 0.9}
    end
    item:SetFont(font)
    ue.call(item, "SetColorAndOpacity", {SpecifiedColor = ink, ColorUseRule = 0})
    return {item = item, slot = slot}
end

function panel.write(entry, text)
    if entry.text == text then return end
    local ok, value = pcall(function() return FText(text) end)
    if ok and ue.call(entry.item, "SetText", value) then entry.text = text end
end

local function frame(window, x, y, width, height)
    local ink = LINE
    block(window, x, y, width, 1, ink)
    block(window, x, y + height - 1, width, 1, ink)
    block(window, x, y, 1, height, ink)
    block(window, x + width - 1, y, 1, height, ink)
end

local function picture_of(window, x, y, name)
    local item, slot = put(window, window.root, "Image", x, y, SIGN, SIGN)
    if window.signs[name] then ue.call(item, "SetBrushResourceObject", window.signs[name]) end
    return item, slot
end

local function legend(window, x, y)
    for _, row in ipairs({{canvas.TRAINS.own, "game.map.own_train"}, {canvas.TRAINS.player, "game.map.other_players"},
        {canvas.TRAINS.game, "game.map.game_trains"}, {canvas.ME, "game.map.you_or_followed"}}) do
        block(window, x, y + 5, 22, 8, canvas.color(row[1]))
        panel.write(label(window, window.root, x + 34, y, 11, GREY), lang.text(row[2]))
        y = y + 22
    end
    for _, row in ipairs({{"crown", "game.map.founder"}, {"star", "game.map.admin"}}) do
        picture_of(window, x + 3, y + 1, row[1])
        panel.write(label(window, window.root, x + 34, y, 11, GREY), lang.text(row[2]))
        y = y + 22
    end
end

-- A name or a number on the map; they are used again for other ones.
local function map_label(window, index)
    local entry = window.labels[index]
    if not entry then
        entry = label(window, window.over, 0, 0, 11, WHITE)
        entry.shown = true
        window.labels[index] = entry
    end
    return entry
end

-- The letters of the river, turned along it; they lie under the other names.
function panel.show_river(window, letters, height)
    local size = math.floor(height / 1.34 + 0.5)
    for index, wanted in ipairs(letters) do
        local entry = window.river[index]
        if not entry then
            entry = label(window, window.water, 0, 0, size, WATER)
            ue.call(entry.slot, "SetAlignment", {X = 0.5, Y = 0.5})
            entry.shown = true
            window.river[index] = entry
        end
        if entry.size ~= size then
            local font, asset = entry.item.Font, ue.object(ITALIC)
            if asset then font.FontObject, font.TypefaceFontName = asset, FName("Italic") end
            font.Size = size
            entry.item:SetFont(font)
            entry.size = size
        end
        panel.write(entry, wanted.text)
        ue.call(entry.slot, "SetPosition", {X = wanted.x, Y = wanted.y})
        if entry.angle ~= wanted.angle then ue.call(entry.item, "SetRenderTransformAngle", wanted.angle); entry.angle = wanted.angle end
        if not entry.shown then ue.call(entry.item, "SetVisibility", HIT_TEST_INVISIBLE); entry.shown = true end
    end
    for index = #letters + 1, #window.river do
        local entry = window.river[index]
        if entry.shown then ue.call(entry.item, "SetVisibility", HIDDEN); entry.shown = false end
    end
end

function panel.show_labels(window, list)
    for index, wanted in ipairs(list) do
        local entry = map_label(window, index)
        panel.write(entry, wanted.text)
        if entry.x ~= wanted.x or entry.y ~= wanted.y then
            ue.call(entry.slot, "SetPosition", {X = wanted.x, Y = wanted.y})
            entry.x, entry.y = wanted.x, wanted.y
        end
        if entry.ink ~= wanted.ink then
            ue.call(entry.item, "SetColorAndOpacity", {SpecifiedColor = wanted.ink, ColorUseRule = 0})
            entry.ink = wanted.ink
        end
        if not entry.shown then ue.call(entry.item, "SetVisibility", HIT_TEST_INVISIBLE); entry.shown = true end
    end
    for index = #list + 1, #window.labels do
        local entry = window.labels[index]
        if entry.shown then ue.call(entry.item, "SetVisibility", HIDDEN); entry.shown = false end
    end
end

-- Must come before the picture is made. Sizes are those of the widgets, which the
-- game enlarges on a screen with more lines.
function panel.fit(world)
    local library = ue.object("/Script/UMG.Default__WidgetLayoutLibrary")
    local size, scale = ue.result(library, "GetViewportSize", world), ue.result(library, "GetViewportScale", world)
    local x, y = tonumber(ue.get(size, "X")), tonumber(ue.get(size, "Y"))
    scale = tonumber(scale)
    if not x or not y or not scale or x < 1 or y < 1 or scale <= 0 then x, y, scale = 1920, 1080, 1 end
    HEIGHT = math.max(LEAST_Y, math.floor(y / scale * PART_Y))
    WIDTH = math.max(LEAST_X, math.floor(math.min(x / scale * PART_X, HEIGHT * WIDEST)))
    panel.MAP_WIDTH, panel.MAP_HEIGHT = WIDTH - SIDE, HEIGHT - BAR - FOOT
    -- Between the train and the legend, below the heading.
    panel.PLAYERS = math.max(1, (HEIGHT - FOOT - LEGEND - BAR - 350 - LINE_HEIGHT) // PLAYER_HEIGHT)
end

-- Where a text over the map belongs: at the bottom of it, in the middle. As the options of ghost_widget.lua.
function panel.below()
    return {anchor = {X = 0.5, Y = 0.5}, alignment = {X = 0.5, Y = 1}, position = {X = -SIDE / 2, Y = HEIGHT / 2 - FOOT - 12}}
end

function panel.create(world, map, signs)
    local statics = ue.object("/Script/Engine.Default__GameplayStatics")
    local widget = construct("UserWidget", ue.result(statics, "GetGameInstance", world))
    local tree = widget and construct("WidgetTree", widget)
    local root = tree and construct("CanvasPanel", tree)
    if not root then return nil end
    widget.WidgetTree = tree
    tree.RootWidget = root
    local window = {widget = widget, tree = tree, root = root, labels = {}, river = {}, rows = {}, signs = signs or {}, players = {}}
    block(window, 0, 0, WIDTH, HEIGHT, BLACK)
    -- Only the widget keeps the pictures alive, so the hidden one is in it as well.
    local kept = put(window, root, "Image", 0, 0, 1, 1)
    ue.call(kept, "SetBrushResourceObject", map.base)
    ue.call(kept, "SetVisibility", HIDDEN)
    local view = put(window, root, "Image", 0, BAR, panel.MAP_WIDTH, panel.MAP_HEIGHT)
    ue.call(view, "SetBrushResourceObject", map.view)
    window.water = put(window, root, "CanvasPanel", 0, BAR, panel.MAP_WIDTH, panel.MAP_HEIGHT)
    ue.call(window.water, "SetClipping", CLIP)
    window.over = put(window, root, "CanvasPanel", 0, BAR, panel.MAP_WIDTH, panel.MAP_HEIGHT)
    ue.call(window.over, "SetClipping", CLIP)
    block(window, 0, 0, WIDTH, BAR, GREEN)
    panel.write(label(window, root, WIDTH / 2, 6, 25, WHITE, {light = true, middle = true, plain = true}), lang.text("game.map.title"))
    window.mode = label(window, root, 16, 17, 12, WHITE)
    window.time = label(window, root, WIDTH - 18, 6, 25, WHITE, {light = true, right = true, plain = true})
    block(window, panel.MAP_WIDTH, BAR, 1, panel.MAP_HEIGHT, LINE)
    block(window, 0, HEIGHT - FOOT, WIDTH, 1, LINE)
    local x = 18
    for _, key in ipairs(KEYS) do
        local action = lang.text(key[2])
        local wide = math.floor(utf8.len(key[1]) * 12 * LETTER * 1.34 + 18)
        frame(window, x, HEIGHT - FOOT + 11, wide, 25)
        panel.write(label(window, root, x + wide / 2, HEIGHT - FOOT + 14, 12, WHITE, {middle = true}), key[1])
        x = x + wide + 10
        panel.write(label(window, root, x, HEIGHT - FOOT + 14, 12, GREY), action)
        x = x + math.floor(utf8.len(action) * 12 * LETTER * 1.34) + 30
    end
    local side = panel.MAP_WIDTH + 18
    window.title = label(window, root, side, BAR + 16, 16, WHITE)
    for index = 1, 7 do
        local top = BAR + 56 + (index - 1) * 40
        window.rows[index] = {name = label(window, root, side, top, 10, GREY), value = label(window, root, side, top + 14, 13, WHITE)}
    end
    window.heading = label(window, root, side, BAR + 350, 11, WHITE)
    window.side = side
    legend(window, side, HEIGHT - FOOT - LEGEND)
    if not ue.call(widget, "AddToViewport", 90) then return nil end
    ue.call(widget, "SetVisibility", HIT_TEST_INVISIBLE)
    ue.call(widget, "SetDesiredSizeInViewport", {X = WIDTH, Y = HEIGHT})
    ue.call(widget, "SetAlignmentInViewport", {X = 0.5, Y = 0.5})
    ue.call(widget, "SetPositionInViewport", {X = 0, Y = 0}, false)
    ue.call(widget, "SetAnchorsInViewport", {Minimum = {X = 0.5, Y = 0.5}, Maximum = {X = 0.5, Y = 0.5}})
    return window
end

function panel.valid(window)
    return ue.valid(window.widget) and ue.valid(window.root)
end

function panel.remove(window)
    if window and ue.valid(window.widget) then ue.call(window.widget, "RemoveFromParent") end
end

local function cut(text, letters)
    if (utf8.len(text) or 0) <= letters then return text end
    return text:sub(1, utf8.offset(text, letters) - 1) .. "…"
end

-- ``rows`` are pairs of a name and a value, ``players`` have a name, the way they travel,
-- a place, a version and the signs before the name.
function panel.tell(window, title, rows, players, now)
    panel.write(window.title, cut(title, 22))
    for index, row in ipairs(window.rows) do
        local wanted = rows[index]
        panel.write(row.name, wanted and wanted[1] or "")
        panel.write(row.value, wanted and cut(wanted[2], 28) or "")
    end
    local all, first, most = #players, 1, panel.PLAYERS
    if all > most then
        window.turned = window.turned or now
        first = (now - window.turned) // TURN_MS % ((all + most - 1) // most) * most + 1
        players = table.move(players, first, math.min(all, first + most - 1), 1, {})
    else
        window.turned = nil
    end
    panel.write(window.heading, all > 0 and lang.text("game.map.players") .. (all > most and string.format("  %d–%d / %d", first, first + #players - 1, all) or "") or "")
    for index = 1, math.max(#players, #window.players) do
        local wanted, entry = players[index], window.players[index]
        if not entry then
            local y = BAR + 350 + LINE_HEIGHT + (index - 1) * PLAYER_HEIGHT
            entry = {line = label(window, window.root, window.side, y, 11, WHITE), way = label(window, window.root, window.side, y + 18, 10, WHITE), place = label(window, window.root, window.side, y + 34, 10, GREY),
                version = label(window, window.root, WIDTH - 12, y + 2, 9, GREY, {right = true}), signs = {}, y = y}
            window.players[index] = entry
        end
        local many = wanted and #wanted.signs or 0
        -- The name has the rest of its line, beside the signs and the version.
        local room = wanted and (SIDE - 30 - 8 - many * (SIGN + 4) - 8 * utf8.len(wanted.version)) // 9
        panel.write(entry.line, wanted and cut(wanted.name, room) or "")
        panel.write(entry.way, wanted and cut(wanted.way or wanted.place, 38) or "")
        panel.write(entry.place, wanted and wanted.way and cut(wanted.place, 38) or "")
        panel.write(entry.version, wanted and wanted.version or "")
        local ink = wanted and wanted.me and MINE or WHITE
        if entry.ink ~= ink then
            ue.call(entry.line.item, "SetColorAndOpacity", {SpecifiedColor = ink, ColorUseRule = 0})
            entry.ink = ink
        end
        -- The signs stand before the name.
        ue.call(entry.line.slot, "SetPosition", {X = window.side + many * (SIGN + 4), Y = entry.y})
        for _, name in ipairs({"crown", "star"}) do
            local place
            for order, sign in ipairs(wanted and wanted.signs or {}) do if sign == name then place = order end end
            local shown = entry.signs[name]
            if place and not shown then
                shown = {}
                shown.item, shown.slot = picture_of(window, 0, 0, name)
                entry.signs[name] = shown
            end
            if place and shown.place ~= place then
                ue.call(shown.slot, "SetPosition", {X = window.side + (place - 1) * (SIGN + 4), Y = entry.y + 1})
                ue.call(shown.item, "SetVisibility", HIT_TEST_INVISIBLE)
            elseif shown and not place and shown.place then
                ue.call(shown.item, "SetVisibility", HIDDEN)
            end
            if shown then shown.place = place end
        end
    end
end

return panel
