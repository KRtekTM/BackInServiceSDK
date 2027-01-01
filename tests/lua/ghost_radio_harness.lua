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
local last_root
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
    for _, method in ipairs({"SetFont", "SetJustification", "SetAnchorsInViewport", "AddToViewport", "SetAlignmentInViewport", "SetRenderOpacity"}) do
        item[method] = function() end
    end
    function item:SetPositionInViewport(at) self.at = at end
    function item:SetText(text) self.text = text end
    function item:GetText() return name(self.text) end
    function item:SetVisibility(value) self.visibility = value end
    function item:RemoveFromParent() self.dead = true end
    function item:SetKeyboardFocus() focus = "inside" end
    function item:HasFocusedDescendants() return focus == "inside" end
    function item:HasKeyboardFocus() return focus ~= nil end
    if kind.class == "UserWidget" then item.root, last_root = true, item end
    if kind.class == "TextBlock" then labels[#labels + 1], item.root = item, last_root end
    if kind.class == "EditableTextBox" then box, focus = item, nil end
    return item
end

local pressed, held, spot = false, false, nil
local phone = object({Code = name("0"), ["Phone Up?"] = false, waiting_for_ok = false,
    GetClass = function() return object({GetFName = function() return name("BP_ECS_PART_Phone_C") end}) end})
local looking = object({GetOwner = function() return phone end, GetScaledSphereRadius = function() return 25 end,
    K2_GetComponentLocation = function() return {X = 70, Y = 0, Z = 0} end})
local view = {Pitch = 0, Yaw = 10}
local camera = object({GetCameraLocation = function() return {X = 0, Y = 0, Z = 0} end, GetCameraRotation = function() return view end})
local system = object({comp_able = looking})
local train = object({AC_Interact_Basic_CAB = system, Speed = 0, ["isPossess?"] = true})
local controller = object({Pawn = train, PlayerCameraManager = camera, WasInputKeyJustPressed = function(_, key)
    return pressed == true and key.KeyName == "Enter" or pressed == key.KeyName
end})
local radio = require("ghost_radio")
local presets = {"Prosím o rozsvícení", "Prosím o umytí", "Ohňostroj", ""}
local set, now = {presets = presets, marks = {"lights_on", "graffiti", "fireworks", ""}, messages = {}}, 0
local payload = {room = {radio = set}}
local function tick(count)
    for _ = 1, count or 1 do now, time = now + 50, time + 0.05; radio.tick(object(), controller, payload, now, nil, nil, held, spot); pressed = false end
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
-- When he has answered and set the route, the radio is free again without the train moving. The
-- same in both trains, in the hall of the depot and at a turnback on the line.
do
    local dispatcher = require("ghost_dispatcher")
    local calls = false
    dispatcher.calling = function() return calls and phone or nil end
    local class = phone.GetClass
    local manager = object({player_waiting = false, ["Automatic?"] = false})
    phone["Obrat Mng"] = manager
    for _, where in ipairs({{"BP_ECS_PART_Phone_C", "1out1"}, {"BP_ECS_PART_Phone_C", "2in1"}, {"BP_8171_PART_Phone_C", "1out1"}, {"BP_8171_PART_Phone_C", "2in1"}}) do
        phone.GetClass = function() return object({GetFName = function() return name(where[1]) end}) end
        local function closed(why) open() assert(mode == "game", why) end
        local function opens(why)
            open()
            assert(mode == "ui", why)
            focus = "around" -- Esc
            tick(20)
            assert(mode == "game")
        end
        phone.Code = name(where[2])
        closed("he has not been called yet")
        calls, phone["Phone Up?"] = true, true
        closed("the driver talks to him")
        calls, manager.player_waiting = false, true
        closed("he talks")
        phone["Phone Up?"] = false
        closed("he has told the driver to wait")
        manager.player_waiting, manager["Automatic?"] = false, true
        closed("and asks again by himself")
        phone["Phone Up?"], manager["Automatic?"] = true, false
        closed("he tells about the route")
        phone["Phone Up?"] = false
        opens("he has finished: " .. where[1] .. " " .. where[2])
        calls, phone["Phone Up?"] = true, true
        closed("a new call at the same place")
        calls, phone["Phone Up?"] = false, false
        opens("and he has finished again")
        -- Turned away from the radio while the train leaves: at the next stop he is asked anew.
        system.comp_able = nil
        phone.Code = name("0")
        tick(5)
        phone.Code, system.comp_able = name(where[2]), looking
        closed("the next route")
        phone["Obrat Mng"] = nil
        calls = true
        tick(5)
        calls = false
        closed("nobody knows who sets the route")
        phone["Obrat Mng"], phone.Code = manager, name("0")
        tick(5)
    end
    phone.GetClass, phone.Code, phone["Obrat Mng"] = class, name("4out2"), nil
end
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
assert(radio.export():match('^,"radio":%[{"id":%d+,"text":"Prosím o umytí","preset":2,"mark":"graffiti"}%]$'), radio.export())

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

-- The radio on the desk of the dispatcher's hall ------------------------------
do
    local sits, menu = true, nil
    system.comp_able = nil -- no other radio is near
    menu = {title = "Všem?", presets = {"Tady dispečink. Konec.", "Druhá"}, marks = {"all_thanks", "all_stay"}, alive = function() return sits end}
    local function desk() assert(radio.desk(object(), controller, now, menu) and not radio.desk(object(), controller, now, menu)) tick(12) end
    tick(80)
    desk()
    assert(mode == "ui" and radio.writing() and shown("Všem?") and shown("1   Tady dispečink. Konec.") and shown("3   Napsat vlastní"))
    type_text("0")
    assert(mode == "ui", "no fireworks from here")
    type_text("1")
    assert(mode == "game" and radio.export():match('"text":"Tady dispečink. Konec.","hall":"all_thanks","desk":true}%]$'), radio.export())
    tick(80)
    desk()
    type_text("3")
    type_text("Pozor")
    focus = nil -- Enter
    tick(1)
    assert(mode == "game" and radio.export():match('"text":"Pozor","desk":true}%]$'), radio.export())
    desk()
    sits = false
    tick(1)
    assert(mode == "game" and not radio.writing(), "he got up")
    sits = true
    desk()
    set.chat = false
    tick(1)
    assert(mode == "game", "the room has switched the chat off")
    set.chat = nil
    system.comp_able = looking
end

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

-- What the radio in the hand does by itself, where the room allows it ----------
ready = true
local function offers(part) return shown("vybere, Esc zavře").text:find(part, 1, true) ~= nil end
local fireworks, wait, fired = require("ghost_fireworks"), nil, 0
fireworks.reached = function() return wait end
fireworks.fire = function() fired = fired + 1; return true end
set.actions, set.beep = true, {file = "beep.wav", seconds = 0.5}
local voice, heard = require("ghost_radio_voice"), {}
voice.say = function(spec) heard[#heard + 1] = spec return spec ~= nil end
tick(80)
open()
assert(shown("Co říct do vysílačky?") and shown("1   Prosím o rozsvícení") and shown("2   Prosím o umytí") and shown("5   Napsat vlastní"))
assert(not offers("Odpálit ohňostroj"))
type_text("é")
assert(mode == "ui" and fired == 0, "the fireworks are too far")
type_text("+")
assert(mode == "game" and radio.export():find('rozsvícení","preset":1,"mark":"lights_on"}', 1, true), radio.export())
open()
type_text("1")
assert(mode == "ui" and shown("Další zpráva půjde"), "not too often")
wait = 45
tick(1)
assert(shown("0   Odpálit ohňostroj (půjde za 45 s)"))
type_text("0")
assert(mode == "ui" and fired == 0 and shown("znovu půjdou odpálit za 45 s"))
wait = 0
tick(1)
type_text("0")
assert(mode == "game" and fired == 1 and #heard == 0)
tick(1)
assert(#heard == 1 and heard[1] == set.beep, "the button beeps")
tick(3)
assert(#heard == 1)
tick(12)
assert(shown("odpálit ohňostroj vysílačkou"), "told when the device is in reach")
tick(200)

-- Without the chat only that is left, in a cab only what the dispatcher does.
set.presets, set.chat = {presets[1], presets[2]}, false
open()
assert(shown("2   Prosím o umytí") and not offers("Napsat vlastní"))
type_text("3")
assert(mode == "ui")
type_text("0")
assert(mode == "game" and fired == 2)
ready, controller.Pawn, phone.Code = false, train, name("0")
open()
assert(mode == "ui" and shown("1   Prosím o rozsvícení") and not offers("Odpálit ohňostroj") and not offers("Napsat vlastní"))
radio.reset()
set.presets, set.chat, set.actions = presets, true, false
voice.say = function() return false end
tick(80)

-- Listening -------------------------------------------------------------------
system.comp_able, train.Loco = nil, object()
local wall = os.time() * 1000
set.messages = {{id = wall - 600000, name = "Eva", text = "dávno"}, {id = wall, name = "Eva", text = "Ahoj"}}
tick(1)
assert(shown("Eva: Ahoj") and not shown("dávno") and played == 1)
tick(20)
assert(played == 101, "the crackle is short")
set.messages[3] = {id = wall + 1, name = "Já", text = "Nazdar", own = true}
tick(1)
assert(shown("Eva: Ahoj\nJá: Nazdar") and played == 101, "no crackle for the own message")
controller.Pawn = on_foot
set.messages[4] = {id = wall + 2, name = "Eva", text = "Pěšky"}
tick(1)
assert(shown("Eva: Pěšky") and played == 101, "without the radio in the hand there is only the text")
ready = true
set.messages[5] = {id = wall + 3, name = "Eva", text = "V ruce"}
tick(1)
assert(shown("Eva: V ruce") and played == 102)
-- Said while this game was loading: to be read, not to be heard any more.
heard = {}
voice.say = function(spec) heard[#heard + 1] = spec return false end
set.messages[6] = {id = wall + 4, name = "Eva", text = "Teď", voice = {file = "a.wav", seconds = 1}}
tick(20)
assert(#heard == 1 and played % 100 == 3, "once, although it is in every payload")
local real_time = os.time
os.time = function() return real_time() + 20 end
set.messages[7] = {id = wall + 5, name = "Eva", text = "Před chvílí", voice = {file = "b.wav", seconds = 1}}
tick(20)
assert(shown("Eva: Před chvílí") and #heard == 1 and played % 100 == 3, "neither the voice nor the crackle comes late")
os.time, set.messages[6], set.messages[7] = real_time, nil, nil
voice.say = function() return false end
ready, controller.Pawn = false, train
tick(20)
-- By the clock of the room, and without it from an older SDK; the last five for a quarter of an hour.
local count = 0
local function say(text, at)
    count = count + 1
    set.messages = {{id = wall + 100 + count, name = "Eva", text = text, time = at}}
    tick(1)
end
for index = 1, 6 do say("zpráva " .. index, index ~= 6 and "12:3" .. index or nil) end
assert(shown("12:35 Eva: zpráva 5\nEva: zpráva 6") and not shown("zpráva 1"), "the last five, with the time when it is known")
-- A dropout keeps them, another room does not.
local kept = payload.room
set.room = "a"
tick(1)
payload.room = nil
tick(5)
payload.room = kept
tick(1)
local before = shown("Eva: zpráva 6")
assert(before and before.root.visibility ~= 2)
set.room, set.messages = "b", {}
tick(2)
assert(before.root.visibility == 2, "of the room before")
count = 60
for index = 1, 6 do say("zpráva " .. index, index ~= 6 and "12:3" .. index or nil) end
system.comp_able, train.Loco = looking, nil
open()
local above = shown("Číslo vybere").text
assert(above:find("^12:32 Eva: zpráva 2\n") and above:find("Eva: zpráva 6\n\nCo poslat ostatním?", 1, true), above)
time = time + 901
tick(2)
assert(not (shown("Číslo vybere") or {text = ""}).text:find("zpráva", 1, true))
system.comp_able, train.Loco = nil, object()
tick(80)
set.messages = {{id = wall + 200, name = "Eva", text = "Ahoj"}}
local label = shown("Eva: Ahoj")
tick(250)
assert(radio.export() ~= "")

-- On the way to Brno the messages from Prague stay in Prague, also those still on the screen.
set.messages = {{id = os.time() * 1000 + 500, name = "Eva", text = "Z Prahy"}}
tick(20)
local prague = shown("Eva: Z Prahy")
assert(prague and prague.root.visibility ~= 2)
set.channel, set.messages = "B", {}
tick(2)
assert(prague.root.visibility == 2, "the channels do not mix")
set.channel = nil
tick(2)

-- What the administrator of the room is asked ----------------------------------
local function asked()
    local last
    for _, item in ipairs(labels) do if item.text:find("[U]  umožnit", 1, true) and not item.root.dead then last = item end end
    return last and last.text
end
local function press(key) pressed = key tick(1) end
set.ask = {id = 4, text = "Hráč Eva prosí vysílačkou o umytí graffiti."}
tick(2)
assert(asked() == "Hráč Eva prosí vysílačkou o umytí graffiti.\n[U]  umožnit        [X]  odmítnout")
held = true
press("U")
assert(not radio.export():find('"ask"', 1, true) and not asked(), "the middle belongs to Hóstibař")
held = false
tick(2)
press("X")
assert(radio.export():find('"ask":4,"yes":false}', 1, true) and not asked())
tick(5)
assert(not asked(), "asked once")
set.ask = {id = 5, text = "Hráč Eva prosí vysílačkou o zhasnutí."}
tick(2)
press("U")
assert(radio.export():find('"ask":5,"yes":true}', 1, true) and not asked())
set.ask = {id = 6, text = "Hráč Eva prosí vysílačkou o umytí."}
tick(2)
assert(asked())
payload.room = nil
tick(1)
assert(not asked())
-- With the map open the messages are at the bottom of it, not over its heading.
payload.room = {radio = set}
set.messages = {{id = (os.time() + 5) * 1000, name = "Karel", text = "Jedu na Skalku"}}
tick(2)
local first = shown("Jedu na Skalku")
assert(first and not first.root.dead and first.root.at.Y == 0 and not first.WrapTextAt)
spot = {anchor = {X = 0.5, Y = 0.5}, alignment = {X = 0.5, Y = 1}, position = {X = -165, Y = 400}}
tick(2)
local second = shown("Jedu na Skalku")
assert(first.root.dead and second ~= first and second.root.at == spot.position and second.WrapTextAt == 900)
tick(5)
assert(shown("Jedu na Skalku") == second and not second.root.dead, "made only once")
spot = nil
tick(2)
assert(second.root.dead and shown("Jedu na Skalku").root.at.Y == 0, "and back when the map is closed")
io.write("BisGhost radio harness passed\n")
