-- The chat over the radio: who may write, what the keys do and who gets the keyboard.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path

local function object(fields)
    local item = fields or {}
    function item:IsValid() return not self.dead end
    function item:GetAddress() return tostring(self) end
    return item
end
local function name(text) return {ToString = function() return text end} end
FText, FName = function(text) return text end, function(text) return text end
local time, mode, labels, box, focus, played = 1000, "game", {}, nil, nil, 0
os.clock = function() return time end
local library = object({
    SetInputMode_UIOnlyEx = function() mode = "ui" end,
    SetInputMode_GameOnly = function() mode = "game" end,
    GetGameInstance = function() return object() end,
    SpawnSound2D = function() played = played + 1; return object({FadeOut = function() played = played + 100 end}) end,
})
StaticFindObject = function(path)
    local item = object({class = path:match("%.([%w_]+)$")})
    return setmetatable(item, {__index = library})
end
StaticConstructObject = function(kind)
    local item = object({Font = {OutlineSettings = {}}, class = kind.class, text = ""})
    for _, method in ipairs({"SetFont", "SetJustification", "SetAnchorsInViewport", "AddToViewport", "SetAlignmentInViewport", "SetPositionInViewport", "SetRenderOpacity"}) do
        item[method] = function() end
    end
    function item:SetText(text) self.text = text end
    function item:GetText() return name(self.text) end
    function item:SetVisibility(value) self.visibility = value end
    function item:RemoveFromParent() self.dead = true end
    function item:SetKeyboardFocus() focus = "inside" end
    function item:HasFocusedDescendants() return focus == "inside" end
    function item:HasKeyboardFocus() return focus ~= nil end
    if kind.class == "TextBlock" then labels[#labels + 1] = item end
    if kind.class == "UserWidget" then item.root = true end
    if kind.class == "EditableTextBox" then box, focus = item, nil end
    return item
end

local pressed = false
local phone = object({Code = name("0"), ["Phone Up?"] = false, waiting_for_ok = false,
    GetClass = function() return object({GetFName = function() return name("BP_ECS_PART_Phone_C") end}) end})
local looking = object({GetOwner = function() return phone end, GetScaledSphereRadius = function() return 25 end,
    K2_GetComponentLocation = function() return {X = 70, Y = 0, Z = 0} end})
local view = {Pitch = 0, Yaw = 10}
local camera = object({GetCameraLocation = function() return {X = 0, Y = 0, Z = 0} end, GetCameraRotation = function() return view end})
local system = object({comp_able = looking})
local train = object({AC_Interact_Basic_CAB = system, Speed = 0, ["isPossess?"] = true})
local controller = object({Pawn = train, PlayerCameraManager = camera, WasInputKeyJustPressed = function() return pressed end})
local radio = require("ghost_radio")
local presets = {"Prosím o rozsvícení", "Prosím o umytí", "Ohňostroj", ""}
local set, now = {presets = presets, messages = {}}, 0
local payload = {room = {radio = set}}
local function tick(count)
    for _ = 1, count or 1 do now, time = now + 50, time + 0.05; radio.tick(object(), controller, payload, now); pressed = false end
end
local function shown(part)
    for index = #labels, 1, -1 do
        if labels[index].text:find(part, 1, true) and not labels[index].hidden then return labels[index] end
    end
end
local function open()
    tick(12)
    pressed = true
    tick(1)
    tick(10)
end
local function type_text(text) box.text = box.text .. text; tick(1) end

-- Who may write --------------------------------------------------------------
tick(3)
assert(shown("Enter: napsat"), "the driver is told about it")
system.comp_able = nil
open()
assert(mode == "game" and not box, "only when looking at the radio")
system.comp_able = looking
for _, yaw in ipairs({60, 180}) do
    view.Yaw = yaw
    open()
    assert(mode == "game", "the game remembers the radio after the driver turned away")
end
view.Yaw = 10
phone.Code = name("4out2")
open()
assert(mode == "game", "the dispatcher goes first")
train.Speed = 900
open()
assert(mode == "ui" and focus == "inside" and shown("Co poslat ostatním?"), "a moving train does not need him")

-- Prepared messages ----------------------------------------------------------
assert(shown("1   Prosím o rozsvícení") and shown("4   Čekám ve stanici …") and shown("5   Napsat vlastní"))
type_text("x")
assert(box.text == "" and mode == "ui")
type_text("4")
assert(shown("nejsi v žádné stanici") and radio.export() == "")
type_text("ě")
assert(mode == "game" and box, "the choice closes the menu")
assert(radio.export():match('^,"radio":%[{"id":%d+,"text":"Prosím o umytí","preset":2}%]$'), radio.export())

-- An own message -------------------------------------------------------------
open()
type_text("+")
assert(mode == "ui" and shown("Další zpráva půjde poslat za"), "not too often")
tick(80)
type_text("5")
assert(shown("Zpráva ostatním (0/120)"))
type_text('Šťastnou "cestu" 5')
assert(shown('Šťastnou "cestu" 5|') and shown("(18/120)") and mode == "ui")
focus = nil -- Enter
tick(1)
assert(mode == "game" and radio.export():find('"text":"Šťastnou \\u0022cestu\\u0022 5"}', 1, true), radio.export())
tick(80)
open()
type_text("5")
type_text(("ž"):rep(121))
focus = nil
tick(1)
assert(mode == "ui" and shown("moc dlouhá") and focus == "inside", "too long to be sent")
tick(1)
focus = "around" -- Esc
tick(1)
assert(mode == "game" and not radio.export():find("žž", 1, true))

-- The keys always come back ---------------------------------------------------
for _, leave in ipairs({
    function() phone["Phone Up?"] = true end,
    function() phone["Phone Up?"] = false; train["isPossess?"] = false end,
    function() train["isPossess?"] = true; payload.room = nil end,
}) do
    open()
    assert(mode == "ui")
    leave()
    tick(1)
    assert(mode == "game")
    payload.room = {radio = set}
    phone["Phone Up?"], train["isPossess?"] = false, true
end
open()
radio.reset()
assert(mode == "game")

-- On foot with the hand-held radio ---------------------------------------------
local handset = require("ghost_handset")
local on_foot, ready, fresh = object({Loco = nil}), false, true
handset.ready, handset.fresh = function() return ready end, function() return ready and fresh end
controller.Pawn = on_foot
open()
assert(mode == "game" and not radio.writing(), "nothing to speak into")
ready = true
tick(12)
local hint = shown("Enter: napsat")
fresh = false
tick(1)
assert(hint, "the player is told once it is in the hand")
open()
assert(mode == "ui" and radio.writing())
type_text("1")
assert(mode == "game" and radio.export():find("rozsvícení", 1, true))
open()
ready = false
tick(1)
assert(mode == "game", "it was put away")
controller.Pawn = train

-- Listening -------------------------------------------------------------------
system.comp_able = nil
local wall = os.time() * 1000
set.messages = {{id = wall - 600000, name = "Eva", text = "dávno"}, {id = wall, name = "Eva", text = "Ahoj"}}
tick(1)
assert(shown("Eva: Ahoj") and not shown("dávno") and played == 1)
tick(20)
assert(played == 101, "the crackle is short")
set.messages[3] = {id = wall + 1, name = "Já", text = "Nazdar", own = true}
tick(1)
assert(shown("Eva: Ahoj\nJá: Nazdar") and played == 101, "no crackle for the own message")
local label = shown("Eva: Ahoj")
tick(250)
assert(radio.export() ~= "")
payload.room = nil
tick(1)
io.write("BisGhost radio harness passed\n")
