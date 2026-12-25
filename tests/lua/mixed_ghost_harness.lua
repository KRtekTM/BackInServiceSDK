local script_path = assert(arg[1], "expected the BisGhost main.lua path")
local current_time = 1000
local payload_text = ""
local spawned = {}
local captured_tick
local quiet_print = print
print = function() end

GetTickCount64 = function() return current_time end
LoopInGameThreadWithDelay = function(interval_ms, callback)
    assert(interval_ms == 33, "ghost transform loop should run at 30 Hz")
    captured_tick = callback
end

local classes = {}
local function make_class(name)
    if not classes[name] then
        classes[name] = {
            name = name,
            GetName = function(self) return self.name end,
        }
    end
    return classes[name]
end

StaticFindObject = function(path)
    if path == "/Script/Engine.StaticMeshActor"
        or path == "/Script/Engine.StaticMeshComponent"
        or path == "/Script/Engine.ActorComponent"
        or path == "/Script/Engine.ChildActorComponent"
        or path == "/Script/Engine.SkeletalMeshComponent" then
        return make_class(path)
    end
    return nil
end

local function make_mesh_component(name, mesh, x)
    local component = {
        name = name,
        StaticMesh = mesh,
        location = { x = x, y = 100000, z = 0 },
        rotation = { Pitch = 0, Yaw = 0, Roll = 0 },
    }
    function component:IsValid() return true end
    function component:GetName() return self.name end
    function component:K2_GetComponentLocation()
        return { X = self.location.x, Y = self.location.y, Z = self.location.z }
    end
    function component:GetComponentLocation() return self:K2_GetComponentLocation() end
    function component:K2_GetComponentRotation() return self.rotation end
    function component:GetComponentRotation() return self:K2_GetComponentRotation() end
    function component:K2_GetComponentScale() return { X = 1, Y = 1, Z = 1 } end
    function component:GetComponentScale() return self:K2_GetComponentScale() end
    function component:GetNumMaterials() return 0 end
    return component
end

local function make_source_car(name, class_name, x, mesh_name)
    local actor = {
        name = name,
        class_name = class_name,
        location = { X = x, Y = 100000, Z = 0 },
        rotation = { Pitch = 0, Yaw = 0, Roll = 0 },
        components = {
            make_mesh_component(name .. "_mesh", { name = mesh_name }, x),
        },
        alive = true,
    }
    function actor:IsValid() return self.alive end
    function actor:GetName() return self.name end
    function actor:GetClass() return make_class(self.class_name) end
    function actor:K2_GetActorLocation() return self.location end
    function actor:K2_GetActorRotation() return self.rotation end
    function actor:K2_GetComponentsByClass(_component_class) return self.components end
    function actor:GetComponentsByClass(_component_class) return self.components end
    return actor
end

local cab_8171 = make_source_car("source_cab_8171", "BP_Train_8171_C", 100000, "cab_8171_mesh")
local cab_8172 = make_source_car("source_cab_8172", "BP_Train_8172_C", 102000, "cab_8172_mesh")
local wagon_8171 = make_source_car("source_wagon_8171", "BP_Train_8171_vagon_C", 104000, "wagon_8171_mesh")
local master_vehicle = make_source_car(
    "source_master",
    "BP_Train_Master_TM_NewOVRDRW_V2_C",
    106000,
    "master_vehicle_mesh"
)

local sources_by_class = {
    ["BP_Train_8171_C"] = cab_8171,
    ["BP_Train_8172_C"] = cab_8172,
    ["BP_Train_8171_vagon_C"] = wagon_8171,
    ["BP_Train_Master_TM_NewOVRDRW_V2_C"] = master_vehicle,
}

local world = {}
function world:SpawnActor(_class, location, rotation)
    local actor = {
        alive = true,
        location = { X = location.X, Y = location.Y, Z = location.Z },
        rotation = { Pitch = rotation.Pitch, Yaw = rotation.Yaw, Roll = rotation.Roll },
    }
    local component = {}
    function component:SetMobility() end
    function component:SetCollisionEnabled() end
    function component:SetGenerateOverlapEvents() end
    function component:SetVisibility() end
    function component:SetHiddenInGame() end
    function component:SetStaticMesh(mesh)
        self.StaticMesh = mesh
        return true
    end
    function component:SetMaterial() end
    actor.StaticMeshComponent = component
    function actor:IsValid() return self.alive end
    function actor:K2_SetActorLocation(value)
        self.location = { X = value.X, Y = value.Y, Z = value.Z }
        return true
    end
    function actor:K2_SetActorRotation(value)
        self.rotation = { Pitch = value.Pitch, Yaw = value.Yaw, Roll = value.Roll }
        return true
    end
    function actor:SetActorScale3D(value) self.scale = value end
    function actor:SetActorEnableCollision() end
    function actor:SetActorTickEnabled() end
    function actor:SetActorHiddenInGame() end
    function actor:K2_DestroyActor() self.alive = false end
    spawned[#spawned + 1] = actor
    return actor
end

function master_vehicle:GetWorld() return world end

FindAllOf = function(class_name)
    local actor = sources_by_class[class_name]
    if actor then return { actor } end
    return {}
end
FindFirstOf = function(class_name)
    return sources_by_class[class_name]
end

io.open = function(_path, mode)
    assert(mode == "rb")
    return {
        read = function(_self, kind)
            assert(kind == "*l")
            return payload_text
        end,
        close = function() end,
    }
end

local function car_json(name, class_name, role, x)
    return string.format(
        '{"name":"%s","class_name":"%s","role":"%s","possessed":%s,'
            .. '"world_position":{"x":%d,"y":50000,"z":0},"rotation":{"x":0,"y":0,"z":0}}',
        name, class_name, role, name == "front" and "true" or "false", x
    )
end

payload_text = string.format(
    '{"peers":[{"player_id":"remote","name":"Remote","timestamp_ms":1000,'
        .. '"train":{"class_name":"BP_Train_8171_C","wagon_count":4,'
        .. '"world_position":{"x":20000,"y":50000,"z":0},"rotation":{"x":0,"y":0,"z":0}},'
        .. '"consist":[%s,%s,%s,%s]}]}',
    car_json("front", "BP_Train_8171_C", "cab", 20000),
    car_json("inserted_8172", "BP_Train_8172_C", "cab", 18000),
    car_json("inserted_wagon", "BP_Train_8171_vagon_C", "wagon", 16000),
    car_json("inserted_master", "BP_Train_Master_TM_NewOVRDRW_V2_C", "cab", 14000)
)

dofile(script_path)
assert(type(captured_tick) == "function", "BisGhost did not register its game-thread callback")
captured_tick()

assert(#spawned == 4, "every mixed consist car should spawn its own one-part template")
assert(spawned[1].StaticMeshComponent.StaticMesh.name == "cab_8171_mesh",
    "front 8171 cab must use its own class template")
assert(spawned[2].StaticMeshComponent.StaticMesh.name == "cab_8172_mesh",
    "inserted 8172 vehicle must not be rewritten to an 8171 wagon template")
assert(spawned[3].StaticMeshComponent.StaticMesh.name == "wagon_8171_mesh",
    "inserted 8171 wagon must use its own wagon template")
assert(spawned[4].StaticMeshComponent.StaticMesh.name == "master_vehicle_mesh",
    "inserted master vehicle must use its own class template")

print = quiet_print
io.write("BisGhost mixed-consist harness passed\n")
