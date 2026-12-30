local ue = require("ghost_unreal")
local motion = require("ghost_motion")
local tunnel = {}

-- "Rozsvítit tunely": the game has lamps modelled in its tunnels, but no switch
-- for the whole network. The lamps get the game's own lit material, and because
-- a glowing material alone does not light the walls, the lamps nearest to the
-- viewer also get real lights of their own, right at the lamp.
local LIT = "/Game/GEN3/MAP/Tunels/V5/material/tunel_svetla_Inst.tunel_svetla_Inst"
local GLOW_NAME = "emissive" -- the only number of the lamp material
-- Everything that makes the look of the lit tunnel; distances in cm, light in candelas.
-- One bare light at the tube made the wall beside it some 160 times brighter than the rest
-- and flashed into the cab; cones that went around the train left black stripes between
-- the lamps and spots on the wall across. So the light that fills the tunnel hangs under
-- the vault on the lamp's side, twice for every lamp so that it is even along the track,
-- and only the lamp's own wall gets a soft cone. The wall across has none.
-- ``inward`` is the distance from the lamp to the middle of the tunnel and further,
-- ``along`` the one along the track, ``pitch`` the slope of the cone, ``cone`` its half
-- angles where it starts to fade and where it ends; ``back`` turns it to the lamp's wall.
-- ``haze`` is the glow in the misty air, the same that the game has around its signals.
-- Shadows of the light on the wall cost nothing; those of the fills took a third of the
-- frames and left the tunnel beside a train black.
-- The light across is weak, but the train throws its shadow with it on the other wall.
-- ``train`` is the same lamp for the trains only. It gets in through the windows, so the
-- shadows of the frames, poles and seats move through the saloon as in a station.
tunnel.TUNE = {
    far_cm = 60000, -- how far the tunnel ahead is lit; less saves frames on a slower computer
    temperature = 5800,
    glow = 0.24, -- the tube itself; the game's own lit lamp has 1
    specular = 0.1, -- glints on rails, cables and glass
    lights = {
        {name = "halo", power = 0.27, reach = 260, inward = 0, up = -20, along = 0, tube = true, near = true, haze = 1},
        {name = "fill", power = 0.36, reach = 1000, inward = 170, up = 50, along = 0},
        {name = "fill between", power = 0.36, reach = 1000, inward = 170, up = 50, along = 300},
        {name = "wall", power = 0.095, reach = 700, inward = 70, up = 20, along = 0, pitch = -60, cone = {0, 56}, back = true, near = true, shadows = true},
        {name = "across", power = 1.9, reach = 900, inward = 0, up = 0, along = 0, pitch = -15, cone = {0, 66}, shadows = true},
        {name = "track", power = 1.75, reach = 1000, inward = 60, up = 0, along = 0, pitch = -60, cone = {0, 80}},
        {name = "window", power = 0.095, reach = 1000, inward = 0, up = 70, along = 0, pitch = -45, cone = {30, 80}, even = 1, near = true, shadows = true, soft = 0.25, color = {255, 238, 192}, train = true},
        {name = "saloon", power = 0.008, reach = 1400, inward = 260, up = 30, along = 0, even = 1, near = true, train = true, tunnel = false, color = {255, 238, 192}},
    },
    -- Every lamp further away has the same light as the near ones, so the end of the tunnel
    -- has the same bands of light and shade. Only what cannot be seen there is left out:
    -- shadows, glints and light for trains. The engine does not draw a light smaller than
    -- 3 % of the picture, so these must reach further, 20 m are drawn up to 600 m away.
    far = {
        {power = 0.27, reach = 2000, inward = 0, up = -20, along = 0, tube = true, specular = 0},
        {power = 0.3, reach = 2000, inward = 170, up = 50, along = 0, specular = 0},
        {power = 1.9, reach = 2000, inward = 0, up = 0, along = 0, pitch = -15, cone = {0, 66}, specular = 0},
        {power = 1.5, reach = 2000, inward = 60, up = 0, along = 0, pitch = -60, cone = {0, 80}, specular = 0},
    },
    -- A tube in the middle of a wider place, with no wall right behind it.
    alone = {power = 4, reach = 1800},
}
local SCAN_PER_TICK = 400
local SWAPS_PER_TICK = 40
local SPAWNS_PER_TICK = 1 -- lamps, each with all its lights
local LEVEL_CHECK_MS = 5000
local PLACE_MS = 100
local SAME_LAMP_CM = 50
local MAX_LAMPS = 32 -- times the lights above
local TRAIN_CM = 2800 -- how far from the viewer the lamps shine into trains
local PEOPLE_MS = 1000
local ROOM_CM = 525 -- from a tube to the wall across in the usual tunnel
local WIDEST = 2.2 -- times that, a wider place gets no more light
local WALLS_CM = 1500 -- the walls of a wider place are looked for this far from its tube
local BEHIND_CM = 100 -- a wall nearer than this is the one the tube hangs on
local INSIDE_CM = 1000 -- this near to a lamp the viewer is in a tunnel
local TRAIN_SIDE_CM = 300 -- a lamp with something this near in front has a train there
local CHECK_CM = 6000 -- how far from the viewer the lamps look for one
local OPEN_STEP = 0.34 -- every PLACE_MS
local LEAST_OPEN = 0.15 -- what light finds its way around a train
local FADE_CM = 2500 -- in this distance the lights of a lamp hand over to the far light
local MAX_FAR = 176
local FAR_PER_TICK = 4
-- Fluorescent tubes of the tunnel meshes, measured in the game: how far along the
-- piece (0 to 1), and centimetres to the right of the track and above it. The
-- light stands 20 cm in front of the tube. "F" meshes are mirrored.
local TUBE_CM = 160
local USUAL = {{0.57, -235, 341}}
local SHIFTED = {{0.79, -235, 341}} -- the "V2A", "V2C" and "V2D" pieces
local HOSTIVAR = {{0.24, -212, 437}, {0.61, -212, 380}, {0.91, -212, 437}}
local ALONE = {{0.5, 0, -15}} -- a tube without the tunnel around it
-- These have the slot, but no tube, or a material of their own.
local WITHOUT = {"nolights", "namm", "svetla_strop"}

