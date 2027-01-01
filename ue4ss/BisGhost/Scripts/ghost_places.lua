-- The level selection of the main menu: the places are in the order of the line, and the
-- platform of Dejvická gives its tile to the dispatcher's hall. A tile carries its own place
-- with it, so moving it does not change where it leads. The one of the hall leads to the depot,
-- where the hall is, and ghost_dispatch takes the player inside as soon as he is there. When the
-- SDK has no hall, the tile is locked: it leads nowhere and neither the mouse nor the keys stop at it.
-- The picture comes from the SDK; without it the menu is as the game made it.
local ue = require("ghost_unreal")
local can = require("ghost_can")
local lang = require("ghost_lang")
local places = {}

local FOLDER = "/Game/MenuSystemPro/ExampleContent/Designs/Design_BIS/Levels/MetaData/"
local BUTTON = "WBP_LevelSelectionButton"
-- The buttons of the game in the new order, by rows of four, with the place each one has to have.
local ORDER = {
    {BUTTON, "DA_obrat_dejvicka"}, {BUTTON .. "_4", "DA_KS_NM"}, {BUTTON .. "_7", "DA_ZEL1_obr"}, {BUTTON .. "_1", "DA_obr_strasnicka"},
    {BUTTON .. "_2", "DA_skalka"}, {BUTTON .. "_6", "DA_DH"}, {BUTTON .. "_3", "DA_dejvicka"}, {BUTTON .. "_5", "DA_BYT"},
}
local COLUMNS, DEPOT, HALL = 4, 6, 7
local CONTROLS = {"WBP_ComboBox_mu", "WBP_Slider_hour", "WBP_ComboBox_min"}
local SIDES = {"Up", "Down", "Left", "Right"}
local FONT = "/Game/GEN3/FONT/overpass-mono-bold_Font.overpass-mono-bold_Font"
local HIT_TEST_INVISIBLE, CENTER, HIGHLIGHTED = 3, 2, 1
local MISSING_MS = 3000          -- a short silence of the SDK does not change the menu
local menu, tiles, old, note, last_seen, open
local chosen                     -- he goes to the hall; it has to outlast the change of the map

-- Not ``chosen``: this comes with every new map.
function places.reset() menu, tiles, old, note, last_seen = nil, nil, nil, nil, nil end

local function text_of(label) return ue.result(ue.result(label, "GetText"), "ToString") end

local function write(label, text)
    if text_of(label) == text then return end
    local ok, value = pcall(function() return FText(text) end)
    if ok then ue.call(label, "SetText", value) end
end

-- All eight tiles, or nil when the game has other ones than those known here.
local function find_tiles(owner)
    local found = {}
    for index, wanted in ipairs(ORDER) do
        local button = ue.get(owner, wanted[1])
        local slot = ue.valid(button) and ue.get(button, "Slot")
        if not ue.valid(slot) or ue.name(ue.get(button, "LevelMetaData")) ~= wanted[2] then return nil end
        local row, column = ue.get(slot, "Row"), ue.get(slot, "Column")
        if type(row) ~= "number" or type(column) ~= "number" then return nil end
        found[index] = {button = button, slot = slot, row = row, column = column, ways = {}}
        for _, side in ipairs(SIDES) do
            local way = ue.get(button, side .. "BreakoutWidget")
            found[index].ways[side] = ue.valid(way) and way or nil
        end
    end
    return found
end

local function set(object, key, value) return (pcall(function() object[key] = value end)) end

-- Where the arrows lead out of the grid belongs to a position, not to a tile.
local function put(tile, row, column)
    ue.call(tile.slot, "SetRow", row)
    ue.call(tile.slot, "SetColumn", column)
    for _, other in ipairs(tiles) do
        if other.row == row and other.column == column then
            for _, side in ipairs(SIDES) do
                local field = side .. "BreakoutWidget"
                if other.ways[side] or ue.valid(ue.get(tile.button, field)) then set(tile.button, field, other.ways[side]) end
            end
        end
    end
end

local function add_note(owner, image)
    local class, tree = ue.object("/Script/UMG.TextBlock"), ue.get(owner, "WidgetTree")
    local overlay = ue.result(image, "GetParent")
    if not class or not ue.valid(tree) or not ue.valid(overlay) then return nil end
    local ok, label = pcall(StaticConstructObject, class, tree)
    if not ok or not ue.valid(label) then return nil end
    pcall(function()
        local font, asset = label.Font, ue.object(FONT)
        if asset then font.FontObject = asset end
        font.Size = 20
        font.OutlineSettings.OutlineSize = 2
        font.OutlineSettings.OutlineColor = {R = 0, G = 0, B = 0, A = 0.8}
        label:SetFont(font)
        label:SetJustification(1)
    end)
    local slot = ue.result(overlay, "AddChildToOverlay", label)
    if not ue.valid(slot) then return nil end
    ue.call(slot, "SetHorizontalAlignment", CENTER)
    ue.call(slot, "SetVerticalAlignment", CENTER)
    ue.call(slot, "SetPadding", {Left = 0, Top = 32, Right = 0, Bottom = 0})   -- under the padlock of the picture
    return label
