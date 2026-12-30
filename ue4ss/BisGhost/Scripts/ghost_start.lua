local ue = require("ghost_unreal")
local start = {}

-- The player only starts the game, and the game starts the SDK, without a window.
-- place.py in the launcher writes what to start: an address for the engine and a
-- path for the system. Once anybody has heard the SDK, it is not started again:
-- whoever closes it then means it.
local FIRST_S, AGAIN_S = 4, 15
local file, waiting_since, tries, heard

function start.setup(feed)
    file, waiting_since, tries, heard = feed:gsub("[^/\\]*$", "") .. "start.txt", nil, 0, false
end

local function read()
    local opened = io.open(file, "r")
    if not opened then return nil end
    local address, path = opened:read("*l"), opened:read("*l")
    opened:close()
    if type(address) == "string" and address:match("^file:///[%w%%/:%._~%-!$&'()*+,;=@]+%.lnk$")
        and type(path) == "string" and path:match('^%a:[^"%%&|<>^]+%.lnk$') then return address, path end
end

function start.tick(payload)
    if not file or heard or tries >= 2 then return end
    if type(payload.modes) == "table" then heard = true return end
    local now = os.clock()
    waiting_since = waiting_since or now
    if now - waiting_since < (tries == 0 and FIRST_S or AGAIN_S) then return end
    waiting_since, tries = now, tries + 1
    local address, path = read()
    if not address then tries = 2 return end
    print("[BisGhost] starting the SDK, try " .. tries)
    if tries == 1 then
        ue.call(ue.object("/Script/Engine.Default__KismetSystemLibrary"), "LaunchURL", address)
    else
        -- A black window flashes, so only when the engine has not managed it.
        pcall(os.execute, 'start "" "' .. path .. '"')
    end
end

return start
