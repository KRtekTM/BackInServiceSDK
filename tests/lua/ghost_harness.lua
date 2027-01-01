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
    function item:K2_GetComponentRotation() return angles(self.yaw) end
    function item:K2_GetComponentScale() return vector(self.scale or 1, 1, 1) end
    function item:SetWorldSize(value) self.size = value end
    function item:SetIntensity(value) self.lit_intensity = value end
    function item:GetNumMaterials() return 0 end
    -- UE4SS returns an empty object for a missing material, and asking that
    -- one for its class takes the whole game down, past any pcall.
    function item:GetMaterial()
        return {IsValid = function() return false end, GetClass = function()
            print("GetClass of a missing material would crash the game")
            os.exit(1)
        end}
    end
    function item:SetMobility(value) assert(value == 2) end
    function item:SetCollisionEnabled(value) assert(value == 0 or value == 3); self.collision = value end
    function item:SetStaticMesh(mesh) self.mesh = mesh; return true end
    function item:SetSkeletalMeshAsset(mesh) self.mesh = mesh end
    function item:PlayAnimation(animation, loop) assert(loop); self.animation = animation end
    function item:SetText(text) self.text = assert(text.value) end
    function item:SetFont(font) self.font = font end
    function item:SetTextRenderColor(color) self.color = color end
    function item:K2_SetRelativeLocationAndRotation(point, _, sweep, hit, teleport)
        assert(sweep == false and type(hit) == "table" and teleport == true)
        self.relative = point
    end
    return item
end

local function on_door(x, y)
    -- The car that serves as the template stands with its front door open.
    local turn = math.rad(-80)
    return vector(10996 + x * math.cos(turn) - y * math.sin(turn), 50032 + x * math.sin(turn) + y * math.cos(turn))
end

local function front_door()
    local function mesh(name)
        local item = object(name)
        function item:GetBounds() return {SphereRadius = 50} end
        return item
    end
    local parts = {
        component("door_front_driver", on_door(0, 0), {StaticMesh = mesh("FrontDoor"), yaw = -80, RelativeRotation = angles(-80)}),
        component("kastle_driver_doorhandle", on_door(1, -55), {StaticMesh = mesh("FrontHandle"), yaw = -80}),
    }
    local door = object("Door", {door_front_driver = parts[1],
        TextRender = component("Destination", on_door(-1, -32), {WorldSize = 3, yaw = -80})})
    function door:K2_GetComponentsByClass(kind)
        if kind.name ~= "StaticMeshComponent" then return {} end
        return {{get = function() return parts[1] end}, {get = function() return parts[2] end}}
    end
    return door
end

local function source_car(name, wagon)
    local origin = vector(10000)
    local body_origin = vector(name:find("8171", 1, true) and 80000 or origin.X)
    local asset = object(name .. "_body")
    function asset:GetBounds() return {SphereRadius = 1000} end
    local shape = component("CollisionShape", origin, {StaticMesh = object("Cube")})
    local body = component("train", body_origin, {StaticMesh = asset})
    local source = object(name, {
        ["isWagon?"] = wagon == true,
        train = body,
        Poradove_cislo = component("RouteBoard", vector(body_origin.X + 800), {WorldSize = 26, scale = 0.5}),
        VEVC_front = component("CarNumber", vector(body_origin.X + 990), {WorldSize = 8}),
        door_front_front_BP1 = object("DoorBoard", {ChildActor = object("Door", {
            TextRender = component("Destination", vector(body_origin.X + 995), {WorldSize = 3}),
        })}),
        brzdove_svetlo = component("TailLamp", vector(body_origin.X + 1000), {StaticMesh = object("Sphere_Tail")}),
        svetlo_dopredu = component("Headlight", vector(body_origin.X + 900), {Intensity = 1000}),
    })
    if wagon == "door" then source.door_front_front_BP1 = object("door_front_front_BP1", {ChildActor = front_door()}) end
    function source:K2_GetActorLocation() return origin end
    function source:K2_GetActorRotation() return angles() end
    function source:GetWorld() return world end
    function source:K2_GetComponentsByClass(kind)
        if kind.name == "ChildActorComponent" and wagon == "door" then
            return {{get = function() return self.door_front_front_BP1 end}}
        end
        if kind.name ~= "StaticMeshComponent" then return {} end
        return {{get = function() return shape end}, {get = function() return body end}}
    end
    sources[name] = {source}
end

