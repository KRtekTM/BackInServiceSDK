-- The big egg on the covered fountain: striped, all white, all red or not shining at all, and its
-- words red or white. A new look comes as smoothly as the letters BRNO change, evenly to the eye.
-- Its shape has two kinds of bands (see pruhy.py): "vejce_bile" with the hairs "chlup_bily" are those
-- that are white on the striped one, "vejce_cervene" with "chlup_cerveny" the red ones.
--
-- By night the egg is an opaque glow, so the wet paving mirrors it. When it is off it is an ordinary
-- surface in the light of the lamps; on the way there the last bit of the glow is a skin on top, so
-- nothing jumps. By day the skin shines on the surface in the sun, like on the letters.
local ue = require("ghost_unreal")
local keep = require("brno_keep")
local letters = require("brno_letters")
local egg = {}

egg.LOOKS, egg.INKS = {"stripes", "white", "red", "off"}, {"red", "white"}
egg.WAY_S = 4               -- from one look to another
egg.by_day = true           -- false: by day it does not shine at all
egg.DAY_COVER = 0.85        -- how much of the surface the skin hides by day
egg.POWER = 1               -- of the light around, see brno_glow.lua
-- The words on the panel. White lamps look stronger than red ones, so they get less.
egg.INK = {red = {1, 0.13, 0.06}, white = {0.55, 0.66, 0.72}}
-- How white the pale and the red bands are, and how much everything shines.
local SHAPES = {stripes = {1, 0, 1}, white = {1, 1, 1}, red = {0, 0, 1}, off = {nil, nil, 0}}
local PARTS = {vejce_bile = 1, chlup_bily = 1, vejce_cervene = 2, chlup_cerveny = 2}
egg.PARTS = PARTS
egg.BODY = {vejce_bile = true, vejce_cervene = true}
local SWAP = 0.35           -- below this the glow is only the skin
local MATERIAL = "/Engine/EngineMaterials/Widget3DPassThrough_Translucent.Widget3DPassThrough_Translucent"
local NOTHING = {0, 0, 0}

local wanted, ink, now_at, last, skins, looks, painted, opaque

function egg.reset()
    wanted, ink, now_at, last, opaque = "stripes", "red", nil, nil, nil
    skins, looks, painted = {}, {}, {}
end

local function known(list, name, usual)
    for _, one in ipairs(list) do if one == name then return name end end
    return usual
end
-- Whatever the room or an older player sends, an unknown look is the usual one.
function egg.look(name) return known(egg.LOOKS, name, "stripes") end
function egg.words(name) return known(egg.INKS, name, "red") end
function egg.set(look, words) wanted, ink = egg.look(look), egg.words(words) end

-- One step on the way to the wanted look; the first time it is there at once.
function egg.follow(now)
    local shape = SHAPES[wanted]
    if not now_at then
        now_at = {shape[1] or 1, shape[2] or 0, shape[3], ink == "white" and 1 or 0}
    else
        local most = math.max(0, math.min(0.1, now - last)) / egg.WAY_S
        local dark = now_at[3] == 0
        local function go(n, to)
            if not to then return end
            now_at[n] = now_at[n] + math.max(-most, math.min(most, to - now_at[n]))
            if math.abs(now_at[n] - to) < 1e-9 then now_at[n] = to end
        end
        for n = 1, 2 do
            -- What does not shine has no colour to change from.
            if dark and shape[n] then now_at[n] = shape[n] else go(n, shape[n]) end
        end
        go(3, shape[3])
        go(4, ink == "white" and 1 or 0)
    end
    last = now
end

local function state() return now_at or {1, 0, 1, 0} end
function egg.level() return state()[3] end
function egg.whiteness(name) return state()[PARTS[name]] end
-- Evenly for the eye, not for the lamp.
local function strength(level) return level ^ 2.2 end

