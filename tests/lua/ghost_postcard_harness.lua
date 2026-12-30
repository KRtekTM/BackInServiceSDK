-- The postcard on the table of the main menu.
package.path = assert(arg[1]):match("^(.*[/\\])") .. "?.lua;" .. package.path
local function object(fields)
    local item = fields or {}
    function item:IsValid() return not self.dead end
    function item:GetAddress() return tostring(self) end
    return item
end
FName = function(name) return {ToString = function() return name end} end
local made, imported, worn, actors, missing = {}, 0, {}, {}, false
local world, elsewhere = object(), object()
local function thing(mesh, where, point, yaw)
    local component = object({StaticMesh = mesh and object({GetFName = function() return FName(mesh) end}) or nil,
        K2_GetComponentLocation = function() return point end,
        K2_GetComponentRotation = function() return {Pitch = 0, Yaw = yaw, Roll = 0} end})
    return object({StaticMeshComponent = component, GetWorld = function() return where end})
end
FindAllOf = function(class) assert(class == "StaticMeshActor") return actors end
StaticFindObject = function(path)
    if missing and path:find("^/Game/") then return nil end
    return object({ImportFileAsTexture2D = function(_, _, file) imported = imported + 1 return object({file = file}) end})
end
function world:SpawnActor(_, point, rotation)
    local actor = object({point = point, rotation = rotation, RootComponent = object({SetMobility = function() end})})
    function actor:SetActorEnableCollision() end
    function actor:SetActorTickEnabled() end
    function actor:K2_DestroyActor() self.dead = true end
    function actor:AddComponentByClass()
        self.component = object({SetCollisionEnabled = function() end, SetReceivesDecals = function() end,
            SetCastShadow = function(_, on) actor.shadow = on end,
            CreateMeshSection_LinearColor = function(_, _, vertices) actor.vertices = vertices end,
            CreateDynamicMaterialInstance = function()
                return object({SetTextureParameterValue = function(_, slot, texture) worn[slot:ToString()] = texture.file end})
            end})
        return self.component
    end
    made[#made + 1] = actor
    return actor
end

local postcard = require("ghost_postcard")
-- Only the picture, it faces up and is not mirrored. Edges thinner than a pixel flickered.
local mesh = postcard.shape()
local v = mesh.vertices
assert(#v == 4 and #mesh.triangles == 6 and #mesh.uvs == 4 and #mesh.normals == 4)
for index = 1, #mesh.triangles, 3 do
    local a, b, c, n = v[mesh.triangles[index] + 1], v[mesh.triangles[index + 1] + 1], v[mesh.triangles[index + 2] + 1], mesh.normals[mesh.triangles[index] + 1]
    local x1, y1, z1, x2, y2, z2 = c.X - a.X, c.Y - a.Y, c.Z - a.Z, b.X - a.X, b.Y - a.Y, b.Z - a.Z
    assert(n.X * (y1 * z2 - z1 * y2) + n.Y * (z1 * x2 - x1 * z2) + n.Z * (x1 * y2 - y1 * x2) > 0, "inside out")
end
for index = 1, 4 do
    assert(v[index].Z > 0 and mesh.normals[index].Z == 1)
    local uv = mesh.uvs[index]
    assert((v[index].X > 0) == (uv.X > 0.5) and (v[index].Y > 0) == (uv.Y > 0.5))
    assert(uv.X > 0 and uv.X < 1 and uv.Y > 0 and uv.Y < 1, "the opposite edge shows through")
end
assert(math.abs((v[2].X - v[1].X) / (v[3].Y - v[2].Y) - 2560 / 1816) < 1e-9, "the shape of the picture")

local look = {postcard = {picture = "card.jpg", normal = "flat.png", orm = "paper.png"}}
local function table_at(where) return thing("SM_Dining_Table", where, {X = 122905.333, Y = -154253.678, Z = 8037.255}, -90) end

-- Nothing without the files, without the table of this very world, or outside the menu.
postcard.tick(world, "StartMenu", {}, 0)
actors = {thing(nil, world), thing("SM_Floor", world), table_at(elsewhere)}
postcard.tick(world, "StartMenu", look, 0)
actors[#actors + 1] = table_at(world)
postcard.tick(world, "StartMenu", look, 500)
postcard.tick(world, "Metromap_03_23", look, 5000)
assert(#made == 0 and imported == 0)

postcard.tick(world, "StartMenu", look, 1000)
local card = made[1]
assert(#made == 1 and card.shadow == false and worn.base_color == "card.jpg" and worn.Normal == "flat.png" and worn.OccRoughMetal == "paper.png")
assert(math.abs(card.point.X - 122951.5) < 0.1 and math.abs(card.point.Y + 154239.4) < 0.1 and math.abs(card.point.Z - 8112.255) < 0.001)
assert(math.abs(card.rotation.Yaw + 6) < 1e-6 and math.abs(card.rotation.Pitch) < 1e-6 and math.abs(card.rotation.Roll) < 1e-6)
for time = 2000, 9000, 1000 do postcard.tick(world, "StartMenu", {}, time) end
postcard.tick(world, "StartMenu", look, 10000)
assert(#made == 1 and imported == 3 and not card.dead, "only one, and it stays when the launcher closes")

-- It leaves with the menu, comes back with it and goes with the mod.
postcard.tick(world, "Metromap_03_23", look, 11000)
assert(card.dead)
postcard.tick(world, "StartMenu", look, 12000)
assert(#made == 2 and not made[2].dead)
postcard.release()
assert(made[2].dead)
postcard.tick(world, "StartMenu", look, 13000)
postcard.reset()       -- the map took it along
postcard.tick(world, "StartMenu", look, 0)
assert(#made == 4)
postcard.release()

-- A missing material leaves nothing behind, and it does not try for ever.
missing = true
local said, before = 0, #made
print, _G.real_print = function() said = said + 1 end, print
for time = 0, 60000, 500 do postcard.tick(world, "StartMenu", look, time) end
print = _G.real_print
assert(#made - before == 20 and said == 1)
for index = before + 1, #made do assert(made[index].dead) end
print("BisGhost postcard harness passed")
