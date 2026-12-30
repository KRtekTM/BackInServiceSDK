local widget = require("ghost_widget")
local lang = require("ghost_lang")

local overlay = {}
local SIZE, LINE = 11, 20  -- of the letters, still read on a wide monitor, and the height of one line
local item, retry_at, urgent, shown

local function status_text(payload)
    local modes = type(payload) == "table" and type(payload.modes) == "table" and payload.modes or {}
    local parts = {}
    if modes.telemetry == true then parts[#parts + 1] = lang.text("game.overlay.telemetry") end
    local room = modes.multiplayer == true and type(payload.room) == "table" and payload.room.name
    if modes.multiplayer == true then parts[#parts + 1] = lang.text("game.overlay.multiplayer") .. (type(room) == "string" and " (" .. room .. ")" or "") end
    if #parts == 0 then
        -- Otherwise a working SDK looks the same as one that did not load.
        return modes.launcher == true and lang.text("game.overlay.connected") or nil
    end
    return lang.text("game.overlay.running", {parts = table.concat(parts, " + ")})
end

local NEWS = {old = "game.overlay.old_scripts", restart = "game.overlay.restart"}
-- The build of the game stands before the version of the SDK.
local function news_text(payload)
    local news = type(payload) == "table" and type(payload.news) == "table" and payload.news or {}
    local lines = {}
    if type(news.version) == "string" then
        lines[1] = lang.text(type(payload.sdk) == "table" and "game.sdk.news" or "game.overlay.new_version",
            {version = (news.version:gsub("^%d+%.", ""))})
    end
    lines[#lines + 1] = NEWS[news.scripts] and lang.text(NEWS[news.scripts])
    return table.concat(lines, "\n")
end

function overlay.reset()
    widget.remove(item)
    item, retry_at, shown = nil, 0, nil
end

-- Where the next text in this corner begins.
function overlay.below()
    local _, breaks = (shown or ""):gsub("\n", "")
    return LINE + LINE * breaks
end

function overlay.tick(world, payload, now)
    local text = status_text(payload)
    if not text then
        if item then overlay.reset() end
        return
    end
    local news = news_text(payload)
    if news ~= "" then text = text .. "\n" .. news end
    -- What the player has to do is easier to read than the ordinary line.
    shown = text
    if item and urgent ~= (news ~= "") then overlay.reset() end
    if item and not widget.valid(item) then item = nil end
    if item then
        widget.set_text(item, text)
    elseif now >= (retry_at or 0) then
        retry_at = now + 1000
        item = widget.create(world, text, {size = SIZE, order = 100, position = {X = 4, Y = 2}, opacity = news ~= "" and 0.85 or 0.6})
        urgent = news ~= ""
        if item then print("[BisGhost] overlay ready: " .. text) end
    end
end

return overlay
