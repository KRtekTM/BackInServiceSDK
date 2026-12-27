local motion = require("ghost_motion")
local ue = {}
local objects = {}

function ue.valid(object)
    if object == nil then return false end
    local ok, valid = pcall(function() return object:IsValid() end)
    return ok and valid == true
end

function ue.get(object, key)
    local ok, value = pcall(function() return object[key] end)
    if ok then return value end
    return nil
end

function ue.call(object, method, ...)
    local ok, result = pcall(function(...) return object[method](object, ...) end, ...)
    return ok, result
end

function ue.result(object, method, ...)
    local ok, result = ue.call(object, method, ...)
    if ok then return result end
    return nil
end

-- Only the engine's own classes stay for the whole game. An asset can be thrown
-- away with its map, another object may then use the same memory, and IsValid
-- does not notice: giving such a material to a mesh crashed the game. So assets
-- are looked up again every time.
function ue.object(path)
    local object = objects[path]
    if ue.valid(object) then return object end
    local ok, found = pcall(StaticFindObject, path)
    if ok and ue.valid(found) then
        if path:find("^/Script/") then objects[path] = found end
        return found
    end
end

-- For an asset that has to be remembered: its path now, the asset itself later.
function ue.path(object)
    local name = ue.valid(object) and ue.result(object, "GetFullName")
    return type(name) == "string" and name:match("^%S+ (.+)$") or nil
end

function ue.asset(object, path)
    if path then return ue.object(path) end
    return ue.valid(object) and object or nil
end

function ue.name(object)
    if not ue.valid(object) then return nil end
    -- GetFName is a UE4SS method on a validated UObject, not a Blueprint
    -- function or a method to probe on struct or array parameters.
    local fname = ue.result(object, "GetFName")
    if fname ~= nil then
        local name = ue.result(fname, "ToString")
        if type(name) == "string" and name ~= "" then return name end
    end
end

-- Asking a missing object for its class crashes the game, past any pcall.
function ue.class_name(object)
    if ue.valid(object) then return ue.name(ue.result(object, "GetClass")) end
end

function ue.key(object)
    return ue.result(object, "GetAddress") or tostring(object)
end

-- GetWorld follows the outer chain, which for an actor in a streamed sublevel
-- (the depot, for example) ends in that sublevel's own package world. The
-- level knows the world it is really playing in.
function ue.world(actor)
    local owner = ue.get(ue.result(actor, "GetOuter"), "OwningWorld")
    if ue.valid(owner) then return owner end
    return ue.result(actor, "GetWorld")
end

-- The streamed parts of the map by package name.
function ue.sublevels(world)
    local found = {}
    pcall(function()
        local list = world.StreamingLevels
        for index = 1, #list do
            local sublevel = list[index]
            found[sublevel:GetWorldAssetPackageFName():ToString()] = sublevel
        end
    end)
    return found
end

function ue.find_first(class)
    local ok, actor = pcall(FindFirstOf, class)
    return ok and ue.valid(actor) and actor or nil
end

function ue.find_all(class)
    local ok, actors = pcall(FindAllOf, class)
    return ok and type(actors) == "table" and actors or {}
end

