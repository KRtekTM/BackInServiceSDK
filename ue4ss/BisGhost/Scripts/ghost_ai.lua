local ue = require("ghost_unreal")
local motion = require("ghost_motion")
local ai = {}

-- "Vypnout AI vlaky": the room has no computer-driven trains. Their spawners
-- are paused, and trains already running are removed through the game's own
-- deleteTrain, so signals and spawners learn about it.
local INTERVAL_MS = 1000
local ABOARD_CM = 1300
local next_check, disabled, paused

function ai.reset()
    next_check, disabled, paused = 0, false, {}
end

local function in_world(actor, world_key)
    return ue.valid(actor) and ue.key(ue.world(actor)) == world_key
end

local function pause(world_key)
    for _, spawner in ipairs(ue.find_all("trainSpawner_C")) do
        if in_world(spawner, world_key) and ue.get(spawner, "NAIspawner") == true
            and ue.get(spawner, "spawner_enabled") == true
            and pcall(function() spawner.spawner_enabled = false end) then
            paused[ue.key(spawner)] = spawner
        end
    end
end

local function consist_of(train)
    return ue.result(ue.get(train, "evidencni_cislo"), "ToString") or ue.key(train)
end

local function remove_trains(world_key, viewer)
    local trains, occupied = {}, {}
    for _, train in ipairs(ue.find_all("BP_train_master_BASE_C")) do
        if in_world(train, world_key) and ue.get(train, "isNAI?") == true then
            trains[#trains + 1] = train
            local point = motion.point(ue.result(ue.get(train, "train"), "K2_GetComponentLocation"))
            -- Never pull a train from under a player who is riding in it.
            if ue.get(train, "isPossess?") == true
                or point and viewer and motion.distance_squared(point, viewer) < ABOARD_CM ^ 2 then
                occupied[consist_of(train)] = true
            end
        end
    end
    for _, train in ipairs(trains) do
        if not occupied[consist_of(train)] then ue.call(train, "deleteTrain") end
    end
end

local function resume()
    local clock = ue.find_first("GLOBAL_TIME_C")
    local open = ue.get(clock, "isMetroOpen?") ~= false
    for _, spawner in pairs(paused) do
        if ue.valid(spawner) then
            pcall(function() spawner.spawner_enabled = true; spawner.spawner_obsazen = false end)
            if open then ue.call(spawner, "zahajeni_provozu") end
        end
    end
    paused = {}
end

function ai.tick(world, wanted, viewer, now)
    if wanted ~= disabled then
        disabled, next_check = wanted, 0
        if not wanted then resume() end
    end
    if not disabled or now < next_check then return end
    next_check = now + INTERVAL_MS
    local world_key = ue.key(world)
    pause(world_key)
    remove_trains(world_key, viewer)
end

function ai.release()
    if disabled then resume() end
    ai.reset()
end

ai.reset()
return ai
