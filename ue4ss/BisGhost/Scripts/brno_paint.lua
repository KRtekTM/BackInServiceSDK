-- Clothes painted on somebody of the game: the black uniforms and the vests. He gets a second
-- figure of the same shape that moves with him and shows only what is painted, and his own
-- body has a hole exactly there, so the two never flicker through one another. The pictures
-- are all our own (barva: the colours, krytka: where they are, telo: what is left of him);
-- the folds come from the material he has in the game.
local ue = require("ghost_unreal")
local can = require("ghost_can")
local assets, keep = require("brno_asset"), require("brno_keep")
local paint = {COLOUR = "Base Color Map", HOLES = "Opacity Map"}
local FOLDER, KINDS = "/Game/GEN3/NPC_models/", {"barva", "krytka", "telo"}
local pictures, bad

function paint.reset() pictures, bad = {}, {} end

local function material(component, from, set)
    local own = ue.result(component, "CreateDynamicMaterialInstance", 0, from, FName("None"))
    if not ue.valid(own) then return nil end
    for name, picture in pairs(set) do ue.call(own, "SetTextureParameterValue", FName(name), picture) end
    return own
end

-- Dresses one figure by a small piece at a time. Returns nil until it is done, then true, or
-- false when it cannot be and he has to wear a vest of our own.
function paint.on(world, folder, actor, component, shape, now)
    if bad[shape] then return false end
    local name = shape:match("[^/]+$")
    local set = pictures[shape] or {}
    pictures[shape] = set
    for _, kind in ipairs(KINDS) do
        if not ue.valid(set[kind]) then
            set[kind] = can.picture(world, folder .. "obleceni/" .. name .. "-" .. kind .. ".png")
            if not set[kind] then bad[shape] = true return false end
            keep.picture(world, set[kind], ue.result(component, "GetMaterial", 0))
            return nil
        end
    end
    local mesh, from = assets.get(FOLDER .. shape .. "." .. name, now), ue.result(component, "GetMaterial", 0)
    if not mesh then return nil end
    local layer = ue.valid(from) and ue.result(actor, "AddComponentByClass", ue.object("/Script/Engine.SkeletalMeshComponent"), false, ue.IDENTITY, false)
    if not ue.valid(layer) then bad[shape] = true return false end
    -- The body is cut only after everything that covers the hole is there.
    local done = ue.call(layer, "SetSkeletalMeshAsset", mesh) and ue.call(layer, "SetLeaderPoseComponent", component, true, false)
        and material(layer, from, {[paint.COLOUR] = set.barva, [paint.HOLES] = set.krytka})
        and material(component, from, {[paint.HOLES] = set.telo})
    if not done then
        ue.call(layer, "K2_DestroyComponent", layer)
        bad[shape] = true
        return false
    end
    ue.call(layer, "SetCollisionEnabled", 0)
    return true
end

paint.reset()
return paint
