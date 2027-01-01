local motion = require("ghost_motion")
local ue = require("ghost_unreal")
local widget = require("ghost_widget")
local lang = require("ghost_lang")
local handset = require("ghost_handset")
local dispatcher = require("ghost_dispatcher")
local fireworks = require("ghost_fireworks")
local voice = require("ghost_radio_voice")
local ask = require("ghost_radio_ask")
local recording = require("ghost_recording")
local radio = {}

-- The chat over the radio. Who sits in the cab, looks at the radio and is not
-- wanted by the dispatcher, or has the hand-held radio in hand on foot, picks a
-- prepared message by its number or writes an own one. Everybody in the room sees it, on foot too. The SDK words the prepared
-- messages and passes everything on, see radio.py. Where the room allows it, the
-- dispatcher does what the first of them ask for and the hand-held radio fires the
-- fireworks from a distance.
local SHOW_MS, SOUND_MS, SOUND_FADE_S = 10000, 600, 0.25
local LOOK_MS, FOCUS_MS, GIVE_UP_MS = 100, 300, 2000
local GAP_MS = 3000                  -- between two messages of this player
local LATE_MS = 45000                -- older ones were said before this game was here
local VOICE_LATE_MS = 5000           -- and these while it was loading: read, but not heard any more
local MAX_TEXT, MAX_SAID = 120, 5
local KEEP_MS = 900000               -- then a message is gone, also from the panel
local MOVING_CM_S = 30
local FIRE_HINT_MS = 8000
local NOISE = "/Game/Monosynth/source/phone/S_radio_noise.S_radio_noise"
-- The upper row of a Czech keyboard writes these instead of digits.
local DIGITS = {["+"] = 1, ["ě"] = 2, ["š"] = 3, ["č"] = 4, ["ř"] = 5, ["ž"] = 6, ["ý"] = 7, ["á"] = 8, ["í"] = 9, ["é"] = 0}
local HIT_TEST_VISIBLE, NO_CURSOR, DO_NOT_LOCK = 0, 0, 0

local enter
local hint, log, log_spot, panel, next_look, offered, sound, reached_at, pressed
local lines, last_id, channel, place = {}, 0, nil, nil
local said, counter, next_send = {}, os.time() * 1000, 0
local called                         -- the phone the driver has asked for a route with, until he leaves that place

-- The clock of the world starts again with every map.
local function clock() return os.clock() * 1000 end
local function library() return ue.object("/Script/UMG.Default__WidgetBlueprintLibrary") end

local function close()
    if not panel then return end
    if ue.valid(panel.root) then ue.call(panel.root, "RemoveFromParent") end
    widget.remove(panel.text)
    -- Without this the keys would never drive the train again.
    if ue.valid(panel.controller) then ue.call(library(), "SetInputMode_GameOnly", panel.controller, true) end
    panel = nil
end

function radio.reset()
    close()
    widget.remove(hint)
    widget.remove(log)
    hint, log, next_look, offered, sound, reached_at = nil, nil, 0, false, nil, nil
    called = nil
    ask.reset()
    voice.reset()
end

function radio.release()
    voice.release()
    radio.reset()
end

-- The game remembers what was looked at last, even after the driver turned away.
-- The part is a ball around the radio.
local function in_view(context, ball)
    local camera = ue.get(context, "PlayerCameraManager")
    local eye, turn = motion.point(ue.result(camera, "GetCameraLocation")), ue.result(camera, "GetCameraRotation")
    local center, radius = motion.point(ue.result(ball, "K2_GetComponentLocation")), ue.result(ball, "GetScaledSphereRadius")
    local pitch, yaw = tonumber(ue.get(turn, "Pitch")), tonumber(ue.get(turn, "Yaw"))
    if not eye or not center or type(radius) ~= "number" or not pitch or not yaw then return false end
    pitch, yaw = math.rad(pitch), math.rad(yaw)
    local x, y, z = center.x - eye.x, center.y - eye.y, center.z - eye.z
    local ahead = x * math.cos(pitch) * math.cos(yaw) + y * math.cos(pitch) * math.sin(yaw) + z * math.sin(pitch)
    return ahead > 0 and x * x + y * y + z * z - ahead * ahead <= radius * radius
