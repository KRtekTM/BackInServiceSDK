local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path

local now, payload = 1000, nil
local captured_tick, spawned = nil, {}
local world, classes, sources = nil, {}, {}

local function vector(x, y, z) return {X = x, Y = y or 50000, Z = z or 0} end
local function angles(yaw) return {Pitch = 0, Yaw = yaw or 0, Roll = 0} end

local function object(name, fields)
    local item = fields or {}
    item.alive = true
    function item:IsValid() return self.alive end
    function item:GetAddress() return tostring(self) end
    function item:GetFName() return {ToString = function() return name end} end
    return item
end

local function class(name)
    if not classes[name] then classes[name] = object(name, {name = name}) end
    return classes[name]
end

local function component(name, location, fields)
    local item = object(name, fields)
    function item:K2_GetComponentLocation() return location end
    function item:K2_GetComponentRotation() return angles() end
    function item:K2_GetComponentScale() return vector(1, 1, 1) end
    function item:GetNumMaterials() return 0 end
    function item:SetMobility(value) assert(value == 2) end
    function item:SetCollisionEnabled(value) assert(value == 0 or value == 2); self.collision = value end
    function item:SetStaticMesh(mesh) self.mesh = mesh; return true end
    function item:SetSkeletalMeshAsset(mesh) self.mesh = mesh end
    function item:SetText(text) self.text = assert(text.value) end
    function item:K2_SetRelativeLocationAndRotation(point, _, sweep, hit, teleport)
        assert(sweep == false and type(hit) == "table" and teleport == true)
        self.relative = point
    end
    return item
end

local function source_car(name, wagon)
    local origin = vector(10000)
    local body_origin = vector(name:find("8171", 1, true) and 80000 or origin.X)
    local asset = object(name .. "_body")
    function asset:GetBounds() return {SphereRadius = 1000} end
    local shape = component("CollisionShape", origin, {StaticMesh = object("Cube")})
    local body = component("train", body_origin, {StaticMesh = asset})
    local source = object(name, {
        ["isWagon?"] = wagon,
        train = body,
        Poradove_cislo = component("RouteBoard", vector(body_origin.X + 800), {WorldSize = 16}),
        svetlo_dopredu = component("Headlight", vector(body_origin.X + 900), {Intensity = 1000}),
    })
    function source:K2_GetActorLocation() return origin end
    function source:K2_GetActorRotation() return angles() end
    function source:GetWorld() return world end
    function source:K2_GetComponentsByClass(kind)
        if kind.name ~= "StaticMeshComponent" then return {} end
        return {{get = function() return shape end}, {get = function() return body end}}
    end
    sources[name] = {source}
end

local ecs, cab, wagon = "BP_Train_Master_TM_NewOVRDRW_V2_C", "BP_Train_8171_C", "BP_Train_8171_vagon_C"
source_car(ecs, false)
source_car(cab, false)
-- The wagon class is present as a cooked Blueprint, but has no live actor.
local function array(items)
    function items:GetArrayNum() return #self end
    return items
end
local function node(key, fields, children)
    fields.RelativeLocation = fields.RelativeLocation or vector(0, 0, 0)
    fields.RelativeRotation = angles()
    fields.RelativeScale3D = vector(1, 1, 1)
    return object(key, {
        InternalVariableName = {ToString = function() return key end},
        ComponentTemplate = component(key, fields.RelativeLocation, fields),
        ChildNodes = array(children or {}),
    })
