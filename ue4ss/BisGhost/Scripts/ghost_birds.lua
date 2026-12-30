-- Pigeons are afraid of fireworks. With the first shot the whole flock takes off, each bird
-- a moment later than another, flies up and away and is gone until some time after the last
-- one. When that is comes from the time of the room, so everybody sees it at the same show;
-- the way of every bird is made up by each computer for itself.
--
-- The depot Hostivař has pigeons of the game. Their own take-off ends with the bird
-- destroyed, so it is not used: the bird is only hidden, a copy flies away instead of it,
-- and when the copy is back, the bird of the game is shown again. On náměstí Svobody the
-- pigeons are ours, see brno_birds.lua.
local motion = require("ghost_motion")
local ue = require("ghost_unreal")
local assets = require("brno_asset")
local birds = {}

local FOLDER = "/Game/BirdBand/"
local MESH, SOUND = FOLDER .. "Meshes/SK_Pigeon", FOLDER .. "s_bird_fly"
local MOVES = {fly = "Fly_loop", bite = "Bite", look = "Look", walk = "Walk"}
local FRONT = 90                          -- the model looks to its -Y
local STEP_MS = 40
birds.FLIGHT_S = 9                        -- then it is some 100 m away
birds.WAIT_S, birds.LATE_S = 1.5, 4       -- the last one takes off; who comes later sees none
birds.BACK_S, birds.LAST_BACK_S = 40, 90  -- after the last shot
local SLOW, FAST, GAIN = 200, 1200, 500   -- cm/s and cm/s2
local CLIMB = math.rad(48)                -- above the houses before it gets to them
local UP, DOWN = 14, -6                   -- how it holds its body, degrees
local NEAR_CM, ROOM_CM = 250, 600         -- from the player: takes off, does not come back yet
local SEEN_CM = 16000                     -- further away nobody sees it come
local LIVE_CM = 6000                      -- and does not see what it does on the ground
local HEARD_CM, LOUD, WINGS = 3500, 0.5, 4
local WALK_CM_S = 25

-- How far a bird is ``t`` seconds after its take-off, along the ground and up.
function birds.way(t)
    local gaining = (FAST - SLOW) / GAIN
    local a, b = math.min(t, gaining), math.max(0, t - gaining)
    local far = SLOW * a + GAIN * a * a / 2 + FAST * b
    return far * math.cos(CLIMB), far * math.sin(CLIMB)
end

