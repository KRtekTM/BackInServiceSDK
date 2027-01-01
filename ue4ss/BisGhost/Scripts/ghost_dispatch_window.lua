-- The monitors of the dispatcher over the whole window, with a mouse. On a wide screen there are
-- more of them beside one another. The pictures are those of the monitors themselves.
local ue = require("ghost_unreal")
local widget = require("ghost_widget")
local color = require("ghost_map_canvas").color
local T = require("ghost_dispatch_text")
local window = {}

window.TABS = {"trains", "main", "station", "dejvicka", "graph"}
local BESIDE = {"main", "station", "graph"}     -- what stands beside the chosen one, in this order
local BAR, RATIO, MOST = 46, 4 / 3, 3
local HIT_TEST_INVISIBLE = 3
local FONT = "/Game/GEN3/FONT/overpass-mono-bold_Font.overpass-mono-bold_Font"
local GAME_AND_UI_LOCK = 0
local item, plan, chosen, controller

-- Where everything lies in a window of this size, without the game.
function window.layout(width, height, name)
    local high = height - BAR
    local count = math.max(1, math.min(MOST, math.floor(width / (high * RATIO) + 0.02)))
    local wide = math.min(high * RATIO, width / count)
    high = wide / RATIO
    local names, used = {name}, {[name] = true}
    for _, other in ipairs(BESIDE) do
        if #names < count and not used[other] then names[#names + 1], used[other] = other, true end
    end
    local out = {width = width, height = height, tabs = {}, pictures = {}}
    local left, top = (width - wide * #names) / 2, BAR + (height - BAR - high) / 2
    for index, shown in ipairs(names) do out.pictures[index] = {name = shown, x = left + (index - 1) * wide, y = top, w = wide, h = high} end
    local step = width / (#window.TABS + 1)
    for index = 1, #window.TABS + 1 do out.tabs[index] = {name = window.TABS[index] or "close", x = (index - 1) * step, y = 0, w = step, h = BAR} end
    return out
end

-- What lies under the mouse: a tab, or a picture and where in it from 0 to 1.
function window.hit(layout, x, y)
    for _, tab in ipairs(layout.tabs) do
        if x >= tab.x and x < tab.x + tab.w and y >= tab.y and y < tab.y + tab.h then return "tab", tab.name end
    end
    for _, one in ipairs(layout.pictures) do
        if x >= one.x and x < one.x + one.w and y >= one.y and y < one.y + one.h then return "picture", one.name, (x - one.x) / one.w, (y - one.y) / one.h end
    end
end

local function library() return ue.object("/Script/UMG.Default__WidgetLayoutLibrary") end

local function size_of(world)
    local size, scale = ue.result(library(), "GetViewportSize", world), tonumber(ue.result(library(), "GetViewportScale", world))
    local x, y = tonumber(ue.get(size, "X")), tonumber(ue.get(size, "Y"))
    if not x or not y or not scale or x < 1 or y < 1 or scale <= 0 then return 1920, 1080 end
    return x / scale, y / scale
end

function window.opened() return item ~= nil end
function window.shows(name)
    for _, one in ipairs(plan and plan.pictures or {}) do if one.name == name then return true end end
    return false
end

local function mouse(on)
    if not ue.valid(controller) then return end
    pcall(function() controller.bShowMouseCursor = on end)
    local modes = ue.object("/Script/UMG.Default__WidgetBlueprintLibrary")
    if on then pcall(function() modes:SetInputMode_GameAndUIEx(controller, nil, GAME_AND_UI_LOCK, false, true) end)
    else ue.call(modes, "SetInputMode_GameOnly", controller, true) end
    ue.call(controller, "SetIgnoreLookInput", on)
end

local function take_down()
    if item then widget.remove(item) end
    item, plan = nil, nil
end

function window.close()
    if not item then return end
    take_down()
    mouse(false)
    controller, chosen = nil, nil
end

-- With the old map the widget and the controller are gone.
function window.reset() item, plan, chosen, controller = nil, nil, nil, nil end

local function build(layout, pictures)
    return function(make)
        local root = make("CanvasPanel")
        local function put(class, x, y, w, h)
            local part = make(class)
            local slot = assert(ue.result(root, "AddChildToCanvas", part), "no slot")
            ue.call(slot, "SetPosition", {X = x, Y = y})
            if w then ue.call(slot, "SetSize", {X = w, Y = h}) else ue.call(slot, "SetAutoSize", true) end
            return part, slot
        end
        ue.call(put("Image", 0, 0, layout.width, layout.height), "SetColorAndOpacity", color("050605"))
        for _, one in ipairs(layout.pictures) do
            ue.call(put("Image", one.x, one.y, one.w, one.h), "SetBrushResourceObject", pictures[one.name])
        end
        for _, tab in ipairs(layout.tabs) do
            ue.call(put("Image", tab.x + 1, tab.y, tab.w - 2, tab.h - 4), "SetColorAndOpacity", color(tab.name == chosen and "2D55B0" or tab.name == "close" and "5A0F1C" or "0D1A33"))
            local label, slot = put("TextBlock", tab.x + tab.w / 2, tab.y + 9)
            ue.call(slot, "SetAlignment", {X = 0.5, Y = 0})
            local font, asset = label.Font, ue.object(FONT)
            if asset then font.FontObject = asset end
            font.Size = 14
            label:SetFont(font)
            ue.call(label, "SetText", FText(tab.name == "close" and T.close or T.monitors[tab.name]))
        end
        return root
    end
end

-- ``pictures``: name of a monitor -> its picture. Opens it or goes over to another monitor.
function window.open(world, context, name, pictures)
    local fresh = item == nil
    take_down()
    chosen = name
    local width, height = size_of(world)
    plan = window.layout(width, height, name)
    item = widget.open(world, build(plan, pictures), {order = 85})
    if not item then
        plan = nil
        if not fresh then mouse(false) end
        return false
    end
    ue.call(item.root, "SetDesiredSizeInViewport", {X = width, Y = height})
    ue.call(item.root, "SetVisibility", HIT_TEST_INVISIBLE)
    if fresh then
        controller = context
        mouse(true)
    end
    return true
end

-- Whether it still stands: the game may have taken the mouse or the widget away.
function window.alive(context)
    return item ~= nil and widget.valid(item) and ue.get(context, "bShowMouseCursor") == true
end

-- What the mouse is over now, see hit().
function window.under(world)
    local at = ue.result(library(), "GetMousePositionOnViewport", world)
    local x, y = tonumber(ue.get(at, "X")), tonumber(ue.get(at, "Y"))
    if not plan or not x or not y then return nil end
    return window.hit(plan, x, y)
end

return window
