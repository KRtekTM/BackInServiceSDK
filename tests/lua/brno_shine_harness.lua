-- The floodlights of the column: the stone stays lit, its light is a skin that hides by day.
local scripts = assert(arg[1]):match("^(.*[/\\])")
package.path = scripts .. "?.lua;" .. package.path
StaticFindObject = function() return nil end
FName = function(name) return name end
local ue = require("ghost_unreal")
ue.valid = function(one) return one ~= nil end
ue.object = function(path) return {path = path} end
ue.spawn = function() return {} end
ue.get = function() return {} end
local tints = {}
ue.call = function(one, name, ...)
    one[name] = {...}
    if name == "SetVectorParameterValue" then tints[#tints + 1] = select(2, ...) end
    return true
end
local made = 0
ue.result = function(_, name) assert(name == "CreateDynamicMaterialInstance") made = made + 1 return {} end
local shine = require("brno_shine")
local looks = dofile(scripts .. "../../../src/bis_telemetry/static/brno/materialy.lua")
local parts = {}
local mesh = {vertices = {{X = 1, Y = 2, Z = 3}}, normals = {{X = 0, Y = 0, Z = 1}}, uvs = {}, tangents = {}, t = {0, 0, 0}}
local function make() parts[#parts + 1] = {} return parts[#parts] end
for _, name in ipairs({"sloup_a", "sloup_b", "sloup_c", "sloup_d", "sloup_b"}) do
    local look = assert(looks[name], name)
    assert(look.night == nil and look.day[4] == "pevny", name .. " has to be lit by night too")
    assert(shine.add({}, name, assert(look.zare, name .. " has no floodlight"), mesh, make, function(file) return {file = file} end))
end
assert(#parts == 5 and made == 4, "one material for each look")
for _, part in ipairs(parts) do assert(part.SetVisibility[1] == false, "nothing shines before the night") end
assert(parts[1].CreateMeshSection_LinearColor[2][1].Z > 3 and mesh.vertices[1].Z == 3, "the skin is above the stone")
shine.night(true)
for _, part in ipairs(parts) do assert(part.SetVisibility[1] == true, "it shines by night") end
shine.night(false)
for _, part in ipairs(parts) do assert(part.SetVisibility[1] == false, "it is off by day") end
-- What is added is the wished power, what the stone loses is little.
local tint = shine.tint({1, 0.5, 0})
assert(math.abs(tint.R * tint.A - shine.power) < 1e-9 and math.abs(tint.G * tint.A - shine.power / 2) < 1e-9 and tint.A < 0.2)
shine.strength(1)
assert(math.abs(tints[#tints].A - shine.COVER) < 1e-9)
print("BisGhost Brno shine harness passed")
