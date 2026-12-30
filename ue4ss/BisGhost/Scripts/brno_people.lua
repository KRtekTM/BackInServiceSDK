-- People on náměstí Svobody: walkers on the ways from brno_routes.lua, listeners below
-- the stage, shoppers at the stalls and the guitarist from the depot. Where a walker is
-- follows from the clock of the game, so everybody in a room sees the same people.
local motion = require("ghost_motion")
local ue = require("ghost_unreal")
local assets = require("brno_asset")
local easy = require("brno_easy")
local watch = require("brno_watch")
local people = {}

-- Passengers of the game; without an animation blueprint a person is left out.
local FOLDER = "/Game/GEN3/NPC_models/"
people.shapes = {"business_f_030/business-f-0030", "business_m026/business-m-0026", "business_m_006/business-m-0006", "business_m_008/business-m-0008",
    "business_m_038/business-m-0038", "business_m_040/business-m-0040", "business_m_056/business-m-0056", "casual_f_022/casual-f-0022",
    "casual_f_024/casual-f-0024", "casual_f_048/casual-f-0048-407857", "casual_f_073/casual-f-0073-500339", "casual_f_077/casual-f-0077",
    "casual_f_090/casual-f-0090", "casual_m_006/casual-m-0006", "casual_m_0127/casual-m-0127", "casual_m_039/casual-m-0039-354459",
    "casual_m_059/casual-m-0059", "casual_man_bb/casual-m-bb-0001-476555", "man1/party-m-0001", "man2/man2_LODGroup",
    "man3/man3_fix5"}
-- Read from the passengers of the game on 28 December 2026.
local OLD_WOMAN, OLD_WOMAN_PACE = "casual_f_048/animations/female_old_NPC_GEN3_animBP_Template", 100
local WOMAN, BUSINESS, MAN3, PARTY = "business_f_030/female_NPC_GEN3_animBP_Template", "business_m_056/animations/business_0056_GEN3_animBP",
    "man3/animations/man3_GEN3_animBP", "man1/Animation/party_GEN3_animBP"
people.moves = {
    ["business_f_030/business-f-0030"] = WOMAN, ["casual_f_022/casual-f-0022"] = WOMAN,
    ["casual_f_024/casual-f-0024"] = "business_f_030/female_yng_NPC_GEN3_animBP_Template1",
    ["casual_f_048/casual-f-0048-407857"] = OLD_WOMAN, ["casual_f_073/casual-f-0073-500339"] = OLD_WOMAN,
    ["casual_f_077/casual-f-0077"] = OLD_WOMAN, ["casual_f_090/casual-f-0090"] = OLD_WOMAN,
    ["business_m_056/business-m-0056"] = BUSINESS, ["business_m_008/business-m-0008"] = BUSINESS, ["business_m_038/business-m-0038"] = BUSINESS,
    ["business_m026/business-m-0026"] = "business_m026/animations/m026_GEN3_animBP",
    ["business_m_040/business-m-0040"] = "business_m_040/animations/african_NPC_GEN3_animBP_Template",
    ["casual_m_039/casual-m-0039-354459"] = "casual_m_039/anims/039_GEN3_animBP",
    ["casual_m_0127/casual-m-0127"] = "casual_m_0127/animations/m127_NPC_GEN3_animBP_Template",
    ["casual_man_bb/casual-m-bb-0001-476555"] = "casual_man_bb/animations/man_bb_NPC_GEN3_animBP_Template",
    ["man3/man3_fix5"] = MAN3, ["casual_m_006/casual-m-0006"] = MAN3, ["casual_m_059/casual-m-0059"] = MAN3,
    ["man1/party-m-0001"] = PARTY, ["man2/man2_LODGroup"] = PARTY,
}
-- How far a walking model really gets in a second (cm), measured at its feet. Between
-- standing (0) and walking (150, the old women 100) the game mixes both, and faster it
-- lets them run; so they always walk fully and the animation is hurried instead.
people.strides = {["business-f-0030"] = 94, ["business-m-0008"] = 98, ["business-m-0026"] = 108, ["business-m-0038"] = 101, ["business-m-0040"] = 97,
    ["business-m-0056"] = 99, ["casual-f-0022"] = 96, ["casual-f-0024"] = 106, ["casual-f-0048-407857"] = 77, ["casual-f-0073-500339"] = 84,
    ["casual-f-0077"] = 87, ["casual-f-0090"] = 82, ["casual-m-0006"] = 82, ["casual-m-0039-354459"] = 74, ["casual-m-0059"] = 80,
    ["casual-m-0127"] = 83, ["casual-m-bb-0001-476555"] = 90, ["man2_LODGroup"] = 110, ["man3_fix5"] = 79, ["party-m-0001"] = 111}
