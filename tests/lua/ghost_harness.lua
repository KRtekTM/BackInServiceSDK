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
    if path:find("BasicShapes", 1, true) then
        return { name = "basic_mesh_" .. path:gsub("[^%w]+", "_") }
    end
    return nil
end

local function make_mesh_component(name, mesh, location, rotation)
    local component = {
        name = name,
        StaticMesh = mesh,
        location = location,
        rotation = rotation or { Pitch = 0, Yaw = 0, Roll = 0 },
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

local function make_source_car(name, x, y, yaw, components, class_unknown)
    local class_name = "BP_Train_Master_TM_NewOVRDRW_V2_C"
    local actor = {
        name = name,
        class_name = class_name,
        location = { X = x, Y = y, Z = 0 },
        rotation = { Pitch = 0, Yaw = yaw, Roll = 0 },
        components = components,
        class_unknown = class_unknown,
        alive = true,
    }
    function actor:IsValid() return self.alive end
    function actor:GetName() return self.name end
    function actor:GetClass()
        if self.class_unknown then return nil end
        return make_class(self.class_name)
    end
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

local function car_components(name, actor_x, actor_y, actor_yaw)
    local angle = math.rad(actor_yaw)
    local function component_location(local_x, local_y, local_z)
        return {
            x = actor_x + local_x * math.cos(angle) - local_y * math.sin(angle),
            y = actor_y + local_x * math.sin(angle) + local_y * math.cos(angle),
            z = local_z,
        }
    end
    return {
        make_mesh_component(
            name .. "_body",
            { name = name .. "_body_mesh" },
            component_location(0, 0, 0),
            { Pitch = 0, Yaw = actor_yaw + 30, Roll = 0 }
        ),
        make_mesh_component(
            name .. "_chassis",
            { name = name .. "_chassis_mesh" },
            component_location(250, 0, -100),
            { Pitch = 0, Yaw = actor_yaw, Roll = 0 }
        ),
    }
end

local source_yaw = 90
local front_car = make_source_car(
    "source_front", 100000, 100000, source_yaw,
    car_components("front", 100000, 100000, source_yaw), true
)
local middle_car = make_source_car(
    "source_middle", 98000, 100000, source_yaw,
    car_components("middle", 98000, 100000, source_yaw), true
)
local rear_car = make_source_car(
    "source_rear", 96000, 100000, source_yaw,
    car_components("rear", 96000, 100000, source_yaw), true
)
local function make_child_actor_component(name, child_actor)
    local component = { name = name, ChildActor = child_actor }
    function component:IsValid() return true end
    function component:GetName() return self.name end
    return component
end
front_car.components[#front_car.components + 1] = make_child_actor_component("front_sibling_link", middle_car)
middle_car.components[#middle_car.components + 1] = make_child_actor_component("middle_sibling_link", rear_car)
front_car.Vagons = { front_car, middle_car, rear_car }
middle_car.Vagons = { front_car, middle_car, rear_car }
rear_car.Vagons = { front_car, middle_car, rear_car }
local root_mesh = { name = "whole_train_mesh_must_not_be_copied" }
local source_root = make_source_car("whole_train_source", 100000, 100000, 0, {
    make_mesh_component("whole_train", root_mesh, { x = 100000, y = 100000, z = 0 }),
}, true)
source_root.Vagons = { front_car, middle_car, rear_car }

local world = {}
function world:SpawnActor(_class, location, rotation)
    local actor = {
        alive = true,
        components = {},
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
    function component:SetRelativeScale3D(value) self.relative_scale = value end
    function component:SetMaterial() end
    actor.StaticMeshComponent = component
    actor.components[#actor.components + 1] = component
    function actor:AddComponentByClass(_component_class, _manual_attachment, _relative_transform, _deferred_finish)
        local mesh_component = {}
        function mesh_component:IsValid() return true end
        function mesh_component:FinishAddComponent() end
        function mesh_component:SetStaticMesh(mesh)
            self.StaticMesh = mesh
            return true
        end
        function mesh_component:SetMobility() end
        function mesh_component:SetCollisionEnabled() end
        function mesh_component:SetGenerateOverlapEvents() end
        function mesh_component:SetVisibility() end
        function mesh_component:SetHiddenInGame() end
        function mesh_component:SetRelativeScale3D(value) self.relative_scale = value end
        function mesh_component:K2_SetRelativeLocationAndRotation(location, rotation, _sweep)
            self.relative_location = location
            self.relative_rotation = rotation
        end
        function mesh_component:K2_AttachToComponent(_parent, _socket, _location_rule, _rotation_rule, _scale_rule, _weld)
            self.attached = true
            return true
        end
        function mesh_component:SetMaterial() end
        self.components[#self.components + 1] = mesh_component
        return mesh_component
    end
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

local function peer_state(stamp, front_x, front_y, yaw)
    local class_name = source_root.class_name
    local function car(name, role, x, y, possessed)
        return string.format(
            '{"name":"%s","class_name":"%s","role":"%s","possessed":%s,' ..
            '"world_position":{"x":%d,"y":%d,"z":0},"rotation":{"x":0,"y":%d,"z":0}}',
            name, class_name, role, possessed and "true" or "false", x, y, yaw
        )
    end
    local middle_x = front_x - 3389
    local rear_x = front_x - 6778
    return string.format(
        '{"peers":[{"player_id":"remote","name":"Remote","timestamp_ms":%d,' ..
        '"train":{"class_name":"%s","wagon_count":3,' ..
        '"world_position":{"x":%d,"y":%d,"z":0},"rotation":{"x":0,"y":%d,"z":0}},' ..
        '"player_avatar":{"name":"BP_FirstPersonCharacter_C_1","class_name":"BP_FirstPersonCharacter_C",'
        .. '"mode":"onfoot","is_in_train":false,"is_sitting":false,'
        .. '"world_position":{"x":%d,"y":%d,"z":100},"rotation":{"x":0,"y":45,"z":0}},'
        .. '"consist":[%s,%s,%s]}]}',
        stamp, class_name, front_x, front_y, yaw, front_x + 100, front_y + 100,
        car("front", "cab", front_x, front_y, true),
        car("middle", "wagon", middle_x, front_y, false),
        car("rear", "cab", rear_x, front_y, false)
    )
end

dofile(script_path)
assert(type(captured_tick) == "function", "BisGhost did not register its game-thread callback")

payload_text = peer_state(1000, 20000, 50000, 0)
captured_tick()
assert(#spawned == 4, "one source car template should use a single hierarchical root for each of three cars plus one player avatar (count=" .. tostring(#spawned) .. ")")
for _, actor in ipairs(spawned) do
    assert(actor.StaticMeshComponent.StaticMesh ~= root_mesh,
        "a train-level mesh must not be copied into every per-car ghost slot")
end
assert(spawned[2].location.X == 20000, "front root should be anchored at the front car position")
assert(math.abs(spawned[2].components[2].relative_location.X - 216.5064) < 0.01, "front chassis should preserve its component offset")
assert(spawned[3].location.X == 18050, "middle root should be canonicalized from a suspiciously large received spacing")
assert(spawned[4].location.X == 16100, "rear root should be canonicalized from a suspiciously large received spacing")
assert(spawned[2].StaticMeshComponent.StaticMesh.name == "front_body_mesh")
assert(spawned[3].StaticMeshComponent.StaticMesh.name == "middle_body_mesh",
    "wagon and cab slots should use their role-specific source car templates")
local function angle_distance(left, right)
    return math.abs((left - right + 180) % 360 - 180)
end
assert(angle_distance(spawned[2].rotation.Yaw, 30) < 0.01,
    "a component's local yaw must be preserved when source and remote headings differ")
assert(angle_distance(spawned[2].components[2].relative_rotation.Yaw, -30) < 0.01,
    "the chassis must inherit the remote car heading, not the template source heading")
assert(spawned[1].location.X == 20100, "avatar body should be anchored at the peer position")
assert(spawned[1].location.Z == 190, "avatar body should be lifted above its foot position")
assert(angle_distance(spawned[1].rotation.Yaw, 45) < 0.01, "avatar should preserve player yaw")

payload_text = peer_state(1100, 20100, 50000, 0)
current_time = 1100
captured_tick()
current_time = 1133
captured_tick()
local smoothed_x = spawned[2].location.X
assert(smoothed_x > 20000 and smoothed_x < 20100,
    "intermediate game-thread ticks should interpolate between network snapshots")

payload_text = peer_state(3000, 28000, 50000, 0)
current_time = 3000
captured_tick()
local recovered_x = spawned[2].location.X
assert(recovered_x > smoothed_x and recovered_x - smoothed_x <= 601,
    "a late snapshot must be approached at bounded speed instead of teleporting the consist")

io.open = original_open
print = quiet_print
io.write("BisGhost harness passed\n")
