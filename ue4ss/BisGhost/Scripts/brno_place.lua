-- Where náměstí Svobody stands in the world of the game and where its files are.
local brno = {origin = {x = 950000, y = -950000, z = 10000}, folder = nil}

function brno.valid(object)
    if object == nil then return false end
    local ok, is = pcall(function() return object:IsValid() end)
    return ok and is == true
end

function brno.player()
    if not brno.valid(brno.controller) then brno.controller = FindFirstOf("playerController_C") end
    local pc = brno.controller
    if not brno.valid(pc) then return nil end
    local pawn = pc.Pawn
    return pc, brno.valid(pawn) and pawn or nil
end

-- A file with a table, always read again: it is big and needed only once.
function brno.data(name) return dofile(brno.folder .. name .. ".lua") end

return brno
