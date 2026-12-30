local ue = require("ghost_unreal")
local lang = require("ghost_lang")
local data = require("ghost_map_data")
local canvas = require("ghost_map_canvas")
local panel = require("ghost_map_panel")
local trains = require("ghost_map_trains")
local keys = require("ghost_map_keys")
local river = require("ghost_map_river")
local map = {}

-- The live map of the dashboard inside the game. M opens and closes it. The game
-- goes on meanwhile and keeps its mouse and keys, so it is possible to drive with
-- the map open. The map is controlled from the numeric keyboard, as Vlak is, and by
-- keys the game does not use.
-- It opens close to the train the player drives or rides in and goes with it,
-- otherwise close to the player.
local LEVEL = "Metromap_03_23"
local DRAW_MS, TELL_MS, RETRY_MS = 33, 250, 250
local SMALL_FROM = 0.12    -- the names of stations on the closed lines
local CLOSE_FROM = 0.5
local CLOSE_UP, NEAREST, FARTHEST, STEP = 2.0, 8.0, 0.03, 1.25     -- pixels per metre
local FOLLOW_MS = 180
local MOVE_PART_S, EDGE_M = 0.7, 1000           -- of the height of the map in a second
local MOVES = {NumPadFour = {-1, 0}, NumPadSix = {1, 0}, NumPadEight = {0, -1}, NumPadTwo = {0, 1}}
local WHITE, FAINT, PLAYER, ME = canvas.color("FFFFFF"), canvas.color("A9B0A9"), canvas.color("FFC933"), canvas.color(canvas.ME)
local NO_LIMIT = 200       -- the game has 999 where there is none
local LETTER = 11 * panel.LETTER * 1.34      -- the font of the names, in pixels
local STATIONS = {}
for _, station in ipairs(data.stations) do STATIONS[station.id] = station[3] end
local window, picture, list, scale, close_scale, whole, chosen, riding, x, y, last_draw, next_draw, next_tell, retry_at
local free, last_move          -- a place the player moved the map to, it stays there

-- ``lost`` when the game has thrown the pictures away itself: something else may
-- already be in their place in the memory.
local function close(lost)
    panel.remove(window)
    if window then keys.give_back() end
    if picture and not lost then canvas.release(picture) end
    window, picture, free = nil, nil, nil
end

function map.reset()
    close(true)
    list, scale, close_scale, whole, chosen, x, y = {}, CLOSE_UP, CLOSE_UP, false, nil, nil, nil
    last_draw, next_draw, next_tell, retry_at = 0, 0, 0, 0
    trains.reset()
end

map.release = map.reset

