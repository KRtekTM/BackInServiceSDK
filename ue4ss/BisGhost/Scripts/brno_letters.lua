-- The big letters BRNO: a mat diffuser that glows evenly. It stays red for a while, goes evenly to
-- white, stays white just as long on average and goes evenly back, the same for all players. What
-- is seen comes mostly from the glow, a second skin on top; by day the surface below it adds the
-- light and the shadows of the sun, by night the skin covers it.
local ue = require("ghost_unreal")
local keep = require("brno_keep")
local letters = {}

local LOOK = "pismena_sviti"
letters.LOOK = LOOK
-- What is to be seen from red to white, in seventeen steps that are equal for the eye. A strong red
-- light is no longer red on the screen: the film curve of the game makes it orange and then white.
-- These numbers are that curve turned round (brno-data/svetlo-hry/tonovani); on the screen it is
-- 230 17 21 to 238 229 214 by night and 227 17 24 to 232 221 202 by day, weaker than what the sun
-- lights. Never make the red stronger to make it more red.
letters.NIGHT = {
    {0.1100, 0.0015, 0.0015}, {0.1138, 0.0041, 0.0037}, {0.1182, 0.0067, 0.0059}, {0.1229, 0.0093, 0.0080}, {0.1282, 0.0122, 0.0103}, {0.1339, 0.0153, 0.0127},
    {0.1400, 0.0186, 0.0153}, {0.1467, 0.0224, 0.0181}, {0.1540, 0.0267, 0.0213}, {0.1619, 0.0316, 0.0248}, {0.1706, 0.0373, 0.0289}, {0.1799, 0.0446, 0.0336},
    {0.1899, 0.0540, 0.0392}, {0.2006, 0.0666, 0.0465}, {0.2115, 0.0842, 0.0563}, {0.2202, 0.1107, 0.0703}, {0.2208, 0.1553, 0.0917}}
letters.DAY = {
    {0.0970, 0.0015, 0.0015}, {0.0997, 0.0038, 0.0034}, {0.1028, 0.0061, 0.0052}, {0.1061, 0.0084, 0.0070}, {0.1097, 0.0109, 0.0089}, {0.1135, 0.0135, 0.0109},
    {0.1176, 0.0164, 0.0130}, {0.1219, 0.0196, 0.0154}, {0.1264, 0.0232, 0.0179}, {0.1311, 0.0272, 0.0207}, {0.1361, 0.0318, 0.0239}, {0.1412, 0.0374, 0.0275},
    {0.1462, 0.0445, 0.0316}, {0.1509, 0.0536, 0.0366}, {0.1548, 0.0657, 0.0430}, {0.1564, 0.0829, 0.0514}, {0.1539, 0.1087, 0.0632}}
-- The surface below, how much of it the skin hides by day, and what it gives back in the sun: a
-- part of its colour and a little of the white sky. The skin adds only what is missing to DAY.
letters.SURFACE = {red = {0.10, 0.0006, 0.0006}, white = {0.25, 0.18, 0.10}}
letters.COVER, letters.SUN, letters.SKY = 0.7, 0.25, 0.005
-- How long a colour stays and how long the way to the other one takes. A block has ROUNDS times red,
-- a way, white and a way back. Both colours get the very same times, only in another order.
letters.HOLD_S, letters.WAY_S = {6, 12}, {3, 6.871}
local BLOCK_S, ROUNDS = 864, 31
local QUICKEST = 0.45       -- in a second, when the clock has jumped
local MATERIAL = "/Engine/EngineMaterials/Widget3DPassThrough_Translucent.Widget3DPassThrough_Translucent"
local NOTHING = require("brno_burst").NOTHING
local skins, material, target, library, shown, shown_at, painted, block, ends

function letters.reset() letters.wearing = nil skins, material, target, library, shown, shown_at, painted, block, ends = {}, nil, nil, nil, nil, nil, nil, nil, nil end

-- ``count`` lots between the two numbers in ``range``, always with the same sum: for each there is
-- one just as far on the other side of the middle. ``draw`` gives a number from 0 to 1.
local function lots(range, count, draw)
    local list, middle, half = {}, (range[1] + range[2]) / 2, (range[2] - range[1]) / 2
    for n = 1, count - 1, 2 do
        local off = (2 * draw() - 1) * half
        list[n], list[n + 1] = middle + off, middle - off
    end
    if count % 2 == 1 then list[count] = middle end
    return list
end
local function shuffled(list, draw)
    local out = {table.unpack(list)}
    for n = #out, 2, -1 do
        local other = 1 + math.floor(draw() * n)
        out[n], out[other] = out[other], out[n]
    end
    return out
end

