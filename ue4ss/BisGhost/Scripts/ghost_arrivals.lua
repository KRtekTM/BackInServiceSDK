local ue = require("ghost_unreal")
local motion = require("ghost_motion")
local arrivals = {}

-- The game sends everybody who comes into a station to one and the same point of the
-- platform and lets them walk about only after they have reached it. The first ones
-- stand in the way of the others, who then push there for good: a crowd around nothing.
-- Here everybody has arrived somewhere else, up to SPREAD_CM before that point.
--
-- The game asks "peron_spawner" where to go, again after every failed try. Whoever gets
-- himself for it is there at once and walks about like the others. (Any other actor in
-- it would gather people around that one.)
local NPC_CLASS = "BASE_NPC_C"
local SCAN_MS = 2000
local NEAR_CM, SPREAD_CM = 250, 2000
local FLOOR_CM = 150              -- somebody on the stairs or in the hall is not there yet
local next_scan, reach

function arrivals.reset() next_scan, reach = 0, {} end

local function arrive(npc)
    if not pcall(function() npc.peron_spawner = npc end) then return end
    -- The interrupted walk counts as a failed try, a second later he tries again.
    local controller = ue.result(npc, "GetController")
    if ue.valid(controller) then ue.call(controller, "StopMovement") end
end

function arrivals.tick(now)
    if now < next_scan then return end
    next_scan = now + SCAN_MS
    local alive = {}
    for _, npc in ipairs(ue.find_all(NPC_CLASS)) do
        -- "isCalled?": on the way to a train, or a copy of somebody from another game.
        if ue.valid(npc) and ue.get(npc, "prichazi_na_nastupiste") == true and ue.get(npc, "isCalled?") ~= true
            and ue.get(npc, "tickets_inspection") ~= true and ue.get(npc, "running") ~= true and ue.get(npc, "isAttached?") ~= true then
            local key, target = ue.key(npc), ue.get(npc, "peron_spawner")
            if ue.valid(target) and ue.key(target) ~= key then
                alive[key] = reach[key] or math.random(NEAR_CM, SPREAD_CM)
                local here, there = motion.point(ue.result(npc, "K2_GetActorLocation")), motion.point(ue.result(target, "K2_GetActorLocation"))
                if here and there and math.abs(here.z - there.z) < FLOOR_CM
                    and (here.x - there.x) ^ 2 + (here.y - there.y) ^ 2 < alive[key] ^ 2 then
                    arrive(npc)
                end
            end
        end
    end
    reach = alive
end

arrivals.reset()
return arrivals