local ecs, cab, wagon = "BP_Train_Master_TM_NewOVRDRW_V2_C", "BP_Train_8171_C", "BP_Train_8171_vagon_C"
source_car(ecs, "door")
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
    }), node("WhellTop 1", {StaticMesh = object("8171_podvozek_main1"), RelativeLocation = vector(660, 0, 46.5)}, {
        node("WheelSingle1", {StaticMesh = object("8171_podvozek_wh01"), RelativeLocation = vector(111, 0, -53)}),
    })}),
})})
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
        return self:K2_TeleportTo(p, r, true)
    end
    function actor:K2_TeleportTo(p, r, free)
        -- The engine refuses to teleport a car whose parts collide.
        for _, child in ipairs(spawned) do
            assert(free or child.parent ~= self or child.RootComponent.collision ~= 3, "a colliding car cannot teleport")
        end
        self.point, self.angle = p, r
        return true
    end
    function actor:K2_SetActorRelativeLocation(p, sweep, hit, teleport)
        assert(sweep == false and type(hit) == "table" and teleport == true)
        root.relative = p
        return true
    end
    function actor:K2_SetActorRelativeRotation(r) root.turn = r.Yaw; return true end
    function actor:K2_SetActorRotation(r, teleport) assert(teleport == true); self.straight = r end
    function actor:K2_DestroyActor() self.alive = false end
    function actor:SetActorHiddenInGame(hidden) self.hidden = hidden end
    function actor:SetActorEnableCollision(enabled) self.actor_collision = enabled end
    function actor:SetActorTickEnabled() end
    spawned[#spawned + 1] = actor
    return actor
end

local camera = object("Camera", {
    GetCameraLocation = function() return vector(22000) end,
    GetCameraRotation = function() return angles() end,
})
local controller = object("playerController_C", {PlayerCameraManager = camera, GetWorld = function() return world end, GetClass = function() return class("playerController_C") end})
sources.playerController_C = {controller}
local game_instance = object("GameInstance")
local viewport = {}
StaticConstructObject = function(kind, outer)
    assert(outer and outer.alive)
    local item = object(kind.name, {kind = kind.name, outer = outer, Font = {OutlineSettings = {}}})
    function item:AddToViewport() viewport[self] = true end
    function item:RemoveFromParent() viewport[self] = nil end
    function item:SetRenderOpacity(value) self.opacity = value end
    function item:SetVisibility(value) self.visibility = value end
    function item:SetAlignmentInViewport() end
    function item:SetPositionInViewport(point, remove_scale) assert(remove_scale == false); self.position = point end
    function item:SetText(text) self.text = assert(text.value) end
    function item:SetFont(font) self.font = font end
    return item
end
local layout = object("WidgetLayoutLibrary", {
    ProjectWorldLocationToWidgetPosition = function(_, controller, point, screen)
        assert(controller.alive)
        screen.X, screen.Y = point.X / 100, point.Z
        return true
    end,
})
local statics = object("GameplayStatics", {
    GetGameInstance = function() return game_instance end,
    GetRealTimeSeconds = function() return now / 1000 end,
    GetCurrentLevelName = function() return "TestWorld" end,
})
camera.PCOwner = controller
FindAllOf = function(name) return sources[name] or {} end
FindFirstOf = function(name) return (sources[name] or {})[1] end
StaticFindObject = function(path)
    assert(not path:find("BasicShapes", 1, true), "primitive placeholders are forbidden")
    if path == "/Script/Engine.Default__GameplayStatics" then return statics end
    if path == "/Script/UMG.Default__WidgetLayoutLibrary" then return layout end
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

local function walking(x)
    return string.format("%d,%d,1e9,%d,%.1f,50000,0,0,0,0", now, now, os.time() * 1000, x)
end

local function pose(x)
    return string.format('"world_position":{"x":%.1f,"y":50000,"z":0},"rotation":{"x":0,"y":0,"z":0}', x)
end

local open_doors = "[]"
local function car(class_name, role, x, owned)
    -- Plain actor names can be identical even when the vehicles are distinct.
    return string.format('{"name":"wagon","class_name":"%s","role":"%s","possessed":%s,"headlight_state":%d,"tail_lights_on":%s,"vehicle_number":"1001","route_code":"31","destination":"Depo Hostivař","open_doors":%s,%s}',
        class_name, role, tostring(owned), owned and 1 or 0, tostring(not owned), class_name == ecs and open_doors or "null", pose(x))
end

local function feed(distance)
    local peers = {}
    for i = 1, 30 do
        local x = 30000 + i * 800 + distance
        peers[#peers + 1] = string.format('{"player_id":"p%d","name":"Hráč %d","seq":%d,"timestamp_ms":%d,"consist":[%s,%s,%s]}',
            i, i, now, now, car(i == 1 and ecs or cab, "cab", x, true),
            car(wagon, "wagon", x - 2010, false), car(wagon, "wagon", x - 3770, false))
    end
    -- One player in the compact form the SDK writes, the others as plain objects.
    peers[#peers + 1] = '{"player_id":"walk","player_avatar":{"mode":"onfoot"},"consist":[],"train":{},"motion":['
        .. walking(20820 + distance) .. ']}'
    payload = '{"generated_ms":' .. os.time() * 1000 .. ',"modes":{"telemetry":true,"multiplayer":true},"config":{"train_collisions":true},"world":\nnull,"peers":[\n' .. table.concat(peers, ",\n") .. '\n]}\n'
end

io.open = function(_, mode)
    assert(mode == "rb")
    return {read = function() return payload end, close = function() end, setvbuf = function() end, seek = function() return 0 end}
end
local before_map
RegisterLoadMapPreHook = function(callback) before_map = callback end
dofile(script_path)
assert(captured_tick and before_map)
-- Where the parts of the front door of the first train are, as X, Y and yaw.
local function front_parts()
    local found = {}
    for _, actor in ipairs(spawned) do
        local root = actor.RootComponent
        local name = root.mesh and root.mesh:GetFName():ToString()
        if actor.alive and (name == "FrontDoor" or name == "FrontHandle") then
            found[name] = {root.relative.X, root.relative.Y, root.turn}
        end
    end
    return found
end
local function near(value, x, y, yaw)
    -- The mod leaves out moves under 0.1 cm and 0.05 degrees.
    return value and math.abs(value[1] - x) < 0.1 and math.abs(value[2] - y) < 0.1
        and (not yaw or math.abs(value[3] - yaw) < 0.05)
end

for frame = 1, 220 do
    if frame == 120 then
        -- Closed, although the template was taken with the door open.
        local found = front_parts()
        assert(near(found.FrontDoor, 996, 32) and near(found.FrontHandle, 997, -23))
        open_doors = '["front","unknown",5]'
    elseif frame == 150 then
        local yaw = front_parts().FrontDoor[3]
        assert(yaw < -10 and yaw > -70, "the door swings, it does not jump")
    end
    if frame % 3 == 1 then feed(frame * 2) end
    captured_tick()
    now = now + 16
end

local open_front, handle = front_parts(), on_door(1, -55)
assert(near(open_front.FrontDoor, 996, 32, -80) and near(open_front.FrontHandle, handle.X - 10000, handle.Y - 50000, -80))
local czech_sign, turned_sign, labels = false, false, {}
for item in pairs(viewport) do
    local text = item.WidgetTree.RootWidget.text
    assert(item.position and item.visibility == 3)
    labels[text] = true
end
local body_count, class_counts, lit, sign, avatar, collision, number = 0, {}, false, false, false, false, false
for _, actor in ipairs(spawned) do
    if actor.kind == "StaticMeshActor" and actor.parent then
        assert(actor.alive and actor.parent.alive and actor.RootComponent.relative)
        local name = actor.RootComponent.mesh:GetFName():ToString()
        assert(name ~= "Cube")
        class_counts[name] = (class_counts[name] or 0) + 1
        assert(actor.parent.straight, "a spawned car needs its rotation once more")
        assert(actor.parent.point.X > 27000, "carriers should have moved with the updated feed")
        body_count = body_count + 1
        collision = collision or actor.RootComponent.collision == 3
    end
    if actor.kind == "SpotLight" and actor.alive and actor.parent then
        -- The brightness of a lit lamp, whatever the source car shows.
        assert(actor.RootComponent.lit_intensity == 0.1)
        lit = true
    end
    sign = sign or (actor.kind == "TextRenderActor" and actor.alive and actor.parent
        and actor.RootComponent.text == "31" and actor.RootComponent.size == 13 and actor.RootComponent.relative.X == 800)
    number = number or (actor.kind == "TextRenderActor" and actor.RootComponent.text == "1001"
        and actor.RootComponent.size == 8 and actor.RootComponent.relative.X == 990)
    if actor.kind == "TextRenderActor" and actor.alive and actor.RootComponent.text == "Depo Hostivař" then
        -- Only an atlas font with Czech letters can draw this in the world.
        local at, on_front = actor.RootComponent.relative, on_door(-1, -32)
        assert(actor.RootComponent.size == 3)
        assert(at.X == 995 or near({at.X, at.Y}, on_front.X - 10000, on_front.Y - 50000), "the sign turns with its door")
        turned_sign = turned_sign or at.X ~= 995
        assert(actor.RootComponent.font.name == "FiraSans-Regular_Font2")
        czech_sign = true
    end
    avatar = avatar or (actor.kind == "SkeletalMeshActor" and actor.alive and actor.RootComponent.mesh == classes["ridic__2_"]
        and actor.RootComponent.animation == classes["UE_Pose_ThirdPerson_IdleRun_2D"])
end
local bogies, wheels = 0, 0
for _, actor in ipairs(spawned) do
    local mesh = actor.alive and actor.RootComponent.mesh
    local name = mesh and mesh:GetFName():ToString()
    local at = actor.RootComponent.relative
    if name == "8171_podvozek_main1" then
        bogies = bogies + 1
        assert(math.abs(at.Z + 14.5) < 0.6, "the bogies of a car from the Blueprint stand on the rails")
    elseif name == "8171_podvozek_wh01" then
        wheels = wheels + 1
        assert(math.abs(at.Z + 67.5) < 0.6, "and so do its wheels")
    end
end
assert(bogies > 0 and wheels > 0)
assert(turned_sign and body_count == 212 and class_counts[cab .. "_body"] == 29 and class_counts[wagon .. "_body"] == 60)
assert(lit and sign and avatar and collision and czech_sign and number)
assert(labels["SDK běží: telemetrie + multiplayer"] and labels["Hráč 1"] and labels["Hráč 30"])
local faint = 0
for item in pairs(viewport) do if item.opacity == 0.6 then faint = faint + 1 end end
assert(faint == 1, "only the SDK status is translucent")

-- The bucket and the vest of who washes Brno go away in the same frame as his figure, however it goes.
-- The engine calls a destroyed actor valid until its memory is cleaned, so that cannot tell it.
do
    local kit, place, build, load = require("brno_chore_kit"), require("brno_place"), require("brno_build"), dofile
    local folder, done, bucket, model, before = place.folder, build.done, kit.bucket, build.model, payload
    local origin = place.origin
    place.origin = {x = 20820, y = 0, z = 0}      -- as if this were Brno
    local things = {}
    local function thing()
        local item = object("thing", {lies = true})
        function item:K2_DestroyActor() self.lies = false end
        things[#things + 1] = item
        return item
    end
    place.folder, build.done, kit.bucket, build.model = "", true, function() return {thing()} end, thing
    dofile = function() return {vest = {}} end
    local function lying()
        local count = 0
        for _, item in ipairs(things) do if item.lies then count = count + 1 end end
        return count
    end
    local x, mode = 20820, '"mode":"onfoot","chore":1'
    local function go(frames)
        for _ = 1, frames do
            payload = before:gsub('{"player_id":"walk".*$', function() return '{"player_id":"walk","player_avatar":{' .. mode .. '},"consist":[],"train":{},"motion":[' .. walking(x) .. ']}\n]}\n' end)
                :gsub('"generated_ms":%d+', '"generated_ms":' .. string.format("%.0f", os.time() * 1000))
            now = now + 16
            captured_tick()
        end
    end
    local function figure()
        for index = #spawned, 1, -1 do
            local actor = spawned[index]
            if actor.kind == "SkeletalMeshActor" and actor.alive and not actor.parent then return actor end
        end
    end
    for _, how in ipairs({"far away", "no body", "mushroom", "gone"}) do
        x, mode = 20820, '"mode":"onfoot","chore":1'
        go(90)
        local body = figure()
        assert(body and lying() > 0, how .. ": he has the bucket")
        body.IsValid = function() return true end
        if how == "far away" then x = 9000000 elseif how == "no body" then mode = '"mode":"none","chore":1' elseif how == "mushroom" then mode = mode .. ',"mushroom":true' end
        if how == "gone" then
            payload = before:gsub(',\n{"player_id":"walk".*$', "\n]}\n"):gsub('"generated_ms":%d+', '"generated_ms":' .. string.format("%.0f", os.time() * 1000))
            for _ = 1, 100 do now = now + 16 captured_tick() if not body.alive or body.hidden then break end end
        else
            for _ = 1, 100 do go(1) if not body.alive then break end end
        end
        assert(not body.alive or body.hidden, how .. ": the figure is gone")
        assert(lying() == 0, how .. ": nothing of his stays")
    end
    -- A player with 0.3.260 tells of the bucket in Prague too, when he has left Brno through the menu.
    x, mode = 20820, '"mode":"onfoot","chore":1'
    go(90)
    assert(figure() and lying() > 0)
    place.origin = origin
    go(5)
    assert(figure() and lying() == 0, "in Prague it goes away at once")
    go(90)
    assert(figure() and lying() == 0, "and never comes back there")
    place.folder, build.done, kit.bucket, build.model, dofile, payload = folder, done, bucket, model, load, before
    for _ = 1, 90 do
        payload = before:gsub('"generated_ms":%d+', '"generated_ms":' .. string.format("%.0f", os.time() * 1000))
        now = now + 16
        captured_tick()
    end
end

local saved_count = #spawned
now = now + 300
captured_tick()
assert(#spawned == saved_count)
-- The game itself stood still for five seconds, the client wrote on: what it says now counts at once,
-- not in the next look, or a player in Brno would be sent home.
do
    local ars, time = require("ghost_ars"), os.time
    local tick, told = ars.tick, nil
    ars.tick = function(...) told = select(2, ...) return tick(...) end
    os.time = function() return time() + 5 end
    payload = payload:gsub('"generated_ms":%d+', '"generated_ms":' .. string.format("%.0f", os.time() * 1000))
    now = now + 1
    captured_tick()
    assert(told ~= nil, "a stop of the game is no silence of the client")
    os.time, ars.tick = time, tick
    payload = payload:gsub('"generated_ms":%d+', '"generated_ms":' .. string.format("%.0f", os.time() * 1000))
    now = now + 300
    captured_tick()
end
-- Everything in Brno gets an empty message as long as the player is only kept there, see ghost_forager.lua.
do
    local forager, square = require("ghost_forager"), require("ghost_brno_square")
    local tick, late, given = square.tick, forager.late, nil
    square.tick = function(...) given = select(5, ...) end
    for _, waits in ipairs({true, false}) do
        forager.late = function() return waits end
        now = now + 16
        captured_tick()
        assert((next(given) == nil) == waits)
    end
    square.tick, forager.late = tick, late
end
-- The launcher writes nothing for a while: what the room has set stays, but not for ever, and
-- a message that says the end counts at once. See ghost_gap.lua.
do
    local before, fps = payload, 20
    local spawner = object("trainSpawner_C", {NAIspawner = true, spawner_enabled = true, GetWorld = function() return world end})
    sources.trainSpawner_C = {spawner}
    local given, real = {}, {}
    for name, index in pairs({
        ghost_tunnel = 2,
        ghost_graffiti = 3, ghost_radio = 3, ghost_handset = 3, ghost_tv = 4, ghost_spray = 3, ghost_shop = 3, ghost_notices = 3, ghost_fireworks = 3, ghost_forager = 4, 
        ghost_depot = 3,
    }) do
        local module = require(name)
        real[module] = module.tick
        module.tick = function(...) given[name] = select(index, ...) end
    end
    local function stamp(ago) return string.format("%.0f", (os.time() - ago) * 1000) end
    local ending = {
        left = '{"generated_ms":%s,"modes":{"telemetry":true,"multiplayer":false},"config":{},"world":\nnull,"peers":[\n]}\n',
        closed = '{"generated_ms":%s,"modes":{},"config":{},"world":\nnull,"peers":[\n]}\n',
    }
    -- ``how``: "talks", "silent" or one of the endings.
    local function go(seconds, how)
        for _ = 1, math.floor(seconds * fps + 0.5) do
            if ending[how] then payload = ending[how]:format(stamp(0))
            else
                payload = before:gsub('"generated_ms":%d+', '"generated_ms":' .. stamp(how == "silent" and 100 or 0))
                    :gsub('"config":{', '"room":{"name":"R"},"player_id":"me","graffiti":1,"config":{"disable_ai_trains":true,"tunnel_lights":true,')
            end
            now = now + 1000 / fps
            captured_tick()
        end
    end
    -- The first 2.5 s an old message counts by itself.
    local function silence(seconds) go(seconds - 2.5, "silent") end
    local function trains()
        local shown, solid = 0, 0
        for _, actor in ipairs(spawned) do
            if actor.kind == "StaticMeshActor" and actor.alive and actor.parent and actor.parent.alive and not actor.parent.RootComponent.gone then
                shown = shown + 1
                if actor.RootComponent.collision == 3 then solid = solid + 1 end
            end
        end
        return shown, solid
    end
    local function kept(what)
        assert(spawner.spawner_enabled == false, what .. ": no train of the computer sets out")
        assert(given.ghost_tunnel == true, what .. ": the tunnels are lit")
        for _, name in ipairs({"ghost_graffiti", "ghost_radio", "ghost_handset", "ghost_tv", "ghost_spray", "ghost_shop", "ghost_notices", "ghost_fireworks", "ghost_forager"}) do
            assert(given[name].room and given[name].graffiti == 1, what .. ": " .. name)
        end
        assert(given.ghost_depot.player_id == "me", what .. ": the depot does not take itself for a game without a room")
    end
    local function freed(what)
        assert(spawner.spawner_enabled == true and given.ghost_tunnel == false, what .. ": the rules have ended")
        assert(given.ghost_graffiti.room == nil and given.ghost_radio.room == nil, what)
        assert(given.ghost_depot.room == nil, what)
    end
    for _, seconds in ipairs({3, 6}) do
        go(4, "talks")
        kept("before")
        local all, solid = trains()
        assert(all > 0 and solid > 0)
        silence(seconds)
        kept(seconds .. " s")
        local still, hard = trains()
        assert(still == all and hard == 0, seconds .. " s: the others stand there and nobody crashes into them")
        go(1, "talks")
        kept("again")
        assert(select(2, trains()) > 0, "and are solid again")
    end
    go(1, "talks")
    silence(7)
    kept("7 s")
    silence(20)
    freed("20 s")
    assert(trains() == 0, "nobody stays for ever")
    for how in pairs(ending) do
        for _, seconds in ipairs({0, 4}) do
            go(4, "talks")
            if seconds > 0 then silence(seconds) kept(how) end
            go(0.05, how)
            freed(how)
            go(4, how)
            assert(trains() == 0, how .. ": and the others are gone")
        end
    end
    -- Who had left before the silence does not wait for its end.
    go(4, "talks")
    local everybody = before
    before = before:gsub('"peers":%[.*$', '"peers":[\n]}\n')
    go(0.5, "talks")
    assert(trains() > 0)
    go(4.5, "silent")
    kept("left before")
    assert(trains() == 0, "left before: he is gone")
    before = everybody
    -- Without multiplayer nothing is kept.
    local multiplayer = before
    before = before:gsub('"multiplayer":true', '"multiplayer":false')
    go(4, "talks")
    kept("alone")
    go(0.05, "silent")
    freed("alone")
    before = multiplayer
    for module, tick in pairs(real) do module.tick = tick end
    sources.trainSpawner_C, payload = nil, before
    for _ = 1, 90 do
        payload = before:gsub('"generated_ms":%d+', '"generated_ms":' .. stamp(0))
        now = now + 16
        captured_tick()
    end
end
payload = '{"room":{},"peers":[]}'
-- The train under a passenger waits ten seconds for its driver, see ghost_vanish_harness.lua for what follows.
local ride = require("ghost_ride")
local host = ride.host
ride.host = function() return "p1" end
for _ = 1, 600 do captured_tick(); now = now + 16 end
local kept = 0
for _, actor in ipairs(spawned) do
    if actor.alive and actor.kind == "StaticMeshActor" and not actor.parent then kept = kept + 1 end
end
assert(kept == 3, "only the three cars of the passenger's driver stay")
for _ = 1, 610 do captured_tick(); now = now + 16 end
for _, actor in ipairs(spawned) do assert(not actor.alive, "but not for ever") end
ride.host = host
for _ = 1, 210 do captured_tick(); now = now + 16 end
for _, actor in ipairs(spawned) do assert(not actor.alive) end
assert(next(viewport) == nil, "labels and overlay must disappear with the feed")
-- A new map begins under a loading screen, and one tick later it is still wanted.
local veil, curtain = require("ghost_veil"), require("ghost_curtain")
local shown = curtain.shown
curtain.shown = function() return curtain.up() end
assert(not veil.up())
before_map()
captured_tick()
assert(veil.up() and curtain.up(), "the new map begins under it")
now = now + 16
captured_tick()
assert(veil.up())
payload = '{"generated_ms":' .. os.time() * 1000 .. ',"loading":false,"peers":[]}'
for _ = 1, 3 do now = now + 16 captured_tick() end
assert(not veil.up() and not curtain.up(), "turned off by the SDK")
before_map()
captured_tick()
assert(not veil.up())
curtain.shown = shown
io.open = read_file
io.write("BisGhost harness passed\n")
