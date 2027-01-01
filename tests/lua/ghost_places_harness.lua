-- The level selection: the order of the places and the locked dispatcher's hall. The menu
-- here counts its neighbours and starts a level the same way as the one of the game.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path

local FOLDER = "/Game/MenuSystemPro/ExampleContent/Designs/Design_BIS/Levels/MetaData/"
local assets, labels = {}, {}
local function object(name, fields)
    local item = fields or {}
    function item:IsValid() return not self.dead end
    function item:GetAddress() return tostring(self) end
    function item:GetFName() return {ToString = function() return name end} end
    function item:GetFullName() return "Object " .. (self.path or name) end
    return item
end
StaticFindObject = function(path) return assets[path] or path:find("^/Script/") and object(path) or nil end
FText = function(text) return text end
local function label(text)
    local item = object("label", {text = text, Font = {OutlineSettings = {}}})
    function item:GetText() return {ToString = function() return self.text end} end
    function item:SetText(value) self.text = value end
    function item:SetRenderOpacity(value) self.opacity = value end
    function item:SetFont() end
    function item:SetJustification() end
    function item:RemoveFromParent() self.removed = true end
    return item
end
StaticConstructObject = function() labels[#labels + 1] = label("") return labels[#labels] end
local readable = true
package.preload.ghost_can = function() return {picture = function(_, path) return readable and object("texture", {path = path}) or nil end} end

local places, lang = require("ghost_places"), require("ghost_lang")
lang.hear("cs")
local started
-- name, place, row, column as in the game
local GAME = {{"", "DA_obrat_dejvicka", 0, 0}, {"_3", "DA_dejvicka", 0, 1}, {"_1", "DA_obr_strasnicka", 0, 2}, {"_2", "DA_skalka", 0, 3},
    {"_4", "DA_KS_NM", 1, 0}, {"_7", "DA_ZEL1_obr", 1, 1}, {"_6", "DA_DH", 1, 2}, {"_5", "DA_BYT", 1, 3}}

local function open_menu()
    local menu = object("menu", {WidgetTree = object("tree"), tiles = {}})
    local above, below = object("minutes"), object("events")
    menu.WBP_ComboBox_min, menu.WBP_ComboBox_mu, menu.WBP_Slider_hour = above, below, object("hour")
    for _, row in ipairs(GAME) do
        local name = "WBP_LevelSelectionButton" .. row[1]
        local path = FOLDER .. row[2] .. "." .. row[2]
        assets[path] = assets[path] or object(row[2], {path = path})
        local picture = object("picture", {path = "/Game/" .. row[2]})
        assets[picture.path] = picture
        local slot = object("slot", {Row = row[3], Column = row[4]})
        function slot:SetRow(value) self.Row = value end
        function slot:SetColumn(value) self.Column = value end
        local overlay = object("overlay", {added = {}})
        function overlay:AddChildToOverlay(child)
            self.added[#self.added + 1] = child
            local place = object("place")
            for _, method in ipairs({"SetHorizontalAlignment", "SetVerticalAlignment", "SetPadding"}) do place[method] = function() end end
            return place
        end
        local image = object("image", {Brush = {ResourceObject = picture}, opacity = 1})
        function image:GetParent() return overlay end
        function image:SetBrushFromTexture(value, match) assert(match == false) self.Brush.ResourceObject = value end
        function image:SetOpacity(value) self.opacity = value end
        local button = object(name, {LevelMetaData = assets[path], Slot = slot, visibility = 0, LevelImage = image, ButtonText = label(row[2]),
            HighlightState = 0, UpBreakoutWidget = row[3] == 0 and above or nil, DownBreakoutWidget = row[3] == 1 and below or nil})
        function button:IsHovered() return self.hovered == true end
        function button:GetVisibility() return self.visibility end
        function button:SetVisibility(value) self.visibility = value end
        function button:UnhighlightAllAndHighlightSelf()
            for _, other in ipairs(menu.tiles) do other.HighlightState = 0 end
            self.HighlightState = 1
        end
        -- What the game does with a click or with Enter.
        function button:choose() started = self.LevelMetaData and self.LevelMetaData:GetFName():ToString() or nil end
        menu[name], menu.tiles[#menu.tiles + 1] = button, button
    end
    function menu:SetActiveUserWidget(item) self.ActiveUserWidget = item end
    function menu:at(row, column)
        for _, tile in ipairs(self.tiles) do if tile.Slot.Row == row and tile.Slot.Column == column then return tile end end
    end
    function menu:SetupNavigation()
        for _, tile in ipairs(self.tiles) do
            local row, column = tile.Slot.Row, tile.Slot.Column
            tile.UpInteractableWidget = self:at(row - 1, column) or tile.UpBreakoutWidget
            tile.DownInteractableWidget = self:at(row + 1, column) or tile.DownBreakoutWidget
            tile.LeftInteractableWidget = self:at(row, column - 1)
            tile.RightInteractableWidget = self:at(row, column + 1)
        end
        above.DownInteractableWidget, below.UpInteractableWidget = self:at(0, 1), self:at(1, 2)
    end
    menu:SetupNavigation()
    return menu
end

local function order(menu)
    local names = {}
    for row = 0, 1 do for column = 0, 3 do
        menu:at(row, column):choose()
        names[#names + 1] = started or "-"
        started = nil
    end end
    return table.concat(names, " ")
end
local BEFORE = "DA_obrat_dejvicka DA_dejvicka DA_obr_strasnicka DA_skalka DA_KS_NM DA_ZEL1_obr DA_DH DA_BYT"
local AFTER = "DA_obrat_dejvicka DA_KS_NM DA_ZEL1_obr DA_obr_strasnicka DA_skalka DA_DH - DA_BYT"
local PICTURE, now = "C:/sdk/dispecink.png", 0
local function tick(menu, picture, ready) now = now + 250 places.tick(menu, picture, nil, now, ready) end

-- Without the SDK nothing changes.
local menu = open_menu()
tick(menu, nil)
assert(order(menu) == BEFORE and #labels == 0)

tick(menu, PICTURE)
assert(order(menu) == AFTER, order(menu))
local hall = menu.WBP_LevelSelectionButton_3
assert(menu:at(1, 2) == hall and hall.visibility == 3 and hall.LevelMetaData == nil)
assert(hall.ButtonText.text == "Dispečink" and hall.LevelImage.Brush.ResourceObject.path == PICTURE)
assert(#labels == 1 and labels[1].text == "VE VÝSTAVBĚ" and hall.LevelImage:GetParent().added[1] == labels[1])
for _, tile in ipairs(menu.tiles) do
    if tile ~= hall then assert(tile.visibility == 0 and tile.ButtonText.text == tile.LevelMetaData:GetFName():ToString()) end
end

-- Every way of the arrows from the first tile; none of them stops at the hall.
local function reached(from)
    local seen, queue, count = {[from] = true}, {from}, 0
    while #queue > 0 do
        local item = table.remove(queue)
        count = count + 1
        for _, side in ipairs({"Up", "Down", "Left", "Right"}) do
            local other = item[side .. "InteractableWidget"]
            if other and not seen[other] then seen[other] = true queue[#queue + 1] = other end
        end
    end
    return seen, count
end
local seen, count = reached(menu.WBP_LevelSelectionButton)
assert(not seen[hall] and count == 9, count)     -- seven tiles, the minutes and the events
assert(menu.WBP_LevelSelectionButton_6.RightInteractableWidget == menu.WBP_LevelSelectionButton_5)
assert(menu.WBP_LevelSelectionButton_5.LeftInteractableWidget == menu.WBP_LevelSelectionButton_6)
assert(menu.WBP_LevelSelectionButton_7.DownInteractableWidget == menu.WBP_ComboBox_mu, "past the hall to what is under it")
assert(menu.WBP_LevelSelectionButton_4.UpInteractableWidget == menu.WBP_ComboBox_min, "a tile that came to the upper row")
assert(menu.WBP_LevelSelectionButton_2.DownInteractableWidget == menu.WBP_ComboBox_mu, "a tile that came to the lower row")

-- The game counts the neighbours again; somebody was at the hall just before it was closed.
menu:SetupNavigation()
hall.HighlightState, menu.ActiveUserWidget = 1, hall
tick(menu, PICTURE)
assert(not reached(menu.WBP_LevelSelectionButton)[hall])
assert(hall.HighlightState == 0 and menu.WBP_LevelSelectionButton.HighlightState == 1 and menu.ActiveUserWidget == menu.WBP_LevelSelectionButton)
assert(#labels == 1)

-- Another language of the game.
lang.hear("de")
tick(menu, PICTURE)
assert(hall.ButtonText.text == "Leitstelle" and labels[1].text == "IM BAU")
lang.hear("cs")

-- A short silence of the SDK is nothing, a longer one gives the menu back.
tick(menu, nil)
assert(order(menu) == AFTER)
for _ = 1, 14 do tick(menu, nil) end
local function as_before(item)
    assert(order(item) == BEFORE)
    local button = item.WBP_LevelSelectionButton_3
    assert(button.visibility == 0 and button.ButtonText.text == "DA_dejvicka" and button.LevelImage.Brush.ResourceObject.path == "/Game/DA_dejvicka")
    assert(labels[#labels].removed and item.WBP_LevelSelectionButton_4.DownBreakoutWidget == item.WBP_ComboBox_mu)
    assert(item.WBP_LevelSelectionButton_4.UpBreakoutWidget == nil and select(2, reached(item.WBP_LevelSelectionButton)) == 10)
end
as_before(menu)
tick(menu, PICTURE)
assert(order(menu) == AFTER)
places.release()
as_before(menu)

-- A new menu is another widget; a picture that cannot be read leaves the tile black and locked.
menu, readable = open_menu(), false
tick(menu, PICTURE)
assert(order(menu) == AFTER and menu.WBP_LevelSelectionButton_3.LevelImage.opacity == 0)

-- With the hall the tile is a tile like any other: it starts the depot, and it is remembered that he
-- wanted to the hall.
menu, readable = open_menu(), true
local before = #labels
places.watch()
assert(not places.chosen())
tick(menu, PICTURE, true)
hall = menu.WBP_LevelSelectionButton_3
assert(order(menu) == "DA_obrat_dejvicka DA_KS_NM DA_ZEL1_obr DA_obr_strasnicka DA_skalka DA_DH DA_DH DA_BYT", order(menu))
assert(hall.visibility == 0 and hall.ButtonText.text == "Dispečink" and hall.ButtonText.opacity ~= 0.6 and #labels == before)
assert(select(2, reached(menu.WBP_LevelSelectionButton)) == 10 and menu.WBP_LevelSelectionButton_6.RightInteractableWidget == hall)
hall:UnhighlightAllAndHighlightSelf()
places.watch()
assert(places.chosen(), "by the keys")
menu.WBP_LevelSelectionButton_6.hovered = true
places.watch()
assert(not places.chosen(), "the mouse is over the depot")
menu.WBP_LevelSelectionButton_6.hovered, hall.hovered = false, true
menu.WBP_LevelSelectionButton_6:UnhighlightAllAndHighlightSelf()
places.watch()
assert(places.chosen(), "by the mouse")
hall.hovered = false
menu.WBP_LevelSelectionButton_6.HighlightState = 0
places.watch()
places.reset()
places.watch()
assert(places.chosen(), "the new map does not know what was before it")
places.forget()
assert(not places.chosen())
menu = open_menu()
tick(menu, PICTURE, true)
-- The hall is switched off meanwhile.
tick(menu, PICTURE)
assert(order(menu) == AFTER and menu.WBP_LevelSelectionButton_3.visibility == 3)
menu.WBP_LevelSelectionButton_3.hovered = true
places.watch()
assert(not places.chosen())
menu.WBP_LevelSelectionButton_3.hovered = nil
tick(menu, PICTURE, true)
for _ = 1, 14 do tick(menu, nil) end
assert(order(menu) == BEFORE and menu.WBP_LevelSelectionButton_3.LevelImage.Brush.ResourceObject.path == "/Game/DA_dejvicka")

-- A game with other places keeps its own menu.
menu = open_menu()
menu.WBP_LevelSelectionButton_4.LevelMetaData = object("DA_new")
tick(menu, PICTURE)
assert(menu:at(0, 1) == menu.WBP_LevelSelectionButton_3 and menu.WBP_LevelSelectionButton_3.LevelMetaData)
print("BisGhost places harness passed")
