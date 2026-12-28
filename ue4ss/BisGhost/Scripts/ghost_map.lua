local ue = require("ghost_unreal")
local data = require("ghost_map_data")
local canvas = require("ghost_map_canvas")
local panel = require("ghost_map_panel")
local trains = require("ghost_map_trains")
local map = {}

-- The live map of the dashboard inside the game. M opens and closes it. The game
-- goes on meanwhile and keeps its mouse and keys, so it is possible to drive with
-- the map open; that is why it is controlled only by keys the game does not use.
-- It opens close to the train the player drives or rides in and goes with it,
-- otherwise close to the player.
local LEVEL = "Metromap_03_23"
local DRAW_MS, TELL_MS, RETRY_MS = 33, 250, 250
local CLOSE_UP, NEAREST, FARTHEST, STEP = 2.0, 8.0, 0.03, 1.25     -- pixels per metre
local FOLLOW_MS = 180
local WHITE, FAINT, PLAYER, ME = canvas.color("FFFFFF"), canvas.color("A9B0A9"), canvas.color("FFC933"), canvas.color(canvas.ME)
local NO_LIMIT = 200       -- the game has 999 where there is none
local LETTER = 11 * panel.LETTER * 1.34      -- the font of the names, in pixels
local KEYS = {}
local STATIONS = {}
for _, station in ipairs(data.stations) do STATIONS[station.id] = station[3] end
local window, picture, list, scale, close_scale, whole, chosen, riding, x, y, last_draw, next_draw, next_tell, retry_at

local function close()
    panel.remove(window)
    window, picture = nil, nil
end

function map.reset()
    close()
    list, scale, close_scale, whole, chosen, x, y = {}, CLOSE_UP, CLOSE_UP, false, nil, nil, nil
    last_draw, next_draw, next_tell, retry_at = 0, 0, 0, 0
    trains.reset()
end

map.release = map.reset

local function pressed(context, name)
    KEYS[name] = KEYS[name] or {KeyName = FName(name)}
    return ue.result(context, "WasInputKeyJustPressed", KEYS[name]) == true
end

local function open(world)
    picture = canvas.create(world, panel.MAP_WIDTH, panel.MAP_HEIGHT)
    window = picture and panel.create(world, picture)
    if not window then picture = nil return end
    scale, close_scale, whole, chosen, x, y = CLOSE_UP, CLOSE_UP, false, nil, nil, nil
    next_draw, next_tell, last_draw = 0, 0, 0
    trains.rank()
end

-- The whole line that can be driven, with the depot.
local function whole_view()
    local left, top, right, bottom = math.huge, math.huge, -math.huge, -math.huge
    for _, points in ipairs({data.stations, data.other_stations}) do
        for _, station in ipairs(points) do
            if station.id or station.near then
                left, right = math.min(left, station[1]), math.max(right, station[1])
                top, bottom = math.min(top, station[2]), math.max(bottom, station[2])
            end
        end
    end
    return (left + right) / 2, (top + bottom) / 2,
        math.min(panel.MAP_WIDTH / (right - left + 1500), panel.MAP_HEIGHT / (bottom - top + 1500))
end

