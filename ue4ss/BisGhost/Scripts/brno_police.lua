-- The police on the square: two at the car across the tracks, two below the umbrellas and
-- two who walk among the people. All of them are passengers of the game in a black
-- uniform with a reflective vest, painted on them (brno_paint.lua), and a cap of our own
-- (policie.lua). In the evening the lights on the car across the tracks flash slowly, one
-- half blue and the other red, without any siren.
local ue = require("ghost_unreal")
local assets = require("brno_asset")
local people = require("brno_people")
local paint = require("brno_paint")
local police = {}

-- Set in the game by the look of them: who they are (in trousers and long sleeves, the
-- pictures are made for these), and where on the bones the vest and
-- the cap sit (cm; x up, y ahead, z to the right hand), how they lean and how wide they are.
police.shapes = {man = "casual_m_059/casual-m-0059", man2 = "business_m_038/business-m-0038",
    woman = "casual_f_077/casual-f-0077", woman2 = "casual_f_073/casual-f-0073-500339"}
police.vest = {bone = "spine_03", x = 2, y = 1, z = 0, lean = 0, man = 1, woman = 0.88}
-- The cap is fitted to the head and hair of each of them.
police.cap = {bone = "head", z = 0, lean = -6, fit = {man = {x = 9, y = -0.5, wide = 1}, man2 = {x = 10.8, y = 0.2, wide = 1.08},
    woman = {x = 9.3, y = 0, wide = 1}, woman2 = {x = 11, y = 0, wide = 1.12}}}
police.WALKERS = {{walk = 4, who = "man2"}, {walk = 9, who = "woman"}}   -- on which ways two of them walk
police.CAR = {x = 2364, y = 9856, z = 361}    -- the middle of the car across the tracks
police.FLASH_S = 1.6                 -- blue and red once each
police.LAMP = {power = 900, reach = 1500}
local MESH_TURN = -90
local FOLDER = "/Game/GEN3/NPC_models/"
local RETRY_MS, EVERY_MS = 400, 250
local COLORS = {blue = {R = 0.05, G = 0.18, B = 1, A = 1}, red = {R = 1, G = 0.04, B = 0.02, A = 1}}
local plan, standing, worn, lamps, retry, due, lit

function police.reset() plan, standing, worn, lamps, retry, due, lit = nil, {}, {}, {}, 0, 0, nil paint.reset() end

local function sex(who) return who:sub(1, 5) == "woman" and "woman" or "man" end

-- For people.lua: the walkers who are policemen, by the number of their way. It has to be known before
-- the first people come: the uniform and the holes under it fit only the body they were painted for.
for _, one in ipairs(police.WALKERS) do people.fixed[one.walk] = police.shapes[one.who] end
local function fits(figure, who) return not figure.model or figure.model == people.model(police.shapes[who]) end

