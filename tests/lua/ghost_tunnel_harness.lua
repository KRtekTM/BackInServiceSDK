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
local people, actors = {}, {}
FindAllOf = function(name) return name == "SplineMeshComponent" and parts or name == "BASE_NPC_C" and people or name == "StaticMeshActor" and actors or {} end
StaticFindObject = function(path)
    if path:find("SM_tunel_lights_only.", 1, true) then return end -- not on this map yet
    cached[path] = cached[path] or object(path:match("%.(.*)$") or path)
    return cached[path]
end
FName = function(name) return name end
local glows = {}
-- One material in our own brightness; the engine keeps it only while something wears it.
local function library()
    local item = StaticFindObject("/Script/Engine.Default__KismetMaterialLibrary")
    function item:CreateDynamicMaterialInstance(_, parent)
        local path = "/Engine/Transient.MaterialInstanceDynamic_" .. #glows + 1
        local glow = object("MaterialInstanceDynamic_" .. #glows + 1, {parent = parent})
        function glow:GetFullName() return "MaterialInstanceDynamic " .. path end
        function glow:SetScalarParameterValue(key, value) self[key] = value end
        glows[#glows + 1], cached[path] = glow, glow
        return glow
    end
end
library()
local function glow() return glows[#glows] end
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
    function item:SetLightingChannels(...) self.channels = {...} end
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
local beside_signal = part(lamps_only, -238530, 222310, {off}) -- hangs in front of a signal
local empty = part(object("SM_tunel_beton_nolights"), 0, -9000, {dark})

local level = object("level", {visible = true})
function level:GetWorldAssetPackageFName() return {ToString = function() return "DEJV" end} end
function level:IsLevelVisible() return self.visible end
local world = object("world", {StreamingLevels = {level}})
function world:SpawnActor(class, point)
    local light = object("light")
    for _, name in ipairs({"SetMobility", "SetIntensityUnits", "SetAttenuationRadius", "SetSourceLength", "SetUseTemperature",
        "SetTemperature", "SetSpecularScale", "SetInnerConeAngle", "SetOuterConeAngle",
        "SetVolumetricScatteringIntensity", "SetAffectTranslucentLighting", "SetSoftSourceRadius", "SetLightFalloffExponent", "SetLightColor"}) do
        light[name] = function(self, value) self[name:sub(4)] = value end
    end
    function light:SetCastShadows(value) self.shadows, self.soft = value, value and self.ShadowResolutionScale end
    function light:SetLightingChannels(...) self.channels = {...} end
    function light:SetIntensity(value) self.intensity = value end
    local actor = object(class:GetFName():ToString(), {point = point, LightComponent = light})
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
    if item.StaticMesh == tube then assert(item.materials[2] == glow() and item.materials[1] == concrete) end
end
assert(parts[301].materials[1] == glow() and already.materials[1] == lit and parts[303].materials[1] == dark)
local count, _, far = alive()
local SET = #tunnel.TUNE.lights
assert(#glows == 1 and glow().parent == lit and glow().emissive == tunnel.TUNE.glow, "one material for all lamps")
local FAR = #tunnel.TUNE.far
local function of(name)
    local found = {}
    for _, light in ipairs(lights) do
        local component = light.LightComponent
        local far = component.SpecularScale == 0
        local halo = not far and component.SourceLength == 160
        local train = component.LightFalloffExponent and (component.OuterConeAngle and "window" or "saloon")
        local kind = far and "far" or halo and "halo" or train
        if not light.dead and kind == name then found[#found + 1] = light end
    end
    return found
end
local halos, windows, saloons, distant = of("halo"), of("window"), of("saloon"), of("far")
assert(#halos > 10 and #halos <= 32 and #windows == #halos and #saloons == #halos and count == SET * #halos + #distant, "the lamps around the viewer have all their lights")
for _, light in ipairs(lights) do
    local component = light.LightComponent
    assert(component.intensity >= 0 and component.AffectTranslucentLighting == false, "no lamp turns window glass into fog")
    local even = component.LightFalloffExponent
    local window, saloon = even and component.OuterConeAngle, even and not component.OuterConeAngle
    local trains = (window or saloon) and true or false
    assert(component.channels[1] == false and component.channels[2] == trains and component.channels[3] == not saloon,
        "only the lights made for trains shine on them")
    assert(component.shadows or not window, "the light of the lamp gets into a train only through the windows")
end
assert(windows[1].LightComponent.soft < 1, "with soft edges")
for _, item in ipairs(parts) do assert(item.channels[1] and not item.channels[2] and item.channels[3], "the tunnel is on the channel of the lamps") end
for index, light in ipairs(halos) do
    for other = index + 1, #halos do
        local dx, dy = light.point.X - halos[other].point.X, light.point.Y - halos[other].point.Y
        assert(dx * dx + dy * dy >= 50 ^ 2, "one set of lights for one lamp")
    end
end

-- Where the lamps with all their lights end, single lights go on and take over smoothly.
local lit_to, dark_from = 0, math.huge
for _, light in ipairs(halos) do if light.point.Y == -235 then lit_to = math.max(lit_to, light.point.X) end end
for _, light in ipairs(distant) do
    local component = light.LightComponent
    if component.intensity > 0 and light.point.Y == -235 then dark_from = math.min(dark_from, light.point.X) end
    assert(not component.shadows and component.AttenuationRadius > 0.03 * 50000, "the engine draws them from far away too")
end
assert(#distant >= 20 * FAR and #distant <= 176 * FAR and far > 40000 and dark_from < lit_to, "the lit tunnel does not end in the dark")
for _, light in ipairs(windows) do
    local distance = math.sqrt(light.point.X ^ 2 + light.point.Y ^ 2 + light.point.Z ^ 2)
    if math.abs(distance - 2800) > 150 then
        assert((light.LightComponent.intensity > 0) == (distance < 2800), "only the lamps by the viewer shine into trains")
    end
end

-- How strongly a place of the tunnel is lit, the way the engine counts it (lux, any direction).
local function lux(x, y, z)
    local sum = 0
    for _, actor in ipairs(lights) do
        local light, at = actor.LightComponent, actor.point
        if light.channels[3] and not light.LightFalloffExponent then
            local dx, dy, dz = x - at.X, y - at.Y, z - at.Z
            local distance = math.sqrt(dx * dx + dy * dy + dz * dz)
            local value = light.intensity / (distance / 100) ^ 2 * math.max(0, 1 - (distance / light.AttenuationRadius) ^ 4) ^ 2
            if light.OuterConeAngle then
                local pitch, yaw = math.rad(actor.rotation.Pitch), math.rad(actor.rotation.Yaw)
                local cosine = (dx * math.cos(pitch) * math.cos(yaw) + dy * math.cos(pitch) * math.sin(yaw) + dz * math.sin(pitch)) / distance
                local outer, inner = math.cos(math.rad(light.OuterConeAngle)), math.cos(math.rad(light.InnerConeAngle))
                value = value * math.min(1, math.max(0, (cosine - outer) / (inner - outer))) ^ 2
            end
            sum = sum + value
        end
    end
    return sum
end
-- The first tube: the lamps are at y = -235, the track in the middle, its floor at z = 100.
-- As in the real tunnel: brightest by the lamp, then the track, and a soft vault across.
local by_lamp, between, vault, floor = lux(3342, -290, 400), lux(3642, -290, 400), math.huge, 0
for x = 3000, 3600, 50 do
    vault, floor = math.min(vault, lux(x, 200, 520)), math.max(floor, lux(x, 100, 105))
end
assert(by_lamp > 4 * between and between > 0.05, "the wall gets darker between the lamps, but not black")
assert(by_lamp > floor and floor > vault and vault > 0.05 and floor < 3 * vault, "the tubes shine down at the track, and the vault is not black")

-- The end of the tunnel has the same bands of light and shade as the part by the viewer.
for _, place in ipairs({{-290, 400}, {200, 520}, {100, 105}}) do
    for x = 3042, 3642, 100 do
        local here, there = lux(x, place[1], place[2]), lux(x + 36000, place[1], place[2])
        assert(math.abs(there - here) < 0.35 * here, "a distant lamp looks like a near one")
    end
end

local function light_at(x, y, z)
    for _, light in ipairs(lights) do
        local point = light.point
        if math.abs(point.X - x) < 1 and math.abs(point.Y - y) < 1 and math.abs(point.Z - z) < 1 then return true end
    end
end
local HALO = 441 + tunnel.TUNE.lights[1].up
assert(light_at(342, -235, HALO) and light_at(942, -235, HALO), "every lamp has its light, on the side where the lamp is")
assert(light_at(300, 5000, 85), "a separate lamp is lit in its own place")
assert(not light_at(900, 5000, 85), "a lamp the game has lit keeps the game's own light")
assert(light_at(342, 9235, HALO), "a mirrored tunnel has its lamps on the other side")
for _, light in ipairs(halos) do
    assert(light.rotation.Pitch == 90 and light.rotation.Yaw == 0, "the source lies along the tube")
end
assert(light_at(342, 13235, HALO), "so does a piece scaled by minus one")
assert(empty.materials[1] == dark, "a tunnel without lamps stays as it is")

-- With more lamps than lights, the lamps ahead of the viewer have them.
local function ahead(yaw)
    for _ = 1, 60 do now = now + 20; tunnel.tick(world, true, {x = 90000, y = 0, z = 0}, now, yaw) end
    local forward, back = 0, 0
    for _, light in ipairs(of("far")) do
        if light.LightComponent.intensity > 0 then
            if light.point.X > 90000 then forward = forward + 1 else back = back + 1 end
        end
    end
    return forward, back
end
local forward, back = ahead(0)
assert(forward > 100 and forward >= back)
forward, back = ahead(180)
assert(back > 100 and back >= forward, "the end of the tunnel is lit where the viewer looks")

run(true, {x = 90000, y = 0, z = 0}, 60)
local moved, near = alive()
assert(moved <= 32 * SET + 176 * FAR and #lights <= 32 * SET + 176 * FAR and near >= 30000, "the same lights go with the viewer")

-- People have the channels of trains and tunnels both; in a train they must not flash.
local person, body = object("person"), object("body")
function body:SetLightingChannels(...) self.channels = {...} end
function person:K2_GetComponentsByClass(class) return class:GetFName():ToString() == "SkeletalMeshComponent" and {body} or {} end
people = {person}
run(true, {x = 90000, y = 0, z = 0}, 60)
assert(body.channels[2] and not body.channels[3], "the tunnel lamps do not shine on people around the viewer")
run(true, {x = 90000, y = 50000, z = 0}, 60)
assert(body.channels[3], "out of the tunnel they are as before")
people = {}

local late = part(tube, 0, 90000, {concrete, dark})
run(true, {x = 0, y = 0, z = 0}, 300)
assert(late.materials[2] == dark)
level.visible = false
run(true, {x = 0, y = 0, z = 0}, 300)
assert(late.materials[2] == glow(), "lamps of a part loaded later are lit too")

run(false, {x = 0, y = 0, z = 0}, 60)
assert(alive() == 0 and restored(), "everything returns when the option is switched off")

-- A part of the map went away and another object took its place in memory.
run(true, {x = 0, y = 0, z = 0}, 60)
local name = late.GetFName
late.GetFName = function() return {ToString = function() return "somebody else" end} end
run(false, {x = 0, y = 0, z = 0}, 60)
assert(late.materials[2] == glow(), "an object that is no longer our lamp stays untouched")
late.GetFName, late.materials[2] = name, dark
assert(restored())

run(true, {x = 0, y = 0, z = 0}, 4)
run(false, {x = 0, y = 0, z = 0}, 2)
run(true, {x = 0, y = 0, z = 0}, 60)
assert(parts[1].materials[2] == glow() and alive() > 0, "quick switching ends lit")
tunnel.release()
assert(alive() == 0 and restored())

-- Another map brings its own copy of the material; the old one still looks valid.
local before = lit
cached = {}
library()
lit = StaticFindObject("/Game/GEN3/MAP/Tunels/V5/material/tunel_svetla_Inst.tunel_svetla_Inst")
already.materials[1] = lit
tunnel.reset()
run(true, {x = 0, y = 0, z = 0}, 60)
assert(before ~= lit and parts[1].materials[2] == glow(), "a material of the previous map is never used again")
tunnel.release()

-- What a ray from a lamp meets: a wall, or a train that stands beside it.
local train = false
local rays = require("ghost_unreal").object("/Script/Engine.Default__KismetSystemLibrary")
function rays:SphereOverlapComponents() return false end
function rays:LineTraceSingle(_, from, to, _, _, _, _, hit)
    local alone = from.Y > 4000 and from.Y < 6000 or from.Y > 540000
    hit.Distance = alone and (to.Y < from.Y and 35 or 787.5) or train and 120 or 500
    return true
end
local points = object("points", {StaticMeshComponent = part(object("SM_vyhybka_L"), 0, 70000, {concrete})})
local bench = object("bench", {StaticMeshComponent = part(object("SM_lavicka"), 0, 70000, {concrete})})
parts[#parts], parts[#parts - 1] = nil, nil
actors = {points, bench}
local viewer = {x = 342, y = 0, z = 400}
run(true, viewer, 120)
assert(points.StaticMeshComponent.channels[3] and not bench.StaticMeshComponent.channels, "the lamps light the points too, other things stay as they are")
local function strength()
    local bare, steady = 0, 0
    for _, actor in ipairs(lights) do
        local light, at = actor.LightComponent, actor.point
        if not actor.dead and math.abs(at.X - 342) < 1 and math.abs(at.Y) < 300 then
            if light.OuterConeAngle and light.OuterConeAngle == 80 and not light.LightFalloffExponent then bare = bare + light.intensity
            elseif light.SourceLength == 160 then steady = steady + light.intensity end
        end
    end
    return bare, steady
end
local bare, steady = strength()
train = true
run(true, viewer, 60)
local covered, same = strength()
assert(bare > 0 and covered > 0 and covered < 0.3 * bare and same == steady, "lights that do not see a train step back beside it")
train = false
run(true, viewer, 60)
assert(math.abs(strength() - bare) < 0.001, "and return when it leaves")

-- A tube on its own shines away from its wall, further and stronger in a wider place.
local wider
run(true, {x = 300, y = 5000, z = 85}, 120)
for _, actor in ipairs(lights) do
    local light, at = actor.LightComponent, actor.point
    if not actor.dead and light.OuterConeAngle == 80 and not light.LightFalloffExponent and math.abs(at.X - 300) < 1 and at.Y > 4900 and at.Y < 5300 then wider = actor end
end
assert(wider and wider.rotation.Yaw == 90 and wider.LightComponent.AttenuationRadius == 1500, "a tube at the points lights the whole place")
assert(math.abs(wider.LightComponent.intensity - bare * 2.25) < 0.01, "and nobody has to drive into the dark there")

-- Behind Želivského the game has no tubes for 60 m: there hang ours, once, and they go with the light.
tunnel.release()
local bent, find, spawn, hung = object("SM_tunel_lights_only"), StaticFindObject, world.SpawnActor, {}
StaticFindObject = function(path) return path:find("SM_tunel_lights_only.", 1, true) and bent or find(path) end
function world:SpawnActor(class, ...)
    if class:GetFName():ToString() ~= "StaticMeshActor" then return spawn(self, class, ...) end
    local component = object("fixture")
    function component:SetMobility() end
    function component:SetCastShadow() end
    function component:SetStaticMesh(mesh) self.mesh = mesh end
    function component:SetMaterial(_, material) self.material = material end
    function component:SetLightingChannels(...) self.channels = {...} end
    local actor = object("StaticMeshActor", {StaticMeshComponent = component})
    function actor:SetActorEnableCollision() end
    function actor:SetActorTickEnabled() end
    function actor:K2_DestroyActor() self.dead = true end
    hung[#hung + 1] = actor
    return actor
end
local gap = {x = -222112, y = 549233, z = 10400}
run(true, gap, 300)
local count = #hung
assert(count == 14 and hung[1].StaticMeshComponent.mesh == bent and hung[1].StaticMeshComponent.channels[3] and hung[1].StaticMeshComponent.material == glow())
local lit_there = 0
for _, light in ipairs(of("far")) do
    if light.LightComponent.intensity > 0 and light.point.Y > 540000 then lit_there = lit_there + 1 end
end
for _, light in ipairs(lights) do
    if not light.dead and light.LightComponent.OuterConeAngle == 80 and light.LightComponent.intensity > 0 and math.abs(light.point.Y - 549233) < 300 then lit_there = lit_there + 1 end
end
assert(lit_there > 0, "the dark place behind the station is lit")
level.visible = false run(true, gap, 300)
level.visible = true run(true, gap, 300)
assert(#hung == count, "a new look at the map hangs no other tubes")
run(false, gap, 60)
for _, actor in ipairs(hung) do assert(actor.dead) end
run(true, {x = -238230, y = 222310, z = 100}, 300)
assert(beside_signal.materials[1] == off, "a tube in front of a signal stays dark")
io.write("BisGhost tunnel harness passed\n")
