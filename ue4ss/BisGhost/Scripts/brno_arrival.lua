-- Where a player comes to Brno and back, so that two never stand in each other. Everybody in the
-- room has the same list of its players, sorted by their numbers, and so his own place without any
-- message, even when several come at once. Who is alone or knows nothing of the room comes to the
-- first place, as everybody did before. That is where players with an older SDK stand, so a place
-- with somebody on it is left out.
local motion = require("ghost_motion")
local ue = require("ghost_unreal")
local arrival = {}

arrival.TAKEN_CM, arrival.HIGH_CM = 80, 300
arrival.ASIDE_CM = 130                          -- in Prague, from the place he left
local WAYS, STEP_CM, STAND_CM = 8, 25, 95       -- around it; what is still the same floor; how high the middle of a player is
local NEAR = {{0, 0}, {35, 0}, {-35, 0}, {0, 35}, {0, -35}}
local NO_COLOR = {R = 0, G = 0, B = 0, A = 0}

-- His order in the room, how many are there and where the others are.
local function room(payload)
    local own = type(payload) == "table" and payload.player_id
    local order, count, others = 1, 1, {}
    if type(own) ~= "string" or type(payload.peers) ~= "table" then return order, count, others end
    for _, peer in ipairs(payload.peers) do
        local id = type(peer) == "table" and peer.player_id
        if type(id) == "string" and id ~= own then
            count = count + 1
            if id < own then order = order + 1 end
            local avatar = type(peer.player_avatar) == "table" and peer.player_avatar or {}
            others[#others + 1] = peer.motion and motion.unpack(peer.motion, 0) or motion.point(avatar.world_position)
        end
    end
    return order, count, others
end

local function taken(others, point)
    for _, other in ipairs(others) do
        if (other.x - point.x) ^ 2 + (other.y - point.y) ^ 2 < arrival.TAKEN_CM ^ 2 and math.abs(other.z - point.z) < arrival.HIGH_CM then return true end
    end
    return false
end

-- Which one of ``places`` (each with its ``point`` in the world of the game) is his.
function arrival.pick(places, payload)
    local order, count, others = room(payload)
    local own = (order - 1) % #places + 1
    if not taken(others, places[own].point) then return own end
    -- First those that belong to nobody, everybody from another one on, then those of the others.
    local spare = #places - count
    for n = 0, spare - 1 do
        local index = count + (order - 1 + n) % spare + 1
        if not taken(others, places[index].point) then return index end
    end
    for n = 1, #places - 1 do
        local index = (own - 1 + n) % #places + 1
        if not taken(others, places[index].point) then return index end
    end
    return own
end

local function hits(context, from, to)
    local system, world = ue.object("/Script/Engine.Default__KismetSystemLibrary"), ue.result(context, "GetWorld")
    if not system or not ue.valid(world) then return nil end
    return ue.result(system, "LineTraceSingle", world, ue.xyz(from), ue.xyz(to), 0, false, {}, 0, {}, true, NO_COLOR, NO_COLOR, 0) == true
end

-- The same floor all around it, and nothing between it and the place he left.
local function free(context, from, point)
    for _, a in ipairs(NEAR) do
        local x, y = point.x + a[1], point.y + a[2]
        if hits(context, {x = x, y = y, z = point.z}, {x = x, y = y, z = point.z - STAND_CM - STEP_CM}) ~= true then return false end
        for _, high in ipairs({-40, 0, 60}) do
            if hits(context, {x = from.x, y = from.y, z = from.z + high}, {x = x, y = y, z = point.z + high}) ~= false then return false end
        end
    end
    return true
end

-- He goes back to where he left Prague. When somebody else is there now, the place beside it where he
-- can stand; nil when there is nobody or no such place. The floor has to be there already.
function arrival.aside(context, from, payload)
    local order, _, others = room(payload)
    if not taken(others, from) then return nil end
    for n = 0, WAYS - 1 do
        local turn = (order - 1 + n) % WAYS * 2 * math.pi / WAYS
        local point = {x = from.x + math.cos(turn) * arrival.ASIDE_CM, y = from.y + math.sin(turn) * arrival.ASIDE_CM, z = from.z}
        if not taken(others, point) and free(context, from, point) then return point end
    end
    return nil
end

return arrival
