-- The screen over the whole view while the player is taken to Brno or back. It looks like
-- LOADING between the main menu and the map; that one the engine draws by itself and only
-- while it reads a map, so here the same one is put together from the same pieces of the
-- installed game: its picture, its font and its turning dots. On the way to Brno the picture
-- is our own, with the Christmas tram instead of the metro. The player meanwhile
-- neither walks, falls nor looks around; the game and its clock go on. Whoever wants it
-- has to say so in every frame: when that stops, whatever the reason, it goes by itself.
local ue = require("ghost_unreal")
local landing = require("ghost_landing")
local curtain = {}

local PICTURE = "/Game/GEN3/LOADING/images/BIS_81-71update_main.BIS_81-71update_main"
-- "Loading..." of the menu of the game, translated to all its languages. The text of the screen
-- of the engine is in LoadingScreenSettings, but reading those freezes the game.
local WORDS, WORD, NO_WORD = "/Game/MenuSystemPro/ExampleContent/Text/Menu/ST_Menu.ST_Menu", "MainMenu_Loading", "LOADING"
local FONT = "/Game/GEN3/FONT/overpass-mono-bold_Font.overpass-mono-bold_Font"
-- Measured on the screen of the game, for a view 1080 high.
local BAR, FONT_SIZE = 68, 32
local TEXT_AT, DOTS_AT, DOTS_SIZE, DOT = {X = 86, Y = -34}, {X = 33.5, Y = -34}, 49, 17
local GREEN, BLACK, WHITE = {R = 0.0015, G = 0.058, B = 0.0006, A = 1}, {R = 0, G = 0, B = 0, A = 1}, {R = 1, G = 1, B = 1, A = 1}
local RATIO = 16 / 9
local DRAWN_MS = 150      -- it is really on the monitor only after a few frames
-- Forgotten when nobody has asked for it through so much time of running frames. One frame counts as
-- FRAME_S at most: who asks does so once in a frame, so a frame that takes seconds (a slow disk, the
-- first look at the square) says nothing about him.
local FORGOTTEN_S, FRAME_S = 2, 0.1
local item

local function loaded(path)
    if not ue.object(path) and LoadAsset then pcall(LoadAsset, path) end
    return ue.object(path)
end

local function construct(class, outer)
    local kind = ue.object("/Script/UMG." .. class)
    if not kind or not ue.valid(outer) then return nil end
    local ok, object = pcall(StaticConstructObject, kind, outer)
    return ok and ue.valid(object) and object or nil
end

local function put(root, part, anchors, place, alignment)
    local slot = part and ue.result(root, "AddChildToCanvas", part)
    if not ue.valid(slot) then return false end
    ue.call(slot, "SetAnchors", {Minimum = {X = anchors[1], Y = anchors[2]}, Maximum = {X = anchors[3], Y = anchors[4]}})
    ue.call(slot, "SetAlignment", alignment)
    ue.call(slot, "SetOffsets", place)
    if place.Right == nil then
        ue.call(slot, "SetPosition", {X = place.Left, Y = place.Top})
        ue.call(slot, "SetAutoSize", true)
    end
    return true
end

-- A picture from a file of the SDK, nil when it cannot be read.
local function own_picture(context, path)
    if not path then return nil end
    local texture = ue.result(ue.object("/Script/Engine.Default__KismetRenderingLibrary"), "ImportFileAsTexture2D", context, path)
    return ue.valid(texture) and texture or nil
end

-- The text of the game as it is, so that the game shows it in the language of the player.
local function words()
    if loaded(WORDS) then
        local ok, text = pcall(function()
            local found = ue.object("/Script/Engine.Default__KismetTextLibrary"):TextFromStringTable(FName(WORDS), WORD)
            local written = found:ToString()
            return written ~= "" and not written:find("MISSING STRING", 1, true) and found or nil
        end)
        if ok and text then return text end
    end
    return FText(NO_WORD)
end