-- Behind Želivského the tunnels between the station and the points are made of plain
-- walls, 60 m without a single tube. There we hang our own, on the outer walls and not in
-- front of a signal.
local GAP_Z, GAP_YAW, GAP_MESH = 10525, 115, "/Game/GEN3/MAP/Tunels/V5/SM_tunel_lights_only.SM_tunel_lights_only"
local GAP = {
    {-224259, 546520}, {-224505, 547068}, {-224710, 547634}, {-224963, 548178}, {-225205, 548727},
    {-225448, 549276}, {-225691, 549825}, {-225934, 550374}, {-221285, 547633},
    {-221546, 548173}, {-221847, 548695}, {-222112, 549233}, {-222366, 549777}, {-222631, 550315},
}

-- Tubes that the game hung in front of a signal or right beside it. There they stay dark as
-- the game has them: lit, they shone into the eyes of a driver who looks for the signal.
-- Only the walls get their light, so that no black ring is left in the tunnel.
-- tests/test_tunnel_signals.py counts the sight lines to every signal.
local DARK = {
    {-360244, 756929}, {-238230, 222310}, {-231812, 202398}, {-218619, 535565},
    {41367, -27236}, {41968, -27323}, {43778, -27607}, {46142, -28105}, -- a long view in a curve
}
local DARK_CM = 100

local fixtures = {}
local enabled, glow, list, cursor, meshes, lamps, spots, grid, pool, far_pool, swaps, levels, next_levels, next_place, next_people, people

function tunnel.reset()
    fixtures = {}
    enabled, glow, list, cursor, levels = false, nil, nil, 0, nil
    meshes, lamps, spots, grid, pool, far_pool, swaps = {}, {}, {}, {}, {}, {}, {}
    next_levels, next_place, next_people, people = 0, 0, 0, {}
end

-- The lamp material in our own brightness, one for all lamps. It is looked up by its
-- path every time: once no lamp wears it, the engine throws it away.
local function glowing(world, lit)
    local material = glow and ue.object(glow)
    if material then return material end
    material = ue.result(ue.object("/Script/Engine.Default__KismetMaterialLibrary"),
        "CreateDynamicMaterialInstance", world, lit, FName("None"), 0)
    glow = ue.path(material)
    if not glow then return lit end
    ue.call(material, "SetScalarParameterValue", FName(GLOW_NAME), tunnel.TUNE.glow)
    return material
