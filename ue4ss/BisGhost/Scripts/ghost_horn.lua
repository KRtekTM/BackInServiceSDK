-- How the horn of a train sounds to somebody around. It is at the front of the train and
-- pushes the sound before it: through a tunnel it is heard for hundreds of metres there,
-- the further the weaker and duller, with the echo of the walls. Behind the train it is
-- faint, dull and soon gone.
local tube = require("ghost_tube")
local horn = {}

local OPEN_CM, ROCK_CM, BEHIND_CM = 16000, 4000, 16000
local TUNNEL_CM = 60000              -- the longest reach, for which the numbers below are
local LOOK_MS = 200                  -- the way through the tunnel is not looked for more often
local BESIDE = 0.7                   -- from -0.7 to 0.7 of the cosine it goes over to the other side
local SIDE_CM, FAR_CM = 8000, 12000  -- near the train the direction is what is seen, further the tunnel
local FULL_M, HALVING_DB, AIR_DB = 30, 4.5, 1 / 120
-- Beside the train it is as loud as before it, it gets weaker only behind the last car.
local TRAIN_CM, GONE_CM = 8000, 13000
local BEHIND_REACH, BEHIND_DB, BEHIND_DULL = 0.35, 14, 0.2
local CLEAR_M, CLEAR_HZ, DULL_M, DULL_HZ = 50, 20000, 600, 900
-- Later and weaker once more, that is the tunnel. Far away there is more of it.
horn.ECHOES = {{ms = 180, db = 0}, {ms = 430, db = -6}, {ms = 800, db = -12}}
local ECHO_DB, ECHO_FAR_DB, ECHO_NEAR_M, ECHO_FAR_M = -14, -4, 30, 400

local function share(value, from, to) return math.max(0, math.min(1, (value - from) / (to - from))) end
local function level(db) return 10 ^ (db / 20) end

-- ``source`` is the horn and ``ahead`` a place before it. What was found is kept in
-- ``memory``. Returns how loud it is, up to which frequency, and how loud its first echo
-- is; nothing when it is not heard.
function horn.heard(source, ahead, point, now, memory)
    if not memory.look or now >= memory.look then
        memory.look = now + LOOK_MS
        memory.reach, memory.along, memory.front = tube.hears(source, point, ahead)
        memory.outside = not memory.reach and tube.outside(source)
    end
    local x, y, z = point.x - source.x, point.y - source.y, point.z - source.z
    local a, b, c = ahead.x - source.x, ahead.y - source.y, ahead.z - source.z
    local air = math.sqrt(x * x + y * y + z * z)
    local cosine = (x * a + y * b + z * c) / math.max(1, air * math.sqrt(a * a + b * b + c * c))
    local front, reach, distance = share(cosine, -BESIDE, BESIDE), memory.reach, air
    if reach then
        distance = math.max(air, memory.along)
        if memory.front ~= nil then
            front = front + ((memory.front and 1 or 0) - front) * share(air, SIDE_CM, FAR_CM)
        end
    else
        reach = memory.outside and OPEN_CM or ROCK_CM
    end
    -- A bend or a station on the way: as if it were further, unless the train is near.
    local metres = distance / 100 * (1 + share(reach, OPEN_CM, TUNNEL_CM / 2) * share(distance, TRAIN_CM, OPEN_CM) * (math.max(1, TUNNEL_CM / reach) - 1))
    local ends = math.max(math.min(reach, BEHIND_CM), reach * (BEHIND_REACH + (1 - BEHIND_REACH) * front))
    local fading = share(ends - distance, 0, 0.15 * ends)
    if fading == 0 then return nil end
    local behind = (1 - front) * share(distance, TRAIN_CM, GONE_CM)
    local db = -HALVING_DB * math.log(math.max(1, metres / FULL_M), 2) - metres * AIR_DB - BEHIND_DB * behind
    local highest = CLEAR_HZ * (DULL_HZ / CLEAR_HZ) ^ share(metres, CLEAR_M, DULL_M) * BEHIND_DULL ^ behind
    local echo = memory.reach and level(ECHO_DB + (ECHO_FAR_DB - ECHO_DB) * share(distance / 100, ECHO_NEAR_M, ECHO_FAR_M)) or 0
    return level(db) * fading, highest, echo
end

function horn.echo(index) return horn.ECHOES[index].ms, level(horn.ECHOES[index].db) end

return horn
