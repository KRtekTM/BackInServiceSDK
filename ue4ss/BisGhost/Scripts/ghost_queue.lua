-- Trains of the computer that a turnback has forgotten. The dispatcher takes a train from his queue as soon
-- as he opens the signal for it, and the train goes half a minute later. When something closes the signal
-- meanwhile, or another train comes to the same platform, nobody ever tells it to go, and all the others
-- stand behind it. So one that stands too long is told to its platform once more, as if it had just come.
local ue = require("ghost_unreal")
local motion = require("ghost_motion")
local traffic = require("ghost_traffic")
local queue = {}

local STOP, STOP_2 = 5, 6
local LOOK_MS, FIND_MS = 2000, 30000
local LOST_MS, OWN_MS = 60000, 45000    -- it asks by itself within 45 s, and goes within 40 s after that
local NEAR_CM, REACH_CM, MOVES_CM = 4000, 20000, 50
local LINE = {["81"] = true, ["82"] = true, ["83"] = true, ["84"] = true}
local places, waits, next_look, next_find, seen_at

function queue.reset() places, waits, next_look, next_find, seen_at = {}, {}, 0, 0, 0 end
queue.reset()

-- The places where such trains stop, each with its dispatcher and the signal it waits for.
local function find()
    places = {}
    for _, place in ipairs(ue.find_all("Rint_NAI_station_C")) do
        local desk, signal = ue.get(place, "obratMNG"), ue.get(place, "vazana_navest")
        if ue.valid(desk) and ue.valid(signal) then
            local id = ue.get(desk, "obratID")
            places[#places + 1] = {actor = place, desk = desk, signal = signal, id = type(id) == "string" and id or ue.result(id, "ToString")}
        end
    end
end

-- Whether it is in the queue; nil when that is unknown.
local function queued(place)
    local list, found, key = ue.get(place.desk, "waiting_list"), false, ue.key(place.actor)
    local ok = list and pcall(function()
        list:ForEach(function(who) if ue.key(who:get()) == key then found = true end end)
    end)
    if ok then return found end
end

-- Only one that has not turned its cabs yet: the platform takes no other from the game either.
local function ask(place, cab)
    if ue.valid(cab) and ue.get(cab, "Smer1") == ue.get(place.actor, "smer1?") then ue.call(place.actor, "NAI_omng_process", cab) end
end

-- ``lent``: to whom the room has lent each turnback.
function queue.tick(lent, now)
    if now < next_look then return end
    next_look, seen_at = now + LOOK_MS, now
    if now >= next_find then find() next_find = now + FIND_MS end
    for _, place in ipairs(places) do
        local key, train, point, cab, stop = ue.key(place.actor), nil, nil, nil, nil
        if ue.valid(place.actor) and ue.valid(place.desk) and ue.valid(place.signal) then
            local state = ue.get(place.signal, "State")
            stop = state == STOP or state == STOP_2
            if queued(place) == false then
                local _
                _, train, point, cab = traffic.computer_before(place.signal, now, REACH_CM)
                local at = train and motion.point(ue.result(place.actor, "K2_GetActorLocation"))
                if not at or (point.x - at.x) ^ 2 + (point.y - at.y) ^ 2 > NEAR_CM ^ 2 then train = nil end
            end
        end
        local wait = waits[key]
        if not train then waits[key] = nil
        elseif not wait or wait.train ~= train or wait.stop ~= stop or (point.x - wait.x) ^ 2 + (point.y - wait.y) ^ 2 > MOVES_CM ^ 2 then
            waits[key] = {train = train, cab = cab, stop = stop, x = point.x, y = point.y, since = now}
        elseif now - wait.since >= LOST_MS and not (LINE[place.id] and lent[place.id]) then
            waits[key] = nil
            ask(place, cab)
        end
    end
end

-- The SDK ends, so nobody will look after them any more.
function queue.release()
    for _, place in ipairs(places) do
        local wait = ue.valid(place.actor) and waits[ue.key(place.actor)]
        if wait and seen_at - wait.since >= OWN_MS and ue.valid(place.desk) and queued(place) == false then ask(place, wait.cab) end
    end
    queue.reset()
end

return queue
