-- The time of the game, for the map and the radio. In a room ghost_world.lua keeps the clock
-- of the game at the time of the room, within a few seconds, so only minutes are shown.
local ue = require("ghost_unreal")
local time = {}

local clock

function time.reset() clock = nil end

-- Like 7:05, or nothing where the game has no clock.
function time.text()
    if not ue.valid(clock) then clock = ue.find_first("GLOBAL_TIME_C") end
    local ticks = clock and ue.get(ue.get(clock, "Current Time"), "Ticks")
    if type(ticks) ~= "number" then return "" end
    local minutes = math.floor(ticks / 6e8) % 1440
    return string.format("%d:%02d", minutes // 60, minutes % 60)
end

return time
