local data = require("ghost_map_data")
local river = {}

-- Names of rivers as on printed maps: the letters follow the stream, are never
-- upside down and keep clear of the lines over the river and of the stations' names.
-- The places depend only on the zoom. They are looked for once for each part of the
-- river that gets into the window and stay there, so nothing jumps while the map moves.
local WIDTHS = {V = 0.64, l = 0.25, t = 0.34, a = 0.54, v = 0.5}      -- against the size of the letters
local WIDTH, SPACING = 0.56, 0.42
local EVERY_PX, TRY_PX = 760, 16
local MOST_TURN, MOST_BEND = math.rad(75), math.rad(24)      -- of the whole name and between two letters
local CLEAR_PX = 14
local rivers, zoom, height, parts = nil, nil, nil, {}

-- The river itself is drawn this wide.
function river.width(scale) return math.max(4, math.min(60, 160 * scale)) end

function river.size(scale) return math.max(17, math.min(34, river.width(scale) * 0.62)) end

local function prepare()
    rivers = {}
    for index, item in ipairs(data.river_names) do
        local at, points = {0}, item.points
        for i = 3, #points, 2 do at[#at + 1] = at[#at] + math.sqrt((points[i] - points[i - 2]) ^ 2 + (points[i + 1] - points[i - 1]) ^ 2) end
        rivers[index] = {name = item.name, points = points, at = at, length = at[#at], crossings = item.crossings}
    end
end

local function place(item, along)
    local at, low, high = item.at, 1, #item.at
    along = math.max(0, math.min(item.length, along))
    while high - low > 1 do
        local middle = (low + high) // 2
        if at[middle] <= along then low = middle else high = middle end
    end
    local part = (along - at[low]) / math.max(1e-6, at[high] - at[low])
    local p, i, j = item.points, low * 2 - 1, high * 2 - 1
    return p[i] + (p[j] - p[i]) * part, p[i + 1] + (p[j + 1] - p[i + 1]) * part
end

local function between(angle) return (angle + math.pi) % (2 * math.pi) - math.pi end

-- The name with its middle this far along the river, or nil where it does not fit.
local function word(item, middle, taken)
    local letters, total = {}, 0
    for _, code in utf8.codes(item.name) do
        local char = utf8.char(code)
        local wide = (WIDTHS[char] or WIDTH) * height
        letters[#letters + 1] = {char = char, at = total + wide / 2}
        total = total + wide + SPACING * height
    end
    total = total - SPACING * height
    local half = total / 2 / zoom
    if middle - half < 0 or middle + half > item.length then return nil end
    for _, at in ipairs(item.crossings) do if math.abs(at - middle) < half + CLEAR_PX / zoom then return nil end end
    -- Against the stream where the name would be upside down.
    local ax = place(item, middle - half)
    local bx = place(item, middle + half)
    local way = bx >= ax and 1 or -1
    local reach, first, last = 0.75 * height / zoom, nil, nil
    for _, letter in ipairs(letters) do
        local along = middle + way * (letter.at - total / 2) / zoom
        -- A little of the river around evens out its corners.
        local x1, y1 = place(item, along - way * reach)
        local x2, y2 = place(item, along + way * reach)
        local x, y = place(item, along)
        letter.x, letter.y, letter.angle = (x1 + x2 + 2 * x) / 4, (y1 + y2 + 2 * y) / 4, math.atan(y2 - y1, x2 - x1)
        if last and math.abs(between(letter.angle - last)) > MOST_BEND then return nil end
        first, last = first or letter.angle, letter.angle
        if math.abs(between(last - first)) > MOST_TURN then return nil end
        for _, box in ipairs(taken) do
            local px, py = (letter.x - box.x) * zoom, (letter.y - box.y) * zoom
            if px > box.left - height / 2 and px < box.right + height / 2 and py > box.top - height / 2 and py < box.bottom + height / 2 then return nil end
        end
    end
    return letters
end

local function find(item, index, taken)
    local middle, step = (index + 0.5) * EVERY_PX / zoom, TRY_PX / zoom
    for try = 0, EVERY_PX * 0.3 // TRY_PX do
        local letters = word(item, middle + try * step, taken) or try > 0 and word(item, middle - try * step, taken)
        if letters then return letters end
    end
    return false
end

-- The letters in a window of this size with the middle at ``x`` and ``y``, in its
-- pixels. ``taken`` are places of the map with pixels around them that are not free.
function river.letters(x, y, scale, wide, high, taken)
    if not rivers then prepare() end
    if zoom ~= scale then
        zoom, height, parts = scale, river.size(scale), {}
        for index, item in ipairs(rivers) do
            parts[index] = {}
            for number = 0, item.length * zoom // EVERY_PX do
                local px, py = place(item, (number + 0.5) * EVERY_PX / zoom)
                parts[index][number + 1] = {x = px, y = py}
            end
        end
    end
    local out = {}
    local reach_x, reach_y = (wide / 2 + EVERY_PX) / scale, (high / 2 + EVERY_PX) / scale
    for index, item in ipairs(rivers) do
        for number, part in ipairs(parts[index]) do
            if math.abs(part.x - x) < reach_x and math.abs(part.y - y) < reach_y then
                if part.letters == nil then part.letters = find(item, number - 1, taken) end
                for _, letter in ipairs(part.letters or {}) do
                    local px, py = (letter.x - x) * scale + wide / 2, (letter.y - y) * scale + high / 2
                    if px > -height and py > -height and px < wide + height and py < high + height then
                        out[#out + 1] = {x = px, y = py, angle = math.deg(letter.angle), text = letter.char}
                    end
                end
            end
        end
    end
    return out, height
end

function river.reset() zoom, parts = nil, {} end

return river
