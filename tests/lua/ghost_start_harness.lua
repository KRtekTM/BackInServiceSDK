-- The game starts the SDK when nobody has heard it.
local scripts = assert(arg[1]):match("^(.*[/\\])")
package.path = scripts .. "?.lua;" .. package.path
local time, launched, ran = 100, {}, {}
os.clock = function() return time end
os.execute = function(command) ran[#ran + 1] = command end
package.preload.ghost_unreal = function() return {object = function() return {} end,
    call = function(_, name, address) assert(name == "LaunchURL") launched[#launched + 1] = address end} end
local content
local start = require("ghost_start")
io.open = function(path)
    assert(path == "C:/x/.backinservice-sdk/start.txt")
    local lines = {}
    for line in (content or ""):gmatch("[^\n]+") do lines[#lines + 1] = line end
    return content and {read = function() return table.remove(lines, 1) end, close = function() end} or nil
end
local function wait(seconds, payload) for _ = 1, seconds do time = time + 1 start.tick(payload or {}) end end
local function begin(text) content, launched, ran = text, {}, {} start.setup("C:/x/.backinservice-sdk/mp_remote.json") end
local GOOD = "file:///C:/Users/Ond%C5%99ej/start.lnk\nC:\\Users\\Ondrej\\start.lnk\n"
begin(GOOD)
wait(3)
assert(#launched == 0, "a running SDK gets time to speak")
wait(5)
assert(#launched == 1 and launched[1] == "file:///C:/Users/Ond%C5%99ej/start.lnk" and #ran == 0)
wait(10)
assert(#ran == 0)
wait(60)
assert(#launched == 1 and #ran == 1 and ran[1] == 'start "" "C:\\Users\\Ondrej\\start.lnk"', "the other way once, and no more")
begin(GOOD)
wait(1, {modes = {launcher = true}})
wait(60)
assert(#launched == 0 and #ran == 0, "the player has closed it")
for _, wrong in ipairs({"", "https://example.com/start.lnk\nC:\\start.lnk", (GOOD:gsub("%.lnk", ".exe")), "file:///C:/start.lnk\nC:\\a\" & calc \".lnk"}) do
    begin(wrong)
    wait(60)
    assert(#launched == 0 and #ran == 0, wrong)
end
begin(nil)
wait(60)
assert(#launched == 0, "nothing is installed")
print("BisGhost start harness passed")
