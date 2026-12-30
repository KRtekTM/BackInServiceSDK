local ue = require("ghost_unreal")
local data = require("ghost_map_data")
local stream = require("ghost_map_river")
local canvas = {}

-- The picture of the map. What does not move is drawn once into a picture larger
-- than the window and only shifted under it; it is drawn again when the window gets
-- to its edge or the zoom changes. Signals and trains go over it every time.
-- Everything is drawn up to twice as large and shown reduced, which smooths the
-- edges; less on a huge screen, where the pictures would take too much memory.
local SHARPEST, MOST_PIXELS = 2, 6e6
local SHARP = SHARPEST
local MARGIN = 1.3
local SIGNALS_FROM, NUMBERS_FROM = 0.25, 0.7       -- pixels per metre
-- The map is a little smaller than the game. A gap is left between the cars.
local CAR_M, CAR_WIDTH_M = 18 * 0.834, 2.7
local RENDERING = "/Script/Engine.Default__KismetRenderingLibrary"

local function color(hex, alpha)
    local value = {}
    for index, key in ipairs({"R", "G", "B"}) do
        local part = tonumber(hex:sub(index * 2 - 1, index * 2), 16) / 255
        value[key] = part <= 0.04045 and part / 12.92 or ((part + 0.055) / 1.055) ^ 2.4
    end
    value.A = alpha or 1
    return value
end
canvas.color = color

-- The ground is clear, the window has a translucent sheet behind the picture. What is
-- drawn into a picture replaces it with its alpha, only thick lines are always solid.
local GROUND, WATER = color("0B0D0B", 0), color("1D4E70")
local LINES = {A = color("00A562"), B = color("F8B322"), C = color("CF003D")}
local CLOSED = {A = color("0F6B45"), B = color("86661A"), C = color("7D1A30")}
local TRACK, STATION, FAR_STATION = color("5BA37E"), color("FFFFFF"), color("8A908A")
local BLACK, WHITE = color("000000"), color("FFFFFF")
local GREEN, YELLOW, RED, UNKNOWN = color("2ECC40"), color("FFD21F"), color("FF3B30"), color("8A8F98")
canvas.TRAINS = {own = "FFFFFF", player = "F2A900", game = "5AA9E6"}
local FILL = {}
for kind, hex in pairs(canvas.TRAINS) do FILL[kind] = color(hex) end
local ME = color("FF4FA3")
canvas.ME = "FF4FA3"
-- The lamps by the state number of the game; 6 is yellow with the section occupied.
local LAMPS = {{GREEN}, {GREEN, YELLOW}, {YELLOW}, {GREEN, YELLOW}, {RED}, {YELLOW}}

local NOWHERE = {X = 0, Y = 0}

local function target(world, width, height)
    local made = ue.result(ue.object(RENDERING), "CreateRenderTarget2D", world, width, height, 3, BLACK, false, false)
    return ue.valid(made) and made or nil
end

-- Calls ``draw(pen)`` with the picture open for drawing.
local function paint(world, picture, draw)
    local library = ue.object(RENDERING)
    local opened, size, state = {}, {}, {}
    if not library or not ue.call(library, "BeginDrawCanvasToRenderTarget", world, picture, opened, size, state) then return false end
    local ok, problem = false, "no canvas"
    if ue.valid(opened.Canvas) then ok, problem = pcall(draw, opened.Canvas) end
    -- An opened picture must be closed whatever happens.
    ue.call(library, "EndDrawCanvasToRenderTarget", world, state)
    if not ok then error(problem, 0) end
    return true
end

function canvas.create(world, width, height)
    SHARP = math.max(1, math.min(SHARPEST, math.sqrt(MOST_PIXELS / (width * height))))
    local view = target(world, math.floor(width * SHARP), math.floor(height * SHARP))
    local base = view and target(world, math.floor(width * SHARP * MARGIN), math.floor(height * SHARP * MARGIN))
    if not base then return nil end
    return {view = view, base = base, width = width, height = height,
        base_width = math.floor(width * SHARP * MARGIN), base_height = math.floor(height * SHARP * MARGIN)}
end

