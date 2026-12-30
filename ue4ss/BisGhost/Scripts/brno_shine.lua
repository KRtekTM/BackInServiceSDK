-- Floodlights that are baked into a picture: the light alone, black where none falls. The
-- stone under it stays lit by the lamps and the fireworks, and a second skin a hair above
-- it adds this light on top. No material of the game adds, but a translucent one that
-- covers an eighth and shines eight times as strongly comes close: the stone loses an
-- eighth, which nobody sees in the dark.
local ue = require("ghost_unreal")
local keep = require("brno_keep")
local shine = {power = 0.04, COVER = 1 / 8, ABOVE_CM = 0.2}
local MATERIAL = "/Engine/EngineMaterials/Widget3DPassThrough_Translucent.Widget3DPassThrough_Translucent"
local skins, looks, dark

function shine.reset() skins, looks, dark = {}, {}, nil end

-- The same mesh a little further out along its normals.
function shine.skin(mesh)
    local out = {}
    for n, p in ipairs(mesh.vertices) do
        local d = mesh.normals[n]
        out[n] = {X = p.X + d.X * shine.ABOVE_CM, Y = p.Y + d.Y * shine.ABOVE_CM, Z = p.Z + d.Z * shine.ABOVE_CM}
    end
    return out
end

function shine.tint(color)
    local g = shine.power / shine.COVER
    return {R = color[1] * g, G = color[2] * g, B = color[3] * g, A = shine.COVER}
end

-- ``light`` is {picture, colour} of the look, ``make`` gives a component without shadow and
-- collision, ``picture`` reads a picture.
function shine.add(world, name, light, mesh, make, picture)
    local parent = ue.object(MATERIAL)
    if not parent and LoadAsset then
        pcall(LoadAsset, MATERIAL)
        parent = ue.object(MATERIAL)
    end
    if not parent then return false end
    local component = make()
    ue.call(component, "CreateMeshSection_LinearColor", 0, shine.skin(mesh), mesh.t, mesh.normals, mesh.uvs, {}, {}, {}, {}, mesh.tangents, false, false)
    local look = looks[name]
    if look and ue.valid(look.material) then
        ue.call(component, "SetMaterial", 0, look.material)
    else
        local material = ue.result(component, "CreateDynamicMaterialInstance", 0, parent, FName("None"))
        if not ue.valid(material) then return false end
        ue.call(material, "SetTextureParameterValue", FName("SlateUI"), picture(light[1]))
        keep.material(world, material)
        looks[name] = {material = material, color = light[2]}
        ue.call(material, "SetVectorParameterValue", FName("TintColorAndOpacity"), shine.tint(light[2]))
    end
    ue.call(component, "SetVisibility", dark == true, false)
    skins[#skins + 1] = component
    return true
end

-- To be tuned in the game.
function shine.strength(power)
    shine.power = power
    for _, look in pairs(looks) do ue.call(look.material, "SetVectorParameterValue", FName("TintColorAndOpacity"), shine.tint(look.color)) end
end

function shine.night(on)
    if on == dark then return end
    dark = on
    for _, component in ipairs(skins) do if ue.valid(component) then ue.call(component, "SetVisibility", on, false) end end
end

function shine.state() return string.format("skins %d %s", #skins, dark and "shining" or "off") end

shine.reset()
return shine
