-- Builds a part of the dispatcher's house in the world from a file of _analysis/build_dispatch_hall.py,
-- bit by bit so that no frame waits for it: the hall itself, the stairs to it, the entrance outside.
-- Every part can be hidden and shown whole, with its lights and with what one bumps into.
local ue = require("ghost_unreal")
local can = require("ghost_can")
local kit = {}

local PARENT = "/Game/60sLivingRoom/Materials/M_Master.M_Master"
local GLOW = "/Engine/EngineMaterials/Widget3DPassThrough_Opaque.Widget3DPassThrough_Opaque"
local SLICE, LAMPS = 400, 4      -- points at a time, lights in a frame
local PICTURES = {televisions = "televisions.jpg", plan = "plan.png", signs = "signs.jpg", entrance = "entrance.jpg"}
local FLAT = {palette = true, print = true, house = true}      -- pictures without a relief of their own

-- The next section of the file, or nil at its end. Decoded in slices: ``more`` goes on.
function kit.open(text, at)
    if at > #text then return nil end
    local long = text:byte(at)
    local name = text:sub(at + 1, at + long)
    local count, corners, u0, du, v0, dv, from = string.unpack("<IIffff", text, at + 1 + long)
    return {name = name, count = count, corners = corners, u0 = u0, du = du, v0 = v0, dv = dv, text = text, at = from, next = from + count * 16 + corners * 2,
        done = 0, turned = 0, vertices = {}, normals = {}, uvs = {}, tangents = {}, triangles = {}}
end

-- True once the section is whole.
function kit.more(part)
    if part.done < part.count then
        for index = part.done + 1, math.min(part.count, part.done + SLICE) do
            local x, y, z, nx, ny, nz, u, v = string.unpack("<i3i3i3bbbI2I2", part.text, part.at)
            part.at = part.at + 16
            nx, ny, nz = nx / 127, ny / 127, nz / 127
            local flat = math.sqrt(nx * nx + ny * ny)
            part.vertices[index] = {X = x / 100, Y = y / 100, Z = z / 100}
            part.normals[index] = {X = nx, Y = ny, Z = nz}
            part.uvs[index] = {X = part.u0 + u / 65535 * part.du, Y = part.v0 + v / 65535 * part.dv}
            part.tangents[index] = {TangentX = flat > 0.5 and {X = ny / flat, Y = -nx / flat, Z = 0} or {X = 1, Y = 0, Z = 0}, bFlipTangentY = false}
            part.done = index
        end
        return false
    end
    for index = part.turned + 1, math.min(part.corners, part.turned + SLICE * 4) do
        part.triangles[index] = string.unpack("<I2", part.text, part.at)
        part.at, part.turned = part.at + 2, index
    end
    return part.turned >= part.corners
end

local function asset(path)
    if not ue.object(path) and LoadAsset then pcall(LoadAsset, (path:match("^[^.]+"))) end
    return assert(ue.object(path), "missing " .. path)
end

-- A point of a part in the world, and a direction of the world in the part.
function kit.place(pose, p)
    local yaw = math.rad(pose.yaw)
    local c, s = math.cos(yaw), math.sin(yaw)
    return {x = pose.point.x + c * p.x - s * p.y, y = pose.point.y + s * p.x + c * p.y, z = pose.point.z + (p.z or 0)}
end
function kit.turn_back(pose, way)
    local yaw = math.rad(pose.yaw)
    local c, s = math.cos(yaw), math.sin(yaw)
    return {x = c * way.x + s * way.y, y = c * way.y - s * way.x, z = way.z}
end
function kit.within(pose, point)
    return kit.turn_back(pose, {x = point.x - pose.point.x, y = point.y - pose.point.y, z = point.z - pose.point.z})
end

