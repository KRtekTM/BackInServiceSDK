-- The name over a player gives way to the texts of the radio.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path
FText = function(text) return text end

local function object(fields)
    local item = fields or {}
    function item:IsValid() return not self.dead end
    function item:GetAddress() return tostring(self) end
    return item
end
local screen_x, screen_y = 0, 0
local view_width, on_screen = 1920, nil
local layout = object({
    GetViewportSize = function() return {X = view_width, Y = 1080} end,
    GetViewportScale = function() return 2 end, -- so the screen is 960 x 540
    ProjectWorldLocationToWidgetPosition = function(_, _, _, screen)
        screen.X, screen.Y = screen_x, screen_y
        return true
    end,
})
local game = object({GetGameInstance = function() return object() end})
StaticFindObject = function(path)
    return path:find("WidgetLayoutLibrary") and layout or path:find("GameplayStatics") and game or object()
end
StaticConstructObject = function()
    local item = object({Font = {OutlineSettings = {}}})
    for _, name in ipairs({"SetFont", "SetText", "AddToViewport", "SetVisibility", "SetAlignmentInViewport", "SetPositionInViewport",
        "SetAnchorsInViewport", "RemoveFromParent", "SetRenderScale", "SetRenderOpacity"}) do
        item[name] = function() end
    end
    function item:GetDesiredSize() return self.size end
    function item:AddToViewport() on_screen = self.WidgetTree.RootWidget.WrapTextAt or false end
    return item
end

local widget = require("ghost_widget")
local name = widget.create(object(), "Eva", {size = 18, alignment = {X = 0.5, Y = 1}})
name.root.size = {X = 60, Y = 20}
local camera = object({PCOwner = object()})
local function shown(x, y)
    screen_x, screen_y = x, y
    local visible = widget.place(name, camera, {x = 0, y = 0, z = 0}, 1, 1)
    assert(visible == name.visible)
    return visible
end
assert(shown(480, 200), "nothing to give way to")

-- 200 x 100 around (480, 205)
local text = widget.create(object(), "text", {size = 18, front = true, anchor = {X = 0.5, Y = 0.38}, alignment = {X = 0.5, Y = 0.5}})
text.root.size = {X = 200, Y = 100}
assert(not shown(480, 200), "in the middle of the text")
assert(not shown(605, 200) and shown(615, 200), "beside it")
assert(shown(480, 150) and not shown(480, 160) and not shown(480, 270) and shown(480, 280), "above and below")
widget.show(text, false)
assert(shown(480, 200), "the text is hidden")
widget.show(text, true)
assert(not shown(480, 200))
widget.remove(text)
assert(shown(480, 200), "the text is gone")
-- The name over somebody of the square is seen only from near, always the same one.
local over = widget.name_over(nil, object(), camera, "Lojzek", {x = 0, y = 0, z = 0}, 500 ^ 2, widget.IN_BRNO_CM)
assert(over and over.visible and over.text == "Lojzek")
assert(widget.name_over(over, object(), camera, "Lojzek", {x = 0, y = 0, z = 0}, 700 ^ 2, widget.IN_BRNO_CM) == over and not over.visible)
assert(widget.name_over(nil, object(), camera, "Lojzek", {x = 0, y = 0, z = 0}, 700 ^ 2, widget.IN_BRNO_CM) == nil)
-- The game reads the width of a line only when the text comes on the screen.
local function line(width, options)
    view_width = width
    assert(widget.create(object(), "A long story", options))
    return on_screen
end
assert(line(3840, {size = 24, wrap = true}) == 900, "a line of the usual width")
assert(math.abs(line(1280, {size = 24, wrap = true}) - 0.92 * 640) < 0.001, "narrower than the window")
assert(line(1280, {size = 24}) == false, "a name is not broken")
io.write("BisGhost widget harness passed\n")
