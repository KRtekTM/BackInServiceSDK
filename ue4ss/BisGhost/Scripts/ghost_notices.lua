local ue = require("ghost_unreal")
local widget = require("ghost_widget")
local notices = {}

-- Messages about the other players, under the status line, and the messages of
-- this game for the others. The relay decides what is passed on.
local SHOW_MS = 8000
local MAX_LINES = 6
local POLL_MS = 250
local MAX_SAID = 8
local MENU_LEVEL = "StartMenu"
local WELCOME = "Vítej v multiplayeru."
local NEEDS_CAB = "Ostatní hráči uvidí tvoji soupravu, až usedneš do její kabiny.\nAktivní soupravu poznáš na dashboardu."
local WELCOME_AFTER_MS = 3000 -- the game may seat the player right after loading
local WELCOME_SHOW_MS = 15000
local item, retry_at, next_poll, on_screen
local welcome_item, welcome_since, welcome_ends, needed_cab, told
local lines, last_id = {}, 0
local said, counter = {}, os.time() * 1000

-- The clock of the world starts again with every map.
local function clock() return os.clock() * 1000 end

function notices.reset()
    widget.remove(item)
    -- The lines stay: one that came during a loading screen is shown after it.
    item, retry_at, next_poll, on_screen = nil, 0, 0, nil
    widget.remove(welcome_item)
    welcome_item, welcome_since, welcome_ends, needed_cab, told = nil, nil, nil, nil, nil
end

local function settings(config)
    if type(config) ~= "table" then return "" end
    return "\n\nAI vlaky: " .. (config.disable_ai_trains and "vypnuté" or "jezdí")
        .. "\nKolize souprav: " .. (config.train_collisions and "zapnuté" or "vypnuté")
        .. "\nLimity ARS: " .. (config.ars_limits == false and "vypnuté" or "zapnuté")
        .. "\nSpoleční cestující: " .. (config.shared_passengers and "zapnutí" or "vypnutí")
        .. "\nPřímé interakce vysílačkou: " .. (config.radio_actions and "zapnuté" or "vypnuté")
        .. "\nOsobní vybavení: " .. (config.buy_equipment and "k nákupu v obchodě" or "má každý")
end

-- A large text in the middle of the screen, once after the world has loaded.
-- The main menu is a world as well, but nobody has entered the game there yet.
local function welcome(world, payload, now, level)
    local room = payload.room
    if type(room) ~= "table" or level == MENU_LEVEL then
        widget.remove(welcome_item)
        welcome_item, welcome_since, welcome_ends = nil, nil, nil
        return
    end
    local cab, rules = room.needs_cab == true, settings(payload.config)
    if cab ~= needed_cab then
        -- Whoever sits down wants to see the track, and has read the rest.
        widget.remove(welcome_item)
        welcome_item, welcome_since, welcome_ends, needed_cab = nil, nil, nil, cab
    end
    welcome_since = welcome_since or now
    local text = WELCOME .. rules .. (cab and "\n\n" .. NEEDS_CAB or "")
    if welcome_ends and now >= welcome_ends then
        widget.remove(welcome_item)
        welcome_item = nil
    elseif not welcome_ends and now - welcome_since >= WELCOME_AFTER_MS and (cab or rules ~= told) then
        welcome_item = widget.create(world, text, {size = 28, order = 100, centered = true, front = true,
            anchor = {X = 0.5, Y = 0.42}, alignment = {X = 0.5, Y = 0.5}})
        if welcome_item then welcome_ends, told = now + WELCOME_SHOW_MS, rules end
    elseif widget.valid(welcome_item) then
        widget.set_text(welcome_item, text)
        told = rules
    end
end

local function hud(context)
    local shown = ue.get(ue.get(context, "MyHUD"), "HUD")
    return ue.valid(shown) and shown or nil
end

-- Everything the game writes on the screen is a row of one list.
local function listen(context)
    local box = ue.get(hud(context), "VerticalBox_0")
    local count = ue.valid(box) and ue.result(box, "GetChildrenCount")
    if type(count) ~= "number" then on_screen = nil; return end
    local rows = {}
    for index = 0, math.min(count, 32) - 1 do
        local row = ue.result(box, "GetChildAt", index)
        if ue.valid(row) then
            local key = ue.key(row)
            rows[key] = true
            if on_screen and not on_screen[key] then
                local text = ue.result(ue.result(ue.get(row, "MAIN_TEXT"), "GetText"), "ToString")
                if type(text) == "string" and text ~= "" and #text <= 400 then
                    counter = counter + 1
                    said[#said + 1] = {id = counter, text = text}
                    if #said > MAX_SAID then table.remove(said, 1) end
                end
            end
        end
    end
    on_screen = rows
end

local function escaped(text)
    return (text:gsub('[%c"\\]', function(char) return string.format("\\u%04x", char:byte()) end))
end

function notices.export()
    local parts = {}
    for index, message in ipairs(said) do
        parts[index] = string.format('{"id":%d,"text":"%s"}', message.id, escaped(message.text))
    end
    return #parts > 0 and ',"messages":[' .. table.concat(parts, ",") .. "]" or ""
end

local function show(world, now)
    local time, kept, texts = clock(), {}, {}
    for _, line in ipairs(lines) do
        if not line.ends or time < line.ends then kept[#kept + 1], texts[#texts + 1] = line, line.text end
    end
    lines = kept
    if item and not widget.valid(item) then item = nil end
    if #lines == 0 then
        if item then widget.show(item, false) end
        return
    end
    local text = table.concat(texts, "\n")
    if item then
        widget.set_text(item, text)
        widget.show(item, true)
    elseif now >= retry_at then
        retry_at = now + 1000
        item = widget.create(world, text, {size = 11, order = 100, position = {X = 4, Y = 18}})
    end
    if item then for _, line in ipairs(lines) do line.ends = line.ends or time + SHOW_MS end end
end

-- ``writing``: the player reads or writes a message of the radio at that place.
function notices.tick(world, context, payload, now, writing, level)
    for _, notice in ipairs(type(payload.notices) == "table" and payload.notices or {}) do
        if type(notice.id) == "number" and notice.id > last_id and type(notice.text) == "string" then
            last_id = notice.id
            lines[#lines + 1] = {text = notice.text}
            if #lines > MAX_LINES then table.remove(lines, 1) end
        end
    end
    if now >= next_poll then
        next_poll = now + POLL_MS
        if type(payload.room) == "table" then listen(context) else on_screen = nil end
        welcome(world, payload, now, level)
        show(world, now)
    end
    if widget.valid(welcome_item) then widget.show(welcome_item, not writing) end
end

notices.reset()
return notices