-- The font of the game has neither a crown nor a star, so they are drawn. The points are
-- of a picture 1 x 1, three to a triangle.
local CROWN = {{0.06, 0.24}, {0.32, 0.56}, {0.12, 0.8}, {0.5, 0.1}, {0.74, 0.62}, {0.26, 0.62}, {0.94, 0.24}, {0.88, 0.8}, {0.68, 0.56},
    {0.12, 0.8}, {0.3, 0.5}, {0.88, 0.8}, {0.12, 0.8}, {0.7, 0.5}, {0.88, 0.8}, {0.12, 0.9}, {0.88, 0.84}, {0.88, 0.9}, {0.12, 0.9}, {0.12, 0.84}, {0.88, 0.84}}
local STAR = {}
for index = 0, 4 do
    local function point(turn, radius)
        local a = math.rad(index * 72 + turn - 90)
        return {0.5 + math.cos(a) * radius, 0.53 + math.sin(a) * radius}
    end
    local tip, left, right = point(0, 0.48), point(-36, 0.2), point(36, 0.2)
    for _, item in ipairs({tip, right, left, {0.5, 0.53}, left, right}) do STAR[#STAR + 1] = item end
end
canvas.SIGNS = {crown = "FFC933", star = "7FD4FF"}
local SIGN = 48
function canvas.signs(world, map)
    map.signs = {}
    for name, points in pairs({crown = CROWN, star = STAR}) do
        local picture, ink = target(world, SIGN, SIGN), color(canvas.SIGNS[name])
        map.signs[name] = picture
        if picture then
            paint(world, picture, function(pen)
                pen:K2_DrawPolygon(nil, {X = SIGN / 2, Y = SIGN / 2}, {X = SIGN, Y = SIGN}, 4, GROUND)
                local list = {}
                for index = 1, #points, 3 do
                    local at = {}
                    for corner = 0, 2 do at[corner] = {X = points[index + corner][1] * SIGN, Y = points[index + corner][2] * SIGN} end
                    list[#list + 1] = {V0_Pos = at[0], V0_UV = NOWHERE, V0_Color = ink, V1_Pos = at[1], V1_UV = NOWHERE, V1_Color = ink,
                        V2_Pos = at[2], V2_UV = NOWHERE, V2_Color = ink}
                end
                pen:K2_DrawTriangle(nil, list)
            end)
        end
    end
    return map.signs
end

-- The game itself would free the memory only after a minute.
function canvas.release(map)
    local signs = map.signs or {}
    for _, picture in pairs({map.view, map.base, signs.crown, signs.star}) do
        if ue.valid(picture) then ue.call(ue.object(RENDERING), "ReleaseRenderTarget2D", picture) end
    end
end

function canvas.valid(map)
    return ue.valid(map.view) and ue.valid(map.base)
end

local function polyline(pen, points, frame, thickness, ink, joints)
    local scale, left, top, width, height = frame.scale, frame.left, frame.top, frame.width, frame.height
    local ax, ay = points[1] * scale - left, points[2] * scale - top
    for index = 3, #points, 2 do
        local bx, by = points[index] * scale - left, points[index + 1] * scale - top
        if not (ax < -thickness and bx < -thickness or ay < -thickness and by < -thickness
            or ax > width + thickness and bx > width + thickness or ay > height + thickness and by > height + thickness) then
            pen:K2_DrawLine({X = ax, Y = ay}, {X = bx, Y = by}, thickness, ink)
            -- Wide lines leave a notch on the outer side of a bend.
            if joints then pen:K2_DrawPolygon(nil, {X = bx, Y = by}, {X = thickness / 2, Y = thickness / 2}, 12, ink) end
        end
        ax, ay = bx, by
    end
end

local function dot(pen, x, y, radius, ink, edge, rim)
    if rim then pen:K2_DrawPolygon(nil, {X = x, Y = y}, {X = radius + rim, Y = radius + rim}, 24, edge) end
    pen:K2_DrawPolygon(nil, {X = x, Y = y}, {X = radius, Y = radius}, 24, ink)
end

local function draw_base(world, map, x, y, scale)
    local pixels = scale * SHARP
    local frame = {scale = pixels, width = map.base_width, height = map.base_height,
        left = x * pixels - map.base_width / 2, top = y * pixels - map.base_height / 2}
    local done = paint(world, map.base, function(pen)
        local function visible(px, py) return px > -30 and py > -30 and px < frame.width + 30 and py < frame.height + 30 end
        pen:K2_DrawPolygon(nil, {X = frame.width / 2, Y = frame.height / 2}, {X = frame.width, Y = frame.width}, 4, GROUND)
        local river = stream.width(scale) * SHARP
        for _, segment in ipairs(data.rivers) do polyline(pen, segment, frame, river, WATER, true) end
        for _, line in ipairs(data.lines) do
            if line.closed then polyline(pen, line.closed, frame, 4 * SHARP, CLOSED[line.ref], true) end
        end
        for _, track in ipairs(data.tracks) do polyline(pen, track, frame, 1.5 * SHARP, TRACK) end
        for _, line in ipairs(data.lines) do
            for _, track in ipairs(line.tracks) do polyline(pen, track, frame, 5 * SHARP, LINES[line.ref], true) end
        end
        for _, station in ipairs(data.other_stations) do
            local px, py = station[1] * pixels - frame.left, station[2] * pixels - frame.top
            if visible(px, py) then dot(pen, px, py, 3 * SHARP, FAR_STATION) end
        end
        for _, station in ipairs(data.stations) do
            local px, py = station[1] * pixels - frame.left, station[2] * pixels - frame.top
            if not station.part and visible(px, py) then dot(pen, px, py, 4.5 * SHARP, STATION, LINES.A, 2.5 * SHARP) end
        end
    end)
    if done then map.drawn = {x = x, y = y, scale = scale} end
end

-- A thick line has slanted ends that stick out, so a car is two triangles.
local function box(pen, x, y, angle, length, width, ink)
    local ax, ay = math.cos(angle) * length / 2, math.sin(angle) * length / 2
    local bx, by = -math.sin(angle) * width / 2, math.cos(angle) * width / 2
    local a, b = {X = x - ax - bx, Y = y - ay - by}, {X = x + ax - bx, Y = y + ay - by}
    local c, d = {X = x + ax + bx, Y = y + ay + by}, {X = x - ax + bx, Y = y - ay + by}
    pen:K2_DrawTriangle(nil, {
        {V0_Pos = a, V0_UV = NOWHERE, V0_Color = ink, V1_Pos = b, V1_UV = NOWHERE, V1_Color = ink, V2_Pos = c, V2_UV = NOWHERE, V2_Color = ink},
        {V0_Pos = a, V0_UV = NOWHERE, V0_Color = ink, V1_Pos = c, V1_UV = NOWHERE, V1_Color = ink, V2_Pos = d, V2_UV = NOWHERE, V2_Color = ink},
    })
end

local function draw_signals(pen, map, scale, place, states)
    if scale < SIGNALS_FROM then return {} end
    local radius, taken = math.min(6, 3.2 + scale * 1.5) * SHARP, {}
    for _, signal in ipairs(data.signals) do
        local x, y = place(signal[1], signal[2])
        if x > -20 and y > -20 and x < map.width * SHARP + 20 and y < map.height * SHARP + 20 then
            local cx, cy = math.cos(signal[3]), math.sin(signal[3])
            -- Signals closer than the drawing stand one behind the other.
            local tries, free = 0, false
            while not free and tries < 6 do
                free, tries = true, tries + 1
                for _, other in ipairs(taken) do
                    if (other.x - x) ^ 2 + (other.y - y) ^ 2 < (radius * 2) ^ 2 then free = false end
                end
                if not free then x, y = x - cx * radius, y - cy * radius end
            end
            local state = states[signal[4]]
            local lamps = LAMPS[state] or {UNKNOWN}
            -- The point shows which way the trains go that the signal is for.
            if signal[6] then box(pen, x + cx * (radius + 3 * SHARP), y + cy * (radius + 3 * SHARP), signal[3], 5 * SHARP, 2.5 * SHARP, WHITE) end
            dot(pen, x, y, radius, lamps[1], state == 6 and RED or BLACK, 1.5 * SHARP)
            if lamps[2] then dot(pen, x, y, radius * 0.5, lamps[2]) end
            taken[#taken + 1] = {x = x, y = y, id = signal[5]}
        end
    end
    if scale < NUMBERS_FROM then return {} end
    for _, item in ipairs(taken) do item.x, item.y, item.radius = item.x / SHARP, item.y / SHARP, radius / SHARP end
    return taken
end

local function draw_train(pen, map, scale, place, train, followed)
    local ink, edge = FILL[train.kind], followed and ME or BLACK
    local rim = (followed and 2.5 or 1.2) * SHARP
    local width = math.max(6, CAR_WIDTH_M * scale) * SHARP
    local length = CAR_M * scale * SHARP
    local first, last = train.cars[1], train.cars[#train.cars]
    local x1, y1 = place(first.x, first.y)
    local x2, y2 = place(last.x, last.y)
    local reach = (length * #train.cars + 60 * SHARP)
    if math.max(x1, x2) < -reach or math.max(y1, y2) < -reach or math.min(x1, x2) > map.width * SHARP + reach
        or math.min(y1, y2) > map.height * SHARP + reach then return end
    if length < 8 * SHARP then
        -- From afar one mark for the whole train.
        local x, y = (x1 + x2) / 2, (y1 + y2) / 2
        local angle = #train.cars > 1 and (x1 - x2) ^ 2 + (y1 - y2) ^ 2 > 1 and math.atan(y1 - y2, x1 - x2) or first.angle
        local whole = math.max(15 * SHARP, math.sqrt((x1 - x2) ^ 2 + (y1 - y2) ^ 2) + length)
        box(pen, x, y, angle, whole + 2 * rim, width + 2 * rim, edge)
        box(pen, x, y, angle, whole, width, ink)
        return
    end
    for _, item in ipairs({{length + 2 * rim, width + 2 * rim, edge}, {length, width, ink}}) do
        for _, car in ipairs(train.cars) do
            local x, y = place(car.x, car.y)
            box(pen, x, y, car.angle, item[1], item[2], item[3])
        end
    end
end

-- ``x`` and ``y`` are the middle of the window. Returns the signals whose numbers
-- fit in, in the pixels of the window.
function canvas.draw(world, map, x, y, scale, states, list, people, me, followed)
    local drawn = map.drawn
    local spare_x, spare_y = map.width * (MARGIN - 1) / 2, map.height * (MARGIN - 1) / 2
    if not drawn or drawn.scale ~= scale or math.abs(x - drawn.x) * scale > spare_x or math.abs(y - drawn.y) * scale > spare_y then
        draw_base(world, map, x, y, scale)
        drawn = map.drawn
        if not drawn then return {} end
    end
    local width, height, pixels = map.width * SHARP, map.height * SHARP, scale * SHARP
    local function place(px, py) return (px - x) * pixels + width / 2, (py - y) * pixels + height / 2 end
    local numbers = {}
    paint(world, map.view, function(pen)
        local left = (map.base_width - width) / 2 + (x - drawn.x) * pixels
        local top = (map.base_height - height) / 2 + (y - drawn.y) * pixels
        pen:K2_DrawTexture(map.base, {X = 0, Y = 0}, {X = width, Y = height}, {X = left / map.base_width, Y = top / map.base_height},
            {X = width / map.base_width, Y = height / map.base_height}, WHITE, 0, 0, {X = 0.5, Y = 0.5})
        numbers = draw_signals(pen, map, scale, place, states)
        for index = #list, 1, -1 do
            if list[index] ~= followed then draw_train(pen, map, scale, place, list[index], false) end
        end
        if followed then draw_train(pen, map, scale, place, followed, true) end
        for _, person in ipairs(people) do
            local px, py = place(person.x, person.y)
            dot(pen, px, py, 4.5 * SHARP, FILL.player, BLACK, 1.5 * SHARP)
        end
        if me then
            local px, py = place(me.x, me.y)
            if me.angle then box(pen, px + math.cos(me.angle) * 8 * SHARP, py + math.sin(me.angle) * 8 * SHARP, me.angle, 9 * SHARP, 3 * SHARP, ME) end
            dot(pen, px, py, 5 * SHARP, ME, WHITE, 1.5 * SHARP)
        end
    end)
    return numbers
end

return canvas