end

-- Both the depot and the hall start the same way, so it is remembered over which tile he was last.
-- To be called in every frame of the level selection: from there to the click it may be a moment.
function places.watch()
    if not tiles or not open then return end
    local at
    for index, tile in ipairs(tiles) do
        if not ue.valid(tile.button) then return end
        if ue.result(tile.button, "IsHovered") == true then at = index break end
        if not at and ue.get(tile.button, "HighlightState") == HIGHLIGHTED then at = index end
    end
    if at then chosen = at == HALL end
end
function places.chosen() return chosen == true end
function places.forget() chosen = nil end

local function change(owner, world, picture)
    local button = tiles[HALL].button
    -- First of all it must not lead to Dejvická, whatever happens later.
    set(button, "LevelMetaData", open and ue.get(tiles[DEPOT].button, "LevelMetaData") or nil)
    local image, label = ue.get(button, "LevelImage"), ue.get(button, "ButtonText")
    old = {visibility = ue.result(button, "GetVisibility") or 0, name = text_of(label), picture = ue.path(ue.get(ue.get(image, "Brush"), "ResourceObject"))}
    if not open then ue.call(button, "SetVisibility", HIT_TEST_INVISIBLE) end
    local texture = can.picture(world, picture)
    if texture then ue.call(image, "SetBrushFromTexture", texture, false) else ue.call(image, "SetOpacity", 0) end
    if open then return end
    ue.call(label, "SetRenderOpacity", 0.6)
    note = add_note(owner, image)
end

-- The arrows go past the locked tile. The game may count its neighbours again at any time.
local function skip_locked(owner)
    local closed = tiles[HALL].button
    local key = ue.key(closed)
    local function pass(item)
        if not ue.valid(item) or ue.key(item) == key then return end
        for _, side in ipairs(SIDES) do
            local field = side .. "InteractableWidget"
            local next_one = ue.get(item, field)
            if ue.valid(next_one) and ue.key(next_one) == key then
                local beyond = ue.get(closed, field)
                set(item, field, ue.valid(beyond) and beyond or nil)
            end
        end
    end
    for _, tile in ipairs(tiles) do pass(tile.button) end
    for _, name in ipairs(CONTROLS) do pass(ue.get(owner, name)) end
    -- Somebody may have been there before it was locked.
    local active = ue.get(owner, "ActiveUserWidget")
    if ue.get(closed, "HighlightState") == HIGHLIGHTED or ue.valid(active) and ue.key(active) == key then
        ue.call(owner, "SetActiveUserWidget", tiles[1].button)
        ue.call(tiles[1].button, "UnhighlightAllAndHighlightSelf", false)
    end
end

local function give_back()
    if tiles and ue.valid(menu) then
        for _, tile in ipairs(tiles) do
            if ue.valid(tile.button) and ue.valid(tile.slot) then put(tile, tile.row, tile.column) end
        end
        local button = tiles[HALL].button
        if ue.valid(button) and old then
            local image, label = ue.get(button, "LevelImage"), ue.get(button, "ButtonText")
            local place, picture = ORDER[HALL][2], old.picture and ue.object(old.picture)
            local data = ue.object(FOLDER .. place .. "." .. place)
            if data then set(button, "LevelMetaData", data) end
            if picture then ue.call(image, "SetBrushFromTexture", picture, false) end
            ue.call(image, "SetOpacity", 1)
            ue.call(label, "SetRenderOpacity", 1)
            if old.name then write(label, old.name) end
            -- Without its place it stays closed.
            if data then ue.call(button, "SetVisibility", old.visibility) end
        end
        if ue.valid(note) then ue.call(note, "RemoveFromParent") end
        ue.call(menu, "SetupNavigation")
    end
    tiles, old, note = nil, nil, nil
end

-- ``owner`` is the level selection on the screen, ``picture`` the tile of the hall, ``ready``
-- whether there is a hall to go to.
function places.tick(owner, picture, world, now, ready)
    if not ue.valid(menu) or ue.key(menu) ~= ue.key(owner) then
        places.reset()
        menu = owner
    end
    if type(picture) == "string" and picture ~= "" then
        last_seen, ready = now, ready == true
        if tiles and open ~= ready then give_back() end
        open = ready
    elseif not tiles or now - last_seen < MISSING_MS then
        return
    else
        give_back()
        return
    end
    if not tiles then
        tiles = find_tiles(owner)
        if not tiles then return end
        change(owner, world, picture)
        for index, tile in ipairs(tiles) do put(tile, (index - 1) // COLUMNS, (index - 1) % COLUMNS) end
        ue.call(owner, "SetupNavigation")
    end
    if not open then skip_locked(owner) end
    write(ue.get(tiles[HALL].button, "ButtonText"), lang.text("game.menu.dispatcher"))
    if ue.valid(note) then write(note, lang.text("game.menu.building")) end
end

function places.release()
    give_back()
    places.reset()
end

return places
