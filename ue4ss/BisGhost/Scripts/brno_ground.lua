-- How low one can stand on the square (vyska.lua): the lowest place to stand on in the cell of
-- ``point`` and around it, in the world of the game. nil where nobody gets on foot.
local place = require("brno_place")
local ground = {}
local data, folder, value

function ground.reset() data, folder, value = nil, nil, nil end

function ground.level(point)
    if not place.folder then return nil end
    if folder ~= place.folder then
        folder, data = place.folder, nil
        local ok, found = pcall(place.data, "vyska")
        if not ok then print("[BisGhost] Brno: " .. tostring(found)) return nil end
        data, value = found, {}
        for n = 1, #found.signs do value[found.signs:byte(n)] = n - 1 end
    end
    if not data then return nil end
    local o = place.origin
    local column, row = (point.x - o.x - data.x) // data.cell, (point.y - o.y - data.y) // data.cell
    local line = row >= 0 and data.rows[math.floor(row) + 1]
    if not line or column < 0 then return nil end
    local high, low = line:byte(math.floor(column) * 2 + 1, math.floor(column) * 2 + 2)
    high, low = value[high], value[low]
    return high and low and o.z + high * 64 + low - data.below or nil
end

return ground