people.HURRY = 1.1
people.models = {}
-- The guitarist from the campfire in the depot, the same figure once more. He sits on
-- the stool of the stage; ``point`` is the floor under it. His song is a sound that
-- stands beside him in the depot, 0.5 loud, full to 4 m and gone at 33 m there.
people.guitarist = {
    point = {x = -2533, y = -3394, z = 123}, yaw = 66, up = 96, lean_back = 0,
    figure = "/Game/ASSETS/Hostivar/Blueprints/BP_ma_DH_guitar_player.BP_ma_DH_guitar_player_C",
    song = "/Game/ASSETS/Hostivar/Kytara_DH.Kytara_DH", loud = 0.8, near = 900, far = 6500,
    -- His own chair, standing under him as it does in the depot.
    chair = {mesh = "/Game/ASSETS/Hostivar/Depo/Interier/Doplnky/SM_depo_zidle.SM_depo_zidle", x = -2530.8, y = -3389.9, z = 124.9, yaw = 334.6},
}

-- ``moves`` says which animation blueprint a shape uses, by the name in people.shapes.
function people.dress(moves)
    people.models = {}
    for _, shape in ipairs(people.shapes) do
        local name = shape:match("[^/]+$")
        local move = moves[shape]
        if move then
            people.models[#people.models + 1] = {FOLDER .. shape .. "." .. name, FOLDER .. move .. "." .. move:match("[^/]+$") .. "_C",
                stride = people.strides[name], walk = move == OLD_WOMAN and OLD_WOMAN_PACE or 150}
        end
    end
    return #people.models
end

-- Walkers who are always the same person, by the number of their way: number = shape.
-- They are out at every hour.
people.fixed = {}

-- The model of one shape, and a person of it, also for others who live on the square.
function people.model(shape)
    local name = shape:match("[^/]+$")
    for _, model in ipairs(people.models) do
        if model[1] == FOLDER .. shape .. "." .. name then return model end
    end
end

people.dress(people.moves)
local routes, walkers, standing, player, next_spawn, frame
local MESH_TURN = -90            -- the front of the models is a quarter turn aside
people.player = function() return player end
people.all = function() return walkers, standing end
-- Further away a walker is moved only sometimes, and even less when the player looks elsewhere.
-- Whoever is near is moved in every frame, his shadow can be seen when he is not.
local FAR_CM, VERY_FAR_CM, NEAR_CM, BEHIND = 6000, 9000, 1200, 6
-- In how many frames he is moved once; ``ahead`` is where the player looks.
function people.rarely(x, y, ahead)
    local away = x * x + y * y
    local often = away > FAR_CM ^ 2 and 2 or 1
    if not easy.save.walkers or away < NEAR_CM ^ 2 then return often end
    if away > VERY_FAR_CM ^ 2 then often = 3 end
    local flat = ahead and math.sqrt(ahead.x ^ 2 + ahead.y ^ 2) or 0
    -- Seventy degrees to each side is more than any screen shows.
    if flat > 0.5 and (x * ahead.x + y * ahead.y) / flat < 0.34 * math.sqrt(away) then return BEHIND end
    return often
end
local LOOK_CM = 75               -- he turns to where he will be a little later
local SPAWN_MS = 120

function people.reset() routes, walkers, standing, player, next_spawn, frame = nil, {}, {}, nil, 0, 0 end

local function asset(path, now) return path and assets.get(path, now) end

