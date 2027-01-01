local ue = require("ghost_unreal")
local ars = {}

-- "Limity ARS" switched off: nothing holds the driver to the speed limit. The game
-- compares the speed with the limit of the driven train: above it the power is cut
-- and 5 s later the train brakes and the ride costs experience. The game has no switch
-- for that ("ARS_override_on" changes nothing), so the train gets the limit that the
-- depot has, 999 km/h. The track sets a new limit at every signal and speed sign.
-- A little more than 999, to tell ours from the one the game set in the depot.
local LIFTED = 999.00001
-- The feed can stop for a moment. The limit must not come back during that.
local GRACE_MS = 5000
-- Every train the player drove here, with the limit to give back. A train has a cab at
-- both ends, each a train of its own for the game, and the one the driver left still
-- brakes the whole train by its own limit.
local driven, off, seen

function ars.reset()
    driven, off, seen = {}, false, 0
end

local function ours(value)
    return math.abs(value - LIFTED) < 1e-7
end

function ars.release()
    for _, item in pairs(driven) do
        local current = ue.valid(item.train) and ue.get(item.train, "speedLIMIT")
        if item.limit and type(current) == "number" and ours(current) then
            pcall(function() item.train.speedLIMIT = item.limit end)
        end
    end
    driven = {}
end

-- A limit that somebody else has given back meanwhile: ``was`` counts no more, ``limit`` does.
function ars.instead(train, was, limit)
    local item = driven[ue.key(train)]
    if item and item.limit == was then item.limit = limit end
end

-- Call in every frame, before the game notices a new limit.
function ars.tick(context, config, now)
    if type(config) == "table" then off, seen = config.ars_limits == false, now
    elseif now - seen > GRACE_MS then off = false end
    if not off then
        if next(driven) then ars.release() end
        return
    end
    local pawn = ue.get(context, "Pawn")
    if ue.valid(pawn) and type(ue.get(pawn, "speedLIMIT")) == "number" then
        local key = ue.key(pawn)
        if not driven[key] or not ue.valid(driven[key].train) then driven[key] = {train = pawn} end
    end
    for key, item in pairs(driven) do
        local current = ue.valid(item.train) and ue.get(item.train, "speedLIMIT")
        if not current then driven[key] = nil
        elseif type(current) == "number" and not ours(current) then
            item.limit = current
            pcall(function() item.train.speedLIMIT = LIFTED end)
        end
    end
end

ars.reset()
return ars