end
local blueprint = object(wagon, {SimpleConstructionScript = object("SimpleConstructionScript", {
    RootNodes = array({node("train", {StaticMesh = object(wagon .. "_body"), RelativeLocation = vector(0, 0, 46)}, {
        node("doplnkova_shadowoff1", {Intensity = 1000, RelativeLocation = vector(104, 0, 128)}),
    })}),
})})
sources.SkeletalMesh = {object("ridic_v5_UE4")}
world = object("TestWorld")
function world:SpawnActor(kind, point, angle)
    local root = component("Root", point)
    local actor = object(kind.name, {kind = kind.name, point = point, angle = angle, RootComponent = root})
    actor.StaticMeshComponent = kind.name == "StaticMeshActor" and root or nil
    actor.SkeletalMeshComponent = kind.name == "SkeletalMeshActor" and root or nil
    actor.TextRender = kind.name == "TextRenderActor" and root or nil
    actor.LightComponent = (kind.name == "SpotLight" or kind.name == "PointLight") and root or nil
    function actor:AddComponentByClass() error("unsafe dynamic component construction") end
    function actor:K2_AttachToActor(parent, socket, location, rotation, scale, weld)
        assert(socket.value == "None" and location == 2 and rotation == 2 and scale == 0 and not weld)
        self.parent = parent; return true
    end
    function actor:K2_SetActorLocationAndRotation(p, r, sweep, hit, teleport)
        assert(sweep == false and type(hit) == "table" and teleport == true)
        self.point, self.angle = p, r
        return true
    end
    function actor:K2_DestroyActor() self.alive = false end
    function actor:SetActorHiddenInGame(hidden) self.hidden = hidden end
    function actor:SetActorEnableCollision(enabled) self.actor_collision = enabled end
    function actor:SetActorTickEnabled() end
    spawned[#spawned + 1] = actor
    return actor
end

local camera = object("Camera", {
    GetCameraLocation = function() return vector(20000) end,
    GetCameraRotation = function() return angles() end,
})
local controller = object("playerController_C", {PlayerCameraManager = camera, GetWorld = function() return world end})
sources.playerController_C = {controller}
local statics = object("GameplayStatics", {
    GetRealTimeSeconds = function() return now / 1000 end,
    GetCurrentLevelName = function() return "TestWorld" end,
})
FindAllOf = function(name) return sources[name] or {} end
FindFirstOf = function(name) return (sources[name] or {})[1] end
StaticFindObject = function(path)
    assert(not path:find("BasicShapes", 1, true), "primitive placeholders are forbidden")
    if path == "/Script/Engine.Default__GameplayStatics" then return statics end
    if path == "/Game/GEN2/ECS/final/BP_Train_8171_vagon.BP_Train_8171_vagon_C" then return blueprint end
    return class(path:match("%.([^%.]+)$") or path)
end
FName = function(value) return {value = value} end
FText = function(value) return {value = value} end
EngineTickAvailable = true
LoopInGameThreadAfterFrames = function(frames, callback)
    assert(frames == 1)
    captured_tick = callback
end
local read_file = io.open

local function pose(x)
    return string.format('"world_position":{"x":%.1f,"y":50000,"z":0},"rotation":{"x":0,"y":0,"z":0}', x)
end

local function car(class_name, role, x, owned)
    -- Plain actor names can be identical even when the vehicles are distinct.
    return string.format('{"name":"wagon","class_name":"%s","role":"%s","possessed":%s,"headlights_on":true,"route_code":"31",%s}',
        class_name, role, tostring(owned), pose(x))
end

local function feed(distance)
    local peers = {}
    for i = 1, 30 do
        local x = 30000 + i * 800 + distance
        peers[#peers + 1] = string.format('{"player_id":"p%d","name":"Hráč %d","seq":%d,"timestamp_ms":%d,"consist":[%s,%s,%s]}',
            i, i, now, now, car(i == 1 and ecs or cab, "cab", x, true),
            car(wagon, "wagon", x - 2010, false), car(wagon, "wagon", x - 3770, false))
    end
    peers[#peers + 1] = '{"player_id":"walk","player_avatar":{"mode":"onfoot",' .. pose(20820 + distance) .. '}}'
    payload = '{"generated_ms":' .. os.time() * 1000 .. ',"modes":{"telemetry":true,"multiplayer":true},"config":{"train_collisions":true},"peers":[\n' .. table.concat(peers, ",\n") .. '\n]}\n'
end

io.open = function(_, mode)
    assert(mode == "rb")
    return {read = function() return payload end, close = function() end}
end
dofile(script_path)
assert(captured_tick)
for frame = 1, 220 do
    if frame % 3 == 1 then feed(frame * 2) end
    captured_tick()
    now = now + 16
end

local body_count, class_counts, lit, sign, avatar, overlay, collision = 0, {}, false, false, false, false, false
for _, actor in ipairs(spawned) do
    if actor.kind == "StaticMeshActor" and actor.parent then
        assert(actor.alive and actor.parent.alive and actor.RootComponent.relative)
        local name = actor.RootComponent.mesh:GetFName():ToString()
        assert(name ~= "Cube")
        class_counts[name] = (class_counts[name] or 0) + 1
        assert(actor.parent.point.X > 27000, "carriers should have moved with the updated feed")
        body_count = body_count + 1
        collision = collision or actor.RootComponent.collision == 2
    end
    lit = lit or (actor.kind == "SpotLight" and actor.alive and actor.parent ~= nil)
    sign = sign or (actor.kind == "TextRenderActor" and actor.alive and actor.parent and actor.RootComponent.text == "31")
    if actor.kind == "TextRenderActor" and actor.alive and actor.parent then
        local text = actor.RootComponent.text or ""
        if text:find("SDK", 1, true) then overlay = true end
    end
    avatar = avatar or (actor.kind == "SkeletalMeshActor" and actor.alive and actor.RootComponent.mesh == sources.SkeletalMesh[1])
end
assert(body_count == 90 and class_counts[cab .. "_body"] == 29 and class_counts[wagon .. "_body"] == 60)
assert(lit and sign and avatar and overlay and collision)

local saved_count = #spawned
now = now + 300
captured_tick()
assert(#spawned == saved_count)
payload = '{"peers":[]}'
for _ = 1, 210 do captured_tick(); now = now + 16 end
for _, actor in ipairs(spawned) do assert(not actor.alive) end
io.open = read_file
io.write("BisGhost harness passed\n")
