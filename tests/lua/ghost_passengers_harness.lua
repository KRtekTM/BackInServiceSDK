-- Passengers of the own train are told to the others; theirs are drawn here.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path

local function object(name, fields)
    local item = fields or {}
    item.name = name
    function item:IsValid() return not self.dead end
    function item:GetAddress() return tostring(self) end
    function item:GetFName() return {ToString = function() return self.name end} end
    function item:GetFullName() return (self.class or "Class") .. " " .. (self.path or self.name) end
    function item:GetClass() return object(self.class or "Class", {path = self.class_path}) end
    return item
end
FName = function(text) return text end

-- Reading the own train ------------------------------------------------------
local ANIM = "/Game/GEN3/NPC_models/man/m_animBP.m_animBP_C"
local MESH = "/Game/GEN3/NPC_models/man/m-0001.m-0001"
local function body(x, y, z, yaw)
    return object("part", {x = x, y = y, z = z, yaw = yaw,
        K2_GetComponentLocation = function(self) return {X = self.x, Y = self.y, Z = self.z} end,
        K2_GetComponentRotation = function(self) return {Pitch = 0, Yaw = self.yaw, Roll = 0} end})
end
local loco = object("Front_1", {train = body(1000, 2000, 0, 90)})
loco.Loco = loco
local wagon = object("Wagon_2", {train = body(1000, 0, 0, 90), Loco = loco})
local other = object("Other_3", {train = body(1000, 2400, 0, 90)})
other.Loco = other
local function person(x, y, fields)
    local instance = object("anim", {class_path = ANIM, class = "AnimBlueprintGeneratedClass", ["sit?"] = fields.sits == true})
    local mesh = body(x, y, 20, 90)
    function mesh:GetAnimInstance() return instance end
    function mesh:GetSkeletalMeshAsset() return object("m-0001", {path = MESH, class = "SkeletalMesh"}) end
    fields.Mesh = mesh
    function fields:GetAttachParentActor() return self.parent end
    return object("npc", fields)
end
local rider = person(1000, 2300, {["isAttached?"] = true, parent = loco, sits = true})
local boarding = person(800, 100, {["isAttached?"] = false, ["isCalled?"] = true, ["Train Ref"] = wagon})
local waiting = person(700, 100, {["isAttached?"] = false, ["isCalled?"] = false})
local foreign = person(1000, 2400, {["isAttached?"] = true, parent = other})
local people = {rider, boarding, waiting, foreign}
FindAllOf = function(class) return class == "BASE_NPC_C" and people or {loco, wagon, other} end