end

local function is_glow(material)
    return glow ~= nil and ue.name(material) == glow:match("[^.]+$") and ue.path(material) == glow
end

-- Which slot of a tunnel mesh is its lamp; false for a mesh without any.
local function lamp_slot(component)
    local mesh = ue.get(component, "StaticMesh")
    if not ue.valid(mesh) then return false end
    local key = ue.key(mesh)
    if meshes[key] ~= nil then return meshes[key] end
    local found = false
    local mesh_name = (ue.name(mesh) or ""):lower()
    local tunnel_mesh = mesh_name:find("^sm_tunel") ~= nil
    for _, part in ipairs(WITHOUT) do
        if mesh_name:find(part, 1, true) then tunnel_mesh = false end
    end
    if tunnel_mesh then
        for slot = 0, (ue.result(component, "GetNumMaterials") or 0) - 1 do
            local material = ue.result(component, "GetMaterial", slot)
            if (ue.name(material) or ""):find("^tunel_svetla") or is_glow(material) then found = slot break end
        end
    end
    meshes[key] = found
    return found
end

local function tubes_of(component)
    local name = (ue.name(ue.get(component, "StaticMesh")) or ""):lower()
    if name:find("lights_only", 1, true) then return ALONE, 1 end
    if name:find("hostivar", 1, true) then return HOSTIVAR, 1 end
    local mirrored = name:find("^sm_tunelf") or name:find("flip", 1, true)
    return name:find("_v2[acd]_") and SHIFTED or USUAL, mirrored and -1 or 1
end