-- From one train to another; before the first and after the last one is the
-- player himself, with the train he is in.
local function choose(step)
    local others, index = {}, 0
    for _, train in ipairs(list) do
        if train.id ~= riding then others[#others + 1] = train.id end
        if train.id == chosen then index = #others end
    end
    chosen, whole = others[(index + step) % (#others + 1)], false
    scale = close_scale
end

local function controls(context)
    local zoom = 0
    if pressed(context, "MouseScrollUp") or pressed(context, "PageUp") then zoom = 1 end
    if pressed(context, "MouseScrollDown") or pressed(context, "PageDown") then zoom = -1 end
    if zoom ~= 0 then
        scale = math.max(FARTHEST, math.min(NEAREST, scale * STEP ^ zoom))
        if not whole then close_scale = scale end
        next_draw = 0
    end
    if pressed(context, "Period") then choose(1) elseif pressed(context, "Comma") then choose(-1) end
    if pressed(context, "Home") then
        whole, chosen = not whole, nil
        if whole then local _, _, all = whole_view(); scale = all else scale = close_scale end
    end
end

local function labels(numbers, people, followed)
    local out, taken = {}, {}
    local width, height = panel.MAP_WIDTH, panel.MAP_HEIGHT
    local function put(px, py, text, ink)
        local wide, high = utf8.len(text) * LETTER, 17
        if px < -wide or py < -high or px > width or py > height then return end
        for _, other in ipairs(taken) do
            if px < other.x + other.wide + 4 and other.x < px + wide + 4 and py < other.y + high and other.y < py + high then return false end
        end
        taken[#taken + 1] = {x = px, y = py, wide = wide}
        out[#out + 1] = {x = px, y = py, text = text, ink = ink}
        return true
    end
    local function place(px, py) return (px - x) * scale + width / 2, (py - y) * scale + height / 2 end
    for _, train in ipairs(list) do
        if train.kind == "player" then
            local px, py = place(trains.middle(train))
            put(px + 12, py + 14, train.name or "Hráč", train == followed and ME or PLAYER)
        end
    end
    for _, person in ipairs(people) do
        local px, py = place(person.x, person.y)
        put(px + 10, py + 4, person.name or "Hráč", PLAYER)
    end
    for _, station in ipairs(data.stations) do
        if not station.part then
            local px, py = place(station[1], station[2])
            -- Above the line, or below it where another name is in the way.
            if put(px + 11, py - 22, station[3], WHITE) == false then put(px + 11, py + 8, station[3], WHITE) end
        end
    end
    for _, station in ipairs(data.other_stations) do
        if station.near or scale > 0.12 then
            local px, py = place(station[1], station[2])
            local wide = utf8.len(station[3]) * LETTER
            if px + 8 + wide > width and px < width then px = width - wide - 12 end
            put(px + 8, py - 18, station[3], FAINT)
        end
    end
    for _, item in ipairs(numbers) do put(item.x + item.radius + 7, item.y - 8, tostring(item.id), FAINT) end
    for _, river in ipairs(data.river_labels) do
        local px, py = place(river[1], river[2])
        put(px + 6, py - 6, river[3], FAINT)
    end
    return out
end

local function door(value)
    if value == nil then return "?" end
    return value == true and "otevřené" or "zavřené"
end

local function nearest_station(px, py)
    local best, distance
    for _, station in ipairs(data.stations) do
        local far = (station[1] - px) ^ 2 + (station[2] - py) ^ 2
        if not best or far < distance then best, distance = station, far end
    end
    return best[3], math.sqrt(distance) / 0.834
end

local function known(text)
    return type(text) == "string" and text ~= "" and text ~= "None" and text or "—"
end

local function tell(followed, me, people)
    local title, rows = "Tvoje poloha", {}
    if followed then
        local about = trains.about(followed)
        title = about.title
        rows = {{"CÍL", known(about.destination)}, {"STANICE", STATIONS[tostring(about.station)] or "—"},
            {"RYCHLOST", about.speed and string.format("%.0f km/h", about.speed) or "—"},
            {"POVOLENÁ RYCHLOST", about.limit and about.limit < NO_LIMIT and string.format("%.0f km/h", about.limit) or "—"},
            {"DVEŘE", door(about.left) == door(about.right) and door(about.left) or ("levé " .. door(about.left):sub(1, 4) .. ". pravé " .. door(about.right):sub(1, 4) .. ".")},
            {"EVIDENČNÍ ČÍSLO", known(about.evc)}, {"POČET VOZŮ", tostring(about.cars)}}
    elseif me then
        local name, distance = nearest_station(me.x, me.y)
        rows = {{"NEJBLIŽŠÍ STANICE", name}, {"VZDÁLENOST", string.format("%.0f m", distance)}}
    end
    local players = {}
    for _, train in ipairs(list) do
        if train.kind == "player" then
            players[#players + 1] = (train.name or "Hráč") .. " · " .. nearest_station(trains.middle(train))
        end
    end
    for _, person in ipairs(people) do players[#players + 1] = (person.name or "Hráč") .. " · pěšky" end
    if #players > 9 then
        local more = #players - 8
        for index = #players, 9, -1 do players[index] = nil end
        players[9] = "a další (" .. more .. ")"
    end
    if #players > 0 then table.insert(players, 1, "HRÁČI") end
    panel.tell(window, title, rows, players)
    panel.write(window.mode, whole and "CELÁ MAPA" or chosen and "SLEDUJEŠ SOUPRAVU" or followed and "JEDEŠ TADY" or "JSI TADY")
end

local function draw(world, context, ghosts, signals, now)
    local people, me, inside
    list, me, inside, people = trains.collect(world, context, ghosts, now)
    riding = inside and inside.id
    if chosen == riding then chosen = nil end
    local followed
    for _, train in ipairs(list) do if train.id == chosen then followed = train end end
    if chosen and not followed then chosen = nil end     -- it is gone
    followed = followed or inside
    local to_x, to_y
    if whole then
        to_x, to_y = whole_view()
    elseif followed then
        to_x, to_y = trains.middle(followed)
    elseif me then
        to_x, to_y = me.x, me.y
    end
    if to_x then
        local far = x and math.max(math.abs(to_x - x), math.abs(to_y - y)) * scale or math.huge
        local part = far > 3000 and 1 or 1 - math.exp(-(now - last_draw) / FOLLOW_MS)
        -- A fixed fraction of the way each time, so it would trail behind a train.
        if x and map.anchor_x and map.anchor == (followed and followed.id or whole) then
            x, y = x + to_x - map.anchor_x, y + to_y - map.anchor_y
        end
        map.anchor, map.anchor_x, map.anchor_y = followed and followed.id or whole, to_x, to_y
        x, y = x and x + (to_x - x) * part or to_x, y and y + (to_y - y) * part or to_y
    end
    last_draw = now
    if not x then return end
    local numbers = canvas.draw(world, picture, x, y, scale, signals, list, people, not inside and me or nil, followed)
    panel.show_labels(window, labels(numbers, people, followed))
    if now >= next_tell then
        next_tell = now + TELL_MS
        tell(followed, me, people)
    end
end

-- ``writing`` says that the keys belong to a text just now.
function map.tick(world, level, context, ghosts, signals, writing, now)
    if level ~= LEVEL then return end
    if window and (not panel.valid(window) or not canvas.valid(picture)) then window, picture = nil, nil end
    -- The menu, the journal and the like have the mouse and lie under the map.
    if ue.get(context, "bShowMouseCursor") == true then
        if window then close() end
        return
    end
    local ok, problem = pcall(function()
        if not writing and pressed(context, "M") then
            if window then close() elseif now >= retry_at then
                retry_at = now + RETRY_MS
                open(world)
            end
        end
        if not window then return end
        if not writing then controls(context) end
        if now < next_draw then return end
        next_draw = now + DRAW_MS
        draw(world, context, ghosts, signals, now)
    end)
    if not ok then
        -- Without the map the rest of the mod has to go on.
        close()
        print("[BisGhost] map: " .. tostring(problem))
    end
end

function map.opened() return window ~= nil end

map.reset()
return map
