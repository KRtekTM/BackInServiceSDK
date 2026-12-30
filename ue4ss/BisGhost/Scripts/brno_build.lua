-- The whole square from the pieces made by namesti-v2/skripty/vyvoz.py and balik.py.
-- A few sections are made in every frame, so the game keeps running meanwhile.
local brno, keep, shine = require("brno_place"), require("brno_keep"), require("brno_shine")
local easy, shade, fire, lamps = require("brno_easy"), require("brno_shade"), require("brno_show"), require("brno_lamps")
local letters, glow, egg = require("brno_letters"), require("brno_glow"), require("brno_egg")
local seen, burst, sky = require("brno_seen"), require("brno_burst"), require("brno_sky")
local namesti = {actors = {}, materials = {}, log = {}, sections = 0}
local IDENTITY = {Rotation = {X = 0, Y = 0, Z = 0, W = 1}, Translation = {X = 0, Y = 0, Z = 0}, Scale3D = {X = 1, Y = 1, Z = 1}}
local PARENT = "/Game/60sLivingRoom/Materials/M_Master.M_Master"
local GLOW = "/Engine/EngineMaterials/Widget3DPassThrough_Opaque.Widget3DPassThrough_Opaque"
-- The pass-through material of the engine glows in the dark; only the opaque one is
-- mirrored in the wet paving.
-- The windows of the Ečs train.
local GLASS = "/Game/Hyper/ResourcePack/props/Light_Bulb/material/M_ECS_OKNA_SKLA_GLASS.M_ECS_OKNA_SKLA_GLASS"
local NAMES = {"base_color", "Normal", "OccRoughMetal"}
namesti.frame_s = 0.008        -- of every frame while the square is being made
local textures, looks = {}, nil
-- How strongly the shining things shine; to be tuned in the game.
namesti.glow_day, namesti.glow_night = 1, 0.35
-- By night the eyes are used to the dark: what is large would be a white patch.
namesti.softer = {voz_vlocka = 0.6, voz_zarovky = 1.6, voz_hadice = 0.8, omega_sviti = 0.42, interiery = 0.75, vejce_cervene = 0.6, vejce_bile = 0.5}
-- The paving is wet by night, as a roughness picture.
namesti.wet = {dlazba = "o_004_000", kostka = "o_004_000", zula = "o_024_000", zulas = "o_024_000"}
namesti.switched, namesti.dark = {}, false

