-- The game asks "Do you really want to leave the metro?" half way up the escalators of every station.
-- At Staroměstská the way goes on to Kaprova street, so the question of that one station is switched
-- off as long as the street can be reached, and back on when it cannot. No other station is touched.
local ue = require("ghost_unreal")
local leave = {}

local KIND, STATION = "BP_leave_metro_C", "STARO"
local NEAR_CM, LOOK_MS = 4000, 1000         -- from the door of the street; the next search
local off, due

function leave.reset() off, due = nil, 0 end
leave.reset()

local function question(door)
    for _, item in ipairs(ue.find_all(KIND)) do
        local path = ue.path(item)
        if path and path:find(STATION, 1, true) then
            local at = ue.xyz_of(item)
            if (at.x - door.x) ^ 2 + (at.y - door.y) ^ 2 < NEAR_CM ^ 2 then return item end
        end
    end
end

-- The station is read from the disk again and again, and its question comes anew with it.
function leave.quiet(door, now, haste)
    if ue.valid(off) or now < due and not haste then return end
    due = now + LOOK_MS
    off = question(door)
    if off then ue.call(off, "SetActorEnableCollision", false) end
end

function leave.ask()
    if ue.valid(off) then ue.call(off, "SetActorEnableCollision", true) end
    leave.reset()
end

function leave.silent() return ue.valid(off) end
function leave.question() return ue.valid(off) and off or nil end

return leave