end

-- The radio the driver looks at, as the game itself finds it for its own key.
local function looked_at(context, pawn)
    local part = ue.get(ue.get(pawn, "AC_Interact_Basic_CAB"), "comp_able")
    if not ue.valid(part) or not in_view(context, part) then return nil end
    local phone = ue.result(part, "GetOwner")
    local name = phone and ue.class_name(phone)
    return name and name:find("[Pp]hone") and phone or nil
end

local function code(phone)
    local value = ue.get(phone, "Code")
    return type(value) == "string" and value or ue.result(value, "ToString")
end

local function remember_call()
    local phone = dispatcher.calling()
    if phone then called = {phone = phone, code = code(phone)}
    elseif called and (not ue.valid(called.phone) or code(called.phone) ~= called.code) then called = nil end
end

-- He has set the route the driver has called about at this place. While the driver waits
-- for it, the one who sets the routes there keeps one of the two flags.
local function answered(phone)
    if not called or ue.key(called.phone) ~= ue.key(phone) then return false end
    local manager = ue.get(phone, "Obrat Mng")
    return ue.valid(manager) and ue.get(manager, "player_waiting") == false and ue.get(manager, "Automatic?") == false
end

-- The dispatcher goes first: the handset is up, he is setting a route, or the
-- train stands where he can be asked for one and has not got it yet.
local function busy(pawn, phone)
    if ue.get(phone, "Phone Up?") == true or ue.get(phone, "waiting_for_ok") == true then return true end
    if answered(phone) then return false end
    local speed = ue.get(pawn, "Speed")
    return code(phone) ~= "0" and not (type(speed) == "number" and math.abs(speed) > MOVING_CM_S)
end

-- How long until this radio can fire the fireworks, 0 is now. Nil: not from here.
local function fire_of(set) return set.actions == true and handset.ready() and fireworks.reached() or nil end

local function free(context, set)
    if #set.presets == 0 then return false end
    if handset.ready() then return true end
    local pawn = ue.get(context, "Pawn")
    if not ue.valid(pawn) or ue.get(pawn, "isPossess?") ~= true then return false end
    local phone = looked_at(context, pawn)
    return phone ~= nil and not busy(pawn, phone)
end

local function length(text) return utf8.len(text) or #text end