-- Metals, wood and rubber of the game itself instead of our plain colors. ``wide`` is
-- how many metres one picture covers in our own coordinates (they are in thirds).
local STEEL, DARK = "/Game/Megascans/Surfaces/Parkerized_Steel_sglfedgc/MI_Parkerized_Steel_sglfedgc_2K", "/Game/GEN3/STANICE/DEJV/vestibull/TMAVY_KOV"
local BRUSHED = "/Game/Hyper/ResourcePack/Tileable_Materials/Metal_Steel_Brushed/M_Metal_Brushed_Steel1"
local PLASTIC = "/Game/Megascans/Surfaces/Scratched_Polypropylene_Plastic_schbehmp/MI_Scratched_Polypropylene_Plastic_schbehmp_2K"
local RUBBER, CHROME = "/Game/Vehicle/Hydrodyne_III/Hydro_Rubber", "/Game/StarterContent/Materials/M_Metal_Chrome"
local WOOD = "/Game/GEN3/STANICE/DEJV/props/lavicka/M_DEJV_LAVICKA_DREVO"
namesti.game = {
    truss = BRUSHED, hlinik = BRUSHED, nerez = CHROME, ocel = STEEL, pozink = "/Game/StarterContent/Materials/M_Metal_Brushed_Nickel",
    lampa_stozar = STEEL, lampa_hlava = DARK, girlanda_ram = BRUSHED, voz_ram = BRUSHED, litina = DARK, mozdir = DARK, svetlo_telo = DARK, stanek_ram = STEEL,
    repro_skrin = PLASTIC, repro_mriz = DARK, pismena_bok = PLASTIC, hadice = RUBBER, kabel = RUBBER,
    prkno = WOOD, drevo = WOOD, plachta = "/Game/Construction_VOL1/Materials/Instances/MI_Tarp_01a",
    zast_kov = STEEL, kolo_bila = BRUSHED,
    beton = "/Game/Megascans/Surfaces/Concrete_Slab_sdvpbeka/MI_Concrete_Slab_sdvpbeka_2K",
    pasaz_ram = DARK,
}
namesti.game_uv = 3
local own = {}
-- The material of the game for this name, or nil: then ours is used.
local function of_game(name)
    local path = namesti.game[name]
    if easy.OWN[name] and easy.any() then return nil end
    if not path or own[path] == false then return nil end
    if brno.valid(own[path]) then return own[path] end
    if not path:find(".", 1, true) then path = path .. "." .. path:match("[^/]+$") end
    local object = StaticFindObject(path)
    if not brno.valid(object) then
        LoadAsset(path)
        object = StaticFindObject(path)
    end
    own[namesti.game[name]] = brno.valid(object) and object or false
    if not brno.valid(object) then
        namesti.log[#namesti.log + 1] = "not in this game: " .. path
        return nil
    end
    return object
end

local function find(path)
    local object = StaticFindObject(path)
    if not brno.valid(object) then
        LoadAsset(path)
        object = StaticFindObject(path)
    end
    assert(brno.valid(object), "missing " .. path)
    return object
end

local function world() return assert(brno.player()):GetWorld() end

-- Those of the light variant are only the large ones, half as wide and high. Its own pieces
-- can bring a picture of their own, like the palette with more colours.
local SET = "lehce/"
local set               -- see own_pieces()
local function file_of(name)
    local file = name:find(".", 1, true) and name or name .. ".png"
    local own = set and io.open(brno.folder .. SET .. file, "rb")
    if own then
        own:close()
        return SET .. file
    end
    local small = easy.on.pictures and io.open(brno.folder .. "pictures-lehce/" .. file, "rb")
    if not small then return "pictures/" .. file end
    small:close()
    return "pictures-lehce/" .. file
end
local function picture(name)
    if not brno.valid(textures[name]) then
        textures[name] = find("/Script/Engine.Default__KismetRenderingLibrary"):ImportFileAsTexture2D(world(), brno.folder .. file_of(name))
        assert(brno.valid(textures[name]), "no picture " .. name)
    end
    return textures[name]
end

-- The letters are always the same lit surface, as mat as paper; what shines is a skin on it.
local function all_looks()
    if not looks then
        looks = brno.data("materialy")
        local own = looks[letters.LOOK]
        if own then looks[letters.LOOK] = {day = {own.day[1], own.day[2], "o_085_000", own.day[4], own.day[5]}} end
        for name, gray in pairs(easy.any() and easy.OWN or {}) do
            local both = looks[name]
            if both then looks[name] = {day = {gray, both.day[2], both.day[3], both.day[4], both.day[5]}} end
        end
    end
    return looks
end

-- How strongly something that shines by itself does so now.
local function tint_of(name)
    return (namesti.dark and namesti.glow_night * (namesti.softer[name] or 1) or namesti.glow_day) * (name == "lampa_sviti" and lamps.dim or 1)
end

-- A material by day and another one by night, both kept while the square stands.
local function material(component, section, name)
    all_looks()
    local ready = of_game(name)
    if ready then component:SetMaterial(section, ready) return end
    local both = assert(looks[name], "no look " .. name)
    local wet = namesti.wet[name]
    if wet and not both.night then
        local d = both.day
        both.night = {d[1], d[2], wet, d[4], d[5]}
    end
    local dark = namesti.dark and both.night ~= nil
    if egg.PARTS[name] then dark = egg.glows(namesti.dark == true) end
    local key = dark and name .. "/night" or name
    local known = namesti.materials[key]
    if known and brno.valid(known) then component:SetMaterial(section, known) return end
    local look = dark and both.night or both.day
    local kind = look[4]
    if kind == "sklo" then component:SetMaterial(section, find(GLASS)) return end
    local item = component:CreateDynamicMaterialInstance(section, find(kind == "sviti" and GLOW or PARENT), FName("None"))
    if kind == "pevny" then
        for slot = 1, 3 do item:SetTextureParameterValue(FName(NAMES[slot]), picture(look[slot])) end
    else
        item:SetTextureParameterValue(FName("SlateUI"), picture(look[1]))
        local c, g = look[5], tint_of(name)
        item:SetVectorParameterValue(FName("TintColorAndOpacity"), {R = c[1] * g, G = c[2] * g, B = c[3] * g, A = 1})
    end
    namesti.materials[key] = item
    keep.material(world(), item)
end

local function spawn(kind)
    local o = brno.origin
    local actor = world():SpawnActor(find("/Script/Engine.StaticMeshActor"), {X = o.x, Y = o.y, Z = o.z}, {Pitch = 0, Yaw = 0, Roll = 0})
    assert(brno.valid(actor), "no actor")
    actor.RootComponent:SetMobility(2)
    local component = actor:AddComponentByClass(find("/Script/ProceduralMeshComponent.ProceduralMeshComponent"), false, IDENTITY, false)
    assert(brno.valid(component), "no component")
    namesti.actors[#namesti.actors + 1] = {kind = kind, actor = actor, component = component}
    return actor, component
end

local function width_of(name) return of_game(name) and not name:find("^pasaz") and namesti.game_uv or 1 end
local function empty(name, corners) return {m = name, t = corners, vertices = {}, normals = {}, uvs = {}, tangents = {}, wide = width_of(name)} end
local function tangent(nx, ny)
    local flat = math.sqrt(nx * nx + ny * ny)
    return {TangentX = flat > 0.5 and {X = ny / flat, Y = -nx / flat, Z = 0} or {X = 1, Y = 0, Z = 0}, bFlipTangentY = false}
end
local function point(mesh, n, x, y, z, nx, ny, nz, s, t)
    mesh.vertices[n] = {X = x, Y = y, Z = z}
    mesh.normals[n] = {X = nx, Y = ny, Z = nz}
    mesh.uvs[n] = {X = s * mesh.wide, Y = t * mesh.wide}
    mesh.tangents[n] = tangent(nx, ny)
end
local function show(component, index, mesh)
    component:CreateMeshSection_LinearColor(index, mesh.vertices, mesh.t, mesh.normals, mesh.uvs, {}, {}, {}, {}, mesh.tangents, false, false)
    material(component, index, mesh.m)
    if looks[mesh.m].night then namesti.switched[#namesti.switched + 1] = {component = component, section = index, name = mesh.m} end
end
local function visible(component, index, data)
    local v, mesh = data.v, empty(data.m, data.t)
    for i = 1, #v, 8 do point(mesh, (i + 7) // 8, v[i], v[i + 1], v[i + 2], v[i + 3], v[i + 4], v[i + 5], v[i + 6], v[i + 7]) end
    show(component, index, mesh)
end

-- One actor from pieces of our own, for what moves by itself (brno_moving.lua).
function namesti.model(kind, parts)
    local actor, component = spawn(kind)
    component:SetCollisionEnabled(0)
    for index, data in ipairs(parts) do visible(component, index - 1, data) end
    return actor, component
end

-- What is being made: the names left, then the open piece and its next section.
-- The functions of the game cannot be called from inside a coroutine, so the work
-- goes step by step from the main state.
local work
local function finish(one)
    if one.solid then
        one.component:SetVisibility(false, false)
        one.component:SetCollisionEnabled(3)
        one.actor:SetActorEnableCollision(true)
    end
    namesti.log[#namesti.log + 1] = string.format("%s read=%.0f longest=%.0f all=%.0f ms", one.name, 1000 * one.read, 1000 * one.longest, 1000 * (os.clock() - one.began))
end

-- The pieces are files of sections: name, counts and range of the UV, then 16 bytes
-- for a point (place in tenths of a cm, normal, UV) and two for a corner of a triangle.
-- See useky() in vyvoz.py. Only one section is read at a time, and a big one is
-- taken apart in several frames.
local SLICE = 400
-- Most points look the same few ways, so one table of a direction serves them all.
local normals, tangents = {}, {}
local SMOOTH = "n_ploche"       -- a picture without any bumps needs no tangents, and they are dear
local function bumpy(name)
    local look = all_looks()[name]
    return not look or of_game(name) ~= nil or look.day[2] ~= SMOOTH or look.night ~= nil and look.night[2] ~= SMOOTH
end
-- ``keep`` says how many points and corners of the twigs are enough for the light variant.
-- The second result is the rest of them, only when it is to be measured.
local function next_section(file, keep)
    local size = file:read(1)
    if not size then return nil end
    local name = file:read(size:byte())
    local count, corners, u0, du, v0, dv = string.unpack("<I4I4ffff", file:read(24))
    local points, triangles, rest = file:read(count * 16), file:read(corners * 2), nil
    local function section(count, corners, points, triangles, first)
        return {mesh = empty(name, {}), bumpy = bumpy(name), count = count, corners = corners, points = points, triangles = triangles, first = first,
            done = 0, u0 = u0, du = du / 65535, v0 = v0, dv = dv / 65535}
    end
    if keep and (easy.on.branches or easy.split) then
        if easy.split then rest = section(count - keep[1], corners - keep[2], points:sub(keep[1] * 16 + 1), triangles:sub(keep[2] * 2 + 1), keep[1]) end
        count, corners = keep[1], keep[2]
    end
    return section(count, corners, points, triangles, 0), rest
end

-- One slice of the open section; true when it can be shown.
local function take_apart(open)
    local mesh, unpack = open.mesh, string.unpack
    if open.done < open.count then
        local last = math.min(open.count, open.done + SLICE)
        local at = open.done * 16 + 1
        local vertices, directions, uvs, sides = mesh.vertices, mesh.normals, mesh.uvs, mesh.tangents
        local u0, v0, du, dv = open.u0 * mesh.wide, open.v0 * mesh.wide, open.du * mesh.wide, open.dv * mesh.wide
        for n = open.done + 1, last do
            local x, y, z, key, s, t
            x, y, z, key, s, t, at = unpack("<i3i3i3I3I2I2", open.points, at)
            local normal = normals[key]
            if not normal then
                local nx, ny, nz = unpack("bbb", open.points, at - 7)
                normal = {X = nx / 127, Y = ny / 127, Z = nz / 127}
                normals[key], tangents[key] = normal, tangent(normal.X, normal.Y)
            end
            vertices[n] = {X = x / 10, Y = y / 10, Z = z / 10}
            directions[n] = normal
            uvs[n] = {X = u0 + s * du, Y = v0 + t * dv}
            if open.bumpy then sides[n] = tangents[key] end
        end
        open.done = last
        return false
    end
    local first = #mesh.t
    local last, at = math.min(open.corners, first + SLICE * 6), first * 2 + 1
    for index = first + 1, last do mesh.t[index], at = unpack("<I2", open.triangles, at) end
    if open.first > 0 then for index = first + 1, last do mesh.t[index] = mesh.t[index] - open.first end end
    return last == open.corners
end

-- The sun draws everything that throws a shadow up to four times more. What lies flat on
-- a wall or on the ground, glows or is too thin to be missed goes to a part without one.
local SHADELESS = {"^ram", "^sklo", "zarovk", "^svet", "^neon", "^plakaty_", "^interiery$", "^maso$", "^girlanda", "^dlazba", "^kolejnice", "^spara", "^drat", "^voz_drat", "^kabel", "^zlabek",
    "^led_", "^banka_", "^zaclona", "^lampa_sviti", "^chlup", "_uvnitr$", "_rub$", "^obklad", "^zlato", "^chv2$",
    "^vetvicky", "^strom_drat", "^vuz_[bcimsvtz]", "^vuz_kot", "^vuz_podv", "^vuz_disk_[lk]", "^vuz_det"}
local shadeless = {}
function namesti.shadeless(name)
    if shadeless[name] == nil then
        shadeless[name] = false
        for _, pattern in ipairs(SHADELESS) do if name:find(pattern) then shadeless[name] = true end end
    end
    return shadeless[name]
end

-- The light variant can have pieces of its own, in the folder ``lehce``: dily.lua with their
-- names and stiny.lua with what throws a shadow: a piece without what is thin or small in
-- it, a look, or "piece/look". A piece
-- called stin_... is not seen, it only throws one. What one walks on is always that of the
-- full variant. ``set`` is nil when there are none, or when the savings are measured apart.
namesti.own = true          -- off only for measuring the light variant without them
local function own_pieces()
    if not (namesti.own and easy.any() and not easy.split) then return nil end
    local file = io.open(brno.folder .. SET .. "dily.lua", "rb")
    if not file then return nil end
    file:close()
    local ok, names, dark = pcall(function() return brno.data(SET .. "dily"), brno.data(SET .. "stiny") end)
    if not ok then
        namesti.log[#namesti.log + 1] = "ERROR light pieces " .. tostring(names)
        return nil
    end
    local own = {names = {"kolize"}, casts = {}}
    for _, name in ipairs(names) do if name ~= "kolize" then own.names[#own.names + 1] = name end end
    for _, name in ipairs(dark) do own.casts[name] = true end
    -- The rest of the twigs of every tree, a piece for each; see trees().
    local found, twigs = pcall(brno.data, SET .. "dily_vetve")
    own.trees = {}
    for _, tree in ipairs(found and type(twigs) == "table" and twigs or {}) do
        local piece = io.open(brno.folder .. SET .. tree[1] .. ".bin", "rb")
        if piece then
            piece:close()
            own.names[#own.names + 1], own.trees[#own.trees + 1] = tree[1], {name = tree[1], x = tree[2], y = tree[3]}
        end
    end
    return own
end
local function only_shadow(one) return set ~= nil and one.name:find("^stin_") ~= nil end

-- The part of the open piece for this material: the component and its next free section.
local function part_of(one, name)
    local key = namesti.shadeless(name) and "bare" or "main"
    -- The ball by the fountain must not stand in its own light; by day it throws a shadow.
    if not set and name:find("^vejce_") then key = "ball" end
    if set then
        local casts = only_shadow(one) or set.casts[one.name] and key == "main" and not easy.bare(one.name, name) or set.casts[name] or set.casts[one.name .. "/" .. name]
        key = casts and "main" or "bare"
    elseif key == "main" and (easy.on.shadows or easy.split) and easy.bare(one.name, name) then key = easy.split and "apart" or "bare" end
    local part = one[key]
    if not part then
        part = {count = 0, component = one.component}
        -- The light variant has many small pieces, most of them without a shadow: the first part of
        -- a piece takes the component that is already there, so none stays empty.
        local free = set and not one.taken
        one.taken = true
        if free then
            if key ~= "main" then part.component:SetCastShadow(false) end
        elseif key ~= "main" or set then
            local _, component = spawn(one.name)
            if namesti.stands() then component:SetMobility(1) end
            component:SetCollisionEnabled(0)
            component:SetCastShadow(key == "main" or key == "apart" or key == "ball" and not namesti.dark)
            if key == "ball" then namesti.ball = component end
            part.component = component
        end
        one[key] = part
    end
    part.count = part.count + 1
    return part.component, part.count - 1
end

local function step()
    local one = work.piece
    if not one then
        local name = work.names[work.at]
        if not name then
            namesti.done = true
            normals, tangents = {}, {}
            namesti.log[#namesti.log + 1] = string.format("DONE %.1f s, %d sections", os.clock() - work.began, namesti.sections)
            return true
        end
        work.at = work.at + 1
        local began = os.clock()
        one = {name = name, began = began, index = 0, longest = 0, solid = name == "kolize"}
        if one.solid then one.parts = brno.data(name) else one.file = assert(io.open(brno.folder .. (set and SET or "") .. name .. ".bin", "rb")) end
        one.read = os.clock() - began
        work.piece = one
        return true
    end
    if not one.actor then
        one.actor, one.component = spawn(one.name)
        if not one.solid and namesti.stands() then one.component:SetMobility(1) end
        if one.solid then one.component:SetCollisionProfileName(FName("BlockAll"), true) else one.component:SetCollisionEnabled(0) end
        if only_shadow(one) then
            one.component:SetCastHiddenShadow(true)
            one.component:SetVisibility(false, false)
        end
        return false
    end
    if one.open then
        if not take_apart(one.open) then return false end
        -- Handing it over is the dear part, so it has a frame of its own.
        if one.open.count > SLICE and not one.open.rested then
            one.open.rested = true
            return true
        end
        local began = os.clock()
        local component, section = part_of(one, one.open.mesh.m)
        show(component, section, one.open.mesh)
        if easy.split then namesti.made[#namesti.made + 1] = {piece = one.name, name = one.open.mesh.m, component = component, section = section, apart = one.apart and one.apart.component == component, rest = one.open.first > 0} end
        local light = looks[one.open.mesh.m] and looks[one.open.mesh.m].zare
        if light then
            shine.add(world(), one.open.mesh.m, light, one.open.mesh, function()
                local _, skin = spawn(one.name)
                skin:SetCollisionEnabled(0)
                skin:SetCastShadow(false)
                return skin
            end, picture)
        end
        if one.open.mesh.m == letters.LOOK then
            letters.add(world(), one.open.mesh, shine.skin(one.open.mesh), function()
                local _, skin = spawn(one.name)
                skin:SetCollisionEnabled(0)
                skin:SetCastShadow(false)
                return skin
            end, picture)
        end
        if egg.BODY[one.open.mesh.m] then
            egg.add(world(), one.open.mesh.m, one.open.mesh, shine.skin(one.open.mesh), function()
                local _, skin = spawn(one.name)
                skin:SetCollisionEnabled(0)
                skin:SetCastShadow(false)
                return skin
            end, picture)
        end
        one.longest = math.max(one.longest, os.clock() - began)
        namesti.sections = namesti.sections + 1
        local big = one.open.count > SLICE
        one.open, one.rest = one.rest, nil
        return big
    end
    one.index = one.index + 1
    local began = os.clock()
    local data
    if one.file then
        namesti.twigs = namesti.twigs or set and {} or brno.data("lehce")
        data, one.rest = next_section(one.file, namesti.twigs[one.name .. "/" .. one.index])
    else data = one.parts[one.index] end
    if data and one.file then
        one.open = data
        return false
    end
    if not data then
        if one.file then one.file:close() end
        finish(one)
        work.piece = nil
        return true
    end
    local points = {}
    for i = 1, #data.p, 3 do points[#points + 1] = {X = data.p[i], Y = data.p[i + 1], Z = data.p[i + 2]} end
    one.component:CreateMeshSection_LinearColor(one.index - 1, points, data.t, {}, {}, {}, {}, {}, {}, {}, true, false)
    one.parts[one.index] = false
    namesti.sections = namesti.sections + 1
    one.longest = math.max(one.longest, os.clock() - began)
    return false
end

-- Seconds since midnight in the game.
function namesti.seconds()
    if not brno.valid(namesti.clock) then namesti.clock = FindFirstOf("GLOBAL_TIME_C") end
    local ok, ticks = pcall(function() return namesti.clock["Current Time"].Ticks end)
    return ok and type(ticks) == "number" and ticks / 1e7 % 86400 or nil
end

-- Day or night: true, false, or "auto" by the clock of the game.
-- The sky of the game is light from about 6:45 and darkens around 18:00.
namesti.mode, namesti.SUNRISE, namesti.SUNSET = "auto", 6.75 * 3600, 17.25 * 3600
local function should_be_dark()
    if namesti.mode ~= "auto" then return namesti.mode end
    local now = namesti.seconds()
    if not now then return namesti.dark end
    return now < namesti.SUNRISE or now > namesti.SUNSET
end

-- Everything that looks different by night, a few sections in a frame.
local changing
function namesti.changing() return changing ~= nil end
local function relight()
    local ends = os.clock() + 0.004
    repeat
        local item = namesti.switched[changing]
        if not item then
            changing = nil
            if brno.valid(namesti.ball) then namesti.ball:SetCastShadow(not namesti.dark) end
            return
        end
        if brno.valid(item.component) then material(item.component, item.section, item.name) end
        changing = changing + 1
    until os.clock() >= ends
end

local trees
-- Every lamp has its own light that stays where it is and shines however far the
-- player stands. No shadows; a few are made in a frame. How they shine is in brno_lamps.lua.
-- The shadow of a piece that says it never moves is kept by the game for the lights that stay
-- where they are; otherwise it is drawn again for each of them in every frame. Decided when
-- the pieces are made: on together with the shadows (brno_shade.lua, brno_show.lua).
namesti.still = false
function namesti.stands() return namesti.still or glow.SHADOWS and not easy.any() or shade.count() > 0 or not easy.any() and (fire.LIGHT_SHADOWS or 0) > 0 end
local PER_FRAME = 6
local places, lights
-- In the light variant a hanging lamp shines also for those that are this near to it, which
-- is about every other one.
local SHARED_CM = 1400
local function alone(places)
    local kept, masts = {}, {}
    for _, lamp in ipairs(places) do
        if lamp.k == "visuta" then
            for _, other in ipairs(kept) do lamp.spare = lamp.spare or (lamp.x - other.x) ^ 2 + (lamp.y - other.y) ^ 2 < SHARED_CM ^ 2 end
            if not lamp.spare then kept[#kept + 1] = lamp end
        elseif lamp.k == "stozar" then
            -- Two heads on one mast shine as one light between them.
            for _, other in ipairs(masts) do
                if (lamp.x - other.x) ^ 2 + (lamp.y - other.y) ^ 2 < 400 ^ 2 then
                    lamp.spare, other.both = true, {x = (lamp.x + other.x) / 2, y = (lamp.y + other.y) / 2, z = (lamp.z + other.z) / 2}
                end
            end
            if not lamp.spare then masts[#masts + 1] = lamp end
        elseif easy.WITHOUT[lamp.k] then lamp.spare = true end
    end
end
-- The letters have their light in brno_glow.lua; where no lamp reaches comes a dim one without a body.
local function all_lamps()
    local list = {}
    for _, lamp in ipairs(brno.data("svetla")) do if lamp.k ~= "pismena" then list[#list + 1] = lamp end end
    for _, lamp in ipairs(lamps.BETWEEN) do list[#list + 1] = lamp end
    -- Which way each of them is turned so that it does not shine behind the houses.
    local ok, ways = pcall(brno.data, "smery")
    for _, lamp in ipairs(list) do
        local way = ok and ways[lamp.x .. " " .. lamp.y] or {}
        lamp.aim, lamp.aim_easy = way.full, way.easy
    end
    return list
end
-- ``level`` is less than one while a lamp that lights nothing the player can see goes out or comes back.
local function show_lamp(light)
    local on = light.on and light.level > 0
    if light.seen == on then return end
    light.seen = on
    if brno.valid(light.component) then light.component:SetVisibility(on, false) end
    if brno.valid(light.main) then light.main:SetVisibility(on, false) end
end
local function power_lamp(light)
    if brno.valid(light.component) then light.component:SetIntensity(light.level * lamps.power(light.lamp, light.main and "fill" or "whole")) end
    if brno.valid(light.main) then light.main:SetIntensity(light.level * lamps.power(light.lamp, "main")) end
end
-- One light, or two when the lamp has a main one.
local function dress(light)
    local lamp = light.lamp
    local parted = lamps.parted(lamp)
    if parted and not brno.valid(light.main) then light.main_actor, light.main = lamps.make(world(), brno.origin, lamp, "main") end
    if not parted and light.main_actor then
        if brno.valid(light.main_actor) then light.main_actor:K2_DestroyActor() end
        light.main_actor, light.main = nil, nil
    end
    local role = light.main and "fill" or "whole"
    if light.kind ~= lamps.kind(lamp, role) then
        local actor, component = lamps.make(world(), brno.origin, lamp, role)
        if not actor then return end
        if brno.valid(light.actor) then light.actor:K2_DestroyActor() end
        light.actor, light.component, light.kind = actor, component, lamps.kind(lamp, role)
    end
    lamps.dress(light.component, lamp, role)
    if lamp.both then
        lamps.move(light.actor, brno.origin, lamp, role)
    end
    if light.main then
        lamps.dress(light.main, lamp, "main")
    end
    light.level = 1
    if not easy.save.lamps or seen.needed(lamp) then light.unseen = nil else light.unseen, light.level = true, 0 end
    light.seen = nil
    show_lamp(light)
end
local dressed
local function lit()
    if not places then
        places = all_lamps()
        alone(places)
    end
    lights = lights or {}
    -- A switch was turned: everything back to plain lamps first, then all of them anew.
    local anew = dressed ~= lamps.state()
    if anew then
        shade.release()
        dressed = lamps.state()
    end
    local made = 0
    for index, lamp in ipairs(places) do
        local light = lights[index]
        local on = namesti.dark or lamp.k == "pasaz"      -- in the passage they shine by day too
        if easy.on.lamps and lamp.spare or not lamps.wanted(lamp) then on = false end
        if on and not (light and brno.valid(light.actor)) and made < PER_FRAME then
            made = made + 1
            local actor, component = lamps.make(world(), brno.origin, lamp, "whole")
            if not actor then return end
            if light and brno.valid(light.main_actor) then light.main_actor:K2_DestroyActor() end
            light = {actor = actor, component = component, lamp = lamp, kind = lamps.kind(lamp, "whole"), on = true}
            dress(light)
            lights[index] = light
        elseif anew and light and brno.valid(light.component) then dress(light) end
        if light and light.on ~= on and brno.valid(light.component) then
            light.on = on
            show_lamp(light)
        end
    end
end
function namesti.lights() return lights or {} end

-- The lamps, and their heads, when they are turned down for the fireworks. Those with a shadow
-- (brno_shade.lua) get their share right after this.
local dimmed, HEAD = 1, "lampa_sviti/night"
local function turn_down()
    if dimmed == lamps.dim then return end
    dimmed = lamps.dim
    for _, light in pairs(lights or {}) do
        if lamps.street(light.lamp) then power_lamp(light) end
    end
    local head, look = namesti.materials[HEAD], all_looks()["lampa_sviti"]
    if brno.valid(head) and look and look.night then
        local c, g = look.night[5], tint_of("lampa_sviti")
        head:SetVectorParameterValue(FName("TintColorAndOpacity"), {R = c[1] * g, G = c[2] * g, B = c[3] * g, A = 1})
    end
end

-- Lamps that light nothing the player can see go out, those he may see soon come back: squares
-- away from it, so he never sees them change. One with a shadow waits until it has none.
local LEVEL_S, saving, level_at = 0.7, nil, nil
local function unseen()
    local _, pawn = brno.player()
    local at, o = pawn and pawn:K2_GetActorLocation(), brno.origin
    if not at or not lights then return end
    local now = os.clock()
    local step = math.max(0, math.min(0.1, now - (level_at or now))) / LEVEL_S
    level_at = now
    if seen.move(at.X - o.x, at.Y - o.y) or saving ~= easy.save.lamps then
        saving = easy.save.lamps
        for _, light in pairs(lights) do light.unseen = saving and not seen.needed(light.lamp) or nil end
    end
    local twinned
    for _, light in pairs(lights) do
        local wanted = light.unseen and 0 or 1
        if light.level ~= wanted then
            if not twinned then
                twinned = {}
                for _, twin in ipairs(shade.lamps()) do twinned[twin.light] = true end
            end
            if not twinned[light] then
                light.level = wanted == 1 and math.min(1, light.level + step) or math.max(0, light.level - step)
                power_lamp(light)
                show_lamp(light)
            end
        end
    end
end
-- How many lamps are out because of that, for the state and the measuring.
function namesti.unseen()
    local count = 0
    for _, light in pairs(lights or {}) do if light.on and light.level == 0 then count = count + 1 end end
    return count
end

local flashed = {}              -- what was added to which look the last time
-- The front of the Omega house drifts lazily from one color to the next.
local HUES, STAY_S = {{0.03, 0.24, 1.5}, {0.30, 0.08, 1.5}, {0.9, 0.06, 0.9}, {0.30, 0.08, 1.5}, {0.03, 0.8, 1.2}, {0.03, 1.1, 0.45}}, 20
local more = {}                 -- what the fireworks add to each surface (brno_burst.lua)
local function hue(seconds)
    local item = namesti.materials["omega_sviti/night"]
    if not item or not brno.valid(item) then return end
    local at = seconds / STAY_S % #HUES
    local index, part = math.floor(at), at % 1
    part = part * part * (3 - 2 * part)
    local a, b, g = HUES[index + 1], HUES[(index + 1) % #HUES + 1], namesti.glow_night * namesti.softer.omega_sviti
    local c = {}
    for n = 1, 3 do c[n] = a[n] + (b[n] - a[n]) * part end
    local add = more.omega or burst.NOTHING
    item:SetVectorParameterValue(FName("TintColorAndOpacity"), {R = g * c[1] + add[1], G = g * c[2] + add[2], B = g * c[3] + add[3], A = 1})
    glow.front(c)
end

-- What shines by itself gets the light of the fireworks too, by its own shine. Nothing is told to the
-- game while there is none.
local function flashes()
    local lights, reach = sky.lit(brno.origin)
    more = namesti.dark and burst.all(lights, reach) or {}
    for name, surface in pairs(burst.LOOKS) do
        local item, add = namesti.materials[name .. "/night"], more[surface] or burst.NOTHING
        if (flashed[name] or burst.NOTHING) ~= add and item and brno.valid(item) then
            flashed[name] = add
            local c, g = all_looks()[name].night[5], tint_of(name)
            item:SetVectorParameterValue(FName("TintColorAndOpacity"), {R = c[1] * g + add[1], G = c[2] * g + add[2], B = c[3] * g + add[3], A = 1})
        end
    end
end

-- The egg on the fountain: its look comes from brno_note.lua.
local RED_OF = {vejce_bile = "vejce_cervene", chlup_bily = "chlup_cerveny"}
local WHITE_OF = {vejce_cervene = "vejce_bile", chlup_cerveny = "chlup_bily"}
local function egg_colors(name)
    local pair = {}
    for n, look in ipairs({RED_OF[name] or name, WHITE_OF[name] or name}) do
        local c, g = all_looks()[look].night[5], namesti.glow_night * (namesti.softer[look] or 1)
        pair[n] = {c[1] * g, c[2] * g, c[3] * g}
    end
    return pair
end
local function ball()
    local dark = namesti.dark == true
    egg.follow(os.clock())
    if egg.turned(dark) then
        for _, item in ipairs(namesti.switched) do
            if egg.PARTS[item.name] and brno.valid(item.component) then material(item.component, item.section, item.name) end
        end
    end
    egg.paint(namesti.materials, egg_colors, dark, more.ball_red, more.ball_white)
end

-- The letters BRNO and the light that shining things throw around. The letters change in every
-- frame as long as somebody is near enough to see it.
local FAR_CM = 12000
local function shining(frame)
    local _, pawn = brno.player()
    local at, o = pawn and pawn:K2_GetActorLocation(), brno.origin
    if not at then return end
    local now, seconds = os.clock(), namesti.room_seconds and namesti.room_seconds() or namesti.seconds() or 0
    local eye = {x = at.X - o.x, y = at.Y - o.y}
    local part, night = letters.follow(seconds, now), letters.night(seconds)
    if namesti.mode ~= "auto" then night = namesti.dark and 1 or 0 end
    if frame % 4 == 0 or eye.x ^ 2 + eye.y ^ 2 < FAR_CM ^ 2 then letters.paint(world(), namesti.materials[letters.LOOK], part, night, more.letters) end
    glow.tick(world(), o, brno.folder, {eye = eye, dark = namesti.dark == true, night = night, part = part}, now)
end

-- The game asks for reflections that are switched off in it. By night the square has
-- its own, from what is seen on the screen; they take about 2 ms.
local mirror, mirror_quality
local function mirrors()
    local quality = easy.on.mirrors and not easy.back.mirrors and easy.MIRRORS or easy.MIRRORS_FULL
    if namesti.dark and not brno.valid(mirror) then
        local o = brno.origin
        mirror = world():SpawnActor(find("/Script/Engine.PostProcessVolume"), {X = o.x, Y = o.y, Z = o.z}, {Pitch = 0, Yaw = 0, Roll = 0})
        if not brno.valid(mirror) then mirror = nil return end
        mirror.bUnbound, mirror.Priority = true, 50
        local s = mirror.Settings
        s.bOverride_ReflectionMethod, s.ReflectionMethod = true, 2
        s.bOverride_ScreenSpaceReflectionIntensity, s.ScreenSpaceReflectionIntensity = true, 100
        s.bOverride_ScreenSpaceReflectionQuality, s.ScreenSpaceReflectionQuality = true, quality
        mirror_quality = quality
        -- Bounced light from what is on the screen; of unknown price, only for measuring.
        if namesti.bounce then s.bOverride_DynamicGlobalIlluminationMethod, s.DynamicGlobalIlluminationMethod = true, 2 end
        s.bOverride_ScreenSpaceReflectionMaxRoughness, s.ScreenSpaceReflectionMaxRoughness = true, 0.5
    end
    if brno.valid(mirror) and mirror_quality ~= quality then
        mirror.Settings.ScreenSpaceReflectionQuality, mirror_quality = quality, quality
    end
    if brno.valid(mirror) and mirror.bEnabled ~= namesti.dark then mirror.bEnabled = namesti.dark end
end

local function shades()
    local _, pawn = brno.player()
    if not pawn or not lights then return end
    local at, o = pawn:K2_GetActorLocation(), brno.origin
    if not at then return end
    shade.tick(world(), o, lights, {x = at.X - o.x, y = at.Y - o.y}, os.clock())
end

-- In the light variant the trees have fewer twigs, all of them only near to the player.
namesti.TREE_CM, namesti.TREE_AWAY_CM = 2000, 2300
function trees()
    if not set or #(set.trees or {}) == 0 then return end
    local _, pawn = brno.player()
    local at, o = pawn and pawn:K2_GetActorLocation(), brno.origin
    if not at then return end
    for _, tree in ipairs(set.trees) do
        local away = math.sqrt((at.X - o.x - tree.x) ^ 2 + (at.Y - o.y - tree.y) ^ 2)
        local near = away < (tree.near and namesti.TREE_AWAY_CM or namesti.TREE_CM)
        if near ~= tree.near then
            tree.near = near
            for _, item in ipairs(namesti.actors) do
                if item.kind == tree.name and brno.valid(item.actor) then item.actor:SetActorHiddenInGame(not near) end
            end
        end
    end
end

-- Runs all the time while the square stands: a little work ten times a second.
local frame = 0
local function live()
    frame = frame + 1
    if changing then relight() end
    if frame % 2 == 0 then lit() end
    turn_down()
    unseen()
    shades()
    trees()
    flashes()
    if (frame % 2 == 0 or more.omega and more.omega ~= burst.NOTHING) and namesti.dark then hue(namesti.room_seconds and namesti.room_seconds() or os.clock()) end
    ball()
    shining(frame)
    if frame % 30 == 0 then
        local dark = should_be_dark()
        if dark ~= namesti.dark and not changing then namesti.dark, changing = dark, 1 end
        shine.night(namesti.dark == true)
        mirrors()
    end
end

-- Others who want to work in every frame while the square stands.
namesti.also = {}

local function guarded(name, action)
    local ok, problem = xpcall(action, debug.traceback)
    if not ok and namesti.problems[name] ~= problem then
        namesti.problems[name] = problem
        namesti.log[#namesti.log + 1] = "ERROR " .. name .. " " .. tostring(problem)
    end
    return ok
end

-- Further than 10 km from the middle of the world the sun casts no shadows otherwise.
-- It is dear (2 ms, towards Prague 7 ms), so the square stands nearer.
local function octree(on)
    if math.max(math.abs(brno.origin.x), math.abs(brno.origin.y)) < 1000000 then on = true end
    pcall(function() StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"):ExecuteConsoleCommand(world(), "r.Shadow.UseOctreeForCulling " .. (on and 1 or 0), nil) end)
end

-- Prague is behind the houses, but its tunnels and trains are still drawn when the
-- player looks that way: 20 ms a frame instead of 12. So it is hidden while he is on
-- the square. Only what was visible is hidden, and only that is shown again.
local put_away
function namesti.prague(shown)
    if shown then
        for _, actor in ipairs(put_away or {}) do
            -- What the game threw away meanwhile can still look alive; one of them must not stop the rest.
            pcall(function() if brno.valid(actor) then actor:SetActorHiddenInGame(false) end end)
        end
        put_away = nil
        return
    end
    if put_away then return #put_away end
    put_away = {}
    local _, pawn = brno.player()
    local o, own = brno.origin, pawn and pawn:GetAddress()
    for _, actor in ipairs(FindAllOf("Actor") or {}) do
        if brno.valid(actor) and not actor.bHidden and actor:GetAddress() ~= own and brno.valid(actor.RootComponent) then
            local kind = actor:GetClass():GetFName():ToString()
            -- The figures of other players come and go by themselves.
            if kind ~= "SkeletalMeshActor" and not kind:find("Sky") and not kind:find("Weather") and not kind:lower():find("player") then
                local at = actor:K2_GetActorLocation()
                if math.abs(at.X - o.x) > 100000 or math.abs(at.Y - o.y) > 100000 then
                    actor:SetActorHiddenInGame(true)
                    put_away[#put_away + 1] = actor
                end
            end
        end
    end
    return #put_away
end

-- namesti.start({"kolize", "d021"}) or namesti.start() for everything.
function namesti.start(pieces)
    namesti.dark = should_be_dark()
    namesti.failed = nil
    namesti.log, namesti.problems, namesti.done, namesti.sections, namesti.switched, namesti.steps = {}, {}, false, 0, {}, 0
    namesti.made = {}
    set = not pieces and own_pieces() or nil
    work = {names = pieces or set and set.names or brno.data("dily"), at = 1, began = os.clock()}
    octree(false)
    namesti.frame = function()
        if namesti.done then
            if not namesti.here then return end
            guarded("live", live)
            for name, action in pairs(namesti.also) do guarded(name, action) end
            return
        end
        local ends, pause = os.clock() + namesti.frame_s, false
        repeat
            -- A square with a hole in it is not shown to anybody: the making ends here and the player stays in Prague.
            if not guarded("build", function() pause = step() end) then
                namesti.failed, namesti.frame = work.piece and work.piece.name or "?", nil
                return
            end
            namesti.steps = namesti.steps + 1
        until pause and namesti.frame_s < 0.02 or namesti.done or os.clock() >= ends
    end
    return "started"
end

function namesti.state() return (namesti.done and "done\n" or "working\n") .. table.concat(namesti.log, "\n") end

-- The engine has thrown everything away with the old world.
function namesti.reset()
    namesti.actors, namesti.materials, namesti.switched, namesti.also = {}, {}, {}, {}
    shine.reset()
    letters.reset()
    egg.reset()
    glow.reset()
    seen.reset()
    namesti.made, namesti.twigs, namesti.ball = {}, nil, nil
    namesti.frame, namesti.done, namesti.here, namesti.clock, put_away, mirror, lights = nil, false, false, nil, nil, nil, nil
    textures, own, looks, places, work, changing = {}, {}, nil, nil, nil, nil
end

-- What the game has thrown away meanwhile can still look alive; it must not stop the clearing.
local function away(actor) pcall(function() if brno.valid(actor) then actor:K2_DestroyActor() end end) end
function namesti.clear(kind)
    local kept = {}
    for _, item in ipairs(namesti.actors) do
        if kind and item.kind ~= kind then kept[#kept + 1] = item
        else away(item.actor) end
    end
    namesti.actors = kept
    if not kind then
        namesti.prague(true)
        away(mirror)
        mirror = nil
        namesti.frame, work, changing = nil, nil, nil
        octree(true)
        shade.release()
        glow.release()
        for _, light in pairs(lights or {}) do
            away(light.actor)
            away(light.main_actor)
        end
        lights, namesti.switched = nil, {}
        namesti.reset()
    end
end

return namesti
