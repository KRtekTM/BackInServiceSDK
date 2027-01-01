-- Kaprova street from the pieces made by vyvoz_kap.py (the same files as those of the square in
-- Brno, see brno_build.lua). It is made little by little while the player is at the station
-- and stays hidden until he goes up. One frame does only as much as ``frame_s`` allows.
-- The corridor under the street is made twice from the same files: under the street and, first of
-- all, in the station behind its hall.
local place, ue, asset = require("street_place"), require("ghost_unreal"), require("brno_asset")
local lamps = require("brno_lamps")
-- A keeper of our own: the one of Brno lets everything go together with the square.
local shared = package.loaded.brno_keep
package.loaded.brno_keep = nil
local keep = require("brno_keep")
package.loaded.brno_keep = shared
local build = {frame_s = 0.002}

local PARENT = "/Game/60sLivingRoom/Materials/M_Master.M_Master"
local GLOW = "/Engine/EngineMaterials/Widget3DPassThrough_Opaque.Widget3DPassThrough_Opaque"
-- The glass of the game was a gray chequerboard on the large windows, so ours is only a thin dark layer.
local GLASS = "/Engine/EngineMaterials/Widget3DPassThrough_Translucent.Widget3DPassThrough_Translucent"
local GLASS_TINT = {R = 0.02, G = 0.026, B = 0.03, A = 0.14}
local SLOTS = {"base_color", "Normal", "OccRoughMetal"}
local SMOOTH = "n_ploche"            -- a picture without bumps needs no tangents
local SLICE = 400                    -- points taken from a file at once
build.GLOW_DAY, build.GLOW_NIGHT = 1, 0.35
-- The trees of the depot, see mista.lua.
local TREES = {oak = "/Game/ASSETS/Hostivar/Foliage/ProTrees/NorthernRedOak/StaticMeshes/SM_Northern_Red_Oak_05",
    chestnut = "/Game/ASSETS/Hostivar/Foliage/Chestnuts_Pack/Meshes/SM_Chestnut_01_G"}
-- What is too thin, flat or far to be missed throws no shadow; in the light variant only the houses do.
local SHADELESS = {"^sklo", "^ipr", "^orto", "^okna_dal", "^mozaika", "^asfalt", "^znaceni", "^voda", "^ram", "^zaclona", "^zbozi", "^pismo", "^mriz", "^pol_s", "^strecha_d", "^zed_d", "^vnitrek", "^infobox", "^ram_ced", "^madlo", "^zarivka"}
local HOUSES = {"^bosaz", "^omitka", "^kamen", "^rimsa", "^hruby", "^tasky"}
local LAMP = {lampa = "stozar"}      -- the lamps of the street shine as those on the masts in Brno and in the depot
local CASTING = {lampa = true, chodba = true}       -- in the street their light must not come through a wall or the pavement

local STREET, STATION = "ulice", "stanice"
-- A rough copy of the hall of the game: under the street, where it is seen from the bend, and in the
-- station as long as the station itself is still being read from the disk.
local COPY = "nahrada"
-- What lies under the street is lit only by the lamps down there: neither the sun nor the lamps of the
-- street come through the pavement. So in the bend it looks the same as in the station.
local BELOW = {chodba = true, hala = true, esk = true}
-- In the station the corridor and the walls of the hall are lit by our lamps only as well. The yellow
-- light above the escalators of the game threw a sharp wedge on them. The lamp "hala" is the white one
-- of the game in the same place, once for our walls and once for the copy of the hall, which was dark
-- until the station was there. "esk" are the yellow ones above the escalators, only for the copy, which
-- has a channel of its own for them. Under the street both are needed only by who is down there.
local CHANNELS = {
    [STREET] = {chodba = {true, true}, hala = {false, true}, esk = {false, false, true}},
    [COPY] = {hala = {true, false}, esk = {false, false, true}},
    [STATION] = {chodba = {true, true}, schody = {true, true}, hala = {false, true}},
}
local actors, pictures, materials, looks, switched, plan, work, lights, changing, turning, live, display
local calm, longest

