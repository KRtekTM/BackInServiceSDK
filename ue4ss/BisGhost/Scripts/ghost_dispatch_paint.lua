-- Paints the lists of ghost_dispatch_screens.lua into pictures of the game. A whole screen is
-- some hundreds of calls, too much for one frame, so it is painted bit by bit into a spare
-- picture that nobody sees and only then put on the monitor at once.
local ue = require("ghost_unreal")
local can = require("ghost_can")
local color_of = require("ghost_map_canvas").color
local font = require("ghost_dispatch_font")
local paint = {}

paint.CALLS = 70                -- of the engine in one frame, all monitors together
local RENDERING = "/Script/Engine.Default__KismetRenderingLibrary"
local BLACK, WHITE = {R = 0, G = 0, B = 0, A = 1}, {R = 1, G = 1, B = 1, A = 1}
local NOWHERE, PIVOT = {X = 0, Y = 0}, {X = 0.5, Y = 0.5}
local OPAQUE, TRANSLUCENT = 0, 2
local inks, letters, spares, job

function paint.reset() inks, letters, spares, job = {}, {}, {}, nil end
paint.reset()
-- What only Lua knows of the engine throws away (see brno_keep.lua); the hall keeps the pictures.
function paint.hold() end

local function ink(hex)
    inks[hex] = inks[hex] or color_of(hex)
    return inks[hex]
end

local function target(world, width, height)
    local made = ue.result(ue.object(RENDERING), "CreateRenderTarget2D", world, width, height, 3, BLACK, false, false)
    if not ue.valid(made) then return nil end
    paint.hold(world, made)
    return made
end

paint.target = target
function paint.drop(picture) if ue.valid(picture) then ue.call(ue.object(RENDERING), "ReleaseRenderTarget2D", picture) end end

-- A monitor with ``width`` x ``height`` points; the lists are always 1600 x 1200.
function paint.monitor(world, width, height)
    local front, base = target(world, width, height), target(world, width, height)
    if not front or not base then return nil end
    return {front = front, base = base, width = width, height = height}
end

function paint.free(monitor)
    for _, picture in ipairs({monitor.front, monitor.base}) do
        if ue.valid(picture) then ue.call(ue.object(RENDERING), "ReleaseRenderTarget2D", picture) end
    end
    if job and job.monitor == monitor then job = nil end
end

function paint.release()
    for _, picture in pairs(spares) do
        if ue.valid(picture) then ue.call(ue.object(RENDERING), "ReleaseRenderTarget2D", picture) end
    end
    paint.reset()
end

