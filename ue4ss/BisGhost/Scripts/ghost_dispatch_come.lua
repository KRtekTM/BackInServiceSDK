-- Where a player comes to by a door or from the menu, so that two never stand in each other and
-- look into each other's head. Everybody in the room has the same list of its players, sorted by
-- their numbers, and so his own place without any message, even when several come at once. Who is
-- alone or knows nothing of the room comes to the first place, as everybody did before. A place with
-- somebody on it is left out. The same rule as in Brno.
local motion = require("ghost_motion")
local house = require("ghost_dispatch_house")
local hall = require("ghost_dispatch_hall")
local places = require("ghost_dispatch_places")
local come = {}

local TAKEN_CM, HIGH_CM = 80, 150
local KEEP_MS = 15000               -- the room is not forgotten while the hall is being made
local room, heard

function come.reset() room, heard = nil, 0 end
come.reset()

function come.hear(payload, now)
    if type(payload.player_id) == "string" and type(payload.peers) == "table" then room, heard = payload, now
    elseif now - heard > KEEP_MS then room = nil end
end

-- His order in the room, how many are there and where the others are.
local function others_of()
    local order, count, others = 1, 1, {}
    for _, peer in ipairs(room and room.peers or {}) do
        local id = type(peer) == "table" and peer.player_id
        if type(id) == "string" and id ~= room.player_id then
            count = count + 1
            if id < room.player_id then order = order + 1 end
            local avatar = type(peer.player_avatar) == "table" and peer.player_avatar or {}
            others[#others + 1] = peer.motion and motion.unpack(peer.motion, 0) or motion.point(avatar.world_position)
        end
    end
    return order, count, others
end

local function taken(others, point)
    for _, other in ipairs(others) do
        if (other.x - point.x) ^ 2 + (other.y - point.y) ^ 2 < TAKEN_CM ^ 2 and math.abs(other.z - point.z) < HIGH_CM then return true end
    end
    return false
end

local function pick(list)
    local order, count, others = others_of()
    local own = (order - 1) % #list + 1
    if not taken(others, list[own]) then return own end
    -- First those that belong to nobody, everybody from another one on, then those of the others.
    local spare = #list - count
    for n = 0, spare - 1 do
        local index = count + (order - 1 + n) % spare + 1
        if not taken(others, list[index]) then return index end
    end
    for n = 1, #list - 1 do
        local index = (own - 1 + n) % #list + 1
        if not taken(others, list[index]) then return index end
    end
    return own
end

-- ``target``: the place of who is alone, with its ``way`` when there are others around it.
function come.to(target)
    local spots = target.way and places[target.way]
    if not spots then return target end
    local put, list = target.way:find("^hall") and hall.place or house.place, {target.point}
    for index = 2, #spots do list[index] = put(spots[index]) end
    return {point = list[pick(list)], yaw = target.yaw}
end

return come
