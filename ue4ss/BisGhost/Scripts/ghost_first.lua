-- The Ečs the game itself puts ready for the player when he comes into the map. In a room
-- it goes away: every game has its own copy of it, so the others would see nothing of it,
-- or the player with it in the depot although he drives another train. Alone the player
-- keeps it. A train that is driven goes by the rules of the room, see ghost_vanish.lua.
local ue = require("ghost_unreal")
local own = require("ghost_own")
local ride = require("ghost_ride")
local first = {}

local CLASS = "BP_Train_Master_TM_NewOVRDRW_V2_C"
local CHECK_MS = 500
local FRESH_MS = 15000      -- the room is known so soon after the arrival; until then nobody can have called a train
local WINDOW_MS = 15000     -- how long after it such trains are looked for
local SURE_MS = 2000        -- the game tells of a train of its own only a moment after it is made
local free_since, since, fresh, next_check, waiting, kept, told

function first.reset()
    free_since, since, fresh, next_check, waiting, kept, told = nil, nil, nil, 0, {}, {}, {}
end

local function number_of(car)
    local text = ue.result(ue.get(car, "evidencni_cislo"), "ToString")
    return type(text) == "string" and text ~= "" and text ~= "None" and text or nil
end

-- The trains nobody of the game drives: key -> the cab and all the cars.
local function idle(world)
    local groups, computer, home = {}, {}, ue.key(world)
    for _, car in ipairs(ue.find_all("BP_train_master_BASE_C")) do
        if ue.valid(car) and ue.key(ue.world(car)) == home then
            local lead = ue.get(car, "Loco")
            if not ue.valid(lead) then lead = car end
            local key, number = ue.key(lead), number_of(car)
            local group = groups[key] or {lead = lead, cars = {}, numbers = {}}
            groups[key], group.cars[#group.cars + 1] = group, car
            if number then group.numbers[number] = true end
            if ue.get(car, "isNAI?") == true or ue.get(lead, "isNAI?") == true then
                group.computer = true
                if number then computer[number] = true end
            end
        end
    end
    for key, group in pairs(groups) do
        for number in pairs(group.numbers) do group.computer = group.computer or computer[number] end
        if group.computer or ue.class_name(group.lead) ~= CLASS then groups[key] = nil end
    end
    return groups
end

-- ``busy`` while the map is being loaded or something else moves the player.
function first.tick(world, context, in_room, busy, now)
    local pawn = ue.get(context, "Pawn")
    if busy or not ue.valid(pawn) then return end
    free_since = free_since or now
    if not in_room or now < next_check then return end
    if not since then since, fresh = now, now - free_since <= FRESH_MS end
    local looking = now - since <= WINDOW_MS
    if not looking and next(waiting) == nil then return end
    next_check = now + CHECK_MS
    local groups = idle(world)
    for key in pairs(waiting) do if not groups[key] then waiting[key] = nil end end
    local mine = own.loco(context)
    mine = mine and ue.key(mine)
    for key, group in pairs(groups) do
        local called = ue.get(group.lead, "isSpawnedByPlayer") == true
        if looking and not told[key] then
            told[key] = true
            print(string.format("[BisGhost] train at the arrival: %s, called %s, new here %s", tostring(ue.name(group.lead)), tostring(called), tostring(fresh)))
        end
        local driven = false
        for _, car in ipairs(group.cars) do driven = driven or ue.key(car) == mine end
        if driven or called and not fresh then
            kept[key], waiting[key] = true, nil
        elseif looking and not kept[key] and not waiting[key] then
            waiting[key] = now
        end
        -- One at a time: both cabs may look like two trains, and the first takes the other with it.
        if waiting[key] and now - waiting[key] >= SURE_MS and not ride.inside(group.cars, pawn) then
            waiting[key], kept[key] = nil, true
            print("[BisGhost] the train put ready by the game goes away: " .. tostring(ue.name(group.lead)))
            ue.call(group.lead, "deleteTrain")
            return
        end
    end
end

first.reset()
return first
