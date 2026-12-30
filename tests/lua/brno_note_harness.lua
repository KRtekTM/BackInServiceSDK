-- Messages on the panel of the fountain in Brno: the bell, the writing and what is drawn.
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
local time, mode, labels, box, focus, last_root = 1000, "game", {}, nil, nil, nil
local keys, buttons, held = {}, {}, nil
Key = {RETURN = "RETURN", ESCAPE = "ESCAPE"}
RegisterKeyBind = function(key, action) keys[key] = action end
os.clock = function() return time end
local drawn, tint, made, killed, picture = {}, nil, 0, 0, nil
local component = object({
    SetCollisionEnabled = function() end, SetReceivesDecals = function() end, SetCastShadow = function() end,
    CreateMeshSection_LinearColor = function(_, _, vertices, triangles) assert(#vertices == 84 and #triangles == 240) end,
    CreateDynamicMaterialInstance = function() return object({SetTextureParameterValue = function() end,
        SetVectorParameterValue = function(_, _, color) tint = color end}) end,
})
local canvas = object({K2_DrawTexture = function(_, _, at, size, uv, uv_size) drawn[#drawn + 1] = {at.X, size.X, uv.X, uv.Y, uv_size.X} end})
local library = object({
    SetInputMode_UIOnlyEx = function() mode = "ui" end, SetInputMode_GameOnly = function() mode = "game" end,
    GetGameInstance = function() return object() end, ImportFileAsTexture2D = function(_, _, path)
        local one = object()
        if path:find("varle.png", 1, true) then picture = one end
        return one
    end,
    CreateRenderTarget2D = function() return object() end, ClearRenderTarget2D = function() drawn = {} end,
    BeginDrawCanvasToRenderTarget = function(_, _, _, out) out.Canvas = canvas end, EndDrawCanvasToRenderTarget = function() end,
})
StaticFindObject = function(path) return setmetatable(object({class = path:match("%.([%w_]+)$")}), {__index = library}) end
StaticConstructObject = function(kind)
    local item = object({Font = {OutlineSettings = {}}, WidgetStyle = {NormalPadding = {}, PressedPadding = {}, TextStyle = {Font = {}}, ForegroundColor = {SpecifiedColor = {}}, FocusedForegroundColor = {SpecifiedColor = {}}}, class = kind.class, text = ""})
    for _, method in ipairs({"SetFont", "SetJustification", "SetAnchorsInViewport", "AddToViewport", "SetAlignmentInViewport", "SetPositionInViewport", "SetRenderOpacity", "SetPadding", "SetBrushColor", "SetWidthOverride", "SetHeightOverride",
        "SetColorAndOpacity", "SetAutoWrapText", "SetVerticalAlignment", "SetHorizontalAlignment", "SetBackgroundColor", "SetBrushFromTexture", "SetOpacity"}) do
        item[method] = function() end
    end
    function item:SetText(text) self.text = text end
    function item:AddChild(child) child.parent = self return self end
    function item:IsPressed() return held == self end
    function item:IsHovered() return held == self or self.over == true end
    function item:GetText() return name(self.text) end
    function item:SetVisibility(value) self.visibility = value end
    function item:RemoveFromParent() self.dead = true end
    function item:SetKeyboardFocus() focus = "inside" end
    function item:HasFocusedDescendants() return focus == "inside" end
    function item:HasKeyboardFocus() return focus ~= nil end
    if kind.class == "UserWidget" then item.root, last_root = true, item end
    if kind.class == "TextBlock" then labels[#labels + 1], item.root = item, last_root end
    if kind.class == "EditableTextBox" then box, focus = item, nil end
    if kind.class == "Button" then buttons[#buttons + 1] = item end
    return item
end
local ue = require("ghost_unreal")
require("ghost_mushroom").empty = function() made = made + 1 return object(), component end
ue.destroy = function(actor) if actor and not actor.dead then actor.dead, killed = true, killed + 1 end end

local note = require("brno_note")
local pressed
local controller = object({bShowMouseCursor = false, WasInputKeyJustPressed = function(_, key) return key.KeyName == pressed end})
local base, player, payload, now, dark, quiet = {x = 0, y = 0, z = 0}, {x = 0, y = 0, z = 100}, {modes = {multiplayer = false}}, 1000, false, false
local function tick(count, key)
    pressed = key
    for _ = 1, count or 1 do
        now, time = now + 50, time + 0.05
        note.tick(object(), controller, base, "brno/", player, player, nil, payload, dark, quiet, now)
        pressed = nil
    end
end
local function shown(part)
    for index = #labels, 1, -1 do
        local label = labels[index]
        if label.text:find(part, 1, true) and not label.dead and not (label.root and label.root.dead) then return label end
    end
end
local function go(x, y) player.x, player.y = x, y end
local function stall() go(1990, -300) end
local function egg() go(1330, -710) end
local shape = require("brno_egg")
-- The buttons of the open window: four looks, two colours, send and close.
local function click(number)
    local one = buttons[#buttons - 8 + number]
    held = one tick()
    held, one.over = nil, true tick()
    one.over = false
end
local function enter() keys.RETURN() tick() end
local function write(text) box.text = text focus = "inside" tick() end

-- Every face is made once and looks away from the egg; the back of the material is black.
do
    local v, t, n = note.mesh()
    for i = 1, #t, 3 do
        local a, b, c, out = v[t[i] + 1], v[t[i + 1] + 1], v[t[i + 2] + 1], n[t[i] + 1]
        local ux, uy, wx, wy, uz, wz = b.X - a.X, b.Y - a.Y, c.X - a.X, c.Y - a.Y, b.Z - a.Z, c.Z - a.Z
        assert(out.X * (uy * wz - uz * wy) + out.Y * (uz * wx - ux * wz) < -1, "the panel is inside out")
    end
end

-- Every letter has its picture inside the file.
local letters, wide = note.layout("Čau, šalino!")
assert(#letters == 12 and wide > 60)
for _, item in ipairs(letters) do assert(item.glyph.x + item.glyph.wide * 6 <= 2112 and item.glyph.y + 150 <= 1500) end
assert(note.layout("Ж")[1].glyph == note.layout("?")[1].glyph and #note.layout("") == 0)

-- Whatever is written stands in the middle, between the edges and equally high.
for _, text in ipairs({string.rep("W", 13), "ŽLUŤOUČKÝ KŮŇ", "Ahoj", "i"}) do
    local _, long = note.layout(text)
    local narrow, start = note.fit(long)
    assert(start >= 3 and math.abs(start * 2 + long * narrow - 150) < 0.001 and narrow <= 1 and narrow > 0.5, text)
end
for index, text in ipairs(note.own) do
    assert(utf8.len(text) <= note.MAX_LETTERS and note.words((index - 1) * note.OWN_S) == text and note.words(index * note.OWN_S - 1) == text)
end
assert(note.words(#note.own * note.OWN_S) == note.own[1])
assert(select(1, note.fit(select(2, note.layout("Tož vitaj!")))) == 1)

tick()
assert(not shown("rolničk") and made == 1, "far away nothing is offered and the panel has its own words")
egg() tick()
assert(shown("od Cinkala"))
tick(1, "E")
assert(not note.writing(), "without the bell nobody writes")
stall() tick()
assert(shown("vzít rolničku"))
tick(1, "E") tick()
assert(shown("Rolničku máš"))
egg() tick()
assert(shown("dát rolničku"))
quiet = true tick(1, "E")
assert(not note.writing() and not shown("dát rolničku"), "somebody else has the word")
quiet = false tick(1, "E")
assert(note.writing() and mode == "ui" and not shown("dát rolničku"))
assert(controller.bShowMouseCursor == true and #buttons == 8)
write("e")
assert(box.text == "", "the key that opened it is no message")
write("Příliš žluťoučký")
assert(shown("(16/13)") and shown("jen 13 znaků"))
enter()
assert(note.writing() and note.export() == "", "too long to be sent")
write("  Ahoj  Brno!  ")
assert(shown("(10/13)") and not shown("jen 13"))
focus = nil tick()
assert(note.writing(), "a click beside the field sends nothing")
tick(10)
assert(focus == "inside", "and the keyboard goes back to it")
click(3) click(6)
assert(note.writing() and note.state():find("egg red white") and note.export() == "", "the egg shows at once what is picked")
enter()
assert(not note.writing() and mode == "game" and controller.bShowMouseCursor == false, "the keys belong to the player again")
assert(note.export():find('^,"brno_note":{"id":%d+,"text":"Ahoj Brno!","look":"red","ink":"white"}$'), note.export())
tick(2)
assert(#drawn == 0, "between two texts the panel is off")
tick(12)
assert(#drawn == 10, "and then the new one is lit")
assert(made == 1 and tint.R == note.light.day, "the colour goes on only with the egg")
local now_s = 0
local function follow(seconds) for _ = 1, seconds * 20 do now_s = now_s + 0.05 shape.follow(now_s) end tick(2) end
shape.follow(0) follow(1)
assert(math.abs(tint.R - note.light.day * shape.INK.white[1]) < 1e-6, "the first time it is there at once")
tick(100)
assert(#drawn == 10 and drawn[1][1] > 0, "all letters are there at once")
local first = drawn[1][1]
tick(200)
assert(#drawn == 10 and drawn[1][1] == first, "it does not move")
assert(note.state():find("Ahoj Brno!") and note.state():find("bell false"))
dark = true tick()
assert(math.abs(tint.B - note.light.night * shape.INK.white[3]) < 1e-6)
picture.dead = true tick()
assert(killed == 1 and made == 2 or made == 1, "nothing is drawn with a lost picture")
tick(100)
assert(made == 2 and killed == 1 and not picture.dead and #drawn > 0, "the panel is made again")
killed = 0
tick(500)
assert(note.export() == "", "it is told only for a while")
assert(note.state():find("Ahoj"), "without others it stays")
egg() tick(1, "E")
assert(not note.writing(), "one bell is for one message")

-- In a room the relay decides.
payload = {modes = {multiplayer = true}, room = {radio = {chat = true}}, forager = {brno = {}}}
tick(2)
assert(not note.state():find("Ahoj") and note.state():find("egg stripes red"), "the room has no message, so the panel has its own words")
payload.forager.brno.note = {id = 5, text = "Od Jitky"}
tick(2)
assert(note.state():find("Od Jitky"))
stall() tick(1, "E") egg() tick(1, "E")
write('Já "a" \\') enter() tick(2)
assert(note.state():find('Já "a"', 1, true), "his own one is seen at once")
local id, text = note.export():match('"id":(%d+),"text":"(.*)","look":"stripes","ink":"red"}$')
assert(text == "Já \\u0022a\\u0022 \\u005c", text)
payload.forager.brno.note = {id = tonumber(id) + 1, text = "Pozdější", look = "off", ink = "white"}
tick(2)
assert(note.state():find("Pozdější") and note.state():find("egg off white"), "the last one holds")

-- A message of the SDK is late: the panel and the egg stay, and what is written meanwhile holds until the room has it.
do
    local full = payload
    payload = {}
    tick(200)
    assert(note.state():find("Pozdější") and note.state():find("egg off white"), "nothing goes back to the words of the city")
    stall() tick(1, "E") egg() tick(1, "E")
    write("Mezitím") click(2) click(7) tick()
    tick(600)
    assert(note.state():find("Mezitím") and note.export() == "", "longer than it is told")
    payload = full
    tick(2)
    assert(note.state():find("Mezitím") and note.export():find("Mezit", 1, true), "so it is told again")
    payload.forager.brno.note = {id = 2^51 // 1 | 0, text = "Novější", look = "off", ink = "white"}
    tick(2)
    assert(note.state():find("Novější"), "a newer one of somebody else counts at once")
    payload = {generated_ms = 1, modes = {multiplayer = true}, forager = {brno = {}}, room = payload.room}
    tick(200)
    assert(not note.state():find("Novější"), "and a room without any has none")
    payload = full
    payload.forager.brno.note = {id = 2^51 // 1 | 0, text = "Pozdější", look = "off", ink = "white"}
    tick(2)
end

-- Without a text only the look changes.
stall() tick(1, "E") egg() tick(1, "E")
write("") click(2) click(7) tick()
assert(not note.writing() and note.export():find('"text":"","look":"white","ink":"white"}', 1, true), note.export())
assert(note.state():find("Pozdější") and note.state():find("egg white white"))
payload.forager.brno.note = {id = 2^52 // 1 | 0, text = "", look = "red", ink = "red"}
tick(2)
assert(note.state():find("egg red red") and not note.state():find("note  bell"), "an empty one leaves the words of the city")

-- Esc gives the bell back; without the chat nobody writes.
stall() tick(1, "E") egg() tick(1, "E")
click(4)
assert(note.state():find("egg off"))
keys.ESCAPE() tick()
assert(not note.writing() and note.state():find("bell true") and note.state():find("egg red red"), "and the egg goes back")
tick(1, "E") click(8) tick()
assert(not note.writing() and note.state():find("bell true"), "the button does the same")
tick(1, "E") go(0, 0) tick()
assert(not note.writing() and mode == "game", "nobody sets it from afar")
egg()
payload.room.radio.chat = false
tick()
assert(shown("vypnuté"))
tick(1, "E")
assert(not note.writing())
go(1000, -1010) tick()
assert(not shown("vypnuté"), "at the water the key E is for drinking")
note.release()
assert(note.state():find("bell false") and note.export() == "")
print("BisGhost Brno note harness passed")