-- Ends of the parts of one block: red, to white, white, to red. The lots are drawn without the
-- generator of the game, so that everybody has the same.
local function passages(number)
    local seed = (number * 7919 + 104729) % 2147483647
    local function draw() seed = seed * 48271 % 2147483647 return seed / 2147483647 end
    for _ = 1, 5 do draw() end
    local holds = lots(letters.HOLD_S, ROUNDS, draw)
    local red, white = shuffled(holds, draw), shuffled(holds, draw)
    local ways = shuffled(lots(letters.WAY_S, ROUNDS * 2, draw), draw)
    local at, list = 0, {}
    for n = 1, ROUNDS do
        for _, long in ipairs({red[n], ways[2 * n - 1], white[n], ways[2 * n]}) do
            at = at + long
            list[#list + 1] = at
        end
    end
    list[#list] = BLOCK_S
    return list
end

-- 0 is red, 1 white: only the time decides.
function letters.whiteness(seconds)
    local number = math.floor(seconds / BLOCK_S)
    if number ~= block then block, ends = number, passages(number) end
    local at, from = seconds - number * BLOCK_S, 0
    for n, to in ipairs(ends) do
        if at < to then
            local part, kind = (at - from) / (to - from), n % 4
            return kind == 1 and 0 or kind == 2 and part or kind == 3 and 1 or 1 - part
        end
        from = to
    end
    return 0
end

-- What is really shown: when the clock is set, the colour gets there without a jump.
function letters.follow(seconds, now)
    local wanted = letters.whiteness(seconds)
    if shown then
        local most = QUICKEST * math.max(0, math.min(0.1, now - shown_at))
        wanted = shown + math.max(-most, math.min(most, wanted - shown))
    end
    shown, shown_at = wanted, now
    return shown
end
function letters.shown() return shown or 0 end

-- The sun of the game: up at six, 60 degrees at noon, down at eighteen. 0 is day, 1 night.
function letters.night(seconds)
    local high = 0.866 * math.cos((seconds / 3600 - 12) / 12 * math.pi)
    return 1 - math.max(0, math.min(1, high / 0.25))
end

-- Between two colours as the eye sees it.
local function between(a, b, part)
    local out = {}
    for n = 1, 3 do out[n] = (a[n] ^ (1 / 2.2) * (1 - part) + b[n] ^ (1 / 2.2) * part) ^ 2.2 end
    return out
end
local function along(steps, part)
    local at = math.max(0, math.min(1, part)) * (#steps - 1)
    local n = math.min(#steps - 1, math.floor(at) + 1)
    return between(steps[n], steps[n + 1], at - n + 1)
end
-- What is to be seen by night and by day, also for the egg (brno_egg.lua).
function letters.at_night(part) return along(letters.NIGHT, part) end
function letters.by_day(part) return along(letters.DAY, part) end
function letters.surface(part) return between(letters.SURFACE.red, letters.SURFACE.white, part) end
-- Colour and cover of the skin.
function letters.skin(part, night)
    local cover = letters.COVER + (1 - letters.COVER) * night
    local day, dark, surface, out = along(letters.DAY, part), along(letters.NIGHT, part), letters.surface(part), {}
    for n = 1, 3 do
        local own = math.max(0, day[n] - (1 - letters.COVER) * (surface[n] * letters.SUN + letters.SKY))
        out[n] = (own * (1 - night) + dark[n] * night) / cover
    end
    return out, cover
end
-- The light around has the same colour, its strongest part is 1.
function letters.light(part)
    local c = along(letters.NIGHT, part)
    local most = math.max(c[1], c[2], c[3])
    return {c[1] / most, c[2] / most, c[3] / most}
end

-- ``surface`` is the lit material of the letters, ``make`` gives a component without shadow and collision.
function letters.add(world, mesh, lifted, make, picture)
    local parent = ue.object(MATERIAL)
    if not parent and LoadAsset then
        pcall(LoadAsset, MATERIAL)
        parent = ue.object(MATERIAL)
    end
    if not parent then return false end
    local component = make()
    ue.call(component, "CreateMeshSection_LinearColor", 0, lifted, mesh.t, mesh.normals, mesh.uvs, {}, {}, {}, {}, mesh.tangents, false, false)
    if ue.valid(material) then
        ue.call(component, "SetMaterial", 0, material)
    else
        material = ue.result(component, "CreateDynamicMaterialInstance", 0, parent, FName("None"))
        if not ue.valid(material) then return false end
        ue.call(material, "SetTextureParameterValue", FName("SlateUI"), picture("bila"))
        -- Without this it would be white until it is painted for the first time.
        local red = letters.NIGHT[1]
        ue.call(material, "SetVectorParameterValue", FName("TintColorAndOpacity"), {R = red[1], G = red[2], B = red[3], A = 1})
        keep.material(world, material)
    end
    painted = nil
    skins[#skins + 1] = component
    return true
end

-- ``surface`` is the material below the skin. True when something was painted.
-- ``more`` is what the fireworks add to it (brno_burst.lua).
function letters.paint(world, surface, part, night, more)
    more = more or NOTHING
    if painted and painted.more == more and math.abs(painted.part - part) < 0.002 and math.abs(painted.night - night) < 0.002 and painted.surface == surface then return false end
    painted = {part = part, night = night, surface = surface, more = more}
    if ue.valid(material) then
        local c, cover = letters.skin(part, night)
        ue.call(material, "SetVectorParameterValue", FName("TintColorAndOpacity"), {R = c[1] + more[1] / cover, G = c[2] + more[2] / cover, B = c[3] + more[3] / cover, A = cover})
    end
    if ue.valid(surface) then
        -- The material has no parameter for a colour, so its picture is one plain colour that is painted anew.
        local c = letters.surface(part)
        local color = {R = c[1], G = c[2], B = c[3], A = 1}
        if not ue.valid(library) then library = ue.object("/Script/Engine.Default__KismetRenderingLibrary") end
        if not ue.valid(target) then
            target = library and ue.result(library, "CreateRenderTarget2D", world, 8, 8, 3, color, false, false)
            if ue.valid(target) then
                keep.picture(world, target)
                painted.fresh = true
            end
        else ue.call(library, "ClearRenderTarget2D", world, target, color) end
        if ue.valid(target) and (painted.fresh or letters.wearing ~= surface) then
            ue.call(surface, "SetTextureParameterValue", FName("base_color"), target)
            letters.wearing = surface
        end
    end
    return true
end

function letters.state() return string.format("letters %.2f white, skins %d", shown or 0, #skins) end

letters.reset()
return letters