local function between(a, b) return a + (b - a) * math.random() end
local function flat(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end

local flock = {}
flock.__index = flock

-- ``launch`` is where the shots come from.
function birds.flock(launch) return setmetatable({list = {}, launch = launch, due = 0, wings = {}}, flock) end

local function play(bird, move, now)
    local figure = bird.figure
    if not figure or figure.move == move then return end
    local animation = assets.get(FOLDER .. "Animations/Pigeon/ANIM_Pigeon_" .. MOVES[move], now)
    if animation and ue.call(figure.component, "PlayAnimation", animation, true) then figure.move = move end
end

local function pose_of(bird)
    if not bird.out then return {point = bird.spot, rotation = {pitch = 0, yaw = bird.heading + FRONT, roll = 0}} end
    local far, up = birds.way(bird.out)
    local r = math.rad(bird.away)
    local coming = bird.state == "coming"
    return {point = {x = bird.spot.x + math.cos(r) * far, y = bird.spot.y + math.sin(r) * far, z = bird.spot.z + up},
        rotation = {pitch = 0, yaw = bird.away + (coming and 180 or 0) + FRONT, roll = coming and DOWN or UP}}
end

local function appear(self, bird, move, now)
    if bird.figure and ue.valid(bird.figure.actor) then return true end
    bird.figure = nil
    local mesh = self.fresh and assets.get(MESH, now)
    if not mesh then return false end
    self.fresh = false                    -- one new bird in a step
    local pose = pose_of(bird)
    local actor = ue.spawn(self.world, "SkeletalMeshActor", pose)
    if not actor then return false end
    ue.call(ue.get(actor, "RootComponent"), "SetMobility", 2)
    local component = ue.get(actor, "SkeletalMeshComponent")
    if not (ue.valid(component) and ue.call(component, "SetSkeletalMeshAsset", mesh)) then ue.destroy(actor) return false end
    ue.call(component, "SetCollisionEnabled", 0)
    pcall(function() component.VisibilityBasedAnimTickOption = 3 end)
    if bird.scale then ue.call(actor, "SetActorScale3D", bird.scale) end
    bird.figure = {actor = actor, component = component, pose = pose}
    play(bird, move, now)
    return true
end

local function vanish(bird)
    if bird.figure then ue.destroy(bird.figure.actor) end
    bird.figure = nil
end

-- A bird of the game ----------------------------------------------------------

-- Where it is just now; it walks about also when it is hidden.
local function look_at(bird)
    local real = bird.real
    local point = motion.point(ue.result(real.component, "K2_GetComponentLocation"))
    local rotation = motion.rotation(ue.result(real.component, "K2_GetComponentRotation"))
    if point then bird.spot = point end
    if rotation then bird.heading = rotation.yaw - FRONT end
end

local function hide(bird)
    local real = bird.real
    if not real or real.hidden then return end
    real.hidden = true
    -- The player who comes near must not make it fly unseen, because then it is destroyed.
    local sphere = ue.get(real.actor, "Sphere")
    if ue.valid(sphere) then
        local was = ue.result(sphere, "GetCollisionEnabled")
        real.touch = type(was) == "number" and was or 1
        ue.call(sphere, "SetCollisionEnabled", 0)
    end
    ue.call(real.actor, "SetActorHiddenInGame", true)
end

local function show(bird)
    local real = bird.real
    if not real or not real.hidden then return end
    real.hidden = nil
    if not ue.valid(real.actor) then return end
    ue.call(real.actor, "SetActorHiddenInGame", false)
    local sphere = real.touch and ue.get(real.actor, "Sphere")
    if ue.valid(sphere) then ue.call(sphere, "SetCollisionEnabled", real.touch) end
end

-- ---------------------------------------------------------------------------

-- The wings of the nearest few are heard.
local function flap(self, bird, viewer, now)
    if #self.wings >= WINGS and now < self.wings[1] + 3000 or flat(bird.spot, viewer) > HEARD_CM then return end
    local wave, class = assets.get(SOUND, now), ue.object("/Script/Engine.AudioComponent")
    local component = wave and class and ue.result(bird.figure.actor, "AddComponentByClass", class, false, ue.IDENTITY, false)
    if not ue.valid(component) then return end
    self.wings[#self.wings + 1] = now
    if #self.wings > WINGS then table.remove(self.wings, 1) end
    pcall(function()
        component.bOverrideAttenuation = true
        local a = component.AttenuationOverrides
        a.bAttenuate, a.bSpatialize = true, true
        a.AttenuationShapeExtents = {X = 300, Y = 0, Z = 0}
        a.FalloffDistance = HEARD_CM
    end)
    ue.call(component, "SetSound", wave)
    ue.call(component, "SetVolumeMultiplier", LOUD)
    ue.call(component, "Play", 0)
end

local function go(bird)
    hide(bird)
    vanish(bird)
    bird.state, bird.out = "gone", nil
end

local function leave(self, bird, from, viewer, now)
    if bird.real then look_at(bird) end
    if flat(bird.spot, viewer) > SEEN_CM then go(bird) return true end
    if not appear(self, bird, "fly", now) then return false end
    hide(bird)
    play(bird, "fly", now)
    bird.away = math.deg(math.atan(bird.spot.y - from.y, bird.spot.x - from.x)) + between(-35, 35)
    bird.state, bird.out = "leaving", 0
    flap(self, bird, viewer, now)
    return true
end

local function settle(bird)
    if bird.real then
        vanish(bird)
        show(bird)
    elseif bird.away then
        bird.heading = bird.away + 180
    end
    bird.state, bird.out, bird.busy = "ground", nil, nil
end

-- One or two at a time; ``rank`` from 0 to 1.
local function return_at(self, bird)
    return self.calm_at + 1000 * (birds.BACK_S + (birds.LAST_BACK_S - birds.BACK_S - 1.5) * bird.rank + between(0, 1.5))
end

-- Pecks, looks around or walks a few steps; ``bird.ground`` tells where it may go.
local function live(bird, dt, now)
    if not bird.busy or now >= bird.busy then
        local what = math.random()
        bird.goal = what > 0.7 and bird.ground() or nil
        bird.busy = now + (bird.goal and 15000 or between(2500, 8000))
        play(bird, bird.goal and "walk" or what < 0.45 and "bite" or "look", now)
    end
    local goal = bird.goal
    if not goal then return end
    local left = flat(goal, bird.spot)
    if left < 4 then bird.busy = 0 return end
    local wanted = math.deg(math.atan(goal.y - bird.spot.y, goal.x - bird.spot.x))
    local turn = motion.angle_delta(wanted, bird.heading)
    bird.heading = bird.heading + math.max(-240 * dt, math.min(240 * dt, turn))
    if math.abs(turn) > 40 then return end
    local part = math.min(1, WALK_CM_S * dt / left)
    bird.spot = {x = bird.spot.x + (goal.x - bird.spot.x) * part, y = bird.spot.y + (goal.y - bird.spot.y) * part, z = bird.spot.z + (goal.z - bird.spot.z) * part}
end

function flock:add(bird)
    bird.state, bird.wait, bird.rank = "ground", between(0, birds.WAIT_S), 0
    self.list[#self.list + 1] = bird
    -- In twos.
    local pairs_of = math.max(1, (#self.list + 1) // 2 - 1)
    for index, one in ipairs(self.list) do one.rank = math.min(1, ((index + 1) // 2 - 1) / pairs_of) end
    if self.calm_at then go(bird) bird.back_at = nil end
end

-- ``at``: world, viewer, now in ms, since (seconds from the first shot, below zero before
-- it), over (from the last one), both nil without a show, and night when no bird is out.
function flock:tick(at)
    local now, viewer = at.now, at.viewer
    if now < self.due then return end
    local dt = math.min(0.25, (now - (self.last or now)) / 1000)
    self.due, self.last, self.world, self.fresh = now + STEP_MS, now, at.world, true
    local shooting = at.since ~= nil and at.since >= 0 and (at.over or -1) < 0
    if shooting then
        self.calm_at = nil
    elseif at.over and at.over >= 0 and at.over < birds.LAST_BACK_S then
        if not self.calm_at then
            self.calm_at = now - at.over * 1000
            -- Who comes when it is over does not see them yet either.
            for _, bird in ipairs(self.list) do if bird.state ~= "leaving" then go(bird) end bird.back_at = nil end
        end
    elseif self.shooting and not self.calm_at then
        self.calm_at = now                -- nobody knows any more how it ended
        for _, bird in ipairs(self.list) do bird.back_at = nil end
    end
    self.shooting = shooting
    for index = #self.list, 1, -1 do
        local bird = self.list[index]
        if bird.real and not ue.valid(bird.real.actor) then
            vanish(bird)
            table.remove(self.list, index)
        else
            self:step(bird, at, shooting, viewer, dt, now)
        end
    end
    self.awake = true
    if self.calm_at and now > self.calm_at + (birds.LAST_BACK_S + 5) * 1000 then self.calm_at = nil end
end

function flock:step(bird, at, shooting, viewer, dt, now)
    local far = flat(bird.spot, viewer)
    if bird.state == "ground" then
        if shooting and at.since > birds.LATE_S or at.night and not self.awake then
            return go(bird)
        elseif shooting then
            if at.since >= bird.wait then leave(self, bird, self.launch, viewer, now) end
        elseif bird.ground and at.night then
            leave(self, bird, self.launch, viewer, now)
        elseif bird.ground and far < SEEN_CM and appear(self, bird, "look", now) then
            if far < NEAR_CM and math.abs(viewer.z - bird.spot.z) < 400 then
                if leave(self, bird, viewer, viewer, now) then bird.back_at = now + 1000 * between(birds.BACK_S, birds.LAST_BACK_S) end
            elseif far < LIVE_CM then
                live(bird, dt, now)
            end
        end
    elseif bird.state == "gone" then
        if shooting or at.night then bird.back_at = nil return end
        bird.back_at = bird.back_at or (self.calm_at and return_at(self, bird) or now + 1000 * between(0, birds.BACK_S))
        if now < bird.back_at or bird.ground and far < ROOM_CM then return end
        if bird.real then look_at(bird) end
        if far > SEEN_CM then bird.back_at = nil return settle(bird) end
        if not self.fresh then return end
        bird.back_at = nil
        bird.state, bird.out, bird.away = "coming", birds.FLIGHT_S, between(-180, 180)
        if not appear(self, bird, "fly", now) then settle(bird) end
        return
    elseif bird.state == "leaving" then
        bird.out = bird.out + dt
        if bird.out >= birds.FLIGHT_S or not ue.valid(bird.figure.actor) then return go(bird) end
    else
        if shooting then bird.state = "leaving" return end
        bird.out = bird.out - dt
        if bird.real then look_at(bird) end
        if bird.out <= 0 or not ue.valid(bird.figure.actor) then return settle(bird) end
    end
    if bird.figure then ue.move(bird.figure, pose_of(bird)) end
end

-- True when nobody is away and nothing is to be remembered.
function flock:quiet()
    if self.calm_at or self.shooting then return false end
    for _, bird in ipairs(self.list) do if bird.state ~= "ground" then return false end end
    return true
end

function flock:state()
    local count = {ground = 0, leaving = 0, gone = 0, coming = 0}
    for _, bird in ipairs(self.list) do count[bird.state] = count[bird.state] + 1 end
    return string.format("birds %d ground %d leaving %d gone %d coming", count.ground, count.leaving, count.gone, count.coming)
end

function flock:release()
    for _, bird in ipairs(self.list) do
        vanish(bird)
        show(bird)
    end
    self.list, self.calm_at, self.shooting = {}, nil, nil
end

-- The depot -------------------------------------------------------------------

local LEVEL, REACH_CM, AGAIN_MS = "Metromap_03_23", 30000, 10000
local depot, known, search, look_again, failed

-- With the old map everything is gone, also the birds.
function birds.reset() depot, known, search, look_again, failed = nil, {}, nil, 0, false end

local function meet(actor, component)
    local key = ue.valid(actor) and ue.key(actor)
    if not key or known[key] or not ue.valid(component) or ue.get(actor, "scared") == true then return end
    for _, bird in ipairs(depot.list) do if bird.figure and ue.key(bird.figure.actor) == key then return end end
    local bird = {real = {actor = actor, component = component}}
    look_at(bird)
    if not bird.spot or flat(bird.spot, depot.launch) > REACH_CM then return end
    bird.heading = bird.heading or 0
    local scale = ue.result(component, "K2_GetComponentScale")
    local size = ue.get(scale, "X")
    if type(size) == "number" and size > 0 then bird.scale = {X = size, Y = size, Z = size} end
    known[key] = true
    depot:add(bird)
end

-- Those who walk about, and in the next frame those who only sit on the roofs.
local function find(now)
    if search == "sitting" then
        search, look_again = nil, now + AGAIN_MS
        for _, actor in ipairs(ue.find_all("SkeletalMeshActor")) do
            local component = ue.get(actor, "SkeletalMeshComponent")
            if ue.valid(component) and (ue.name(ue.get(component, "SkeletalMeshAsset")) or ue.name(ue.get(component, "SkeletalMesh"))) == "SK_Pigeon" then
                meet(actor, component)
            end
        end
    elseif now >= look_again then
        search = "sitting"
        for _, actor in ipairs(ue.find_all("BP_Pigeon_C")) do meet(actor, ue.get(actor, "Mesh")) end
    end
end

-- ``since`` and ``over`` as above, ``launch`` is where the boxes stand.
local function tick(world, level, viewer, launch, since, over, now)
    if since and level == LEVEL and flat(viewer, launch) < REACH_CM * 2 then
        depot = depot or birds.flock(launch)
        if (over or -1) < birds.BACK_S then find(now) end
    end
    if not depot then return end
    depot:tick({world = world, viewer = viewer, now = now, since = since, over = over})
    if not since and depot:quiet() then
        depot:release()
        depot, known, search, look_again = nil, {}, nil, 0
    end
end

function birds.tick(world, level, viewer, launch, since, over, now)
    if failed or not viewer then return end
    local ok, problem = xpcall(tick, debug.traceback, world, level, viewer, launch, since, over, now)
    if ok then return end
    print("[BisGhost] pigeons: " .. tostring(problem))
    birds.release()
    failed = true
end

function birds.state() return depot and depot:state() or "birds as in the game" end

function birds.release()
    if depot then pcall(depot.release, depot) end
    birds.reset()
end

birds.reset()
return birds