-- Two triangles; the engine has no filled rectangle for a canvas from Lua.
local function corners(list, a, b, c, tint)
    list[#list + 1] = {V0_Pos = a, V0_UV = NOWHERE, V0_Color = tint, V1_Pos = b, V1_UV = NOWHERE, V1_Color = tint, V2_Pos = c, V2_UV = NOWHERE, V2_Color = tint}
end

-- The strokes as calls of the canvas: {what, ...}. Boxes that follow one another are one call,
-- and every letter is one. Only counting, so it is tried without the game.
function paint.calls(list, k)
    local out, shapes = {}, nil
    local function flush()
        if shapes then out[#out + 1] = {"shapes", shapes} end
        shapes = nil
    end
    for _, item in ipairs(list) do
        local kind = item[1]
        if kind == "rect" then
            shapes = shapes or {}
            local x1, y1, x2, y2, tint = item.x * k, item.y * k, (item.x + item.w) * k, (item.y + item.h) * k, ink(item.color)
            local a, b, c, d = {X = x1, Y = y1}, {X = x2, Y = y1}, {X = x2, Y = y2}, {X = x1, Y = y2}
            corners(shapes, a, b, c, tint)
            corners(shapes, a, c, d, tint)
        elseif kind == "arrow" then
            shapes = shapes or {}
            local size = item.size * k
            local x, y, way = item.x * k, item.y * k, item.way
            corners(shapes, {X = x - way * size, Y = y - size}, {X = x + way * size, Y = y}, {X = x - way * size, Y = y + size}, ink(item.color))
        elseif kind == "line" then
            flush()
            local p = item.points
            for index = 1, #p - 3, 2 do
                out[#out + 1] = {"line", {X = p[index] * k, Y = p[index + 1] * k}, {X = p[index + 2] * k, Y = p[index + 3] * k}, item.width * k, ink(item.color)}
            end
        elseif kind == "text" then
            flush()
            local step = item.size * font.WIDE
            local x = item.x - (item.align == "middle" and 0.5 or item.align == "right" and 1 or 0) * utf8.len(item.text) * step
            local sheet = item.size * k > font.LARGE_FROM and font.large or font.small
            for _, code in utf8.codes(item.text) do
                local at = sheet.at[code]
                if at then
                    out[#out + 1] = {"letter", sheet.name, {X = x * k, Y = (item.y - font.ABOVE * item.size) * k}, {X = step * k, Y = font.HIGH * item.size * k}, at, sheet.size, ink(item.color)}
                end
                x = x + step
            end
        end
    end
    flush()
    return out
end

local function sheet(world, folder, name)
    if not ue.valid(letters[name]) then 
        letters[name] = can.picture(world, folder .. name)
        if letters[name] then paint.hold(world, letters[name]) end
    end
    return letters[name]
end

local function draw(world, picture, work)
    local library = ue.object(RENDERING)
    local opened, size, state = {}, {}, {}
    if not library or not ue.call(library, "BeginDrawCanvasToRenderTarget", world, picture, opened, size, state) then return false end
    local ok, problem = false, "no canvas"
    if ue.valid(opened.Canvas) then ok, problem = pcall(work, opened.Canvas) end
    -- An opened picture must be closed whatever happens.
    ue.call(library, "EndDrawCanvasToRenderTarget", world, state)
    if not ok then error(problem, 0) end
    return true
end

local function copy(pen, from, monitor)
    pen:K2_DrawTexture(from, NOWHERE, {X = monitor.width, Y = monitor.height}, NOWHERE, {X = 1, Y = 1}, WHITE, OPAQUE, 0, PIVOT)
end

local function sheets_for(world, folder, part, from, last)
    local sheets = {}
    for index = from, last do
        local item = part[index]
        if item[1] == "letter" and not sheets[item[2]] then sheets[item[2]] = sheet(world, folder, item[2]) end
    end
    return sheets
end

local function strokes(pen, part, from, last, sheets)
    for index = from, last do
        local item = part[index]
        if item[1] == "shapes" then pen:K2_DrawTriangle(nil, item[2])
        elseif item[1] == "line" then pen:K2_DrawLine(item[2], item[3], item[4], item[5])
        elseif sheets[item[2]] then
            pen:K2_DrawTexture(sheets[item[2]], item[3], item[4], item[5], item[6], item[7], TRANSLUCENT, 0, PIVOT)
        end
    end
end

-- A picture onto a place of another one at once, and a few strokes over it.
function paint.copy(world, onto, from, x, y, width, height, list, folder)
    local part = list and paint.calls(list, 1) or {}
    local sheets = sheets_for(world, folder, part, 1, #part)
    return draw(world, onto, function(pen)
        if from then pen:K2_DrawTexture(from, {X = x, Y = y}, {X = width, Y = height}, NOWHERE, {X = 1, Y = 1}, WHITE, OPAQUE, 0, PIVOT) end
        strokes(pen, part, 1, #part, sheets)
    end)
end

-- Whether another picture can be begun.
function paint.idle() return job == nil end

function paint.begin(monitor, picture)
    local k = monitor.width / 1600
    job = {monitor = monitor, key = picture.key, at = 0, calls = {}}
    if monitor.key ~= picture.key then job.base = paint.calls(picture.base, k) end
    job.live = paint.calls(picture.live, k)
end

-- A bit of the work; true when a picture has just been finished.
function paint.tick(world, folder)
    if not job then return false end
    local monitor = job.monitor
    if not ue.valid(monitor.front) or not ue.valid(monitor.base) then job = nil return false end
    local size = monitor.width .. "x" .. monitor.height
    if not ue.valid(spares[size]) then spares[size] = target(world, monitor.width, monitor.height) end
    local spare = spares[size]
    if not spare then job = nil return false end
    local part = job.base or job.live
    local from, last = job.at + 1, math.min(#part, job.at + paint.CALLS)
    local sheets = sheets_for(world, folder, part, from, last)
    draw(world, job.base and monitor.base or spare, function(pen)
        if not job.base and from == 1 then copy(pen, monitor.base, monitor) end
        strokes(pen, part, from, last, sheets)
    end)
    job.at = last
    if last < #part then return false end
    job.at = 0
    if job.base then
        monitor.key, job.base = job.key, nil
        return false
    end
    draw(world, monitor.front, function(pen) copy(pen, spare, monitor) end)
    job = nil
    return true
end

return paint