function build.reset()
    actors, pictures, materials, switched, lights = {}, {}, {}, {}, {}
    looks, plan, work, changing, turning, live, display = nil, nil, nil, nil, nil, nil, nil
    build.done, build.failed, build.dark, build.shown, build.places, build.steps = false, nil, false, false, nil, 0
    calm, longest = false, 0
    build.standing, build.near, build.under = false, true, false    -- the copy of the hall is shown; he is near the stairs
    build.passage, build.opened, build.ahead = false, false, false       -- the corridor in the station is made; it may be seen
    keep.reset()
end
build.reset()

local function any(name, patterns)
    for _, pattern in ipairs(patterns) do if name:find(pattern) then return true end end
    return false
end
local function exists(path)
    local file = io.open(path, "rb")
    if file then file:close() end
    return file ~= nil
end

local function picture(world, name)
    if ue.valid(pictures[name]) then return pictures[name] end
    local file = name:find(".", 1, true) and name or name .. ".png"
    local small = plan.easy and exists(place.folder .. "pictures-lehce/" .. file)
    local made = ue.result(ue.object("/Script/Engine.Default__KismetRenderingLibrary"), "ImportFileAsTexture2D", world,
        place.folder .. (small and "pictures-lehce/" or "pictures/") .. file)
    assert(ue.valid(made), "no picture " .. name)
    pictures[name] = made
    -- Nothing wears it yet, and the engine would throw it away.
    keep.picture(world, made)
    return made
end

local function strength() return build.dark and build.GLOW_NIGHT or build.GLOW_DAY end
local function wear(world, component, section, name)
    local both = assert(looks[name], "no look " .. name)
    local look = build.dark and both.night or both.day
    -- What glows gets its strength once, so it has one material for the day and one for the night too.
    local key = (both.night or look[4] == "sviti") and build.dark and name .. "/night" or name
    local item = materials[key]
    if not ue.valid(item) then
        local glows, glass = look[4] == "sviti", look[4] == "sklo"
        item = ue.result(component, "CreateDynamicMaterialInstance", section, assert(asset.get(glows and GLOW or glass and GLASS or PARENT, build.now), "no material"), FName("None"))
        assert(ue.valid(item), "no look " .. name)
        if glass then
            ue.call(item, "SetTextureParameterValue", FName("SlateUI"), picture(world, "bila"))
            ue.call(item, "SetVectorParameterValue", FName("TintColorAndOpacity"), GLASS_TINT)
        elseif glows then
            local c, g = look[5], strength()
            ue.call(item, "SetTextureParameterValue", FName("SlateUI"), name == "obraz" and live or picture(world, look[1]))
            ue.call(item, "SetVectorParameterValue", FName("TintColorAndOpacity"), {R = c[1] * g, G = c[2] * g, B = c[3] * g, A = 1})
        else
            for slot = 1, 3 do ue.call(item, "SetTextureParameterValue", FName(SLOTS[slot]), picture(world, look[slot])) end
        end
        materials[key] = item
        keep.material(world, item)
    end
    ue.call(component, "SetMaterial", section, item)
end

local function down(site) return site == STATION or site == COPY end
local function visible(site)
    if site == COPY then return build.opened and build.standing end
    if site == STATION then return build.opened and build.near end
    return build.shown or build.ahead
end
-- A point of the street's files in the world, under the street or in the station.
function build.world(at, site)
    if not down(site) then local o = place.origin return {x = o.x + at.x, y = o.y + at.y, z = o.z + at.z} end
    local o = build.places.stanice
    local turn = math.rad(o.yaw)
    local c, s = math.cos(turn), math.sin(turn)
    return {x = o.x + c * at.x - s * at.y, y = o.y + s * at.x + c * at.y, z = o.z + at.z}
end
function build.back(at, site)
    if not down(site) then local o = place.origin return {x = at.x - o.x, y = at.y - o.y, z = at.z - o.z} end
    local o = build.places.stanice
    local turn = math.rad(o.yaw)
    local c, s, x, y = math.cos(turn), math.sin(turn), at.x - o.x, at.y - o.y
    return {x = c * x + s * y, y = c * y - s * x, z = at.z - o.z}
end
function build.yaw(site) return down(site) and build.places.stanice.yaw or 0 end

