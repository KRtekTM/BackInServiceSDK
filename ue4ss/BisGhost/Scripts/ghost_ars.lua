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
local train, limit, off, seen

function ars.reset()
    train, limit, off, seen = nil, nil, false, 0
end

local function ours(value)
    return math.abs(value - LIFTED) < 1e-7
end

function ars.release()
    local current = ue.valid(train) and ue.get(train, "speedLIMIT")
    if limit and type(current) == "number" and ours(current) then
        pcall(function() train.speedLIMIT = limit end)
    end
    train, limit = nil, nil
end

-- Call in every frame, before the game notices a new limit.
function ars.tick(context, config, now)
    if type(config) == "table" then off, seen = config.ars_limits == false, now
    elseif now - seen > GRACE_MS then off = false end
    if not off then
        if train then ars.release() end
        return
    end
    local pawn = ue.get(context, "Pawn")
    -- The train stays without limits after its driver has left the cab.
    if ue.valid(pawn) and type(ue.get(pawn, "speedLIMIT")) == "number"
        and (not ue.valid(train) or ue.key(pawn) ~= ue.key(train)) then
        ars.release()
        train = pawn
    end
    if not ue.valid(train) then train, limit = nil, nil return end
    local current = ue.get(train, "speedLIMIT")
    if type(current) == "number" and not ours(current) then
        limit = current
        pcall(function() train.speedLIMIT = LIFTED end)
    end
end

ars.reset()
return ars
