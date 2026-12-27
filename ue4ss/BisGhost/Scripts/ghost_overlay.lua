local widget = require("ghost_widget")

local overlay = {}
local item, retry_at

local function status_text(payload)
    local modes = type(payload) == "table" and type(payload.modes) == "table" and payload.modes or {}
    local parts = {}
    if modes.telemetry == true then parts[#parts + 1] = "telemetrie" end
    if modes.multiplayer == true then parts[#parts + 1] = "multiplayer" end
    if #parts == 0 then
        -- Otherwise a working SDK looks the same as one that did not load.
        return modes.launcher == true and "SDK připojeno, v launcheru zapni webserver nebo multiplayer" or nil
    end
    return "SDK běží: " .. table.concat(parts, " + ")
end

function overlay.reset()
    widget.remove(item)
    item, retry_at = nil, 0
end

function overlay.tick(world, payload, now)
    local text = status_text(payload)
    if not text then
        if item then overlay.reset() end
        return
    end
    if item and not widget.valid(item) then item = nil end
    if item then
        widget.set_text(item, text)
    elseif now >= (retry_at or 0) then
        retry_at = now + 1000
        item = widget.create(world, text, {size = 8, order = 100, position = {X = 4, Y = 2}, opacity = 0.45})
        if item then print("[BisGhost] overlay ready: " .. text) end
    end
end

return overlay
