-- "Rozsvítit tunely": lit lamps, real lights around the viewer, and back again.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path

local function object(name, fields)
    local item = fields or {}
    function item:IsValid() return not self.dead end
    function item:GetAddress() return tostring(self) end
    function item:GetFName() return {ToString = function() return name end} end
    return item
end

local parts, cached, lights = {}, {}, {}
FindAllOf = function(name) return name == "SplineMeshComponent" and parts or {} end
StaticFindObject = function(path)
    cached[path] = cached[path] or object(path:match("%.(.*)$") or path)
    return cached[path]
end
local lit = StaticFindObject("/Game/GEN3/MAP/Tunels/V5/material/tunel_svetla_Inst.tunel_svetla_Inst")
local dark, off, concrete = object("tunel_svetla"), object("tunel_svetla_off"), object("tunel_concrete")

-- The game raises an error for a field that a structure does not have.
local function vector2d(x, y)
    return setmetatable({X = x, Y = y}, {__index = function(_, key) error("no property " .. tostring(key)) end})
end

local function part(mesh, x, y, materials, scale)
    local item = object("part", {StaticMesh = mesh, materials = materials, original = {table.unpack(materials)},
        SplineParams = {StartPos = {X = x, Y = y, Z = 0}, EndPos = {X = x + 600, Y = y, Z = 0},
            StartScale = vector2d(scale or 1, 1)}})
    function item:GetNumMaterials() return #self.materials end
    function item:GetMaterial(slot) return self.materials[slot + 1] end
    function item:SetMaterial(slot, material) self.materials[slot + 1] = material end
    function item:K2_GetComponentLocation() return {X = 0, Y = 0, Z = 100} end
    function item:K2_GetComponentRotation() return {Pitch = 0, Yaw = 0, Roll = 0} end
    parts[#parts + 1] = item
    return item
end
local tube, lamps_only, rail = object("SM_tunel_V2_beton_V2"), object("SM_tunel_lights_only"), object("SM_kolejnice_full")
for index = 0, 299 do part(tube, index * 600, 0, {concrete, dark}) end
part(lamps_only, 0, 5000, {off})
local already = part(lamps_only, 600, 5000, {lit})
part(rail, 0, 0, {dark})
part(object("SM_tunelF_V2_beton_V2"), 0, 9000, {dark})
part(tube, 0, 13000, {concrete, dark}, -1)
local empty = part(object("SM_tunel_beton_nolights"), 0, -9000, {dark})

local level = object("level", {visible = true})
function level:GetWorldAssetPackageFName() return {ToString = function() return "DEJV" end} end
function level:IsLevelVisible() return self.visible end
local world = object("world", {StreamingLevels = {level}})
function world:SpawnActor(_, point)
    local light = object("light")
    for _, name in ipairs({"SetMobility", "SetIntensityUnits", "SetAttenuationRadius", "SetSourceLength", "SetUseTemperature", "SetTemperature"}) do
        light[name] = function() end
    end
    function light:SetCastShadows(value) self.shadows = value end
    function light:SetIntensity(value) self.intensity = value end
    local actor = object("PointLight", {point = point, LightComponent = light})
    function actor:SetActorEnableCollision() end
    function actor:SetActorTickEnabled() end
    function actor:K2_SetActorLocationAndRotation(place, rotation) self.point, self.rotation = place, rotation return true end
    function actor:K2_DestroyActor() self.dead = true end
    lights[#lights + 1] = actor
    return actor
end

local tunnel = require("ghost_tunnel")
local now = 0
local function run(wanted, viewer, ticks)
    for _ = 1, ticks do now = now + 20; tunnel.tick(world, wanted, viewer, now) end
end
local function alive()
    local count, near, far = 0, math.huge, 0
    for _, light in ipairs(lights) do
        if not light.dead then
            count, near, far = count + 1, math.min(near, light.point.X), math.max(far, light.point.X)
        end
    end
    return count, near, far
end
local function restored()
    for _, item in ipairs(parts) do
        for slot, material in ipairs(item.original) do if item.materials[slot] ~= material then return false end end
    end
    return true
end

run(false, {x = 0, y = 0, z = 0}, 5)
assert(#lights == 0 and restored(), "nothing happens until the room asks for it")

run(true, {x = 0, y = 0, z = 0}, 60)
for _, item in ipairs(parts) do
    if item.StaticMesh == tube then assert(item.materials[2] == lit and item.materials[1] == concrete) end
end
assert(parts[301].materials[1] == lit and already.materials[1] == lit and parts[303].materials[1] == dark)
local count, _, far = alive()
assert(count > 10 and count <= 64 and far <= 20000, "lights stand only around the viewer")
for index, light in ipairs(lights) do
    assert(light.LightComponent.shadows == false and light.LightComponent.intensity > 0 and light.point.Z >= 85)
    for other = index + 1, #lights do
        local dx, dy = light.point.X - lights[other].point.X, light.point.Y - lights[other].point.Y
        assert(dx * dx + dy * dy >= 50 ^ 2, "one light for one lamp")
    end
end

local function light_at(x, y, z)
    for _, light in ipairs(lights) do
        local point = light.point
        if math.abs(point.X - x) < 1 and math.abs(point.Y - y) < 1 and math.abs(point.Z - z) < 1 then return true end
    end
end
assert(light_at(342, -235, 441) and light_at(942, -235, 441), "every lamp has its light, on the side where the lamp is")
assert(light_at(300, 5000, 85), "a separate lamp is lit in its own place")
assert(not light_at(900, 5000, 85), "a lamp the game has lit keeps the game's own light")
assert(light_at(342, 9235, 441), "a mirrored tunnel has its lamps on the other side")
for _, light in ipairs(lights) do
    assert(light.rotation.Pitch == 90 and light.rotation.Yaw == 0, "the source lies along the tube")
end
assert(light_at(342, 13235, 441), "so does a piece scaled by minus one")
assert(empty.materials[1] == dark, "a tunnel without lamps stays as it is")

run(true, {x = 90000, y = 0, z = 0}, 60)
local moved, near = alive()
assert(moved <= 64 and #lights <= 64 and near >= 70000, "the same lights go with the viewer")

local late = part(tube, 0, 90000, {concrete, dark})
run(true, {x = 0, y = 0, z = 0}, 300)
assert(late.materials[2] == dark)
level.visible = false
run(true, {x = 0, y = 0, z = 0}, 300)
assert(late.materials[2] == lit, "lamps of a part loaded later are lit too")

run(false, {x = 0, y = 0, z = 0}, 60)
assert(alive() == 0 and restored(), "everything returns when the option is switched off")

-- A part of the map went away and another object took its place in memory.
run(true, {x = 0, y = 0, z = 0}, 60)
local name = late.GetFName
late.GetFName = function() return {ToString = function() return "somebody else" end} end
run(false, {x = 0, y = 0, z = 0}, 60)
assert(late.materials[2] == lit, "an object that is no longer our lamp stays untouched")
late.GetFName, late.materials[2] = name, dark
assert(restored())

run(true, {x = 0, y = 0, z = 0}, 4)
run(false, {x = 0, y = 0, z = 0}, 2)
run(true, {x = 0, y = 0, z = 0}, 60)
assert(parts[1].materials[2] == lit and alive() > 0, "quick switching ends lit")
tunnel.release()
assert(alive() == 0 and restored())

-- Another map brings its own copy of the material; the old one still looks valid.
local before = lit
cached = {}
lit = StaticFindObject("/Game/GEN3/MAP/Tunels/V5/material/tunel_svetla_Inst.tunel_svetla_Inst")
already.materials[1] = lit
tunnel.reset()
run(true, {x = 0, y = 0, z = 0}, 60)
assert(before ~= lit and parts[1].materials[2] == lit, "a material of the previous map is never used again")
io.write("BisGhost tunnel harness passed\n")
