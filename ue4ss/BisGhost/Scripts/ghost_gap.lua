-- What the room has set must not change because the launcher is busy for a moment and writes
-- nothing. This is the one place that says for how long the last message still counts when
-- none comes. Only silence is bridged: when the SDK says itself that the room has ended (the
-- player has left, was sent away or has closed the SDK), that message counts at once.
-- Without multiplayer nothing is kept. Brno waits longer, see ``current`` in ghost_forager.lua.
local gap = {}

-- The message counts by itself for 2.5 s (main.lua). With this it is about 8 s, the same as the
-- speed limits (ghost_ars) and the shared passengers (ghost_crowd), so everything ends together.
-- A busy launcher has been silent for 3 s so far, and the room holds the sections and the
-- routes of the others for longer.
gap.HOLD_MS = 5000
local NOTHING = {}
local known, missed, heard, late

function gap.reset() known, missed, heard, late = nil, 0, nil, false end

-- ``payload`` is empty when no message has come. Returns what counts now. A game that stood
-- still itself has not waited, hence the frames and no clock.
function gap.tick(payload, now, dt)
    if next(payload) ~= nil then
        if late then print(string.format("[BisGhost] messages from the SDK again after %.1f s more", missed / 1000)) end
        known = type(payload.modes) == "table" and payload.modes.multiplayer == true and payload or nil
        missed, heard, late = 0, now, false
        return payload
    end
    if not known then return NOTHING end
    missed = missed + dt
    if missed >= gap.HOLD_MS then
        print("[BisGhost] no message from the SDK for too long, the rules of the room end")
        known, late = nil, false
        return NOTHING
    end
    if not late then print("[BisGhost] no message from the SDK, the rules of the room stay for a while") end
    late = true
    return known
end

-- Whether an old message counts now.
function gap.late() return late end

-- Whether somebody last seen at ``seen`` was still there when the messages stopped.
function gap.covers(seen) return late and seen >= heard end

gap.reset()
return gap