-- Nothing at all when a piece is missing: a grey grid would be worse.
local function build(world, context, own)
    local layout, statics = ue.object("/Script/UMG.Default__WidgetLayoutLibrary"), ue.object("/Script/Engine.Default__GameplayStatics")
    local picture, font = own_picture(context, own) or loaded(PICTURE), loaded(FONT)
    local view, scale = ue.result(layout, "GetViewportSize", context), ue.result(layout, "GetViewportScale", context)
    if not picture or not font or not view or type(scale) ~= "number" or scale <= 0 then return nil end
    local widget = construct("UserWidget", ue.result(statics, "GetGameInstance", world))
    local tree = widget and construct("WidgetTree", widget)
    local root = tree and construct("CanvasPanel", tree)
    if not root or not pcall(function() widget.WidgetTree = tree; tree.RootWidget = root end) then return nil end
    local ground, image, bar = construct("Image", tree), construct("Image", tree), construct("Image", tree)
    local dots, text = construct("CircularThrobber", tree), construct("TextBlock", tree)
    if not (ground and image and bar and dots and text) then return nil end
    ue.call(ground, "SetColorAndOpacity", BLACK)
    ue.call(bar, "SetColorAndOpacity", BLACK)
    ue.call(image, "SetBrushResourceObject", picture)
    -- As large as the view, whatever shape it has; what is too much is cut off.
    local width = math.max(view.X / scale, view.Y / scale * RATIO)
    if not pcall(function()
        dots.Image.DrawAs, dots.Image.OutlineSettings.RoundingType = 4, 1      -- round
        dots.Image.ResourceName = FName("None")
        dots.Image.ImageSize.X, dots.Image.ImageSize.Y = DOT, DOT
        dots.Image.TintColor.SpecifiedColor = GREEN
        local look = text.Font
        look.FontObject, look.Size = font, FONT_SIZE
        text:SetFont(look)
        text:SetColorAndOpacity({SpecifiedColor = WHITE, ColorUseRule = 0})
        text:SetText(words())
    end) then return nil end
    local ALL, MIDDLE, LOW = {0, 0, 1, 1}, {0.5, 0.5, 0.5, 0.5}, {0, 1, 0, 1}
    if not (put(root, ground, ALL, {Left = 0, Top = 0, Right = 0, Bottom = 0}, {X = 0, Y = 0})
        and put(root, image, MIDDLE, {Left = 0, Top = 0, Right = width, Bottom = width / RATIO}, {X = 0.5, Y = 0.5})
        and put(root, bar, {0, 1, 1, 1}, {Left = 0, Top = 0, Right = 0, Bottom = BAR}, {X = 0, Y = 1})
        and put(root, dots, LOW, {Left = DOTS_AT.X, Top = DOTS_AT.Y, Right = DOTS_SIZE, Bottom = DOTS_SIZE}, {X = 0.5, Y = 0.5})
        and put(root, text, LOW, {Left = TEXT_AT.X, Top = TEXT_AT.Y}, {X = 0, Y = 0.5})) then return nil end
    return ue.call(widget, "AddToViewport", 1000) and widget or nil
end

-- Nobody sees the world behind it, and without drawing it the square is made much sooner.
-- The setting belongs to the window, not to the map, so it always has to come back.
local drawn = true
function curtain.draw(on)
    if on == drawn or not on and not (item and item.widget) then return end
    local statics = ue.object("/Script/Engine.Default__GameplayStatics")
    local game = item and ue.valid(item.game) and item.game or ue.find_first("GameInstance")
    if game and ue.call(statics, "SetEnableWorldRendering", game, on) then drawn = on end
end

-- The game counts how many times somebody asked for it, so on and off have to match.
local function still(context, on)
    ue.call(context, "SetIgnoreMoveInput", on)
    ue.call(context, "SetIgnoreLookInput", on)
end

-- ``own`` is the file with another picture than the one of the game. ``loose``: only the
-- keys are taken from him; whether he stands, sits or drives is not our business.
function curtain.open(world, context, now, own, loose)
    curtain.close()
    item = {widget = build(world, context, own), context = context, loose = loose, alone = 0, looked = os.clock(), since = now,
        game = ue.result(ue.object("/Script/Engine.Default__GameplayStatics"), "GetGameInstance", world)}
    if not item.widget then print("[BisGhost] a piece of the loading screen is not where it is expected") end
    still(context, true)
end

function curtain.keep() if item then item.alone = 0 end end
function curtain.up() return item ~= nil end
function curtain.shown() return item ~= nil and ue.valid(item.widget) end
function curtain.covered(now) return item ~= nil and now - item.since >= DRAWN_MS end

local function take_down()
    if ue.valid(item.widget) then ue.call(item.widget, "RemoveFromParent") end
end

-- From now on the player walks again.
function curtain.close()
    if not item then return end
    curtain.draw(true)
    if ue.valid(item.context) then
        still(item.context, false)
        if not item.loose then landing.free(ue.get(item.context, "Pawn")) end
    end
    take_down()
    item = nil
end

function curtain.tick(now)
    if not item then return end
    local time = os.clock()
    item.alone, item.looked = item.alone + math.min(FRAME_S, time - item.looked), time
    if item.alone > FORGOTTEN_S then
        print("[BisGhost] the way to Brno or back was forgotten, the player is let go")
        curtain.close()
    elseif curtain.covered(now) and not item.loose then
        landing.freeze(ue.get(item.context, "Pawn"))
    end
end

-- With the old map everything is gone, also what the player was forbidden.
function curtain.reset()
    curtain.draw(true)
    if item then take_down() end
    item = nil
end

return curtain
