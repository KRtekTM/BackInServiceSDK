local ue = require("ghost_unreal")
local widget = {}

-- UMG text drawn straight into the viewport. FiraSans-Regular_Font1 is a
-- runtime font: Slate rasterizes any glyph it needs, including the complete
-- Czech alphabet. TextRenderComponent cannot draw that font at all (it accepts
-- only fonts with a pre-baked glyph atlas and silently renders nothing).
local FONT = "/Game/GEN3/FONT/Fira/FiraSans-Regular_Font1.FiraSans-Regular_Font1"
local HIT_TEST_INVISIBLE, HIDDEN = 3, 2
local LAYOUT = "/Script/UMG.Default__WidgetLayoutLibrary"
-- Texts to be read: names over players and things give way to them.
local front = {}

local function construct(class, outer)
    local kind = ue.object("/Script/UMG." .. class)
    if not kind or not ue.valid(outer) then return nil end
    local ok, object = pcall(StaticConstructObject, kind, outer)
    return ok and ue.valid(object) and object or nil
end

function widget.set_text(item, text)
    if item.text == text then return true end
    local ok, value = pcall(function() return FText(text) end)
    if ok and value ~= nil and ue.call(item.label, "SetText", value) then
        item.text = text
        return true
    end
    return false
end

function widget.create(world, text, options)
    local statics = ue.object("/Script/Engine.Default__GameplayStatics")
    local root = construct("UserWidget", ue.result(statics, "GetGameInstance", world))
    local tree = root and construct("WidgetTree", root)
    local label = tree and construct("TextBlock", tree)
    if not label then return nil end
    if not pcall(function() root.WidgetTree = tree; tree.RootWidget = label end) then return nil end
    pcall(function()
        local font, asset = label.Font, ue.object(FONT)
        if asset then font.FontObject = asset end
        font.Size = options.size
        font.OutlineSettings.OutlineSize = 2
        font.OutlineSettings.OutlineColor = {R = 0, G = 0, B = 0, A = 0.8}
        label:SetFont(font)
        if options.centered then label:SetJustification(1) end
    end)
    local item = {root = root, label = label, visible = true, anchor = options.anchor, alignment = options.alignment}
    if not widget.set_text(item, text) or not ue.call(root, "AddToViewport", options.order or 0) then
        ue.call(root, "RemoveFromParent")
        return nil
    end
    ue.call(root, "SetVisibility", HIT_TEST_INVISIBLE)
    ue.call(root, "SetAlignmentInViewport", options.alignment or {X = 0, Y = 0})
    ue.call(root, "SetPositionInViewport", options.position or {X = 0, Y = 0}, false)
    -- Setting the position puts the anchors back to the corner.
    if options.anchor then ue.call(root, "SetAnchorsInViewport", {Minimum = options.anchor, Maximum = options.anchor}) end
    if options.opacity then
        ue.call(root, "SetRenderOpacity", options.opacity)
        item.opacity = options.opacity
    end
    if options.front then front[item] = true end
    return item
end

function widget.valid(item)
    return item ~= nil and ue.valid(item.root) and ue.valid(item.label)
end

function widget.show(item, visible)
    if item.visible == visible then return end
    ue.call(item.root, "SetVisibility", visible and HIT_TEST_INVISIBLE or HIDDEN)
    item.visible = visible
end

function widget.remove(item)
    if item then front[item] = nil end
    if item and ue.valid(item.root) then ue.call(item.root, "RemoveFromParent") end
end

local function size_of(item)
    local size = ue.result(item.root, "GetDesiredSize")
    local x, y = tonumber(ue.get(size, "X")), tonumber(ue.get(size, "Y"))
    if x and y then return x, y end
end

-- Whether the widget with its lower middle at this place would be under a text.
local function covered(item, controller, x, y)
    if next(front) == nil then return false end
    local layout = ue.object(LAYOUT)
    local width, height, view, scale
    for other in pairs(front) do
        if not widget.valid(other) then
            front[other] = nil
        elseif other.visible and other.anchor and other.alignment then
            if not width then
                width, height = size_of(item)
                view, scale = ue.result(layout, "GetViewportSize", controller), ue.result(layout, "GetViewportScale", controller)
                if not width or not view or type(scale) ~= "number" or scale <= 0 then return false end
            end
            local wide, high = size_of(other)
            if wide then
                local left = view.X / scale * other.anchor.X - wide * other.alignment.X
                local top = view.Y / scale * other.anchor.Y - high * other.alignment.Y
                if x + width / 2 > left and x - width / 2 < left + wide and y > top and y - height < top + high then return true end
            end
        end
    end
    return false
end

-- Pins the widget above a world position. Returns false when it is off screen or
-- under a text.
function widget.place(item, camera, point, scale, opacity)
    local controller = ue.get(camera, "PCOwner")
    local layout = ue.object(LAYOUT)
    local screen = {}
    local visible = ue.valid(controller)
        and ue.result(layout, "ProjectWorldLocationToWidgetPosition", controller, ue.xyz(point), screen, false) == true
        and type(screen.X) == "number" and type(screen.Y) == "number"
        and not covered(item, controller, screen.X, screen.Y)
    if visible then
        ue.call(item.root, "SetPositionInViewport", {X = screen.X, Y = screen.Y}, false)
        if math.abs((item.scale or 1) - scale) > 0.01 then
            ue.call(item.root, "SetRenderScale", {X = scale, Y = scale})
            item.scale = scale
        end
        if math.abs((item.opacity or 1) - opacity) > 0.02 then
            ue.call(item.root, "SetRenderOpacity", opacity)
            item.opacity = opacity
        end
    end
    widget.show(item, visible)
    return visible
end

return widget
