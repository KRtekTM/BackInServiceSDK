-- Messages on the light panel of the covered fountain. A little bell from the stall next
-- to it is handed in for one message of at most 13 characters, so that it stands still in
-- the middle of the panel, and for how the egg shines (brno_note_window.lua, brno_egg.lua).
-- The SDK passes it on, see brno_note.py: the last message holds for the whole room. Without other players it holds only here. Until somebody writes, the panel shows
-- its own words, one after another.
local motion = require("ghost_motion")
local ue = require("ghost_unreal")
local lang = require("ghost_lang")
local widget = require("ghost_widget")
local mushroom = require("ghost_mushroom")
local can = require("ghost_can")
local recording = require("ghost_recording")
local egg = require("brno_egg")
local window = require("brno_note_window")
local note = {}

note.MAX_LETTERS = 13
-- What the city itself has on its panel; it stays in Czech like the signs around.
note.own = {"Tož vitaj!", "Nejsu orloj", "Metro nemáme", "Dej si gampl", "Šalina nejede", "Běž na trajf"}
note.OWN_S = 8                                  -- how long each of them stands there
note.light = {day = 1.6, night = 4.5}           -- how much the panel shines
-- Places on the square in cm from its middle, as everything in the files of the square.
local STALL = {point = {x = 1990, y = -299, z = 67}, near = 210}
local EGG = {point = {x = 1620, y = -1260, z = 100}, near = 780}
local WATER = {x = 990, y = -1000, near = 200}  -- the drinking fountain has its own key E there
-- The panel is bent around the egg: two of them, half a turn from each other.
local PANEL = {z = 41.23, low = 190, high = 232, radius = 204.7, wide = 250, parts = 20, at = {-118, 62}}
local MATERIAL = "/Engine/EngineMaterials/Widget3DPassThrough_Opaque.Widget3DPassThrough_Opaque"
-- Pictures of the letters: 25 lamps high, the whole panel, every lamp has 6 pixels.
local LETTERS = " !\"#$%&'()*+,-./0123456789:;<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[\\]^_`abcdefghijklmnopqrstuvwxyz{|}~ÁČĎÉĚÍŇÓŘŠŤÚŮÝŽáčďéěíňóřšťúůýžÄÖÜäöüßĽĹŔľĺŕÔô€°§–„“…"
local WIDTHS = {6,6,8,12,12,19,14,5,7,7,8,12,6,7,6,6,12,12,12,12,12,12,12,12,12,12,6,6,12,12,12,12,22,14,14,15,15,14,13,17,15,6,11,14,12,18,15,17,14,17,15,14,13,15,14,20,14,14,13,6,6,6,10,13,7,12,12,11,12,12,6,12,12,5,5,11,5,18,12,12,12,12,7,11,6,12,11,15,11,11,11,7,6,7,12,14,15,15,14,14,6,15,17,15,14,13,15,15,14,13,12,11,14,12,12,6,12,12,8,11,9,12,12,11,11,14,17,15,12,12,12,13,12,12,15,7,6,7,17,12,12,9,12,12,7,7,21}
local PICTURE, COLUMNS, LAMP, CELL_W, CELL_H, ATLAS_W, ATLAS_H = "varle.png", 16, 6, 22, 25, 2112, 1500
-- The panel in lamps. All messages are equally high; one of many wide letters (13 times W)
-- gets narrower letters, so it always fits between the edges.
local LAMPS, ROWS, EDGE = 150, 25, 3
local STEP_MS, SEEN_CM, RETRY_MS, AGAIN_MS, OFF_MS = 50, 4500, 3000, 5000, 500
local TELL_MS, OWN_MS = 20000, 5000             -- how long a message is told to the SDK, and shown before the room has it
local TAKE, TAKEN, GIVE = "brno.note.take", "brno.note.taken", "brno.note.give"
local NEEDED, FORBIDDEN = "brno.note.needed", "brno.note.forbidden"