function ue.components(actor, class_name)
    local class = ue.object("/Script/Engine." .. class_name)
    if not class then return {} end
    local list = ue.result(actor, "K2_GetComponentsByClass", class)
    local count = type(list) == "table" and #list or ue.result(list, "GetArrayNum")
    local items = {}
    if type(count) == "number" then
        for index = 1, math.min(count, 1024) do
            local value = ue.get(list, index)
            -- UE4SS fills the returned table with RemoteUnrealParam entries.
            -- Resolve them while the returned array is still in scope.
            local item = ue.valid(value) and value or ue.result(value, "get")
            if ue.valid(item) then items[#items + 1] = item end
        end
    end
    return items
end

function ue.xyz(p)
    return { X = p.x, Y = p.y, Z = p.z }
end

function ue.xyz_of(actor)
    return motion.point(ue.result(actor, "K2_GetActorLocation")) or {x = 0, y = 0, z = 0}
end

function ue.pyr(r)
    return { Pitch = r.pitch, Yaw = r.yaw, Roll = r.roll }
end

function ue.move(slot, pose)
    local old = slot.pose
    if old and motion.distance_squared(old.point, pose.point) < 0.25
        and math.abs(motion.angle_delta(pose.rotation.yaw, old.rotation.yaw)) < 0.05
        and math.abs(motion.angle_delta(pose.rotation.pitch, old.rotation.pitch)) < 0.05
        and math.abs(motion.angle_delta(pose.rotation.roll, old.rotation.roll)) < 0.05 then return end
    -- Five times cheaper than K2_SetActorLocationAndRotation, whose hit result
    -- has to be converted for Lua on every call. But it refuses a place where
    -- a colliding part touches anything, which would freeze the car.
    local ok, moved
    if slot.collision then
        ok, moved = ue.call(slot.actor, "K2_SetActorLocationAndRotation", ue.xyz(pose.point), ue.pyr(pose.rotation), false, {}, true)
    else
        ok, moved = ue.call(slot.actor, "K2_TeleportTo", ue.xyz(pose.point), ue.pyr(pose.rotation))
    end
    if ok and moved ~= false then slot.pose = pose end
end

function ue.spawn(world, class_name, pose)
    local class = ue.object("/Script/Engine." .. class_name)
    if not class then return nil end
    local actor = ue.result(world, "SpawnActor", class, ue.xyz(pose.point), ue.pyr(pose.rotation))
    if not ue.valid(actor) then return nil end
    ue.call(actor, "SetActorEnableCollision", false)
    ue.call(actor, "SetActorTickEnabled", false)
    return actor
end

-- SpawnActor of UE4SS gets the rotation wrong when there is a pitch in it: on a
-- slope of 4 % the end of a car is more than half a metre off. For an actor that is
-- movable and stays where it was spawned.
function ue.straighten(actor, pose)
    ue.call(actor, "K2_SetActorRotation", ue.pyr(pose.rotation), true)
end

function ue.destroy(actor)
    if ue.valid(actor) then ue.call(actor, "K2_DestroyActor") end
end

local identity = { pitch = 0, yaw = 0, roll = 0 }
ue.IDENTITY = {Rotation = {X = 0, Y = 0, Z = 0, W = 1}, Translation = {X = 0, Y = 0, Z = 0}, Scale3D = {X = 1, Y = 1, Z = 1}}

-- ``parent`` is an actor, or a component when ``to_component`` is set.
-- ``bone`` names the part of that component to follow; the actor keeps its size
-- there, although the bones of a model can be scaled.
function ue.attach(actor, parent, pose, to_component, bone)
    local name_ok, socket = pcall(function() return FName(bone or "None") end)
    if not name_ok or socket == nil then return false end
    local root = ue.get(actor, "RootComponent") or ue.get(actor, "StaticMeshComponent")
    if not ue.valid(root) then return false end
    ue.call(root, "SetMobility", 2)
    local ok, attached = ue.call(actor, to_component and "K2_AttachToComponent" or "K2_AttachToActor", parent, socket, 2, 2, bone and 1 or 0, false)
    if not ok or attached ~= true then return false end
    -- Set the component's relative transform using the complete reflected
    -- signature. No manual component construction or FTransform marshalling.
    return ue.call(root, "K2_SetRelativeLocationAndRotation", ue.xyz(pose.point), ue.pyr(pose.rotation or identity), false, {}, true)
end

-- Moves an attached actor within what it is attached to.
function ue.move_inside(item, pose)
    local old = item.pose
    if old and old.inside and motion.distance_squared(old.point, pose.point) < 0.01
        and math.abs(motion.angle_delta(pose.rotation.yaw, old.rotation.yaw)) < 0.05 then return end
    if ue.call(item.actor, "K2_SetActorRelativeLocation", ue.xyz(pose.point), false, {}, true)
        and ue.call(item.actor, "K2_SetActorRelativeRotation", ue.pyr(pose.rotation), false, {}, true) then
        item.pose = {point = pose.point, rotation = pose.rotation, inside = true}
    end
end

local function multiply(a, b)
    return {
        x = a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
        y = a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
        z = a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w,
        w = a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z,
    }
end

local function quaternion(r)
    local pitch, yaw, roll = math.rad(r.pitch) / 2, math.rad(r.yaw) / 2, math.rad(r.roll) / 2
    -- Unreal's positive pitch raises +X, and positive roll lowers +Y.
    return multiply({x = 0, y = 0, z = math.sin(yaw), w = math.cos(yaw)},
        multiply({x = 0, y = -math.sin(pitch), z = 0, w = math.cos(pitch)},
                 {x = -math.sin(roll), y = 0, z = 0, w = math.cos(roll)}))
end

local function inverse(q)
    return {x = -q.x, y = -q.y, z = -q.z, w = q.w}
end

local function rotate(q, point)
    return multiply(multiply(q, {x = point.x, y = point.y, z = point.z, w = 0}), inverse(q))
end

local function rotator(q)
    local forward = rotate(q, {x = 1, y = 0, z = 0})
    local right = rotate(q, {x = 0, y = 1, z = 0})
    local up = rotate(q, {x = 0, y = 0, z = 1})
    local planar = math.sqrt(forward.x * forward.x + forward.y * forward.y)
    if planar < 1e-6 then
        return { pitch = forward.z > 0 and 90 or -90, yaw = math.deg(math.atan(-right.x, right.y)), roll = 0 }
    end
    return { pitch = math.deg(math.atan(forward.z, planar)), yaw = math.deg(math.atan(forward.y, forward.x)),
             roll = math.deg(math.atan(-right.z, up.z)) }
end

-- The shortest turn from one direction to another.
local function turn(a, b)
    local w = 1 + a.x * b.x + a.y * b.y + a.z * b.z
    if w < 1e-4 then return {x = 0, y = 0, z = 1, w = 0} end
    local x, y, z = a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x
    local length = math.sqrt(x * x + y * y + z * z + w * w)
    return {x = x / length, y = y / length, z = z / length, w = w / length}
end

ue.multiply, ue.quaternion, ue.inverse, ue.rotate, ue.rotator, ue.turn = multiply, quaternion, inverse, rotate, rotator, turn

function ue.relative_pose(component, anchor)
    if not ue.valid(component) then return nil end
    local position = motion.point(ue.result(component, "K2_GetComponentLocation"))
    local rotation = motion.rotation(ue.result(component, "K2_GetComponentRotation"))
    if not position or not rotation then return nil end
    return ue.pose_in_frame({point = position, rotation = rotation}, anchor)
end

function ue.pose_in_frame(pose, anchor)
    local position, rotation = pose.point, pose.rotation
    local offset = { x = position.x - anchor.point.x, y = position.y - anchor.point.y, z = position.z - anchor.point.z }
    local frame = inverse(quaternion(anchor.rotation))
    return { point = rotate(frame, offset), rotation = rotator(multiply(frame, quaternion(rotation))) }
end

function ue.compose_pose(parent, point, rotation, scale)
    local frame, s = quaternion(parent.rotation), parent.scale
    local position = rotate(frame, {x = point.x * s.x, y = point.y * s.y, z = point.z * s.z})
    return {
        point = {x = parent.point.x + position.x, y = parent.point.y + position.y, z = parent.point.z + position.z},
        rotation = rotator(multiply(frame, quaternion(rotation))),
        scale = {x = s.x * scale.x, y = s.y * scale.y, z = s.z * scale.z},
    }
end

return ue