local function put(item)
    counter = counter + 1
    item.id = counter
    said[#said + 1] = item
    if #said > MAX_SAID then table.remove(said, 1) end
end

-- ``mark`` names a prepared message, so that everybody reads it in their own language.
local function say(text, preset, mark, desk)
    desk = desk and (type(desk) == "table" and desk or {}) or nil
    put({text = text, preset = preset, mark = mark, desk = desk and true, hall = desk and desk.hall, who = desk and desk.who, train = desk and desk.train})
    next_send = clock() + GAP_MS
end

-- What the dispatcher says from his desk, see ghost_dispatch.lua; the room reads it as from the
-- control centre while he sits there. ``prepared`` has its mark ``hall`` and to whom it goes: ``who`` or
-- the number of the ``train``. False when it is too early for another one.
function radio.send(text, prepared)
    if next_send > clock() then return false end
    say(text, nil, nil, prepared or true)
    return true
end

function radio.export()
    local parts = {}
    for index, item in ipairs(said) do
        local function plain(text) return (text:gsub('[%c"\\]', function(char) return string.format("\\u%04x", char:byte()) end)) end
        local text = plain(item.text or "")
        parts[index] = item.ask and string.format('{"id":%d,"ask":%d,"yes":%s}', item.id, item.ask, tostring(item.yes)) or string.format('{"id":%d,"text":"%s"%s%s%s}', item.id, text, item.preset and ',"preset":' .. item.preset or "",
            item.mark and ',"mark":"' .. item.mark .. '"' or "", (item.hall and ',"hall":"' .. item.hall .. '"' or "") .. (item.who and ',"who":"' .. plain(item.who) .. '"' or "")
                .. (item.train and ',"train":' .. math.floor(item.train) or "") .. (item.desk and ',"desk":true' or ""))
    end
    return #parts > 0 and ',"radio":[' .. table.concat(parts, ",") .. "]" or ""
end

-- An unseen text box over the whole screen takes the keyboard, and with it every
-- click: the game gets neither. What it holds is drawn by an ordinary text.
local function open(world, context, now)
    local text = widget.create(world, " ", {size = 18, order = 101, front = true, anchor = {X = 0.5, Y = 0.38}, alignment = {X = 0.5, Y = 0.5}})
    if not text then return end
    panel = {text = text, controller = context, opened = now, focused = false, note = nil}
    local ok = pcall(function()
        local game = ue.result(ue.object("/Script/Engine.Default__GameplayStatics"), "GetGameInstance", world)
        local function make(class, outer) return StaticConstructObject(ue.object("/Script/UMG." .. class), outer) end
        panel.root = make("UserWidget", game)
        local tree = make("WidgetTree", panel.root)
        panel.box = make("EditableTextBox", tree)
        panel.root.WidgetTree = tree
        tree.RootWidget = panel.box
        panel.box.bOverride_Cursor = true
        panel.box.Cursor = NO_CURSOR
        panel.root:AddToViewport(102)
        panel.root:SetRenderOpacity(0)
        panel.root:SetVisibility(HIT_TEST_VISIBLE)
        library():SetInputMode_UIOnlyEx(context, panel.box, DO_NOT_LOCK, true)
    end)
    if not ok or not ue.valid(panel.box) then close() end
end

local function written()
    local text = ue.result(ue.result(panel.box, "GetText"), "ToString")
    return type(text) == "string" and text or ""
end

local function trimmed(text) return (text:gsub("^%s+", ""):gsub("%s+$", "")) end

local function empty_box() ue.call(panel.box, "SetText", FText("")) end

local function waits()
    return next_send > clock() and lang.text("game.radio.wait", {seconds = math.ceil((next_send - clock()) / 1000)}) or nil
end

-- One prepared message by the last character typed.
local function choose(set, typed)
    local presets, wait = set.presets, fire_of(set)
    local char = typed:match(utf8.charpattern .. "$")
    local number = char and (tonumber(char) or DIGITS[char])
    empty_box()
    if number == 0 and wait then
        if wait > 0 then
            panel.note = lang.text("game.radio.still_burning", {seconds = wait})
        elseif fireworks.fire() then
            pressed = true
            close()
        end
    elseif number == #presets + 1 and set.chat ~= false then
        panel.writing, panel.note = true, nil
    elseif number and presets[number] then
        if presets[number] == "" then
            panel.note = lang.text("game.radio.no_station")
        elseif waits() then
            panel.note = waits()
        else
            if panel.desk then say(presets[number], nil, nil, {hall = panel.desk.marks and panel.desk.marks[number]}) else say(presets[number], number, type(set.marks) == "table" and set.marks[number] or nil) end
            close()
        end
    end
end

local function finish()
    local text = trimmed(written())
    if panel.writing and text == "" then
        close()
    elseif panel.writing and length(text) <= MAX_TEXT and not waits() then
        say(text, nil, nil, panel.desk ~= nil or nil)
        close()
    else
        panel.note = panel.writing and (waits() or lang.text("game.radio.too_long")) or nil
        panel.focused = false
        ue.call(panel.box, "SetKeyboardFocus")
    end
end

local function describe(set)
    local rows, presets, wait = {}, set.presets, fire_of(set)
    if panel.writing then
        local text = written()
        rows = {lang.text("game.radio.writing", {length = length(text), limit = MAX_TEXT}), "", text .. "|", "", lang.text("game.radio.send_keys")}
    else
        rows[1], rows[2] = panel.desk and panel.desk.title or lang.text(set.actions == true and "game.radio.what_to_say" or "game.radio.what_to_send"), ""
        if wait then
            rows[#rows + 1] = "0   " .. lang.text(wait > 0 and "game.radio.fire_later" or "game.radio.fire", {seconds = wait})
            rows[#rows + 1] = ""
        end
        for index, text in ipairs(presets) do
            rows[#rows + 1] = index .. "   " .. (text ~= "" and text or lang.text("game.radio.waiting_nowhere"))
        end
        if set.chat ~= false then rows[#rows + 1] = #presets + 1 .. "   " .. lang.text("game.radio.own_message") end
        rows[#rows + 1] = ""
        rows[#rows + 1] = lang.text("game.radio.choose_keys")
    end
    if panel.note then rows[#rows + 1] = panel.note end
    return table.concat(rows, "\n")
end

-- The latest messages above the panel, and a line between them.
local function recent()
    local rows = {}
    for index, line in ipairs(lines) do rows[index] = line.text .. "\n" end
    return #rows > 0 and table.concat(rows) .. "\n" or ""
end

local function use(context, set, now)
    local usable = panel.desk == nil and free(context, set)
    if panel.desk then usable, set = panel.desk.alive(), {presets = panel.desk.presets, chat = set.chat} end
    if not ue.valid(panel.root) or not ue.valid(panel.box) or not widget.valid(panel.text) or not usable
        or (panel.writing or panel.desk) and set.chat == false then
        close()
        return
    end
    -- Enter takes the focus from the box, Esc only from the line inside it.
    local inside = ue.result(panel.box, "HasFocusedDescendants") == true
    local around = ue.result(panel.box, "HasKeyboardFocus") == true
    if inside then
        panel.focused = true
        local text = written()
        if not panel.writing and text ~= "" then choose(set, text) end
    elseif panel.focused then
        if around then close() else finish() end
    elseif now - panel.opened > GIVE_UP_MS then
        close()
    elseif now - (panel.asked or panel.opened) > FOCUS_MS then
        panel.asked = now
        ue.call(panel.box, "SetKeyboardFocus")
    end
    if panel then widget.set_text(panel.text, recent() .. describe(set)) end
end

-- True when the radio should crackle: a message of somebody else that is not spoken.
local function hear(messages, context, ghosts, point, now, tones)
    local news = false
    for _, message in ipairs(type(messages) == "table" and messages or {}) do
        if type(message.id) == "number" and message.id > last_id and type(message.text) == "string" and type(message.name) == "string" then
            last_id = message.id
            local age = os.time() * 1000 - message.id
            if age < LATE_MS then
                local said_at = type(message.time) == "string" and message.time .. " " or ""
                lines[#lines + 1] = {text = said_at .. message.name .. ": " .. message.text, gone = clock() + KEEP_MS - math.max(0, age)}
                if #lines > MAX_SAID then table.remove(lines, 1) end
                if age < VOICE_LATE_MS then
                    local spoken = voice.say(message.voice, context, ghosts, point, now, tones) and recording.usable(message.voice)
                    news = news or message.own ~= true and not spoken
                end
            end
        end
    end
    return news
end

local function crackle(world, now)
    local wave = ue.object(NOISE)
    if not wave then
        -- Without a train of this kind nearby the game has not loaded it yet.
        if LoadAsset then pcall(LoadAsset, (NOISE:match("^[^.]+"))) end
        wave = ue.object(NOISE)
    end
    if not wave then return end
    local component = ue.result(ue.object("/Script/Engine.Default__GameplayStatics"), "SpawnSound2D", world, wave, 0.5, 1, 0, nil, false, true)
    if ue.valid(component) then sound = {component = component, ends = now + SOUND_MS} end
end

-- ``spot``: a place inside the open map, otherwise they are at the top of the screen.
local function show(world, now, spot)
    local texts, time = {}, clock()
    while lines[1] and time >= lines[1].gone do table.remove(lines, 1) end
    for _, line in ipairs(lines) do
        -- While writing, the last messages are at hand in the panel.
        if not panel and (not line.ends or time < line.ends) then texts[#texts + 1] = line.text end
    end
    if log and log_spot ~= spot then
        widget.remove(log)
        log = nil
    end
    log_spot = spot
    if log and not widget.valid(log) then log = nil end
    if #texts == 0 then
        if log then widget.show(log, false) end
        return
    end
    local text = table.concat(texts, "\n")
    if log then
        widget.set_text(log, text)
        widget.show(log, true)
    else
        local at = spot or {anchor = {X = 0.5, Y = 0.05}, alignment = {X = 0.5, Y = 0}}
        log = widget.create(world, text, {size = 18, order = 100, front = true, wrap = spot ~= nil, anchor = at.anchor, alignment = at.alignment, position = at.position})
    end
    if log then for _, line in ipairs(lines) do line.ends = line.ends or time + SHOW_MS end end
end

local function offer(world, visible, text)
    if hint and not widget.valid(hint) then hint = nil end
    if hint then
        if visible then widget.set_text(hint, text) end
        widget.show(hint, visible)
    elseif visible then
        hint = widget.create(world, text, {size = 16, order = 100, front = true, centered = true, anchor = {X = 0.5, Y = 0.75}, alignment = {X = 0.5, Y = 0.5}})
    end
end

-- The radio on the desk of the dispatcher's hall: the same panel with his own sentences in ``desk``
-- ("title", "presets"), open as long as ``desk.alive()``. False when it cannot be opened now.
function radio.desk(world, context, now, desk)
    if panel then return false end
    open(world, context, now)
    if panel then panel.desk = desk end
    return panel ~= nil
end

function radio.writing() return panel ~= nil end

function radio.tick(world, context, payload, now, ghosts, point, held, spot)
    ghosts = ghosts or {}
    voice.tick(world, context, ghosts, point, now)
    remember_call()
    if sound and now >= sound.ends then
        if ue.valid(sound.component) then ue.call(sound.component, "FadeOut", SOUND_FADE_S, 0, 0) end
        sound = nil
    end
    local set = type(payload.room) == "table" and payload.room.radio
    if type(set) ~= "table" or type(set.presets) ~= "table" then
        close()
        ask.reset()
        offered = false
        offer(world, false)
        show(world, now, spot)
        return
    end
    local yes = ask.tick(world, context, set.ask, held or panel ~= nil)
    if yes ~= nil then put({ask = set.ask.id, yes = yes}) end
    if pressed then
        pressed = false
        voice.say(set.beep, context, ghosts, point, now)
    end
    -- What was said on the other channel stays there.
    if set.channel ~= channel then channel, lines = set.channel, {} end
    -- And in another room; after a dropout it is the same one.
    if set.room and set.room ~= place then
        if place then lines = {} end
        place = set.room
    end
    if hear(set.messages, context, ghosts, point, now, set.tones) and voice.listening(context) then crackle(world, now) end
    if panel then
        use(context, set, now)
        next_look = now + FOCUS_MS -- the Enter that has just sent a message opens nothing
        offered = false
    elseif now >= next_look then
        next_look = now + LOOK_MS
        offered = free(context, set) and ue.get(context, "bShowMouseCursor") ~= true
    end
    -- Who comes near the fireworks with the radio is told once more.
    if fire_of(set) ~= 0 then reached_at = nil else reached_at = reached_at or now end
    local fire = reached_at and now - reached_at < FIRE_HINT_MS
    offer(world, offered and (not handset.ready() or handset.fresh(now) or fire == true),
        lang.text(fire and "game.radio.hint_fire" or set.actions == true and "game.radio.hint_actions" or "game.radio.hint"))
    enter = enter or {KeyName = FName("Enter")}
    if offered and ue.result(context, "WasInputKeyJustPressed", enter) == true then
        offered = false
        offer(world, false)
        open(world, context, now)
    end
    show(world, now, spot)
end

radio.reset()
return radio