local WHITE = {R = 1, G = 1, B = 1, A = 1}      -- the colour comes from the material
local GLYPHS = {}
do
    local index = 0
    for letter in LETTERS:gmatch(utf8.charpattern) do
        index = index + 1
        GLYPHS[letter] = {x = (index - 1) % COLUMNS * CELL_W * LAMP, y = (index - 1) // COLUMNS * CELL_H * LAMP, wide = WIDTHS[index]}
    end
end

local bell, hint, own, last_id, shown, screen, due, retry, bell_sound, mouth
local last, waited                      -- the last message from the SDK, and whether none has come since
local KEY = {}

local function clock() return os.clock() * 1000 end

function note.reset()
    window.close()
    widget.remove(hint)
    bell, hint, own, shown, screen, due, retry, bell_sound, mouth = false, nil, nil, nil, nil, 0, 0, nil, nil
    last, waited = nil, false
end

-- What the panel shows for a text: every letter with its place, and the length in lamps.
function note.layout(text)
    local list, x = {}, 0
    for letter in text:gmatch(utf8.charpattern) do
        local glyph = GLYPHS[letter] or GLYPHS["?"]
        list[#list + 1] = {glyph = glyph, x = x}
        x = x + glyph.wide
    end
    return list, x
end

-- How much narrower the letters are, and the lamp where the first one starts.
function note.fit(wide)
    local narrow = math.min(1, (LAMPS - 2 * EDGE) / math.max(1, wide))
    return narrow, (LAMPS - wide * narrow) / 2
end

-- The message for the whole room, or that of this player until the room has it: its text (without one
-- the panel goes on with its own words), the look of the egg and the colour of the words.
-- ``late`` while no message comes: what was written here since the last one then counts.
function note.current(room, multiplayer, now, late)
    if own and (not multiplayer or late or now - own.at < OWN_MS) and not (room and room.id >= own.id) then return own end
    if multiplayer and type(room) == "table" and type(room.text) == "string" then return room end
    return nil
end

function note.export()
    if not own or clock() - own.told > TELL_MS then return "" end
    local text = own.sent:gsub('[%c"\\]', function(char) return string.format("\\u%04x", char:byte()) end)
    return string.format(',"brno_note":{"id":%d,"text":"%s","look":"%s","ink":"%s"}', own.id, text, own.look, own.ink)
end

function note.writing() return window.is_open() end

local function pressed(context, name)
    KEY[name] = KEY[name] or {KeyName = FName(name)}
    return ue.result(context, "WasInputKeyJustPressed", KEY[name]) == true
end

local function ring()
    if bell_sound and bell_sound.wave and ue.valid(bell_sound.component) then
        ue.call(bell_sound.component, "SetVolumeMultiplier", 0.8)
        ue.call(bell_sound.component, "Play", 0)
    end
end

-- Without a text only the look changes and the words stay.
local function send(text, look, ink, before, now)
    -- Greater than any before, that of the room too, also after the mod was started again.
    last_id = math.max(last_id + 1, os.time() * 1000, before and before.id + 1 or 0)
    own = {id = last_id, sent = text, text = text ~= "" and text or before and before.text or "", look = look, ink = ink, at = now, told = clock()}
    bell = false
    ring()
end

local function offer(world, key)
    local text = key and lang.text(key)
    if hint and (not widget.valid(hint.label) or hint.text ~= text) then
        widget.remove(hint.label)
        hint = nil
    end
    if text and not hint then
        local label = widget.create(world, text, {size = 20, order = 80, centered = true, anchor = {X = 0.5, Y = 0.7}, alignment = {X = 0.5, Y = 0.5}})
        hint = label and {label = label, text = text}
    end
end

-- Both panels lie one centimetre in front of those that belong to the square. Only the
-- front is made: the material is black from behind and would cover the words.
function note.mesh()
    local vertices, triangles, normals, uvs = {}, {}, {}, {}
    for _, middle in ipairs(PANEL.at) do
        for part = 0, PANEL.parts do
            local angle = math.rad(middle) + (part / PANEL.parts - 0.5) * PANEL.wide / PANEL.radius
            local x, y = math.cos(angle), -math.sin(angle)
            for side = 0, 1 do
                vertices[#vertices + 1] = {X = x * PANEL.radius, Y = y * PANEL.radius, Z = side == 0 and PANEL.low or PANEL.high}
                normals[#normals + 1] = {X = x, Y = y, Z = 0}
                uvs[#uvs + 1] = {X = part / PANEL.parts, Y = 1 - side}
            end
            if part > 0 then
                local a = #vertices - 4
                for _, index in ipairs({a, a + 2, a + 3, a, a + 3, a + 1}) do triangles[#triangles + 1] = index end
            end
        end
    end
    return vertices, triangles, normals, uvs
end

local function make(world, base, folder)
    local library, parent = ue.object("/Script/Engine.Default__KismetRenderingLibrary"), ue.object(MATERIAL)
    local atlas = can.picture(world, folder .. PICTURE)
    if not library or not parent or not atlas then return end
    local target = ue.result(library, "CreateRenderTarget2D", world, LAMPS * LAMP, ROWS * LAMP, 3, {R = 0, G = 0, B = 0, A = 1}, false, false)
    if not ue.valid(target) then return end
    local actor, component = mushroom.empty(world, {point = {x = base.x + EGG.point.x, y = base.y + EGG.point.y, z = base.z + PANEL.z}, rotation = {pitch = 0, yaw = 0, roll = 0}})
    if not actor then return end
    local vertices, triangles, normals, uvs = note.mesh()
    ue.call(component, "CreateMeshSection_LinearColor", 0, vertices, triangles, normals, uvs, {}, {}, {}, {}, {}, false, false)
    ue.call(component, "SetCastShadow", false)
    local look = ue.result(component, "CreateDynamicMaterialInstance", 0, parent, FName("None"))
    if not ue.valid(look) then ue.destroy(actor) return end
    ue.call(look, "SetTextureParameterValue", FName("SlateUI"), target)
    -- Held by something, or the engine throws it away.
    ue.call(look, "SetTextureParameterValue", FName("BisAtlas"), atlas)
    screen = {actor = actor, library = library, target = target, atlas = atlas, look = look}
end

-- It stands still, so it is drawn only when it changes, and now and then again in case
-- the graphics card has lost the picture. Between two texts the panel is off for a while.
local function draw(world, now)
    local off = now < shown.from
    local text = off and "" or shown.text
    if screen.text == text and now - screen.at < AGAIN_MS then return end
    ue.call(screen.library, "ClearRenderTarget2D", world, screen.target, {R = 0, G = 0, B = 0, A = 1})
    local canvas, size, back = {}, {}, {}
    if not ue.call(screen.library, "BeginDrawCanvasToRenderTarget", world, screen.target, canvas, size, back) then return end
    screen.text, screen.at = text, now
    local surface = canvas.Canvas or canvas
    local narrow, start = note.fit(shown.wide)
    for _, item in ipairs(off and {} or shown.letters) do
        local glyph = item.glyph
        ue.call(surface, "K2_DrawTexture", screen.atlas, {X = (start + item.x * narrow) * LAMP, Y = (ROWS - CELL_H) / 2 * LAMP},
            {X = glyph.wide * narrow * LAMP, Y = CELL_H * LAMP}, {X = glyph.x / ATLAS_W, Y = glyph.y / ATLAS_H},
            {X = glyph.wide * LAMP / ATLAS_W, Y = CELL_H * LAMP / ATLAS_H}, WHITE, 0, 0, {X = 0, Y = 0})
    end
    ue.call(screen.library, "EndDrawCanvasToRenderTarget", world, back.Context or back)
end

-- By the time of the computer, so everybody sees about the same.
function note.words(seconds) return note.own[seconds // note.OWN_S % #note.own + 1] end

local function show(world, base, folder, eye, text, dark, now)
    -- Drawing with a picture that the engine has thrown away would end the game.
    if screen and not (ue.valid(screen.actor) and ue.valid(screen.target) and ue.valid(screen.atlas) and ue.valid(screen.look)) then
        if ue.valid(screen.actor) then ue.destroy(screen.actor) end
        screen = nil
    end
    if not shown or shown.text ~= text then
        local letters, wide = note.layout(text)
        shown = {text = text, letters = letters, wide = wide, from = now + OFF_MS}
    end
    if not screen then
        if now < retry then return end
        retry = now + RETRY_MS
        make(world, base, folder)
        if not screen then return end
    end
    local light, c = dark and note.light.night or note.light.day, egg.ink()
    if light ~= screen.light or math.abs(c[1] - screen.c[1]) + math.abs(c[2] - screen.c[2]) + math.abs(c[3] - screen.c[3]) > 0.002 then
        screen.light, screen.c = light, c
        ue.call(screen.look, "SetVectorParameterValue", FName("TintColorAndOpacity"), {R = light * c[1], G = light * c[2], B = light * c[3], A = 1})
    end
    local dx, dy = eye.x - base.x - EGG.point.x, eye.y - base.y - EGG.point.y
    if dx * dx + dy * dy < SEEN_CM * SEEN_CM then draw(world, now) end
end

local function load(world, base, spec, now)
    if not recording.usable(spec) then return end
    if not mouth or not ue.valid(mouth) then
        mouth = mushroom.empty(world, {point = {x = base.x + EGG.point.x, y = base.y + EGG.point.y, z = base.z + EGG.point.z}, rotation = {pitch = 0, yaw = 0, roll = 0}})
        bell_sound = mouth and recording.load(mouth, spec, now)
    elseif bell_sound and not recording.waiting(bell_sound, spec, now) then
        recording.again(bell_sound, spec, now)
    end
end

-- ``payload`` is what the SDK sends; ``quiet`` is true while somebody talks or writes elsewhere.
function note.tick(world, context, base, folder, eye, player, spec, payload, dark, quiet, now)
    load(world, base, spec, now)
    local late = next(payload) == nil and last ~= nil
    if late then payload = last else
        if own and waited then own.at, own.told = now, clock() end      -- nobody has heard it yet
        last = next(payload) ~= nil and payload or nil
    end
    waited = late
    local multiplayer = type(payload.modes) == "table" and payload.modes.multiplayer == true
    local radio = type(payload.room) == "table" and payload.room.radio
    local allowed = not multiplayer or type(radio) == "table" and radio.chat == true
    local files = type(payload.forager) == "table" and payload.forager.brno
    local room = type(files) == "table" and type(files.note) == "table" and type(files.note.id) == "number" and files.note or nil
    local function away(place) return math.sqrt((player.x - base.x - place.x) ^ 2 + (player.y - base.y - place.y) ^ 2) end
    local at_egg = away(EGG.point) < EGG.near and away(WATER) > WATER.near
    local at_stall = away(STALL.point) < STALL.near
    local current = note.current(room, multiplayer, now, late)
    if window.is_open() then
        offer(world, nil)
        if at_egg and allowed then
            local text, look, ink = window.use(now)
            if text then
                send(text, look, ink, current, now)
                current = own
            end
        else window.close() end
    elseif quiet then
        offer(world, nil)
    else
        offer(world, at_stall and (not allowed and FORBIDDEN or bell and TAKEN or TAKE) or at_egg and (not allowed and FORBIDDEN or bell and GIVE or NEEDED) or nil)
        if allowed and (at_stall and not bell or at_egg and not at_stall and bell) and pressed(context, "E") then
            offer(world, nil)
            if at_stall then
                bell = true
                ring()
            else window.open(world, context, folder, current or {}, note.MAX_LETTERS, now) end
        end
    end
    if now >= due then
        due = now + STEP_MS
        -- Who is picking a look sees it on the egg at once, the others when it is sent.
        local shape = window.picked() or current or {}
        egg.set(shape.look, shape.ink)
        show(world, base, folder, eye, current and current.text ~= "" and current.text or note.words(os.time()), dark, now)
    end
end

function note.state() return string.format("note %s bell %s %s", shown and shown.text or "-", tostring(bell), egg.state()) end

function note.release()
    if screen then ue.destroy(screen.actor) end
    if mouth then ue.destroy(mouth) end
    note.reset()
end

last_id = 0
note.reset()
return note