-- ``want``: name, file, pose, lights of the plan, look (the table TUNE of the hall), and the sections
-- in ``bare`` that throw no shadow because nothing is behind them.
function kit.new(want)
    local part = {}
    local actors, work, problem, held, shown, solids, lamps

    function part.reset() actors, work, problem, held, shown, solids, lamps, part.televisions = {}, nil, nil, {}, true, {}, {}, nil end
    part.reset()

    local function picture(world, name)
        if not ue.valid(held[name]) then held[name] = assert(can.picture(world, work.folder .. name), "missing picture " .. name) end
        return held[name]
    end

    function part.spawn(world)
        local pose = {point = want.pose.point, rotation = {pitch = 0, yaw = want.pose.yaw, roll = 0}}
        local actor = ue.spawn(world, "StaticMeshActor", pose)
        assert(actor, "no actor")
        actors[#actors + 1] = actor
        ue.call(ue.get(actor, "RootComponent"), "SetMobility", 2)
        local component = ue.result(actor, "AddComponentByClass", asset("/Script/ProceduralMeshComponent.ProceduralMeshComponent"), false, ue.IDENTITY, false)
        assert(ue.valid(component), "no component")
        ue.straighten(actor, pose)
        if not shown then ue.call(actor, "SetActorHiddenInGame", true) end
        return component, actor
    end

    function part.glowing(component, section, texture, tint)
        local item = component:CreateDynamicMaterialInstance(section, asset(GLOW), FName("None"))
        item:SetTextureParameterValue(FName("SlateUI"), texture)
        item:SetVectorParameterValue(FName("TintColorAndOpacity"), {R = tint[1], G = tint[2], B = tint[3], A = 1})
        return item
    end

    local function dress(world, component, section, name)
        name = name:gsub("_small$", "")
        local glow = want.look.glow[name]
        if glow then
            local item = part.glowing(component, section, picture(world, PICTURES[name] or "white.png"), glow)
            if name == "televisions" then part.televisions = item end
            return
        end
        local item = component:CreateDynamicMaterialInstance(section, asset(PARENT), FName("None"))
        item:SetTextureParameterValue(FName("base_color"), picture(world, name .. (name == "palette" and ".png" or ".jpg")))
        item:SetTextureParameterValue(FName("OccRoughMetal"), picture(world, name .. "_orm.png"))
        item:SetTextureParameterValue(FName("Normal"), picture(world, FLAT[name] and "flat.png" or name .. "_normal.jpg"))
    end

    local function show(world, mesh)
        if mesh.name == "solid" then
            -- What one walks on and into: few plain boxes that nobody sees.
            local component, actor = part.spawn(world)
            ue.call(actor, "SetActorEnableCollision", shown)
            component:SetCollisionProfileName(FName("BlockAll"), true)
            component:CreateMeshSection_LinearColor(0, mesh.vertices, mesh.triangles, {}, {}, {}, {}, {}, {}, {}, true, false)
            component:SetVisibility(false, false)
            solids[#solids + 1] = actor
            return
        end
        if not work.seen then
            work.seen, work.sections = part.spawn(world), 0
            work.seen:SetCollisionEnabled(0)
            -- The wall and the ceiling have only one face; no light of the sky may come through.
            pcall(function() work.seen.bCastShadowAsTwoSided = true end)
        end
        -- Every light with shadows draws again whatever throws one, so what is small throws none.
        local component, section = work.seen, work.sections
        if mesh.name:find("_small$") or want.bare and want.bare[mesh.name] then
            if not work.small then
                work.small, work.trifles = part.spawn(world), 0
                work.small:SetCollisionEnabled(0)
                work.small:SetCastShadow(false)
            end
            component, section = work.small, work.trifles
            work.trifles = section + 1
        -- A glowing lamp would shade the light that shines out of it.
        elseif want.look.glow[mesh.name] then
            component, section = part.spawn(world), 0
            component:SetCollisionEnabled(0)
            component:SetCastShadow(false)
        else work.sections = section + 1 end
        component:CreateMeshSection_LinearColor(section, mesh.vertices, mesh.triangles, mesh.normals, mesh.uvs, {}, {}, {}, {}, mesh.tangents, false, false)
        dress(world, component, section, mesh.name)
    end

    local function lamp(world, light)
        local tune = want.look
        local look = tune[light.kind]
        local pose = {point = kit.place(want.pose, light), rotation = {pitch = look.pitch, yaw = (light.yaw or 0) + want.pose.yaw, roll = 0}}
        local actor = ue.spawn(world, "SpotLight", pose)
        local component = actor and ue.get(actor, "SpotLightComponent")
        if actor then actors[#actors + 1] = actor end
        assert(ue.valid(component), "no light")
        local c = look.color or tune.white
        ue.call(component, "SetMobility", 2)
        ue.straighten(actor, pose)
        ue.call(component, "SetIntensityUnits", 1)
        ue.call(component, "SetLightColor", {R = c[1], G = c[2], B = c[3], A = 1}, true)
        ue.call(component, "SetUseTemperature", false)
        ue.call(component, "SetSourceRadius", tune.source)
        ue.call(component, "SetSoftSourceRadius", tune.soft)
        ue.call(component, "SetSpecularScale", look.shine or tune.shine)
        ue.call(component, "SetInnerConeAngle", look.cone[1])
        ue.call(component, "SetOuterConeAngle", look.cone[2])
        ue.call(component, "SetAttenuationRadius", look.reach)
        ue.call(component, "SetCastShadows", tune.shadows[light.kind] == true and not light.bare)
        -- There is neither fog nor clear glass in here, and every light would be counted into them for nothing.
        ue.call(component, "SetVolumetricScatteringIntensity", 0)
        ue.call(component, "SetAffectTranslucentLighting", false)
        ue.call(component, "SetIntensity", look.power * (light.kind == "down" and not light.front and look.back or 1))
        lamps[#lamps + 1] = component
        if not shown then ue.call(component, "SetVisibility", false, false) end
    end

    -- ``folder`` ends with a slash. Nothing is made until tick is called.
    function part.prepare(folder, hidden)
        part.release()
        shown = not hidden
        work = {folder = folder, stage = "read", at = 1, lamps = 0, done = 0}
    end

    local function step(world)
        if work.stage == "read" then
            local file = assert(io.open(work.folder .. want.file, "rb"))
            work.text = file:read("a")
            file:close()
            work.stage = "mesh"
        elseif work.stage == "mesh" then
            work.part = work.part or kit.open(work.text, work.at)
            if not work.part then work.stage, work.text = "lamps", nil return true end
            if kit.more(work.part) then
                show(world, work.part)
                work.at, work.part, work.done = work.part.next, nil, work.done + 1
                return true         -- handing it over is the dear part
            end
        elseif work.stage == "lamps" then
            for _ = 1, LAMPS do
                local light = want.lights[work.lamps + 1]
                if not light then work.stage = "done" break end
                lamp(world, light)
                work.lamps = work.lamps + 1
            end
            return true
        end
        return false
    end

    -- Goes on with the building; a failure is remembered and nothing half made stays.
    function part.tick(world, seconds)
        if not work or work.stage == "done" then return end
        local ends = os.clock() + (seconds or 0.008)
        repeat
            local ok, rest = pcall(step, world)
            if not ok then
                print("[BisGhost] dispatcher's " .. want.name .. ": " .. tostring(rest))
                part.release()
                problem = rest
                return
            end
        until rest or work.stage == "done" or os.clock() >= ends
    end

    function part.begun() return work ~= nil end
    function part.ready() return work ~= nil and work.stage == "done" end
    function part.failed() return problem ~= nil end
    -- Changes as long as the work goes on.
    function part.progress()
        return work and string.format("%s %d %d %d", work.stage, work.done, work.part and work.part.done + work.part.turned or 0, work.lamps) or "none"
    end

    -- Hidden it costs nothing and nobody bumps into it.
    function part.show(on)
        if shown == on then return end
        shown = on
        for _, actor in ipairs(actors) do ue.call(actor, "SetActorHiddenInGame", not on) end
        for _, component in ipairs(lamps) do ue.call(component, "SetVisibility", on, false) end
        for _, actor in ipairs(solids) do ue.call(actor, "SetActorEnableCollision", on) end
    end
    function part.shown() return shown end

    function part.release()
        for _, actor in ipairs(actors) do ue.destroy(actor) end
        part.reset()
    end
    return part
end

kit.GLOW = GLOW
return kit
