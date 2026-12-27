-- The rules of Vlak (Train), a freeware and open source game by Miroslav
-- Nemecek: http://www.breatharian.eu/sw/vlak/. Nothing here touches the engine.
-- A game is fully given by its level and the moves so far, one letter for a
-- step, so that is all the players send each other.
local vlak = {}

vlak.WIDTH, vlak.HEIGHT = 20, 12
vlak.TICK_MS = 166          -- one picture of the animation
vlak.TICKS_PER_STEP = 3
local WIDTH, HEIGHT = vlak.WIDTH, vlak.HEIGHT
local STEP = {R = {1, 0}, U = {0, -1}, L = {-1, 0}, D = {0, 1}}
local EMPTY, WALL, GATE, LOCO = ".", "#", "G", "@"

-- ``map`` has a letter for every tile, row by row: "." nothing, "#" a wall,
-- "@" the engine, "G" the gate and a to s one of the 19 things to load.
function vlak.valid(map)
    if type(map) ~= "string" or #map ~= WIDTH * HEIGHT or map:find("[^%.#@Ga-s]") then return false end
    local _, engines = map:gsub("@", "")
    local _, gates = map:gsub("G", "")
    return engines == 1 and gates == 1
end

function vlak.start(map)
    assert(vlak.valid(map), "not a level of Vlak")
    local game = {tiles = {}, train = {}, left = 0, moves = "", state = "wait", facing = "R"}
    for index = 1, #map do
        local tile = map:sub(index, index)
        if tile == LOCO then
            game.train[1] = {x = (index - 1) % WIDTH, y = (index - 1) // WIDTH, way = "R"}
            tile = EMPTY
        elseif tile == GATE then
            game.gate = {x = (index - 1) % WIDTH, y = (index - 1) // WIDTH}
        elseif tile ~= EMPTY and tile ~= WALL then
            game.left = game.left + 1
        end
        game.tiles[index] = tile
    end
    return game
end

local function wagon_at(game, x, y)
    for index = 2, #game.train do
        if game.train[index].x == x and game.train[index].y == y then return true end
    end
    return false
end

-- One step. The state is then "go", "crash" or "done"; nothing moves after the
-- last two.
function vlak.step(game, way)
    local by = STEP[way]
    if not by or game.state == "crash" or game.state == "done" then return false end
    game.moves, game.facing = game.moves .. way, way
    local head = game.train[1]
    local x, y = head.x + by[1], head.y + by[2]
    local index = y * WIDTH + x + 1
    local tile = x >= 0 and x < WIDTH and y >= 0 and y < HEIGHT and game.tiles[index] or WALL
    -- The last wagon counts too: it leaves its place only after the engine moves.
    if tile == WALL or tile == GATE and game.left > 0 or wagon_at(game, x, y) then
        head.way, game.state = way, "crash"
        return true
    end
    local load = tile ~= EMPTY and tile ~= GATE and tile or nil
    local last = game.train[#game.train]
    local tail = {x = last.x, y = last.y, way = last.way}
    for wagon = #game.train, 2, -1 do
        local item, ahead = game.train[wagon], game.train[wagon - 1]
        -- A wagon looks where it has just gone.
        item.way = ahead.x > item.x and "R" or ahead.x < item.x and "L" or ahead.y > item.y and "D" or "U"
        item.x, item.y = ahead.x, ahead.y
    end
    head.x, head.y, head.way = x, y, way
    if load then
        tail.load = load
        -- The new wagon stands where the end of the train was.
        local before = game.train[#game.train]
        tail.way = before.x > tail.x and "R" or before.x < tail.x and "L" or before.y > tail.y and "D" or "U"
        game.train[#game.train + 1] = tail
        game.tiles[index] = EMPTY
        game.left = game.left - 1
    end
    game.state = tile == GATE and "done" or "go"
    return true
end

-- Brings ``game`` to these moves, from the beginning only when it must.
function vlak.follow(game, map, moves)
    if not game or moves:sub(1, #game.moves) ~= game.moves then game = vlak.start(map) end
    for index = #game.moves + 1, #moves do
        if not vlak.step(game, moves:sub(index, index)) then break end
    end
    return game
end

-- The picture of every tile, numbered by rows of 20 in static/vlak/tiles.png.
-- ``ticks`` counts the animation and ``since`` is its number when the state of
-- the game last changed: the gate opens and the engine burns from then on.
local TURNED = {L = 0, U = 1, R = 2, D = 3}
local WAGONS, ENGINES, CLOSED, OPEN, WALLS, NOTHING, CRASH, CRASHED = 60, 140, 152, 157, 158, 159, 160, 169

function vlak.picture(game, ticks, since)
    local phase, age, shown = ticks % 3, math.max(0, ticks - since), {}
    for index, tile in ipairs(game.tiles) do
        shown[index] = tile == EMPTY and NOTHING or tile == WALL and WALLS
            or tile == GATE and (game.left > 0 and CLOSED or math.min(OPEN, CLOSED + 1 + age))
            or tile:byte() - 97 + phase * 20
    end
    for number = #game.train, 1, -1 do
        local item, picture = game.train[number], nil
        if number > 1 then
            picture = WAGONS + TURNED[item.way] * 20 + item.load:byte() - 97
        elseif game.state == "crash" then
            picture = CRASH + age
            if picture > CRASHED then picture = CRASHED - 2 + (picture - CRASHED - 1) % 3 end
        else
            picture = ENGINES + TURNED[item.way] + phase * 4
        end
        shown[item.y * WIDTH + item.x + 1] = picture
    end
    return shown
end

return vlak
