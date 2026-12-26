local ue = require("ghost_unreal")
local motion = require("ghost_motion")
local tunnel = {}

-- "Rozsvítit tunely": the game has lamps modelled in its tunnels, but no switch
-- for the whole network. The lamps get the game's own lit material, and because
-- a glowing material alone does not light the walls, the lamps nearest to the
-- viewer also get a real light of their own, right at the lamp.
local LIT = "/Game/GEN3/MAP/Tunels/V5/material/tunel_svetla_Inst.tunel_svetla_Inst"
local SCAN_PER_TICK = 400
local SWAPS_PER_TICK = 40
local SPAWNS_PER_TICK = 2
local LEVEL_CHECK_MS = 5000
local PLACE_MS = 400
local SAME_LAMP_CM = 50
local REACH_CM = 20000
local MAX_LIGHTS = 64
local INTENSITY, RADIUS_CM = 4, 900 -- candelas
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

local enabled, list, cursor, meshes, lamps, spots, grid, pool, swaps, levels, next_levels, next_place

function tunnel.reset()
    enabled, list, cursor, levels = false, nil, 0, nil
    meshes, lamps, spots, grid, pool, swaps = {}, {}, {}, {}, {}, {}
    next_levels, next_place = 0, 0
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
            local name = ue.name(ue.result(component, "GetMaterial", slot)) or ""
            if name:find("^tunel_svetla") then found = slot break end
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
        places[#places + 1] = place.point
    end
    return places
end

-- A new scan of the map meets the same lamps again.
local function add_spot(point)
    local x, y = math.floor(point.x / SAME_LAMP_CM), math.floor(point.y / SAME_LAMP_CM)
    for i = x - 1, x + 1 do
        for j = y - 1, y + 1 do
            for _, other in ipairs(grid[i .. ":" .. j] or {}) do
                if motion.distance_squared(other, point) < SAME_LAMP_CM ^ 2 then return end
            end
        end
    end
    local cell = x .. ":" .. y
    grid[cell] = grid[cell] or {}
    table.insert(grid[cell], point)
    spots[#spots + 1] = point
end

local function scan(lit)
    for _ = 1, SCAN_PER_TICK do
        cursor = cursor + 1
        local component = list[cursor]
        if not component then list = nil return end
        local slot = ue.valid(component) and lamp_slot(component)
        if slot then
            local original = ue.result(component, "GetMaterial", slot)
            if ue.valid(original) and ue.key(original) ~= ue.key(lit) then
                local lamp = {component = component, slot = slot, original = original,
                    name = ue.name(component), material = ue.path(original)}
                lamps[#lamps + 1], swaps[#swaps + 1] = lamp, lamp
                -- Where the game has its lamps lit, it has its own lights too.
                for _, point in ipairs(places_of(component)) do add_spot(point) end
            end
        end
    end
end

-- Parts of the map come and go; new ones have lamps of their own.
local function check_levels(world, now)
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
        meshes = {}
    end
end

-- A part of the map can go away while its lamps are lit, and the engine may put
-- another object in the same place. Only what is still the same gets touched.
local function same(object, name)
    return name ~= nil and ue.name(object) == name
end

local function swap(lit)
    if enabled and not lit then return end
    for _ = 1, math.min(SWAPS_PER_TICK, #swaps) do
        local lamp = table.remove(swaps)
        local material = lit
        if not enabled then material = ue.asset(lamp.original, lamp.material) end
        if material and same(lamp.component, lamp.name) then
            ue.call(lamp.component, "SetMaterial", lamp.slot, material)
        end
    end
end

-- The source of a point light is a tube along its vertical axis.
local function put(actor, point)
    ue.call(actor, "K2_SetActorLocationAndRotation", ue.xyz(point), {Pitch = 90, Yaw = point.yaw, Roll = 0}, false, {}, true)
end

local function add_light(world, point)
    local actor = ue.spawn(world, "PointLight", {point = point, rotation = {pitch = 0, yaw = 0, roll = 0}})
    local light = ue.get(actor, "LightComponent")
    if not ue.valid(light) then ue.destroy(actor) return end
    ue.call(light, "SetMobility", 2)
    put(actor, point) -- a spawned light adds a rotation of its own
    ue.call(light, "SetCastShadows", false)
    ue.call(light, "SetIntensityUnits", 1)
    ue.call(light, "SetAttenuationRadius", RADIUS_CM)
    ue.call(light, "SetSourceLength", TUBE_CM)
    ue.call(light, "SetUseTemperature", true)
    ue.call(light, "SetTemperature", 4000)
    ue.call(light, "SetIntensity", INTENSITY)
    pool[#pool + 1] = {actor = actor, spot = point}
end

local function place_lights(world, viewer, now)
    if now < next_place then return end
    next_place = now + PLACE_MS
    local near = {}
    for _, point in ipairs(spots) do
        local distance = motion.distance_squared(point, viewer)
        if distance < REACH_CM ^ 2 then near[#near + 1] = {point = point, distance = distance} end
    end
    table.sort(near, function(a, b) return a.distance < b.distance end)
    local wanted = {}
    for index = 1, math.min(MAX_LIGHTS, #near) do wanted[near[index].point] = true end
    local free = {}
    for index = #pool, 1, -1 do
        local light = pool[index]
        if not ue.valid(light.actor) then table.remove(pool, index)
        elseif wanted[light.spot] then wanted[light.spot] = nil
        else free[#free + 1] = light end
    end
    local spawned = 0
    for index = 1, math.min(MAX_LIGHTS, #near) do
        local point = near[index].point
        if wanted[point] then
            local light = table.remove(free)
            if light then
                light.spot = point
                put(light.actor, point)
            elseif spawned < SPAWNS_PER_TICK then
                spawned = spawned + 1
                add_light(world, point)
                next_place = now
            end
        end
    end
end

local function darken()
    for _, light in ipairs(pool) do ue.destroy(light.actor) end
    list, levels, spots, grid, pool, swaps, lamps = nil, nil, {}, {}, {}, lamps, {}
end

function tunnel.tick(world, wanted, viewer, now)
    local lit = (wanted or #swaps > 0) and ue.object(LIT) or nil
    if wanted ~= enabled then
        -- Lamps still on their way back are lit again by the new scan.
        if wanted and #swaps > 0 then return swap(lit) end
        enabled, next_levels, next_place = wanted, 0, 0
        if not wanted then darken() end
    end
    if enabled and lit then
        check_levels(world, now)
        if list then scan(lit) end
        if viewer then place_lights(world, viewer, now) end
    end
    swap(lit)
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
