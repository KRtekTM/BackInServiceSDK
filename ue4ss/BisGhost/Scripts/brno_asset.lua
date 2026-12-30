-- Things of the game that are not in the memory yet. LoadAsset wants the whole path with
-- the name after the dot; the package alone is refused, and every such refusal takes
-- longer than a whole frame. So what does not come is asked for less and less often and
-- then no more.
local ue = require("ghost_unreal")
local asset = {}

local FIRST_MS, TRIES = 2000, 5
local tried = {}

function asset.reset() tried = {} end

-- The path with the name of the thing; ``class`` for a class made by a Blueprint.
function asset.path(path, class)
    if path:match("[^/]+$"):find(".", 1, true) then return path end
    return path .. "." .. path:match("[^/]+$") .. (class and "_C" or "")
end

function asset.get(path, now, class)
    local full = asset.path(path, class)
    local found = ue.object(full)
    if found or not LoadAsset then return found end
    local try = tried[full]
    if try and (try.count >= TRIES or now < try.at) then return nil end
    local count = try and try.count + 1 or 1
    tried[full] = {count = count, at = now + FIRST_MS * 2 ^ (count - 1)}
    pcall(LoadAsset, full)
    return ue.object(full)
end

-- What did not come even after all the tries.
function asset.missing()
    local list = {}
    for path, try in pairs(tried) do if try.count >= TRIES and not ue.object(path) then list[#list + 1] = path end end
    return list
end

return asset