local function spawn(world, kind, site)
    local actor = ue.spawn(world, "StaticMeshActor", {point = build.world({x = 0, y = 0, z = 0}, site), rotation = {pitch = 0, yaw = build.yaw(site), roll = 0}})
    assert(actor, "no actor")
    actors[#actors + 1] = {actor = actor, site = site}
    actors[#actors].hidden = not visible(site)
    if actors[#actors].hidden then ue.call(actor, "SetActorHiddenInGame", true) end
    ue.call(ue.get(actor, "RootComponent"), "SetMobility", 2)
    local component = ue.result(actor, "AddComponentByClass", ue.object("/Script/ProceduralMeshComponent.ProceduralMeshComponent"), false, ue.IDENTITY, false)
    assert(ue.valid(component), "no component")
    -- The passengers of the game must find their way through the hall as before.
    pcall(function() component.bCanEverAffectNavigation = false end)
    ue.call(component, "SetCanEverAffectNavigation", false)
    if kind == "kolize" then
        ue.call(component, "SetCollisionProfileName", FName("BlockAll"), true)
        ue.call(component, "SetVisibility", false, false)
        ue.call(component, "SetCollisionEnabled", 3)
        ue.call(actor, "SetActorEnableCollision", true)
    else
        ue.call(component, "SetCollisionEnabled", 0)
        if work and work.below then ue.call(component, "SetLightingChannels", false, true, work.copy == true)
        elseif site == COPY then ue.call(component, "SetLightingChannels", true, false, true) end
        ue.call(component, "SetCastShadow", kind == "main" and site == STREET)
        -- The game keeps the shadows of what stays where it is, so a lamp does not draw them in every frame.
        if kind == "main" and not plan.easy then ue.call(component, "SetMobility", 1) end
    end
    return component
end

local function add(world, name, mesh, site)
    local casts
    if plan.easy then casts = any(name, HOUSES) else casts = not any(name, SHADELESS) end
    local kind = casts and "main" or "bare"
    local part = work.parts[kind]
    if not part then
        part = {component = spawn(world, kind, site), count = 0}
        work.parts[kind] = part
    end
    ue.call(part.component, "CreateMeshSection_LinearColor", part.count, mesh.vertices, mesh.triangles, mesh.normals, mesh.uvs, {}, {}, {}, {}, mesh.tangents, false, false)
    wear(world, part.component, part.count, name)
    if looks[name].night or looks[name].day[4] == "sviti" then switched[#switched + 1] = {component = part.component, section = part.count, name = name} end
    part.count = part.count + 1
end

-- The steps. Each returns true when the frame should end with it.
local function solid(world, site)
    local component = spawn(world, "kolize", site)
    for index, data in ipairs(place.data(site == STATION and "kolize_stanice" or "kolize")) do
        local points = {}
        for i = 1, #data.p, 3 do points[#points + 1] = {X = data.p[i], Y = data.p[i + 1], Z = data.p[i + 2]} end
        ue.call(component, "CreateMeshSection_LinearColor", index - 1, points, data.t, {}, {}, {}, {}, {}, {}, {}, true, false)
    end
    return true
end

local function open_section(file)
    local size = file:read(1)
    if not size then return nil end
    local name = file:read(size:byte())
    local count, corners, u0, du, v0, dv = string.unpack("<I4I4ffff", file:read(24))
    local look = assert(looks[name], "no look " .. name)
    return {name = name, count = count, corners = corners, points = file:read(count * 16), triangles = file:read(corners * 2), done = 0,
        u0 = u0, du = du / 65535, v0 = v0, dv = dv / 65535, bumpy = look.day[2] ~= SMOOTH or look.night ~= nil and look.night[2] ~= SMOOTH,
        mesh = {vertices = {}, normals = {}, uvs = {}, tangents = {}, triangles = {}}}
end

local function tangent(x, y)
    local flat = math.sqrt(x * x + y * y)
    return {TangentX = flat > 0.5 and {X = y / flat, Y = -x / flat, Z = 0} or {X = 1, Y = 0, Z = 0}, bFlipTangentY = false}
end

local function slice(open)
    local mesh, unpack = open.mesh, string.unpack
    if open.done < open.count then
        local last, at = math.min(open.count, open.done + SLICE), open.done * 16 + 1
        for n = open.done + 1, last do
            local x, y, z, nx, ny, nz, s, t
            x, y, z, nx, ny, nz, s, t, at = unpack("<i3i3i3bbbI2I2", open.points, at)
            nx, ny, nz = nx / 127, ny / 127, nz / 127
            mesh.vertices[n] = {X = x / 10, Y = y / 10, Z = z / 10}
            mesh.normals[n] = {X = nx, Y = ny, Z = nz}
            mesh.uvs[n] = {X = open.u0 + s * open.du, Y = open.v0 + t * open.dv}
            if open.bumpy then mesh.tangents[n] = tangent(nx, ny) end
        end
        open.done = last
        return false
    end
    local first = #mesh.triangles
    local last, at = math.min(open.corners, first + SLICE * 6), first * 2 + 1
    for index = first + 1, last do mesh.triangles[index], at = unpack("<I2", open.triangles, at) end
    return last == open.corners
end

local function piece(world, item)
    if not work.file then work.file, work.parts, work.below, work.copy = assert(io.open(place.folder .. item.name .. ".bin", "rb")), {}, item.below, item.copy end
    if work.ready then
        local open = work.ready
        work.ready = nil
        add(world, open.name, open.mesh, item.site)
        return true
    end
    work.open = work.open or open_section(work.file)
    if not work.open then
        work.file:close()
        work.file, work.below, work.copy = nil, nil, nil
        return true, true
    end
    if slice(work.open) then work.ready, work.open = work.open, nil end
    return false
end

-- The live picture in the mushroom, only on the side with the camera; the other side has a
-- printed leaflet that belongs to the shapes. As long as nothing comes from the other town it is
-- a display that is switched off: black, and no light comes from it.
local function screen(world)
    local p = build.places.portal
    local component = spawn(world, "bare", STREET)
    local turn = math.rad(p.yaw)
    local ax, ay = math.cos(turn), math.sin(turn)
    local mesh = {vertices = {}, normals = {}, uvs = {}, triangles = {}}
    for index = 0, #p.outline do
        -- The middle is as high as the lower edge of the cap, so no part lies over another.
        local at = p.outline[index] or {0, 210, 0.5, 0.4540}
        local x, off = at[1], p.offset
        mesh.vertices[#mesh.vertices + 1] = {X = p.center.x + ax * x - ay * off, Y = p.center.y + ay * x + ax * off, Z = p.center.z + at[2]}
        mesh.normals[#mesh.normals + 1] = {X = -ay, Y = ax, Z = 0}
        mesh.uvs[#mesh.uvs + 1] = {X = at[3], Y = at[4]}
    end
    for index = 1, #p.outline do
        for _, corner in ipairs({0, index, index % #p.outline + 1}) do mesh.triangles[#mesh.triangles + 1] = corner end
    end
    ue.call(component, "CreateMeshSection_LinearColor", 0, mesh.vertices, mesh.triangles, mesh.normals, mesh.uvs, {}, {}, {}, {}, {}, false, false)
    display = {component = component, section = 0, name = "vypnuto", world = world}
    wear(world, component, 0, display.name)
    switched[#switched + 1] = display
    return true
end

local function tree(world, at)
    local mesh = asset.get(TREES[at.kind], build.now)
    if not mesh then return true end          -- without a tree the street is still a street
    local o = place.origin
    local actor = ue.spawn(world, "StaticMeshActor", {point = {x = o.x + at.x, y = o.y + at.y, z = o.z + at.z}, rotation = {pitch = 0, yaw = at.yaw, roll = 0}})
    if not actor then return true end
    actors[#actors + 1] = {actor = actor, site = STREET, hidden = not visible(STREET)}
    if actors[#actors].hidden then ue.call(actor, "SetActorHiddenInGame", true) end
    local component = ue.get(actor, "StaticMeshComponent")
    ue.call(component, "SetMobility", 2)
    ue.call(component, "SetStaticMesh", mesh)
    ue.call(component, "SetCollisionEnabled", 0)
    ue.call(component, "SetCastShadow", not plan.easy)
    ue.call(actor, "SetActorScale3D", {X = at.scale, Y = at.scale, Z = at.scale})
    return true
end

local function lamp(world, item)
    local at, site, own = item.at, item.site, {}
    for key, value in pairs(at) do own[key] = value end
    if down(site) then
        local p, o = build.world(at, site), place.origin
        own.x, own.y, own.z = p.x - o.x, p.y - o.y, p.z - o.z
    end
    own.k = LAMP[at.k] or at.k
    -- Every point is lit by fewer lamps in the light variant.
    if at.k == "lampa" and plan.easy then own.r = own.r * 0.8 end
    local actor, component = lamps.make(world, place.origin, own, "whole")
    if not actor then return true end
    if CASTING[at.k] and site == STREET and not plan.easy then ue.call(component, "SetCastShadows", true) end
    local channels = CHANNELS[site] and CHANNELS[site][at.k]
    if channels then ue.call(component, "SetLightingChannels", channels[1], channels[2], channels[3] == true) end
    ue.call(component, "SetVisibility", false, false)
    -- Under the street and behind the shop windows it is lit by day too.
    lights[#lights + 1] = {actor = actor, component = component, always = BELOW[at.k] == true, day = at.k == "schody", site = site, deep = at.deep, under = site == STREET and (at.k == "hala" or at.k == "esk")}
    return true
end

-- With ``one`` only the next lamp that has to change. True when there was one.
local function light_up(one)
    for _, light in ipairs(lights) do
        -- What comes down the stairs in the station is the light of the day.
        local on = visible(light.site) and (build.near or not light.deep) and (build.under or not light.under) and (light.always or light.day ~= build.dark)
        if light.on ~= on then
            light.on = on
            ue.call(light.component, "SetVisibility", on, false)
            if one then return true end
        end
    end
end

function build.start(easy, dark)
    build.clear()
    build.dark = dark == true
    plan = {easy = easy == true}
    work = {at = 1, steps = {}, began = os.clock()}
    local function later(action, item) work.steps[#work.steps + 1] = {action, item} end
    later(function()
        looks, build.places = place.data("materialy"), place.data("mista")
        -- Any stronger, and the eyes of the camera made it a white patch.
        looks.obraz = {day = {"bila", SMOOTH, "o_028_000", "sviti", {0.45, 0.45, 0.45}}}
        looks.vypnuto = {day = {"vypnuto", SMOOTH, "o_028_000", "sviti", {0.004, 0.0045, 0.005}}}
        local station = build.places.stanice
        if station then later(solid, STATION) end
        later(solid, STREET)
        local names, below = {}, {}
        for _, name in ipairs(station and station.below or {}) do below[name] = true end
        local copied = {}
        for _, name in ipairs(station and station.copy or {}) do copied[name] = true end
        -- The trees are read from the disk at once, which stops the game for a moment, so they come
        -- while he is still arriving.
        for index, at in ipairs(build.places.trees or {}) do if not plan.easy or index % 2 == 1 then later(tree, at) end end
        if station then
            for _, name in ipairs(station.pieces) do later(piece, {name = name, site = STATION, below = below[name]}) end
            for _, name in ipairs(station.copy) do later(piece, {name = name, site = COPY}) end
            for _, at in ipairs(place.data("svetla")) do
                if CHANNELS[STATION][at.k] then later(lamp, {at = at, site = STATION}) end
                if CHANNELS[COPY][at.k] then later(lamp, {at = at, site = COPY}) end
            end
            later(function() build.passage = true return true end)
        end
        for _, look in pairs(looks) do
            local now = build.dark and look.night or look.day
            for slot = 1, now[4] == "pevny" and 3 or now[4] == "sviti" and 1 or 0 do names[now[slot]] = true end
        end
        local sorted = {}
        for name in pairs(names) do sorted[#sorted + 1] = name end
        table.sort(sorted)
        for _, name in ipairs(sorted) do later(function(world) picture(world, name) return true end) end
        for _, name in ipairs(place.data("dily")) do if name ~= "kolize" then later(piece, {name = name, site = STREET, below = below[name], copy = copied[name]}) end end
        later(screen)
        for _, at in ipairs(place.data("svetla")) do if at.k ~= "schody" then later(lamp, {at = at, site = STREET}) end end
        return true
    end)
end

function build.working() return work ~= nil end

local function step(world)
    local now = work.steps[work.at]
    if not now then
        print(string.format("[BisGhost] Kaprova: made in %.1f s, %d actors, the longest step %.0f ms", os.clock() - work.began, #actors, longest * 1000))
        work, build.done = nil, true
        return true
    end
    local began = os.clock()
    local pause, more = now[1](world, now[2])
    longest = math.max(longest, os.clock() - began)
    -- A piece takes many steps, everything else one.
    if now[1] ~= piece or more then work.at = work.at + 1 end
    return pause
end

-- What appears far away while he only stands in the hall comes one by one: the cost of a shape comes
-- in the drawing after it, so the time spent here says nothing about it, and all of them together
-- stopped the game for a fifth of a second.
local function turn()
    local ends = os.clock() + 0.01
    while actors[turning] do
        local item = actors[turning]
        local hidden = not visible(item.site)
        turning = turning + 1
        if item.hidden ~= hidden and ue.valid(item.actor) then
            item.hidden = hidden
            ue.call(item.actor, "SetActorHiddenInGame", hidden)
            if calm then return end
        end
        if os.clock() >= ends then return end
    end
    if light_up(calm) then return end
    turning, calm = nil, false
end

local function relight(world)
    local ends = os.clock() + 0.003
    repeat
        local item = switched[changing]
        if not item then changing = nil light_up() return end
        if ue.valid(item.component) then wear(world, item.component, item.section, item.name) end
        changing = changing + 1
    until os.clock() >= ends
end

-- In every frame while it is being made or stands.
function build.tick(world, dark, now)
    build.now = now
    local ok, problem = pcall(function()
        if work then
            local ends = os.clock() + build.frame_s
            repeat
                build.steps = build.steps + 1
                local pause = step(world)
            until not work or pause and build.frame_s < 0.02 or os.clock() >= ends
        end
        if turning then turn()
        elseif build.done then
            if changing then relight(world)
            elseif dark ~= nil and dark ~= build.dark then build.dark, changing = dark, 1 end
        end
    end)
    if not ok then
        print("[BisGhost] Kaprova: " .. tostring(problem))
        build.clear()
        build.failed = tostring(problem)
    end
end
function build.changing() return changing ~= nil or turning ~= nil end

-- A few pieces in every frame: all of them at once stopped the game for a moment.
function build.show(on)
    if build.shown == on then return end
    local seen = visible(STREET)
    build.shown = on
    if visible(STREET) ~= seen then turning, calm = 1, false end
end
-- While he is in the hall the street, far away, is there already, so nothing is left for the bend.
-- ``hurry`` when he is in the corridor already.
function build.expect(on, hurry)
    if turning and hurry then calm = false end
    if build.ahead == on then return end
    local seen = visible(STREET)
    build.ahead = on
    if visible(STREET) ~= seen then calm, turning = not hurry and (calm or not turning), 1 end
end

-- The copy of the hall in the station; it must be there at once.
function build.stand(on)
    if build.standing == on then return end
    build.standing = on
    for _, item in ipairs(actors) do
        if item.site == COPY and ue.valid(item.actor) then
            item.hidden = not visible(COPY)
            ue.call(item.actor, "SetActorHiddenInGame", item.hidden)
        end
    end
    light_up()
end
-- Far from the stairs neither the corridor in the station nor the lamps deep under the street are needed.
function build.close(on)
    if build.near ~= on then build.near, turning, calm = on, 1, false end
end

-- Down in the passage the hall at its end may be seen, from the pavement never.
function build.deepen(on)
    if build.under ~= on then build.under = on light_up() end
end

-- The wall of the hall is gone, or stands there again.
function build.open(on)
    if build.opened == on then return end
    build.opened, turning, calm = on, 1, false
end

-- The live picture from the other town into the mushroom, or nil to switch the display off.
function build.portal(texture)
    live = ue.valid(texture) and texture or nil
    if not display or not ue.valid(display.component) then return end
    for _, key in ipairs({"obraz", "obraz/night"}) do
        if live and ue.valid(materials[key]) then ue.call(materials[key], "SetTextureParameterValue", FName("SlateUI"), live) end
    end
    local name = live and "obraz" or "vypnuto"
    if display.name ~= name then
        display.name = name
        wear(display.world, display.component, display.section, name)
    end
end

function build.clear()
    if work and work.file then work.file:close() end
    for _, light in ipairs(lights) do ue.destroy(light.actor) end
    for _, item in ipairs(actors) do ue.destroy(item.actor) end
    keep.release()
    build.reset()
end

return build
