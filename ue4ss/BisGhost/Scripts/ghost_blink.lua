-- The player closes his eyes for a moment, and what changes meanwhile he sees only when he
-- opens them. It is the blink of the game, the one when a train is called: MetroFunkce.blink
-- with 3.5, so the lids are shut from 0.35 to 0.7 s and open again at 1.4 s. The game may
-- also hold the player in place for it; we do not ask for that, so he cannot get stuck.
--
-- When it cannot be called, the camera fades for the same time. That fade is never told to
-- hold, so whatever happens to us, the picture comes back by itself.
local ue = require("ghost_unreal")
local curtain = require("ghost_curtain")
local blink = {}

local LENGTH = 3.5
blink.SHUT_MS, blink.CHANGE_MS, blink.OPEN_MS, blink.END_MS = 350, 500, 700, 1400
local BLACK = {R = 0, G = 0, B = 0, A = 1}
local began, camera, step

function blink.reset() began, camera, step = nil, nil, nil end

local function fade(from, to, ms)
    return ue.valid(camera) and ue.call(camera, "StartCameraFade", from, to, ms / 1000, BLACK, false, false)
end

function blink.start(context, now)
    blink.reset()
    began = now
    -- Behind the screen of the way to Brno it is dark already.
    if curtain.up() then began = now - blink.CHANGE_MS return end
    local library = ue.object("/Game/Blueprints/MetroFunkce.Default__MetroFunkce_C")
    if library and ue.call(library, "blink", LENGTH, false, context) then return end
    camera, step = ue.get(context, "PlayerCameraManager"), 1
    -- Without any effect there is nothing to wait for.
    if not fade(0, 1, blink.SHUT_MS) then camera, began = nil, now - blink.CHANGE_MS end
end

-- True from the moment when nobody sees what changes.
function blink.dark(now) return began ~= nil and now - began >= blink.CHANGE_MS end
function blink.on() return began ~= nil end

-- In every frame, also when nothing is going on.
function blink.tick(now)
    if not began then return end
    local gone = now - began
    if camera then
        -- A bit sooner than the fade ends, or the picture would flash.
        if step == 1 and gone >= blink.SHUT_MS - 40 then step = 2 fade(1, 1, blink.OPEN_MS - blink.SHUT_MS + 80) end
        if step == 2 and gone >= blink.OPEN_MS then step = 3 fade(1, 0, blink.END_MS - blink.OPEN_MS) end
    end
    if gone >= blink.END_MS then blink.reset() end
end

function blink.release()
    if camera then fade(0, 0, 0) end
    blink.reset()
end

return blink
