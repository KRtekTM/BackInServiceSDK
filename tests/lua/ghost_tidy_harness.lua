-- Memory stays bounded without the collector of Lua itself, and no frame frees it all at once.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path
local tidy = require("ghost_tidy")

local alive = {}
for i = 1, 20000 do alive[i] = {i, tostring(i)} end
tidy.tick()
assert(collectgarbage("isrunning"), "does nothing before the start")
collectgarbage()
local base = collectgarbage("count")
tidy.start()
assert(not collectgarbage("isrunning"))

local top, largest = 0, 0
for _ = 1, 3000 do
    for i = 1, 400 do local _ = {i, {i}} end
    local before = collectgarbage("count")
    tidy.tick()
    local after = collectgarbage("count")
    top, largest = math.max(top, after), math.max(largest, before - after)
end
assert(top < base * 4, "memory grows: " .. top .. " over " .. base)
assert(largest < base, "one frame freed " .. largest .. " KB")
assert(#alive == 20000 and alive[7][2] == "7")

tidy.release()
assert(collectgarbage("isrunning"), "gives the collector back")
tidy.tick()
assert(collectgarbage("isrunning"))
print("BisGhost tidy harness passed")