-- From the red to the white of this part, on the same way as the letters go.
function egg.mix(red, white, part)
    local first, final, at, out = letters.NIGHT[1], letters.NIGHT[#letters.NIGHT], letters.at_night(part), {}
    for n = 1, 3 do out[n] = red[n] + (white[n] - red[n]) * (at[n] - first[n]) / (final[n] - first[n]) end
    return out
end

-- The colour of the words.
function egg.ink()
    local part, out = state()[4], {}
    for n = 1, 3 do out[n] = (egg.INK.red[n] ^ (1 / 2.2) * (1 - part) + egg.INK.white[n] ^ (1 / 2.2) * part) ^ 2.2 end
    return out
end

-- The light that it throws around: the red bands are larger and nearer to the ground.
local RED, WHITE = {1, 0.02, 0.01}, {1, 0.91, 0.78}
function egg.light()
    local s = state()
    local part, out = 0.235 * s[1] + 0.765 * s[2], {}
    for n = 1, 3 do out[n] = RED[n] + (WHITE[n] - RED[n]) * part end
    return out
end
function egg.power() return strength(egg.level()) * egg.POWER end

-- Whether its parts wear the glow instead of the surface.
function egg.glows(dark) return dark and egg.level() >= SWAP end
-- True once after that has changed.
function egg.turned(dark)
    local now = egg.glows(dark)
    if now == opaque then return false end
    local first = opaque == nil
    opaque = now
    return not first
end

-- ``lifted`` is the body a little further out, ``make`` gives a component without shadow and collision.
function egg.add(world, name, mesh, lifted, make, picture)
    local parent = ue.object(MATERIAL)
    if not parent and LoadAsset then
        pcall(LoadAsset, MATERIAL)
        parent = ue.object(MATERIAL)
    end
    if not parent then return false end
    local component = make()
    ue.call(component, "CreateMeshSection_LinearColor", 0, lifted, mesh.t, mesh.normals, mesh.uvs, {}, {}, {}, {}, mesh.tangents, false, false)
    ue.call(component, "SetVisibility", false, false)
    if ue.valid(looks[name]) then
        ue.call(component, "SetMaterial", 0, looks[name])
    else
        local material = ue.result(component, "CreateDynamicMaterialInstance", 0, parent, FName("None"))
        if not ue.valid(material) then return false end
        ue.call(material, "SetTextureParameterValue", FName("SlateUI"), picture("bila"))
        ue.call(material, "SetVectorParameterValue", FName("TintColorAndOpacity"), {R = 0, G = 0, B = 0, A = 0})
        keep.material(world, material)
        looks[name] = material
    end
    skins[#skins + 1] = {component = component, name = name, seen = false}
    painted[name] = nil
    return true
end

local function tint(material, c, cover)
    ue.call(material, "SetVectorParameterValue", FName("TintColorAndOpacity"), {R = c[1], G = c[2], B = c[3], A = cover})
end

-- The skin of one part of the body: its colour and how much it covers.
function egg.skin(part, level, dark, red, white)
    if dark then
        if level >= SWAP then return NOTHING, 0 end
        local c, g = egg.mix(red, white, part), strength(SWAP)
        return {c[1] * g, c[2] * g, c[3] * g}, level / SWAP
    end
    local c, g = letters.by_day(part), 1 / egg.DAY_COVER
    return {c[1] * g, c[2] * g, c[3] * g}, egg.by_day and level * egg.DAY_COVER or 0
end

-- ``materials`` are the glowing ones by name, ``colors`` gives {red, white} of a part by night, ``more``
-- is what the fireworks add to red and to white (brno_burst.lua). Only changes are told to the game.
function egg.paint(materials, colors, dark, more_red, more_white)
    local level = egg.level()
    more_red, more_white = more_red or NOTHING, more_white or NOTHING
    for name in pairs(PARTS) do
        local part, item, was = egg.whiteness(name), materials[name .. "/night"], painted[name]
        if not (was and was.item == item and was.part == part and was.level == level and was.dark == dark and was.red == more_red and was.white == more_white) then
            painted[name] = {item = item, part = part, level = level, dark = dark, red = more_red, white = more_white}
            local pair = colors(name)
            local add = {}
            for n = 1, 3 do add[n] = more_red[n] + (more_white[n] - more_red[n]) * part end
            if ue.valid(item) and egg.glows(dark) then
                local c, g = egg.mix(pair[1], pair[2], part), strength(level)
                tint(item, {c[1] * g + add[1], c[2] * g + add[2], c[3] * g + add[3]}, 1)
            end
            if ue.valid(looks[name]) then
                local c, cover = egg.skin(part, level, dark, pair[1], pair[2])
                tint(looks[name], {c[1] + add[1], c[2] + add[2], c[3] + add[3]}, cover)
                for _, skin in ipairs(skins) do
                    if skin.name == name and skin.seen ~= (cover > 0) then
                        skin.seen = cover > 0
                        ue.call(skin.component, "SetVisibility", skin.seen, false)
                    end
                end
            end
        end
    end
end

function egg.state() return string.format("egg %s %s level %.2f", wanted, ink, egg.level()) end

egg.reset()
return egg
