-- The police on the square: who is where, the clothes, the walkers and the flashing bar.
local scripts = assert(arg[1]):match("^(.*[/\\])")
package.path = scripts .. "?.lua;" .. package.path
StaticFindObject = function() return nil end
FName = function(name) return name end
local ue, assets = require("ghost_unreal"), require("brno_asset")
local holes = {}
local made, gone, attached, hidden, serial = {}, 0, {}, {}, 0
local function thing(kind) serial = serial + 1 return {kind = kind, id = serial} end
ue.valid = function(one) return one ~= nil and not one.gone end
ue.key = function(one) return one.id end
ue.destroy = function(one) if one and not one.gone then one.gone, gone = true, gone + 1 end end
ue.get = function(one, name) one[name] = one[name] or thing(name) return one[name] end
ue.xyz, ue.pyr = function(p) return p end, function(p) return p end
ue.spawn = function(_, class, pose) local one = thing(class) one.pose = pose made[#made + 1] = one return one end
ue.call = function(one, name, a, b)
    if name == "K2_AttachToComponent" then attached[#attached + 1] = {one.kind, a.id, b} end
    if name == "SetActorHiddenInGame" then hidden[one.kind] = a end
    if name == "SetLeaderPoseComponent" then one.leader = a end
    if name == "SetTextureParameterValue" then
        b.held = true
        if one.of.kind == "StaticMeshComponent" then return true end
        local layer = one.of.kind == "layer"
        assert((layer and one.of.leader and b.path:find(a == "Opacity Map" and "krytka" or "barva")) or (not layer and a == "Opacity Map" and b.path:find("telo")), b.path)
        if not layer then assert(not holes[one.of.id], "cut twice") holes[one.of.id] = true end
    end
    return true
end
assets.get = function(path) return {path = path} end
-- The pictures: none on the first time round, later all of them.
local can, have, read, layers = require("ghost_can"), false, 0, 0
-- The engine throws away what no material holds, and the next one gets its place.
local pictures, free = {}, {}
local function clean()
    for index = #pictures, 1, -1 do
        local one = pictures[index]
        if not one.held then one.gone = true free[#free + 1] = table.remove(pictures, index) end
    end
end
can.picture = function(_, path)
    if not have then return nil end
    read = read + 1
    local one = table.remove(free) or {}
    one.path, one.gone = path:match("[^/]+$"), nil
    pictures[#pictures + 1] = one
    return one
end
ue.object = function(path) return path end
ue.result = function(one, name, _, from)
    if name == "GetMaterial" then return {kind = "material"} end
    if name == "AddComponentByClass" then layers = layers + 1 return {kind = "layer", id = 1000 + layers} end
    if name == "CreateDynamicMaterialInstance" then assert(from.kind == "material") return {kind = "own", of = one} end
end
local people, police = require("brno_people"), require("brno_police")
local spot = "{x=1,y=2,z=3}"
local folder = os.tmpname()
os.remove(folder)
local file = assert(io.open(folder .. "policie.lua", "w"))
file:write("return {vest='vest',cap='cap',blue='blue',red='red',lamps={blue=" .. spot .. ",red=" .. spot .. "},people={" ..
    "{x=1,y=2,z=3,yaw=10,who='man'},{x=4,y=5,z=6,yaw=20,who='woman'},{x=7,y=8,z=9,yaw=30,who='man2'},{x=1,y=1,z=1,yaw=40,who='woman2'}}}")
file:close()
local function model(_, parts) return thing(parts) end
local walker = {figure = {actor = thing("walker"), component = thing("body")}}
people.all = function() return {[police.WALKERS[1].walk] = walker}, {} end
for _, shape in pairs(police.shapes) do assert(people.moves[shape], shape .. " can walk") end
local base, now = {x = 0, y = 0, z = 0}, 0
local function run(times, dark) for _ = 1, times do clean() now = now + 300 police.tick({}, base, folder, model, dark, 0, now) end end
run(60, false)
assert(#made == 4, "four stand")
assert(#attached == 10, "a vest and a cap for four and for the walker, got " .. #attached)
assert(people.fixed[police.WALKERS[1].walk] and people.fixed[police.WALKERS[2].walk])
assert(police.state() == "police 4 painted 0 clothes 10 lamps false", police.state())
-- He went home and came again as somebody else's body.
walker.figure = nil
run(3, false)
assert(gone == 2)
walker.figure = {actor = thing("walker"), component = thing("body")}
run(5, false)
assert(#attached == 12)
-- By day nothing flashes, in the evening one half after the other and never both.
local seen = {}
for t = 0, 3.2, 0.02 do seen[police.flash(t) or "none"] = true end
assert(seen.blue and seen.red and seen.none)
run(5, true)
for _ = 1, 200 do
    now = now + 33
    police.tick({}, base, folder, model, true, 0, now)
    assert(hidden.blue or hidden.red, "both halves shine")
end
police.tick({}, base, folder, model, false, 0, now)
assert(hidden.blue and hidden.red)
police.release()
-- With the pictures everybody is painted, wears only a cap, and each picture is read once.
have, attached = true, {}
run(120, false)
assert(police.state() == "police 4 painted 5 clothes 5 lamps false", police.state())
assert(layers == 5 and read == 12 and #attached == 5, layers .. " " .. read .. " " .. #attached)
police.release()
os.remove(folder .. "policie.lua")
print("BisGhost Brno police harness passed")