local ue = require("ghost_unreal")
ue.path = function(item) return item and (item.path or item.name) end
local passengers = require("ghost_passengers")
local context = object("controller", {Pawn = object("pawn", {Loco = loco})})
local function numbers(key)
    local list = {}
    for value in (passengers.export():match('"' .. key .. '":%[([^%]]*)%]') or ""):gmatch("[^,]+") do list[#list + 1] = tonumber(value) end
    return list
end

passengers.scan(object("controller", {Pawn = object("walker")}), 0)
assert(passengers.export() == "", "a player without a train has no passengers")
passengers.scan(context, 1000)
local riders, walkers = numbers("riders"), numbers("walkers")
assert(#riders == 8 and #walkers == 8, "only the people of the own train are told: " .. passengers.export())
assert(math.abs(riders[4] - 300) < 1 and math.abs(riders[5]) < 1 and riders[6] == 20 and riders[8] == 1, "places are within the car")
assert(walkers[8] == 0 and walkers[1] ~= riders[1] and passengers.moving())
assert(passengers.export():find(MESH .. "|" .. ANIM, 1, true))

-- The same person stays the same after boarding, and after getting off.
local id = walkers[1]
boarding["isAttached?"], boarding.parent, boarding["isCalled?"] = true, wagon, false
passengers.scan(context, 2000)
assert(#numbers("riders") == 16 and #numbers("walkers") == 0 and not passengers.moving())
boarding["isAttached?"], boarding.parent = false, nil
passengers.scan(context, 4000)
assert(numbers("walkers")[1] == id, "somebody who gets off is still told")
boarding.Mesh.x = -9000
passengers.scan(context, 5000)
assert(#numbers("walkers") == 0, "somebody who has left the train is not")
people = {}
passengers.scan(context, 6000)
assert(passengers.export() == "")

-- Drawing the train of somebody else -------------------------------------------
local actors, attached = {}, {}
ue.object = function(path) return object(path, {path = path}) end
ue.class_name = function(item) return item.path:find("_C$") and "AnimBlueprintGeneratedClass" or "SkeletalMesh" end
ue.spawn = function(_, class)
    assert(class == "SkeletalMeshActor")
    local instance = object("anim", {Speed = 0, siting = false})
    local component = object("component", {instance = instance})
    function component:SetSkeletalMeshAsset(mesh) self.mesh = mesh.path end
    function component:SetAnimInstanceClass(class_) self.moves = class_.path end
    function component:SetCollisionEnabled(value) self.collision = value end
    function component:GetAnimInstance() return instance end
    local actor = object("actor", {SkeletalMeshComponent = component})
    function actor:K2_DestroyActor() self.dead = true end
    actors[#actors + 1] = actor
    return actor
end
ue.attach = function(actor, parent, pose) attached[actor] = parent; actor.at = pose; return true end
ue.move_inside = function(item, pose) item.actor.at = pose end
local function alive()
    local list = {}
    for _, actor in ipairs(actors) do if not actor.dead then list[#list + 1] = actor end end
    return list
end

local root = object("root")
local slot = {pose = {point = {x = 0, y = 0, z = 0}, rotation = {pitch = 0, yaw = 0, roll = 0}}, lod = 1,
    actor = object("car", {RootComponent = root})}
local ghost = {slots = {a = slot}, metadata = {a = {name = "Front_1"}}}
local ghosts, viewer, now = {karel = ghost}, {x = 0, y = 0, z = 0}, 0
local look = {models = {MESH .. "|" .. ANIM, "/Game/Other/bad.bad|" .. ANIM}, cars = {"Front_1"}}
local function step(riders_, walkers_, told)
    passengers.read(ghost, {passengers = told or look, riders = riders_, walkers = walkers_})
    for _ = 1, 10 do now = now + 10; passengers.tick(object("world"), ghosts, viewer, now, 10, 3) end
end

step({1, 1, 1, 300, 90, 20, 180, 1, 2, 2, 1, 0, 0, 0, 0, 0, 3, 1, 1, 99999, 0, 0, 0, 0}, {4, 1, 1, 0, 200, 20, 0, 0})
assert(#alive() == 2, "a foreign asset or a place outside the car is not drawn")
local seated, walker
for _, actor in ipairs(alive()) do
    if actor.at.point.x == 300 then seated = actor else walker = actor end
    assert(attached[actor] == root and actor.SkeletalMeshComponent.collision == 0)
end
assert(seated.SkeletalMeshComponent.instance.siting == true and seated.SkeletalMeshComponent.mesh == MESH)
assert(walker.SkeletalMeshComponent.instance.siting == false)

local last = 200
for index = 1, 10 do
    step({1, 1, 1, 300, 90, 20, 180, 1}, {4, 1, 1, 0, 200 - index * 15, 20, 0, 0})
    assert(walker.at.point.y <= last, "a walker does not step back")
    last = walker.at.point.y
end
assert(math.abs(walker.SkeletalMeshComponent.instance.Speed - 130) < 30 and last < 75, "the steps fit the movement")
step({1, 1, 1, 300, 90, 20, 180, 1, 4, 1, 1, 0, 0, 20, 90, 1}, nil)
for _ = 1, 5 do step({1, 1, 1, 300, 90, 20, 180, 1, 4, 1, 1, 0, 0, 20, 90, 1}, nil) end
assert(walker.SkeletalMeshComponent.instance.Speed == 0 and walker.SkeletalMeshComponent.instance.siting, "boarded and seated")
assert(#alive() == 2 and math.abs(walker.at.point.y) < 1)

step({4, 1, 1, 0, 0, 20, 90, 1}, nil)
assert(seated.dead and not walker.dead, "who is gone disappears")
viewer.x = 9000
step({4, 1, 1, 0, 0, 20, 90, 1}, nil)
assert(#alive() == 0, "nobody is drawn far away")
viewer.x = 0
step({4, 1, 1, 0, 0, 20, 90, 1}, nil)
assert(#alive() == 1)
ghosts.karel = nil
passengers.tick(object("world"), ghosts, viewer, now, 10, 3)
assert(#alive() == 0, "passengers go with their train")
ghosts.karel = ghost
passengers.read(ghost, {})
passengers.tick(object("world"), ghosts, viewer, now, 10, 3)
assert(#alive() == 0, "an older SDK tells no passengers")
print("BisGhost passengers harness passed")