-- One part of the clothes at a time; true once all are on. A vest of our own is worn only
-- where the uniform could not be painted.
local function dress(world, folder, model, key, figure, who, now)
    local component = figure.component
    local on = worn[key]
    if not on or on.of ~= ue.key(component) then
        if on then for _, actor in ipairs(on) do ue.destroy(actor) end end
        on = {of = ue.key(component)}
        worn[key] = on
    end
    if on.painted == nil then
        on.painted = paint.on(world, folder, figure.actor, component, police.shapes[who], now)
        return false
    end
    if #on == (on.painted and 1 or 2) then return true end
    local kind = #on == 0 and not on.painted and "vest" or "cap"
    local spec = police[kind]
    local fit = spec.fit and spec.fit[who] or {x = spec.x, y = spec.y, wide = spec[sex(who)]}
    local actor = model("police", plan[kind])
    if not actor then return false end
    on[#on + 1] = actor
    ue.call(actor, "K2_AttachToComponent", component, FName(spec.bone), 0, 0, 0, false)
    ue.call(actor, "K2_SetActorRelativeLocation", {X = fit.x, Y = fit.y, Z = spec.z}, false, {}, true)
    ue.call(actor, "K2_SetActorRelativeRotation", {Pitch = 0, Yaw = spec.lean, Roll = 0}, false, {}, true)
    local wide = fit.wide
    if wide ~= 1 then ue.call(actor, "SetActorRelativeScale3D", {X = wide, Y = wide, Z = wide}) end
    return false
end

local function undress(key)
    for _, actor in ipairs(worn[key] or {}) do ue.destroy(actor) end
    worn[key] = nil
end

local function stand(world, base, spec, now)
    local shape = police.shapes[spec.who]
    local move = people.moves[shape]
    local mesh = assets.get(FOLDER .. shape .. "." .. shape:match("[^/]+$"), now)
    local class = assets.get(FOLDER .. move .. "." .. move:match("[^/]+$") .. "_C", now)
    if not mesh or not class then return nil end
    local pose = {point = {x = base.x + spec.x, y = base.y + spec.y, z = base.z + spec.z}, rotation = {pitch = 0, yaw = spec.yaw + MESH_TURN, roll = 0}}
    local actor = ue.spawn(world, "SkeletalMeshActor", pose)
    if not actor then return nil end
    ue.call(ue.get(actor, "RootComponent"), "SetMobility", 2)
    local component = ue.get(actor, "SkeletalMeshComponent")
    if not (ue.valid(component) and ue.call(component, "SetSkeletalMeshAsset", mesh)) then ue.destroy(actor) return nil end
    ue.call(component, "SetCollisionEnabled", 0)
    ue.call(component, "SetAnimInstanceClass", class)
    pcall(function() component.VisibilityBasedAnimTickOption = 3 end)
    return {actor = actor, component = component, pose = pose}
end

-- Which half of the bar shines at ``seconds``: each gives two short flashes in its half.
function police.flash(seconds)
    local part = seconds % police.FLASH_S / police.FLASH_S * 2
    local half, at = part < 1 and "blue" or "red", part % 1
    return (at < 0.34 or at >= 0.46 and at < 0.80) and half or nil
end

local function light(world, base, name)
    local at = plan.lamps[name]
    local actor = ue.spawn(world, "PointLight", {point = {x = base.x + at.x, y = base.y + at.y, z = base.z + at.z}, rotation = {pitch = 0, yaw = 0, roll = 0}})
    local component = actor and ue.get(actor, "PointLightComponent")
    if not ue.valid(component) then ue.destroy(actor) return nil end
    ue.call(component, "SetMobility", 2)
    ue.call(component, "SetCastShadows", false)
    ue.call(component, "SetAttenuationRadius", police.LAMP.reach)
    ue.call(component, "SetLightColor", COLORS[name], true)
    ue.call(component, "SetIntensity", police.LAMP.power)
    return actor
end

local function beacon(world, base, model, dark, seconds)
    if dark and not lamps.ready then
        for _, name in ipairs({"blue", "red"}) do
            if not lamps[name] then
                local cover = model("police", plan[name])
                if not cover then return end
                ue.call(cover, "K2_SetActorLocation", {X = base.x, Y = base.y, Z = base.z}, false, {}, true)
                lamps[name] = {cover, (light(world, base, name))}
                for _, actor in pairs(lamps[name]) do ue.call(actor, "SetActorHiddenInGame", true) end
                return
            end
        end
        lamps.ready = true
    end
    if not lamps.ready then return end
    local now = dark and police.flash(seconds) or nil
    if now == lit then return end
    for _, name in ipairs({"blue", "red"}) do
        if name == lit or name == now then
            for _, actor in pairs(lamps[name]) do ue.call(actor, "SetActorHiddenInGame", name ~= now) end
        end
    end
    lit = now
end

function police.tick(world, base, folder, model, dark, seconds, now)
    plan = plan or dofile(folder .. "policie.lua")
    beacon(world, base, model, dark, now / 1000)
    if now < due then return end
    due = now + EVERY_MS
    for index, spec in ipairs(plan.people) do
        local one = standing[index]
        if one and not ue.valid(one.actor) then
            undress(index)
            standing[index], one = nil, nil
        end
        if not one then
            if now >= retry then
                retry = now + RETRY_MS
                standing[index] = stand(world, base, spec, now)
            end
            return
        end
        if not dress(world, folder, model, index, one, spec.who, now) then return end
    end
    local walkers = people.all()
    for _, one in ipairs(police.WALKERS) do
        local figure = walkers[one.walk] and walkers[one.walk].figure
        if figure and ue.valid(figure.actor) and fits(figure, one.who) then
            if not dress(world, folder, model, "walk" .. one.walk, figure, one.who, now) then return end
        else
            undress("walk" .. one.walk)
        end
    end
end

-- For brno_space.lua; the two who walk are among the walkers of brno_people.lua.
function police.crowd(list)
    for index, one in pairs(standing) do
        if ue.valid(one.actor) then
            one.home = one.home or one.pose.point
            local p = one.home
            list[#list + 1] = {actor = one.actor, x = p.x, y = p.y, z = p.z, figure = one, worn = worn[index]}
        end
    end
end

-- Where those who stand are, and their car, for who comes to own up.
function police.places(base)
    local places = {standing = {}, car = {x = base.x + police.CAR.x, y = base.y + police.CAR.y, z = base.z + police.CAR.z}}
    for index, spec in ipairs(plan and plan.people or {}) do
        places.standing[index] = {x = base.x + spec.x, y = base.y + spec.y, z = base.z + spec.z + 85}
    end
    return places
end

function police.state()
    local a, b, c = 0, 0, 0
    for _ in pairs(standing) do a = a + 1 end
    for _, on in pairs(worn) do b, c = b + #on, c + (on.painted and 1 or 0) end
    return string.format("police %d painted %d clothes %d lamps %s", a, c, b, tostring(lamps.ready == true))
end

function police.release()
    for key in pairs(worn) do for _, actor in ipairs(worn[key]) do ue.destroy(actor) end end
    for _, one in pairs(standing) do ue.destroy(one.actor) end
    for _, name in ipairs({"blue", "red"}) do for _, actor in pairs(lamps[name] or {}) do ue.destroy(actor) end end
    police.reset()
end

police.reset()
return police