-- How many of the people are out at this hour, 0 to 1. Somebody always is.
local HOURS = {{0, 0.3}, {2, 0.12}, {5, 0.15}, {8, 0.6}, {11, 0.9}, {16, 1}, {21, 1}, {23, 0.5}, {24, 0.3}}
function people.share(seconds)
    local hour = seconds / 3600
    for index = 2, #HOURS do
        local a, b = HOURS[index - 1], HOURS[index]
        if hour <= b[1] then return a[2] + (b[2] - a[2]) * (hour - a[1]) / (b[1] - a[1]) end
    end
    return HOURS[#HOURS][2]
end

function people.field(figure, field, value)
    local instance = ue.result(figure.component, "GetAnimInstance")
    if ue.valid(instance) then pcall(function() instance[field] = value end) end
end

function people.figure(world, base, model, point, yaw, now)
    local mesh, class = asset(model[1], now), asset(model[2], now)
    if not mesh or not class then return nil end
    local pose = {point = {x = base.x + point.x, y = base.y + point.y, z = base.z + point.z}, rotation = {pitch = 0, yaw = yaw + MESH_TURN, roll = 0}}
    local actor = ue.spawn(world, "SkeletalMeshActor", pose)
    if not actor then return nil end
    ue.call(ue.get(actor, "RootComponent"), "SetMobility", 2)
    local component = ue.get(actor, "SkeletalMeshComponent")
    if not (ue.valid(component) and ue.call(component, "SetSkeletalMeshAsset", mesh)) then ue.destroy(actor) return nil end
    ue.call(component, "SetCollisionEnabled", 0)
    ue.call(component, "SetAnimInstanceClass", class)
    pcall(function() component.VisibilityBasedAnimTickOption = 3 end)
    return {actor = actor, component = component, pose = pose, model = model}
end

-- A place on a way; the points are x, y, z about a metre apart and the way is closed.
function people.along(route, distance)
    local p = route.p
    local count = #p // 3
    local at = distance % route.long / route.long * count
    local i = math.floor(at) % count
    local part, a, b = at - math.floor(at), i * 3, (i + 1) % count * 3
    local x, y = p[b + 1] - p[a + 1], p[b + 2] - p[a + 2]
    return {x = p[a + 1] + x * part, y = p[a + 2] + y * part, z = p[a + 3] + (p[b + 3] - p[a + 3]) * part}, math.deg(math.atan(y, x))
end

-- He walks around whoever stands in his way.
local AROUND_CM, NOTICE_CM, SIDE_CM_S = 90, 280, 110
local function side_of(walker, point, yaw, x, y, dt)
    local r = math.rad(yaw)
    local ahead = x * math.cos(r) + y * math.sin(r)
    local beside = -x * math.sin(r) + y * math.cos(r)
    local wanted = 0
    if ahead > -AROUND_CM and ahead < NOTICE_CM and math.abs(beside) < AROUND_CM then
        wanted = beside > 0 and beside - AROUND_CM or beside + AROUND_CM
    end
    local side = walker.side or 0
    walker.side = side + math.max(-SIDE_CM_S * dt, math.min(SIDE_CM_S * dt, wanted - side))
    return {x = point.x - math.sin(r) * walker.side, y = point.y + math.cos(r) * walker.side, z = point.z}
end

-- He walks at his own pace and only a little faster or slower when he is not where the
-- clock wants him, so his legs never stop and start again without a reason.
local CLOSE_CM, HASTE, TURN_DEG_S = 200, 0.3, 200
local function walk(walker, number, seconds, base, viewer, dt)
    -- ``looks`` is where to he turns while he stands and watches the fireworks.
    local wanted, looks = watch.where(walkers, number, seconds, people.along)
    -- After a jump of the clock he simply is elsewhere.
    local elsewhere = not walker.at or math.abs(wanted - walker.at) > 1500 or looks and walker.at > wanted + CLOSE_CM
    if elsewhere then walker.at, walker.yaw = wanted, looks or walker.yaw end
    local step = walker.pace * dt * (1 + math.max(-HASTE, math.min(HASTE, (wanted - walker.at) / CLOSE_CM)))
    local figure = walker.figure
    if looks then
        step = math.max(0, math.min(step, wanted - walker.at))
        if step < 0.01 and not elsewhere then
            if not walker.still then people.field(figure, "Speed", 0.0) pcall(function() figure.component.GlobalAnimRateScale = 1 end) end
            walker.still, figure.going = true, nil
            walker.looks = looks ~= watch.back(number)
            walker.yaw = watch.turn(figure, walker.yaw, looks, dt)
            return
        end
    end
    walker.still = nil
    walker.at = walker.at + step
    if not figure.going then
        figure.going = true
        people.field(figure, "Speed", figure.model.walk + 0.0)
        pcall(function() figure.component.GlobalAnimRateScale = walker.pace / (figure.model.stride * people.HURRY) end)
    end
    local _, yaw = people.along(walker.route, walker.at + LOOK_CM)
    local point = people.along(walker.route, walker.at)
    walker.yaw = walker.yaw or yaw
    point = side_of(walker, point, walker.yaw, viewer.x - base.x - point.x, viewer.y - base.y - point.y, dt)
    local turn = motion.angle_delta(yaw, walker.yaw) * math.min(1, dt * 5)
    walker.yaw = walker.yaw + math.max(-TURN_DEG_S * dt, math.min(TURN_DEG_S * dt, turn))
    ue.move(figure, {point = {x = base.x + point.x, y = base.y + point.y, z = base.z + point.z},
        rotation = {pitch = 0, yaw = walker.yaw + MESH_TURN, roll = 0}})
end

local function prepare()
    routes = require("brno_routes")
    for index, route in ipairs(routes.walks) do
        walkers[index] = {route = route, pace = 95 + index * 37 % 45, offset = index * 7919 % route.long, order = (index - 0.5) / #routes.walks}
    end
    for _, kind in ipairs({"listeners", "shoppers"}) do
        local list = routes[kind]
        for at = 1, #list, 4 do
            standing[#standing + 1] = {point = {x = list[at], y = list[at + 1], z = list[at + 2]}, yaw = list[at + 3],
                order = ((at - 1) / 4 * 7 % 11 + 0.5) / 11}
        end
    end
end

-- One new person at a time, so nothing is felt when many come.
local function populate(world, base, seconds, now)
    if #people.models == 0 then return end
    local share, number = people.share(seconds), 0
    for _, list in ipairs({walkers, standing}) do
        for _, one in ipairs(list) do
            number = number + 1
            local fixed = one.route and people.fixed[number]
            local wanted = fixed and true or one.order <= share and not easy.missing(number)
            if one.figure and not ue.valid(one.figure.actor) then one.figure = nil end
            if one.figure and not wanted then
                ue.destroy(one.figure.actor)
                one.figure, one.at = nil, nil
            elseif wanted and not one.figure and now >= next_spawn then
                next_spawn = now + (people.hurry and 0 or SPAWN_MS)
                local point, yaw, model = one.point, one.yaw, fixed and people.model(fixed) or people.models[number * 7 % #people.models + 1]
                -- Nobody hurries his legs more than a third.
                if one.route then one.pace = math.min(one.pace, model.stride * people.HURRY * 1.33) end
                if one.route then point, yaw = people.along(one.route, seconds * one.pace + one.offset) end
                one.figure = people.figure(world, base, model, point, yaw, now)
            end
        end
    end
end

-- The guitarist ------------------------------------------------------------

local function tune(component, spec)
    pcall(function()
        component.bOverrideAttenuation = true
        local a = component.AttenuationOverrides
        a.bAttenuate, a.bSpatialize = true, true
        a.AttenuationShapeExtents = {X = spec.near, Y = 0, Z = 0}
        a.FalloffDistance = spec.far
    end)
end

local function put_chair(world, base, now)
    local spec = people.guitarist.chair
    local mesh = asset(spec.mesh, now)
    if not mesh then return nil end
    local actor = ue.spawn(world, "StaticMeshActor", {point = {x = base.x + spec.x, y = base.y + spec.y, z = base.z + spec.z}, rotation = {pitch = 0, yaw = spec.yaw, roll = 0}})
    local component = actor and ue.get(actor, "StaticMeshComponent")
    if not ue.valid(component) then ue.destroy(actor) return nil end
    ue.call(component, "SetMobility", 2)
    ue.call(component, "SetStaticMesh", mesh)
    ue.call(component, "SetCollisionEnabled", 0)
    return actor
end

local function seat_guitarist(world, base, now)
    local spec = people.guitarist
    local class = asset(spec.figure, now)
    if not class then return nil end
    local floor = base.z + spec.point.z
    local x, y = base.x + spec.point.x, base.y + spec.point.y
    local pose = {point = {x = x, y = y, z = floor + spec.up}, rotation = {pitch = spec.lean_back, yaw = spec.yaw, roll = 0}}
    local actor = ue.result(world, "SpawnActor", class, ue.xyz(pose.point), {Pitch = 0, Yaw = spec.yaw, Roll = 0})
    if not ue.valid(actor) then return nil end
    ue.call(actor, "SetActorEnableCollision", false)
    ue.call(ue.get(actor, "CharacterMovement"), "DisableMovement")
    local item = {actor = actor, component = ue.get(actor, "Mesh"), pose = pose, playing = false}
    local audio, song = ue.object("/Script/Engine.AudioComponent"), asset(spec.song, now)
    item.sound = audio and song and ue.result(actor, "AddComponentByClass", audio, false, ue.IDENTITY, false)
    if ue.valid(item.sound) then
        ue.call(item.sound, "SetSound", song)
        ue.call(item.sound, "SetVolumeMultiplier", spec.loud)
        tune(item.sound, spec)
    end
    return item
end

-- Pausing keeps both the song and the hands where they are, so he goes on from the
-- very same tone. ``quiet`` is true while he sleeps or the evening is on.
-- While they sing (``silent``) his hands play on and the recording of the songs is heard instead.
local HUSH_S = 1.5
local function hush(silent, dt)
    -- Who comes in the middle of the songs does not hear the end of his own one.
    local old = player.loud or silent and -1 or 1
    player.loud = math.max(0, math.min(1, old + (silent and -dt or dt) / HUSH_S))
    if player.loud ~= old and ue.valid(player.sound) then ue.call(player.sound, "SetVolumeMultiplier", math.max(0.001, people.guitarist.loud * player.loud)) end
end

local function play(quiet)
    if player.quiet == quiet then return end
    player.quiet = quiet
    ue.call(player.component, "SetPlayRate", quiet and 0 or 1)
    if not ue.valid(player.sound) then return end
    if quiet then ue.call(player.sound, "SetPaused", true)
    elseif player.started then ue.call(player.sound, "SetPaused", false)
    else
        player.started = true
        ue.call(player.sound, "Play", 0)
    end
end

-- A sleeping head sinks slowly: the whole man leans forward a little and breathes.
local function doze(asleep, dt)
    local wanted = asleep and 1 or 0
    local old = player.lean or 0
    player.lean = old + math.max(-dt * 2.5, math.min(dt * 0.5, wanted - old))
    if player.lean == old and not asleep then return end
    local breath = asleep and math.sin(asleep * 1.6) * 0.8 or 0
    -- He sits leaning back, asleep he comes forward.
    ue.call(player.actor, "K2_SetActorRotation", ue.pyr({pitch = people.guitarist.lean_back - ((people.guitarist.lean or 9) + breath) * player.lean,
        yaw = people.guitarist.yaw, roll = 0}), true)
end

function people.tick(world, base, viewer, seconds, quiet, asleep, now, dt, ahead, silent)
    if not routes then prepare() end
    frame = frame + 1
    populate(world, base, seconds, now)
    for index, walker in ipairs(walkers) do
        if walker.figure then
            local p = walker.figure.pose.point
            walker.due = (walker.due or 0) + dt
            if (frame + index) % people.rarely(p.x - viewer.x, p.y - viewer.y, ahead) == 0 then
                walk(walker, index, seconds, base, viewer, walker.due)
                walker.due = 0
            end
        end
    end
    watch.tick(walkers, standing, people.fixed, viewer, seconds, now, dt)
    if player and not ue.valid(player.actor) then
        ue.destroy(player.chair)
        player = nil
    end
    player = player or seat_guitarist(world, base, now)
    if player and not ue.valid(player.chair) then player.chair = put_chair(world, base, now) end
    if player then
        play(quiet or asleep ~= nil)
        hush(silent, dt)
        doze(not quiet and asleep or nil, dt)
    end
end

-- Where the head of the guitarist is, from the middle of the square; brno_sing.lua turns the microphone to it.
function people.face(base)
    if not player or not ue.valid(player.component) then return nil end
    local p = ue.result(player.component, "GetSocketLocation", FName("head"))
    if not p then return nil end
    local face, seat = {x = p.X - base.x, y = p.Y - base.y, z = p.Z - base.z}, people.guitarist.point
    -- Without such a bone the game answers with the place of the whole figure.
    if (face.x - seat.x) ^ 2 + (face.y - seat.y) ^ 2 > 60 ^ 2 or face.z < seat.z + 90 or face.z > seat.z + 150 then return nil end
    return face
end

-- For brno_space.lua. Who only stands can give way.
function people.crowd(list)
    for _, one in ipairs(walkers) do
        local figure = one.figure
        if figure and ue.valid(figure.actor) then
            local p = figure.pose.point
            list[#list + 1] = {actor = figure.actor, x = p.x, y = p.y, z = p.z}
        end
    end
    for _, one in ipairs(standing) do
        local figure = one.figure
        if figure and ue.valid(figure.actor) then
            figure.home = figure.home or figure.pose.point
            local p = figure.home
            list[#list + 1] = {actor = figure.actor, x = p.x, y = p.y, z = p.z, figure = figure}
        end
    end
    if player and ue.valid(player.actor) then
        local p = player.pose.point
        list[#list + 1] = {actor = player.actor, x = p.x, y = p.y, z = p.z - people.guitarist.up}
    end
end

function people.state()
    local out = {0, 0}
    for _, one in ipairs(walkers) do if one.figure then out[1] = out[1] + 1 end end
    for _, one in ipairs(standing) do if one.figure then out[2] = out[2] + 1 end end
    return string.format("walkers %d standing %d guitarist %s quiet %s", out[1], out[2], tostring(player ~= nil), tostring(player and player.quiet))
end

function people.release()
    for _, list in ipairs({walkers, standing}) do
        for _, one in ipairs(list) do if one.figure then ue.destroy(one.figure.actor) end end
    end
    if player then
        ue.destroy(player.chair)
        ue.destroy(player.actor)
    end
    people.reset()
end

people.reset()
return people
