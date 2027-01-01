-- The hall above the escalators of Staroměstská ends in the game with a plain bright block. As soon
-- as our corridor behind it is made, the block is put away, and it comes back whenever the corridor
-- goes. Nothing else of the station is touched.
local ue = require("ghost_unreal")
local hall = {}

local BLOCK, SHAPE = "StaticMeshActor_146", "/Engine/BasicShapes/Cube"
local NEAR_CM, LOOK_MS = 1500, 1000             -- from the door; the next search
local away, due

function hall.reset() away, due = nil, 0 end
hall.reset()

-- It stands in the same piece of the world as the question of the station, whose name changes
-- each time the station is read from the disk.
local function find(question, door)
    local path = ue.path(question)
    local block = path and ue.object((path:gsub("[^.]*$", BLOCK, 1)))
    if not block then return end
    local at = ue.xyz_of(block)
    local shape = ue.path(ue.get(ue.get(block, "StaticMeshComponent"), "StaticMesh")) or ""
    if shape:find(SHAPE, 1, true) and (at.x - door.x) ^ 2 + (at.y - door.y) ^ 2 < NEAR_CM ^ 2 then return block end
end

-- True while the way is free. With ``haste`` it is looked for in every frame.
function hall.open(question, door, now, haste)
    if ue.valid(away) then return true end
    if now < due and not haste then return false end
    due = now + LOOK_MS
    away = find(question, door)
    if not away then return false end
    ue.call(away, "SetActorHiddenInGame", true)
    ue.call(away, "SetActorEnableCollision", false)
    return true
end

function hall.close()
    if not away then return end
    if ue.valid(away) then
        ue.call(away, "SetActorHiddenInGame", false)
        ue.call(away, "SetActorEnableCollision", true)
    end
    hall.reset()
end

return hall
