-- Frees the memory of the mod in small steps. Lua on its own frees tens of megabytes
-- in one frame every few seconds and the picture stops for up to a tenth of a second.
local M = {}

local GROWTH = 1.3        -- a round starts when memory grows this much over the last one
local STEP_S = 0.0005     -- time for one frame
local HURRY = 3           -- memory this many times over the last round gets more time
local HURRY_STEP_S = 0.004

local kept, running

function M.start()
    collectgarbage("stop")
    kept, running = collectgarbage("count"), false
end

function M.tick()
    if not kept then return end
    local memory = collectgarbage("count")
    if not running and memory < kept * GROWTH then return end
    running = true
    local limit = os.clock() + (memory > kept * HURRY and HURRY_STEP_S or STEP_S)
    repeat
        if collectgarbage("step", 0) then
            kept, running = collectgarbage("count"), false
            return
        end
    until os.clock() >= limit
end

function M.release()
    kept, running = nil, false
    collectgarbage("restart")
end

return M