local function open(world)
    panel.fit(world)
    picture = canvas.create(world, panel.MAP_WIDTH, panel.MAP_HEIGHT)
    window = picture and panel.create(world, picture, canvas.signs(world, picture))
    if not window then close() return end
    scale, close_scale, whole, chosen, x, y = CLOSE_UP, CLOSE_UP, false, nil, nil, nil
    next_draw, next_tell, last_draw, free, last_move = 0, 0, 0, nil, nil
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
    chosen, whole, free = others[(index + step) % (#others + 1)], false, nil
    scale = close_scale
end

local bounds
local function within(value, axis)
    if not bounds then
        bounds = {{math.huge, -math.huge}, {math.huge, -math.huge}}
        for _, points in ipairs({data.stations, data.other_stations}) do
            for _, station in ipairs(points) do
                for index, side in ipairs(bounds) do side[1], side[2] = math.min(side[1], station[index] - EDGE_M), math.max(side[2], station[index] + EDGE_M) end
            end
        end
    end
    return math.max(bounds[axis][1], math.min(bounds[axis][2], value))
end

-- As fast on the screen at every zoom.
local function move(context, now)
    local passed = math.min(100, now - (last_move or now))
    last_move = now
    if not x then return end
    local dx, dy = 0, 0
    for name, way in pairs(MOVES) do
        if keys.down(context, name) then dx, dy = dx + way[1], dy + way[2] end
    end
    if dx == 0 and dy == 0 then return end
    local by = MOVE_PART_S * panel.MAP_HEIGHT * passed / 1000 / scale / math.sqrt(dx * dx + dy * dy)
    free, whole = free or {x = x, y = y}, false
    free.x, free.y = within(free.x + dx * by, 1), within(free.y + dy * by, 2)
end

local function controls(context, now)
    local function pressed(name) return keys.pressed(context, name) end
    move(context, now)
    local zoom = 0
    if pressed("MouseScrollUp") or pressed("PageUp") or keys.again(context, "Add", now) then zoom = 1 end
    if pressed("MouseScrollDown") or pressed("PageDown") or keys.again(context, "Subtract", now) then zoom = -1 end
    if zoom ~= 0 then
        scale = math.max(FARTHEST, math.min(NEAREST, scale * STEP ^ zoom))
        if not whole and not free then close_scale = scale end
        next_draw = 0
    end
    if pressed("Period") or pressed("Decimal") then choose(1) elseif pressed("Comma") or pressed("NumPadZero") then choose(-1) end
    -- The whole map, and from it back to the player or the train he is in.
    if pressed("NumPadFive") or pressed("Home") then
        whole, chosen, free = not whole, nil, nil
        if whole then local _, _, all = whole_view(); scale = all else
            -- Back means close, also when the player had zoomed far out before.
            if close_scale < CLOSE_FROM then close_scale = CLOSE_UP end
            scale = close_scale
        end
    end
end

-- Where the names of stations are, above their places or below them.
local NAMES = {}
for _, stations in ipairs({data.stations, data.other_stations}) do
    for _, station in ipairs(stations) do
        if not station.part then
            NAMES[#NAMES + 1] = {x = station[1], y = station[2], left = -10, right = 14 + utf8.len(station[3]) * LETTER,
                top = -24, bottom = station.id and 26 or 8, small = not station.id and not station.near}
        end
    end
end
local function names()
    if scale > SMALL_FROM then return NAMES end
    local out = {}
    for _, name in ipairs(NAMES) do if not name.small then out[#out + 1] = name end end
    return out
end

local function labels(numbers, people, followed, me, you)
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
    if me and you then
        local px, py = place(me.x, me.y)
        put(px + 12, py - 20, lang.text("game.map.you", {name = you}), ME)
    end
    for _, train in ipairs(list) do
        if train.kind == "player" then
            local px, py = place(trains.middle(train))
            put(px + 12, py + 14, train.name or lang.text("game.map.player"), train == followed and ME or PLAYER)
        end
    end
    for _, person in ipairs(people) do
        local px, py = place(person.x, person.y)
        put(px + 10, py + 4, person.name or lang.text("game.map.player"), PLAYER)
    end
    for _, station in ipairs(data.stations) do
        if not station.part then
            local px, py = place(station[1], station[2])
            -- Above the line, or below it where another name is in the way.
            if put(px + 11, py - 22, station[3], WHITE) == false then put(px + 11, py + 8, station[3], WHITE) end
        end
    end
    for _, station in ipairs(data.other_stations) do
        if station.near or scale > SMALL_FROM then
            local px, py = place(station[1], station[2])
            local wide = utf8.len(station[3]) * LETTER
            if px + 8 + wide > width and px < width then px = width - wide - 12 end
            put(px + 8, py - 18, station[3], FAINT)
        end
    end
    for _, item in ipairs(numbers) do put(item.x + item.radius + 7, item.y - 8, tostring(item.id), FAINT) end
    return out
end

local function door(value)
    if value == nil then return "?" end
    return value == true and lang.text("game.map.open") or lang.text("game.map.closed")
end

local function doors(left, right)
    if left == right then return door(left) end
    local function short(value) return value == nil and "?" or value == true and lang.text("game.map.open_short") or lang.text("game.map.closed_short") end
    return lang.text("game.map.doors_differ", {left = short(left), right = short(right)})
end

local function kmh(speed) return lang.text("game.map.kmh", {speed = string.format("%.0f", speed)}) end

local FAR_AWAY = 50000 -- metres from any station: only the square in Brno is there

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

-- The signs of a player: a crown for who made the room, a star for who runs it now.
local function signs(room, id)
    local out = {}
    if id and id == room.founder_id then out[#out + 1] = "crown" end
    if id and id == room.admin_id then out[#out + 1] = "star" end
    return out
end

-- Without the build of the game before it. Older SDKs do not tell their version.
local function version(sdk)
    local own = type(sdk) == "string" and sdk:match("^%d+%.(%d+%.%d+%.%d+)$")
    return " · " .. (own or lang.text("game.map.older_sdk")) .. " · "
end

local function tell(followed, me, people, room, own_id)
    local title, rows = lang.text("game.map.your_place"), {}
    if followed then
        local about = trains.about(followed)
        title = about.title
        rows = {{lang.text("game.map.destination"), known(about.destination)}, {lang.text("game.map.station"), STATIONS[tostring(about.station)] or "—"},
            {lang.text("game.map.speed"), about.speed and kmh(about.speed) or "—"},
            {lang.text("game.map.limit"), about.limit and about.limit < NO_LIMIT and kmh(about.limit) or "—"},
            {lang.text("game.map.doors"), doors(about.left, about.right)},
            {lang.text("game.map.number"), known(about.evc)}, {lang.text("game.map.cars"), tostring(about.cars)}}
    elseif me then
        local name, distance = nearest_station(me.x, me.y)
        rows = distance > FAR_AWAY and {{lang.text("game.map.place"), lang.text("game.map.brno")}}
            or {{lang.text("game.map.nearest"), name}, {lang.text("game.map.distance"), lang.text("game.map.metres", {distance = string.format("%.0f", distance)})}}
    end
    local players, others = {}, {}
    if room and me then
        local driven
        for _, train in ipairs(list) do if train.id == riding then driven = train end end
        players[1] = {text = lang.text("game.map.you", {name = room.you or lang.text("game.map.player")}) .. version(room.sdk) .. (driven and nearest_station(trains.middle(driven)) or lang.text("game.map.on_foot")),
            signs = signs(room, own_id), me = true}
    end
    room = room or {}
    for _, train in ipairs(list) do
        if train.kind == "player" then
            players[#players + 1] = {text = (train.name or lang.text("game.map.player")) .. version(train.sdk) .. nearest_station(trains.middle(train)), signs = signs(room, train.player)}
        end
        others[train.player or 0] = true
    end
    for _, person in ipairs(people) do
        if not others[person.player] then
            players[#players + 1] = {text = (person.name or lang.text("game.map.player")) .. version(person.sdk) .. lang.text("game.map.on_foot"), signs = signs(room, person.player)}
        end
    end
    local most = panel.PLAYERS
    if #players > most then
        local more = #players - most + 1
        for index = #players, most, -1 do players[index] = nil end
        players[most] = {text = lang.text("game.map.more", {number = more}), signs = {}}
    end
    panel.tell(window, title, rows, players)
    panel.write(window.mode, free and lang.text("game.map.mode_free") or whole and lang.text("game.map.mode_whole") or chosen and lang.text("game.map.mode_following")
        or followed and lang.text("game.map.mode_riding") or lang.text("game.map.mode_here"))
end

local function draw(world, context, ghosts, signals, room, own_id, now)
    local people, me, inside
    list, me, inside, people = trains.collect(world, context, ghosts, now)
    riding = inside and inside.id
    if chosen == riding then chosen = nil end
    local followed
    for _, train in ipairs(list) do if train.id == chosen then followed = train end end
    if chosen and not followed then chosen = nil end     -- it is gone
    followed = followed or inside
    local to_x, to_y
    if free then
        x, y, map.anchor = free.x, free.y, nil
    elseif whole then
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
    panel.show_river(window, river.letters(x, y, scale, panel.MAP_WIDTH, panel.MAP_HEIGHT, names()))
    panel.show_labels(window, labels(numbers, people, followed, me, room and (room.you or lang.text("game.map.player"))))
    if now >= next_tell then
        next_tell = now + TELL_MS
        tell(followed, me, people, room, own_id)
    end
end

-- ``writing`` says that the keys belong to a text just now.
-- ``room`` tells who is who in it, nil outside a room.
function map.tick(world, level, context, ghosts, signals, writing, now, room, own_id)
    if level ~= LEVEL then return end
    if window and (not panel.valid(window) or not canvas.valid(picture)) then close(true) end
    -- The menu, the journal and the like have the mouse and lie under the map.
    if ue.get(context, "bShowMouseCursor") == true then
        if window then close() end
        return
    end
    local ok, problem = pcall(function()
        if not writing and keys.pressed(context, "M") then
            if window then close() elseif now >= retry_at then
                retry_at = now + RETRY_MS
                open(world)
            end
        end
        if not window then return end
        keys.take(now)
        if not writing then controls(context, now) end
        if now < next_draw then return end
        next_draw = now + DRAW_MS
        draw(world, context, ghosts, signals, type(room) == "table" and room or nil, own_id, now)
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
