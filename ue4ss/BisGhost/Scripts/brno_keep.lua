-- What only Lua knows of, the engine throws away at its next cleaning, and it puts another
-- picture on the same place in the memory: a policeman then had the colours of his vest
-- where the holes in his body belong. So one hidden actor holds every picture and material
-- that waits for its use or is just not worn (the looks for the other half of the day).
local ue = require("ghost_unreal")
local keep = {}
local PARENT = "/Engine/BasicShapes/BasicShapeMaterial.BasicShapeMaterial"
local actor, component, count

function keep.reset() actor, component, count = nil, nil, 0 end

local function ready(world)
    if ue.valid(actor) and ue.valid(component) then return true end
    keep.reset()
    actor = ue.spawn(world, "StaticMeshActor", {point = {x = 0, y = 0, z = 0}, rotation = {pitch = 0, yaw = 0, roll = 0}})
    component = actor and ue.get(actor, "StaticMeshComponent")
    if not ue.valid(component) then return false end
    ue.call(component, "SetMobility", 2)
    ue.call(actor, "SetActorHiddenInGame", true)
    return true
end

-- A component remembers a material for any slot, even without a mesh.
function keep.material(world, material)
    if not ready(world) or not ue.valid(material) then return false end
    count = count + 1
    return ue.call(component, "SetMaterial", count - 1, material) and true or false
end

-- A picture is held by a material that nobody wears; ``parent`` is any material at hand.
function keep.picture(world, picture, parent)
    parent = parent or ue.object(PARENT)
    if not ready(world) or not ue.valid(picture) or not ue.valid(parent) then return false end
    local holder = ue.result(component, "CreateDynamicMaterialInstance", count, parent, FName("None"))
    if not ue.valid(holder) then return false end
    count = count + 1
    return ue.call(holder, "SetTextureParameterValue", FName("Base Color Map"), picture) and true or false
end

function keep.state() return "kept " .. count end

function keep.release()
    if ue.valid(actor) then ue.destroy(actor) end
    keep.reset()
end

keep.reset()
return keep