-- The places of the tubes on a bent piece of tunnel, with their direction.
local function places_of(component)
    local params = ue.get(component, "SplineParams")
    local from, to = motion.point(ue.get(params, "StartPos")), motion.point(ue.get(params, "EndPos"))
    local pose = {point = motion.point(ue.result(component, "K2_GetComponentLocation")),
        rotation = motion.rotation(ue.result(component, "K2_GetComponentRotation")), scale = {x = 1, y = 1, z = 1}}
    if not from or not to or not pose.point or not pose.rotation then return {} end
    local tubes, side = tubes_of(component)
    if (tonumber(ue.get(ue.get(params, "StartScale"), "X")) or 1) < 0 then side = -side end -- a Vector2D
    local x, y = to.x - from.x, to.y - from.y
    local length = math.sqrt(x * x + y * y)
    if length < 1 then return {} end
    local places = {}
    for _, tube in ipairs(tubes) do
        local along, right = tube[1], tube[2] * side / length
        local inside = {x = from.x + x * along - y * right, y = from.y + y * along + x * right,
            z = from.z + (to.z - from.z) * along + tube[3]}
        local place = ue.compose_pose(pose, inside, {pitch = 0, yaw = math.deg(math.atan(y, x)), roll = 0}, pose.scale)
        place.point.yaw = place.rotation.yaw
        -- The middle of the tunnel is on the other side than the lamp.
        if tube[2] ~= 0 then place.point.inward = place.rotation.yaw + (tube[2] * side < 0 and 90 or -90) end
        place.point.share = 1 / #tubes
        places[#places + 1] = place.point
    end
    return places
end

-- The lights shine only on what has the third lighting channel, and that is the tunnel.
-- Without it they went through the walls of a train and flashed inside with every lamp.
-- The second channel is what the game's own trains, their doors and people have.
local function light_up(component)
    ue.call(component, "SetLightingChannels", true, false, true)
end

-- Points are no tunnel pieces either, and nothing can hit their rails.
local POINTS = {"vyhybka", "kolejnice", "prazec"}
local function light_points(actor)
    local component = ue.get(actor, "StaticMeshComponent")
    local name = ue.valid(component) and ue.name(ue.get(component, "StaticMesh"))
    for _, part in ipairs(POINTS) do
        if name and name:lower():find(part, 1, true) then return light_up(component) end
    end
end

local function light_switches()
    for _, class in ipairs({"SwitchSegment", "Rint_SWITCH_C", "bpSM_vyhybka_box_static_C"}) do
        for _, actor in ipairs(ue.find_all(class)) do
            for _, component in ipairs(ue.components(actor, "StaticMeshComponent")) do light_up(component) end
        end
    end
end

local no_color = {R = 0, G = 0, B = 0, A = 0}
local function system() return ue.object("/Script/Engine.Default__KismetSystemLibrary") end
-- The wider places are not made of tunnel pieces, so their walls are found by the lamp.
local function light_walls(world, point)
    local found = {}
    ue.call(system(), "SphereOverlapComponents", world, ue.xyz(point), WALLS_CM, {0}, ue.object("/Script/Engine.StaticMeshComponent"), {}, found)
    for _, item in pairs(found) do
        local component = type(item) == "table" and item or ue.result(item, "get") or item
        if ue.valid(component) and ue.name(ue.result(ue.result(component, "GetOwner"), "GetClass")) == "StaticMeshActor" then light_up(component) end
    end
end

local function wall(world, point, side, pitch)
    local yaw, tilt = math.rad(point.yaw + side), math.rad(pitch)
    local x, y, z = math.cos(yaw) * math.cos(tilt), math.sin(yaw) * math.cos(tilt), math.sin(tilt)
    local hit = {}
    local found = ue.result(system(), "LineTraceSingle", world, {X = point.x + x * 10, Y = point.y + y * 10, Z = point.z + z * 10},
        {X = point.x + x * 3000, Y = point.y + y * 3000, Z = point.z + z * 3000}, 0, true, {}, 0, hit, true, no_color, no_color, 0)
    return found == true and tonumber(hit.Distance) or nil
end

-- A tube on its own hangs in the wider places: at points, in halls with more tracks.
-- The walls around tell where to shine and how far; there the light spreads more.
local function measure(world, point)
    light_walls(world, point)
    if point.inward then return end
    local open = {}
    for _, side in ipairs({-90, 90}) do
        local level, below = wall(world, point, side, 0), wall(world, point, side, -35)
        open[side] = {near = math.min(level or math.huge, below or math.huge), far = level or below}
    end
    local left, right = open[-90], open[90]
    if left.near >= BEHIND_CM and right.near >= BEHIND_CM then return end
    local side = left.near < right.near and 90 or -90
    point.inward = point.yaw + side
    point.room = math.max(1, math.min(WIDEST, (open[side].far or ROOM_CM * WIDEST) / ROOM_CM))
    point.moved = true
end

-- A new scan of the map meets the same lamps again.
local function add_spot(world, point)
    local x, y = math.floor(point.x / SAME_LAMP_CM), math.floor(point.y / SAME_LAMP_CM)
    for i = x - 1, x + 1 do
        for j = y - 1, y + 1 do
            for _, other in ipairs(grid[i .. ":" .. j] or {}) do
                if motion.distance_squared(other, point) < SAME_LAMP_CM ^ 2 then
                    -- The walls may belong to a part of the map that came later.
                    if other.alone then measure(world, other) end
                    return
                end
            end
        end
    end
    local cell = x .. ":" .. y
    grid[cell] = grid[cell] or {}
    table.insert(grid[cell], point)
    spots[#spots + 1] = point
    point.alone = not point.inward
    if point.alone then measure(world, point) end
end

-- The people of the game have all three channels, so in a train they would flash too.
local function shade_people(inside, now)
    if now < next_people then return end
    next_people = now + PEOPLE_MS
    if not inside and not next(people) then return end
    for _, person in ipairs(ue.find_all("BASE_NPC_C")) do
        local key = ue.key(person)
        if inside ~= (people[key] == true) then
            for _, class in ipairs({"SkeletalMeshComponent", "StaticMeshComponent"}) do
                for _, component in ipairs(ue.components(person, class)) do
                    ue.call(component, "SetLightingChannels", true, true, not inside)
                end
            end
            people[key] = inside or nil
        end
    end
    if not inside then people = {} end
end

local function before_signal(places)
    for _, place in ipairs(places) do
        for _, dark in ipairs(DARK) do
            if (place.x - dark[1]) ^ 2 + (place.y - dark[2]) ^ 2 < DARK_CM ^ 2 then return true end
        end
    end
    return false
end

local function scan(world, lit)
    for _ = 1, SCAN_PER_TICK do
        cursor = cursor + 1
        local component = list[cursor]
        if not component then list = nil return end
        local valid, piece = ue.valid(component), cursor <= list.pieces
        if valid and piece then light_up(component) elseif valid then light_points(component) end
        local slot = valid and piece and lamp_slot(component)
        if slot then
            local original = ue.result(component, "GetMaterial", slot)
            if ue.valid(original) and ue.key(original) ~= ue.key(lit) and not is_glow(original) then
                local places = places_of(component)
                local dark = before_signal(places)
                if not dark then
                    local lamp = {component = component, slot = slot, original = original,
                        name = ue.name(component), material = ue.path(original)}
                    lamps[#lamps + 1], swaps[#swaps + 1] = lamp, lamp
                end
                -- Where the game has its lamps lit, it has its own lights too.
                for _, point in ipairs(places) do
                    point.dark = dark
                    add_spot(world, point)
                end
            end
        end
    end
end

local function light_gap(world, lit)
    local mesh = ue.object(GAP_MESH)
    if not mesh then return end
    for index, place in ipairs(GAP) do
        add_spot(world, {x = place[1], y = place[2], z = GAP_Z, yaw = GAP_YAW, share = 1})
        if not ue.valid(fixtures[index]) then
            local actor = ue.spawn(world, "StaticMeshActor", {point = {x = place[1], y = place[2], z = GAP_Z}, rotation = {pitch = 0, yaw = GAP_YAW, roll = 0}})
            local component = actor and ue.get(actor, "StaticMeshComponent")
            fixtures[index] = actor
            if ue.valid(component) then
                ue.call(component, "SetMobility", 2)
                ue.call(component, "SetStaticMesh", mesh)
                ue.call(component, "SetMaterial", 0, glowing(world, lit))
                ue.call(component, "SetCastShadow", false)
                ue.call(actor, "SetActorEnableCollision", false)
                light_up(component)
            end
        end
    end
end

-- Parts of the map come and go; new ones have lamps of their own.
local function check_levels(world, lit, now)
    if now < next_levels or list then return end
    next_levels = now + LEVEL_CHECK_MS
    local loaded = {}
    for package, level in pairs(ue.sublevels(world)) do
        if ue.result(level, "IsLevelVisible") == true then loaded[#loaded + 1] = package end
    end
    table.sort(loaded)
    local state = table.concat(loaded, "|")
    if state ~= levels then
        levels, cursor, list = state, 0, ue.find_all("SplineMeshComponent")
        meshes, list.pieces = {}, #list
        for _, actor in ipairs(ue.find_all("StaticMeshActor")) do list[#list + 1] = actor end
        light_switches()
        light_gap(world, lit)
    end
end

-- A part of the map can go away while its lamps are lit, and the engine may put
-- another object in the same place. Only what is still the same gets touched.
local function same(object, name)
    return name ~= nil and ue.name(object) == name
end

local function swap(world, lit)
    if enabled and not lit then return end
    for _ = 1, math.min(SWAPS_PER_TICK, #swaps) do
        local lamp = table.remove(swaps)
        local known = same(lamp.component, lamp.name)
        local material = known and (enabled and glowing(world, lit) or not enabled and ue.asset(lamp.original, lamp.material))
        if material then
            ue.call(lamp.component, "SetMaterial", lamp.slot, material)
        end
    end
end

local function beside(point, light)
    local across, along = math.rad(point.inward), math.rad(point.yaw)
    local forward, inward = light.along or 0, light.inward * (point.room or 1)
    return {x = point.x + math.cos(across) * inward + math.cos(along) * forward,
        y = point.y + math.sin(across) * inward + math.sin(along) * forward, z = point.z + light.up}
end

-- The source of a point light is a tube along its vertical axis.
local function put(rig, point)
    rig.open = nil
    rig.spot, rig.shown, rig.power, point.moved = point, nil, {}, nil
    for index, light in ipairs(rig.far and tunnel.TUNE.far or tunnel.TUNE.lights) do
        local place, rotation = point, {Pitch = 90, Yaw = point.yaw, Roll = 0}
        local power, reach = light.power * point.share, light.reach
        if point.inward then
            place = beside(point, light)
            local room = light.near and 1 or point.room or 1
            power, reach = power * room ^ 2, reach * room
            if light.pitch then rotation = {Pitch = light.pitch, Yaw = point.inward + (light.back and 180 or 0), Roll = 0} end
        elseif not light.tube then
            power = 0
        else
            power, reach = tunnel.TUNE.alone.power, tunnel.TUNE.alone.reach
        end
        if point.dark and light.tube then power = 0 end -- the glow around the tube itself
        rig.power[index] = power
        ue.call(rig.actors[index], "K2_SetActorLocationAndRotation", ue.xyz(place), rotation, false, {}, true)
        ue.call(rig.components[index], "SetAttenuationRadius", reach)
    end
end

-- The lights of the tunnel alone go through a train as if it was not there. Beside one
-- they step back, and the wall behind it has only what gets through the windows.
local function behind_train(world, rig, near)
    local covered = false
    if near and rig.spot.inward and not rig.far then
        local distance = wall(world, rig.spot, rig.spot.inward - rig.spot.yaw, -35)
        covered = distance ~= nil and distance < TRAIN_SIDE_CM
    end
    rig.open = math.max(LEAST_OPEN, math.min(1, (rig.open or 1) + (covered and -OPEN_STEP or OPEN_STEP)))
end

-- ``share`` goes from 0 to 1, so nothing appears or goes out at once.
local function show(rig, share, train_share)
    train_share = train_share or 0
    local open = rig.open or 1
    if rig.shown and rig.shown_open == open and math.abs(rig.shown - share) < 0.01 and math.abs(rig.trains - train_share) < 0.01 then return end
    rig.shown, rig.trains, rig.shown_open = share, train_share, open
    for index, component in ipairs(rig.components) do
        local light = (rig.far and tunnel.TUNE.far or tunnel.TUNE.lights)[index]
        ue.call(component, "SetIntensity", rig.power[index] * (light.train and train_share or light.near and share or share * open))
    end
end

local function drop(rig)
    for _, actor in ipairs(rig.actors) do ue.destroy(actor) end
end

local function whole(rig)
    for _, actor in ipairs(rig.actors) do if not ue.valid(actor) then return false end end
    return true
end

local function add_lamp(world, point, far)
    local rig = {actors = {}, components = {}, far = far}
    for index, light in ipairs(far and tunnel.TUNE.far or tunnel.TUNE.lights) do
        local actor = ue.spawn(world, light.wide and "RectLight" or light.cone and "SpotLight" or "PointLight", {point = point, rotation = {pitch = 0, yaw = 0, roll = 0}})
        local component = actor and ue.get(actor, "LightComponent")
        rig.actors[index] = actor
        if not ue.valid(component) then return drop(rig) end
        rig.components[index] = component
        ue.call(component, "SetMobility", 2)
        ue.call(component, "SetCastShadows", false)
        -- Read only when the shadow is switched on; a coarse shadow has soft edges.
        if light.soft then pcall(function() component.ShadowResolutionScale = light.soft end) end
        -- The same light on the near seats and on the wall behind the train.
        if light.even then
            pcall(function() component.bUseInverseSquaredFalloff = false end)
            ue.call(component, "SetLightFalloffExponent", light.even)
        end
        if light.shadows then ue.call(component, "SetCastShadows", true) end
        ue.call(component, "SetLightingChannels", false, light.train == true, light.tunnel ~= false)
        ue.call(component, "SetIntensityUnits", 1)
        if light.wide then
            ue.call(component, "SetSourceWidth", TUBE_CM)
            ue.call(component, "SetSourceHeight", light.wide)
        elseif light.cone then
            ue.call(component, "SetInnerConeAngle", light.cone[1])
            ue.call(component, "SetOuterConeAngle", light.cone[2])
        else
            ue.call(component, "SetSourceLength", light.tube and TUBE_CM or 0)
        end
        ue.call(component, "SetSoftSourceRadius", 120)
        ue.call(component, "SetSpecularScale", light.specular or tunnel.TUNE.specular)
        ue.call(component, "SetVolumetricScatteringIntensity", light.haze or 0)
        -- Lit window glass was like a fog in front of the driver.
        ue.call(component, "SetAffectTranslucentLighting", false)
        ue.call(component, "SetUseTemperature", light.color == nil)
        if light.color then
            ue.call(component, "SetLightColor", {R = light.color[1] / 255, G = light.color[2] / 255, B = light.color[3] / 255, A = 1}, true)
        end
        ue.call(component, "SetTemperature", light.temperature or tunnel.TUNE.temperature)
    end
    put(rig, point) -- a spawned light adds a rotation of its own
    return rig
end

-- The rigs of the pool go to the wanted places; one that stays wanted does not move.
local function arrange(world, rigs, near, limit, per_tick, make)
    local wanted, free, spawned = {}, {}, 0
    for index = 1, math.min(limit, #near) do wanted[near[index].point] = near[index] end
    for index = #rigs, 1, -1 do
        local rig = rigs[index]
        if not whole(rig) then drop(table.remove(rigs, index))
        elseif wanted[rig.spot] and not rig.spot.moved then
            behind_train(world, rig, (wanted[rig.spot].distance or CHECK_CM) < CHECK_CM)
            show(rig, wanted[rig.spot].share, wanted[rig.spot].train) wanted[rig.spot] = nil
        else free[#free + 1] = rig end
    end
    for index = 1, math.min(limit, #near) do
        local point = near[index].point
        if wanted[point] then
            local rig = table.remove(free)
            if rig then
                put(rig, point)
            elseif spawned < per_tick then
                spawned = spawned + 1
                rig = make(point)
                rigs[#rigs + 1] = rig
            end
            if rig then show(rig, wanted[point].share, wanted[point].train) end
        end
    end
    for _, rig in ipairs(free) do show(rig, 0) end
    return spawned > 0
end

local function by_distance(a, b) return a.distance < b.distance end

local function place_lights(world, viewer, now, yaw)
    if now < next_place then return end
    next_place = now + PLACE_MS
    local near, far, behind, far_cm = {}, {}, {}, tunnel.TUNE.far_cm
    local x, y = math.cos(math.rad(yaw or 0)), math.sin(math.rad(yaw or 0))
    for _, point in ipairs(spots) do
        local squared = motion.distance_squared(point, viewer)
        if squared < far_cm ^ 2 then near[#near + 1] = {point = point, distance = math.sqrt(squared)} end
    end
    table.sort(near, by_distance)
    shade_people(near[1] ~= nil and near[1].distance < INSIDE_CM, now)
    -- As far as the lamps with all their lights go.
    local edge = near[MAX_LAMPS + 1] and near[MAX_LAMPS + 1].distance or far_cm
    for _, item in ipairs(near) do
        item.share = math.max(0, math.min(1, (edge - item.distance) / FADE_CM))
        item.train = math.max(0, math.min(1, (TRAIN_CM - item.distance) / 600))
        if item.share < 1 then
            local out = math.min(1, (far_cm - item.distance) / FADE_CM)
            -- Two tunnels side by side have many lamps; those the viewer looks at come first.
            local ahead = not yaw or (item.point.x - viewer.x) * x + (item.point.y - viewer.y) * y > 0
            local side = ahead and far or behind
            side[#side + 1] = {point = item.point, share = math.min(1 - item.share, out)}
        end
    end
    for index = 1, math.min(#behind, MAX_FAR - #far) do far[#far + 1] = behind[index] end
    local more = arrange(world, pool, near, MAX_LAMPS, SPAWNS_PER_TICK, function(point) return add_lamp(world, point) end)
    more = arrange(world, far_pool, far, MAX_FAR, FAR_PER_TICK, function(point) return add_lamp(world, point, true) end) or more
    if more then next_place = now end
end

local function darken()
    for _, rigs in ipairs({pool, far_pool}) do
        for _, rig in ipairs(rigs) do drop(rig) end
    end
    for _, actor in pairs(fixtures) do ue.destroy(actor) end
    fixtures = {}
    list, levels, spots, grid, pool, far_pool, swaps, lamps = nil, nil, {}, {}, {}, {}, lamps, {}
end

-- ``yaw`` is where the viewer looks, in degrees.
function tunnel.tick(world, wanted, viewer, now, yaw)
    local lit = (wanted or #swaps > 0) and ue.object(LIT) or nil
    if wanted ~= enabled then
        -- Lamps still on their way back are lit again by the new scan.
        if wanted and #swaps > 0 then return swap(world, lit) end
        enabled, next_levels, next_place = wanted, 0, 0
        if not wanted then darken() end
    end
    if enabled and lit then
        check_levels(world, lit, now)
        if list then scan(world, lit) end
        if viewer then place_lights(world, viewer, now, yaw) end
    end
    swap(world, lit)
end

function tunnel.release()
    if enabled then
        enabled = false
        darken()
    end
    while #swaps > 0 do swap() end
    tunnel.reset()
end

tunnel.reset()
return tunnel
