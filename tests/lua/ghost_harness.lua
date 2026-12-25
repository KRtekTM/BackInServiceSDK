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

local function make_mesh_component(name, mesh, location)
    local component = {
        name = name,
        StaticMesh = mesh,
        location = location,
    }
    function component:IsValid() return true end
    function component:GetName() return self.name end
    function component:K2_GetComponentLocation()
        return { X = self.location.x, Y = self.location.y, Z = self.location.z }
    end
    function component:GetComponentLocation() return self:K2_GetComponentLocation() end
    function component:K2_GetComponentRotation() return { Pitch = 0, Yaw = 0, Roll = 0 } end
    function component:GetComponentRotation() return self:K2_GetComponentRotation() end
    function component:K2_GetComponentScale() return { X = 1, Y = 1, Z = 1 } end
    function component:GetComponentScale() return self:K2_GetComponentScale() end
    function component:GetNumMaterials() return 0 end
    return component
end

local function make_source_car(name, x, components)
    local class_name = "BP_Train_Master_TM_NewOVRDRW_V2_C"
    local actor = {
        name = name,
        class_name = class_name,
        location = { X = x, Y = 100000, Z = 0 },
        rotation = { Pitch = 0, Yaw = 0, Roll = 0 },
        components = components,
        alive = true,
    }
    function actor:IsValid() return self.alive end
    function actor:GetName() return self.name end
    function actor:GetClass() return make_class(self.class_name) end
    function actor:K2_GetActorLocation() return self.location end
    function actor:K2_GetActorRotation() return self.rotation end
    function actor:K2_GetComponentsByClass(component_class)
        local name = component_class.name
        if name == "/Script/Engine.StaticMeshComponent" or name == "/Script/Engine.ActorComponent" then
            return { self.components[1] }
        end
        return {}
    end
    function actor:GetComponentsByClass(component_class)
        local name = component_class.name
        if name == "/Script/Engine.StaticMeshComponent" or name == "/Script/Engine.ActorComponent" then
            return self.components
        end
        return {}
    end
    return actor
end

local function car_components(name, actor_x)
    return {
        make_mesh_component(name .. "_body", { name = name .. "_body_mesh" },
            { x = actor_x, y = 100000, z = 0 }),
        make_mesh_component(name .. "_chassis", { name = name .. "_chassis_mesh" },
            { x = actor_x + 250, y = 100000, z = -100 }),
    }
end

local front_car = make_source_car("source_front", 100000, car_components("front", 100000))
local middle_car = make_source_car("source_middle", 98000, car_components("middle", 98000))
local rear_car = make_source_car("source_rear", 96000, car_components("rear", 96000))
local root_mesh = { name = "whole_train_mesh_must_not_be_copied" }
local source_root = make_source_car("whole_train_source", 100000, {
    make_mesh_component("whole_train", root_mesh, { x = 100000, y = 100000, z = 0 }),
})
source_root.Vagons = { front_car, middle_car, rear_car }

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

function source_root:GetWorld() return world end

FindAllOf = function(class_name)
    if class_name == source_root.class_name then return { source_root } end
    return {}
end
FindFirstOf = function(class_name)
    if class_name == source_root.class_name then return source_root end
    return nil
end

local original_open = io.open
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

local function peer_state(stamp, front_x)
    local class_name = source_root.class_name
    local function car(name, role, x, possessed)
        return string.format(
            '{"name":"%s","class_name":"%s","role":"%s","possessed":%s,' ..
            '"world_position":{"x":%d,"y":50000,"z":0},"rotation":{"x":0,"y":0,"z":0}}',
            name, class_name, role, possessed and "true" or "false", x
        )
    end
    local middle_x = front_x - 2000
    local rear_x = front_x - 4000
    return string.format(
        '{"peers":[{"player_id":"remote","name":"Remote","timestamp_ms":%d,' ..
        '"train":{"class_name":"%s","wagon_count":3,' ..
        '"world_position":{"x":%d,"y":50000,"z":0},"rotation":{"x":0,"y":0,"z":0}},' ..
        '"consist":[%s,%s,%s]}]}',
        stamp, class_name, front_x,
        car("front", "cab", front_x, true),
        car("middle", "wagon", middle_x, false),
        car("rear", "cab", rear_x, false)
    )
end

dofile(script_path)
assert(type(captured_tick) == "function", "BisGhost did not register its game-thread callback")

payload_text = peer_state(1000, 20000)
captured_tick()
assert(#spawned == 6, "one source car template should produce two parts for each of three cars")
for _, actor in ipairs(spawned) do
    assert(actor.StaticMeshComponent.StaticMesh ~= root_mesh,
        "a train-level mesh must not be copied into every per-car ghost slot")
end
assert(spawned[1].location.X == 20000, "front body should be anchored at the front car position")
assert(spawned[2].location.X == 20250, "front chassis should preserve its component offset")
assert(spawned[3].location.X == 18000, "middle body should be anchored at the middle car position")
assert(spawned[5].location.X == 16000, "rear body should be anchored at the rear car position")
assert(spawned[1].StaticMeshComponent.StaticMesh.name == "front_body_mesh")
assert(spawned[3].StaticMeshComponent.StaticMesh.name == "middle_body_mesh",
    "wagon and cab slots should use their role-specific source car templates")

payload_text = peer_state(1100, 20100)
current_time = 1100
captured_tick()
current_time = 1133
captured_tick()
local smoothed_x = spawned[1].location.X
assert(smoothed_x > 20000 and smoothed_x < 20100,
    "intermediate game-thread ticks should interpolate between network snapshots")

payload_text = peer_state(3000, 28000)
current_time = 3000
captured_tick()
local recovered_x = spawned[1].location.X
assert(recovered_x > smoothed_x and recovered_x - smoothed_x <= 601,
    "a late snapshot must be approached at bounded speed instead of teleporting the consist")

io.open = original_open
print = quiet_print
io.write("BisGhost harness passed\n")
