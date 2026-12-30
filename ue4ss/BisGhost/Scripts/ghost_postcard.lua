-- A postcard from Brno on the table of the main menu, between the framed photo and the
-- brochure of the Hostivař depot. It is a thin card with the same material as the things
-- around it, so the lamps of the menu light it and the photo throws its shadow on it.
-- The game makes no smaller copies of a picture from a file, so this one is stored about as
-- large as it is seen, and lower than it is wide because it is seen from the side.
local ue = require("ghost_unreal")
local motion = require("ghost_motion")
local mushroom = require("ghost_mushroom")
local postcard = {}

local LEVEL, TABLE = "StartMenu", "SM_Dining_Table"
local MATERIAL = "/Game/60sLivingRoom/Materials/M_Master.M_Master"
local SLOTS = {picture = "base_color", normal = "Normal", orm = "OccRoughMetal"}
-- In the axes of the table, whose top is 75 cm high; measured from the map of the menu
-- and a picture of it. The brochures there are about half as large again as real ones,
-- and so is the card.
local PLACE, YAW = {x = -14.3, y = 46.2, z = 75}, 84
local WIDTH, HEIGHT, THICK = 23, 23 * 1816 / 2560, 0.065
-- Half a point of the picture (512 x 227): it repeats, so at the very edge the opposite one
-- would show through.
local INSET = {0.5 / 512, 0.5 / 227}
local RETRY_MS, TRIES = 1000, 20
local card, tried, retry

function postcard.reset() card, tried, retry = nil, 0, 0 end

-- The picture faces up, its right side is +X and its lower one +Y; z = 0 is on the table.
-- Only the upper side: the edges of paper this thin are lower than one pixel of the screen,
-- so the light strips on the dark table came and went with every frame.
function postcard.shape()
    local mesh = {vertices = {}, normals = {}, uvs = {}, triangles = {0, 2, 1, 0, 3, 2}}
    for index, corner in ipairs({{0, 0}, {1, 0}, {1, 1}, {0, 1}}) do
        mesh.vertices[index] = {X = (corner[1] - 0.5) * WIDTH, Y = (corner[2] - 0.5) * HEIGHT, Z = THICK}
        mesh.normals[index] = {X = 0, Y = 0, Z = 1}
        mesh.uvs[index] = {X = INSET[1] + corner[1] * (1 - 2 * INSET[1]), Y = INSET[2] + corner[2] * (1 - 2 * INSET[2])}
    end
    return mesh
end

-- Where the card lies, or nil when the table is not there (yet).
local function place(world)
    for _, actor in ipairs(ue.find_all("StaticMeshActor")) do
        local component = ue.valid(actor) and ue.get(actor, "StaticMeshComponent")
        local mesh = ue.valid(component) and ue.get(component, "StaticMesh")
        if ue.valid(mesh) and ue.name(mesh) == TABLE and ue.key(ue.result(actor, "GetWorld")) == ue.key(world) then
            local point = motion.point(ue.result(component, "K2_GetComponentLocation"))
            local rotation = motion.rotation(ue.result(component, "K2_GetComponentRotation"))
            if point and rotation then
                return ue.compose_pose({point = point, rotation = rotation, scale = {x = 1, y = 1, z = 1}}, PLACE,
                    {pitch = 0, yaw = YAW, roll = 0}, {x = 1, y = 1, z = 1})
            end
        end
    end
end

local function dress(world, component, look)
    local parent = ue.object(MATERIAL)
    local textures = {}
    for name in pairs(SLOTS) do
        textures[name] = parent and mushroom.picture(world, look[name])
        if not textures[name] then return false end
    end
    local material = ue.result(component, "CreateDynamicMaterialInstance", 0, parent, FName("None"))
    if not ue.valid(material) then return false end
    for name, slot in pairs(SLOTS) do
        if not ue.call(material, "SetTextureParameterValue", FName(slot), textures[name]) then return false end
    end
    return true
end

local function lay(world, look)
    local pose = place(world)
    if not pose then return nil end
    local actor, component = mushroom.empty(world, pose)
    if not actor then return nil end
    -- Its own shadow would be thinner than a pixel too, and would only flicker around it.
    ue.call(component, "SetCastShadow", false)
    local mesh = postcard.shape()
    if not ue.call(component, "CreateMeshSection_LinearColor", 0, mesh.vertices, mesh.triangles, mesh.normals, mesh.uvs,
            {}, {}, {}, {}, {}, false, false) or not dress(world, component, look) then
        ue.destroy(actor)
        return nil
    end
    return actor
end

function postcard.tick(world, level, payload, now)
    if level ~= LEVEL then
        if card then postcard.release() end
        return
    end
    local look = payload.postcard
    if card or type(look) ~= "table" or tried >= TRIES or now < retry then return end
    tried, retry = tried + 1, now + RETRY_MS
    card = lay(world, look)
    if not card and tried == TRIES then print("[BisGhost] the postcard has no place in the menu") end
end

function postcard.release()
    ue.destroy(card)
    postcard.reset()
end

postcard.reset()
return postcard
