-- Which lamps light nothing the player can see from where he stands, because houses are in the
-- way. videt.lua says it for squares of the ground with something to spare; what it does not know
-- is needed. Nothing changes on the screen, the graphics card only does not count in vain.
local place = require("brno_place")
local seen = {}
local data, order, now_at, row

function seen.reset() data, order, now_at, row = nil, nil, nil, nil end

local function load()
    local ok, found = pcall(place.data, "videt")
    data = ok and type(found) == "table" and found.cells and found or false
    order = {}
    for index, key in ipairs(data and data.lamps or {}) do order[key] = index end
end

-- ``x`` and ``y`` of the eye from the middle of the square. True when he is in another square than before.
function seen.move(x, y)
    if data == nil then load() end
    if not data then return false end
    local key = string.format("%d %d", x // data.cell, y // data.cell)
    if key == now_at then return false end
    now_at, row = key, data.cells[key]
    return true
end

function seen.needed(lamp)
    if not row then return true end
    if not lamp.seen_as then lamp.seen_as = string.format("%s %s", lamp.x, lamp.y) end
    local index = order[lamp.seen_as]
    return index == nil or row:byte(index) ~= 48
end

seen.reset()
return seen
