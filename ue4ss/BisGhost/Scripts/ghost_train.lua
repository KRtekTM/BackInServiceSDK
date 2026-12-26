local ue = require("ghost_unreal")
local motion = require("ghost_motion")
local train = {}

local CLASSES = {
    "BP_Train_8171_C", "BP_Train_8171_vagon_C", "BP_Train_8172_C",
    "BP_Train_Master_TM_NewOVRDRW_V2_C", "BP_train_master_BASE_C",
}
local known = {}
for _, class in ipairs(CLASSES) do known[class] = true end
local ASSETS = {
    BP_Train_8171_C = "/Game/GEN2/ECS/final/BP_Train_8171.BP_Train_8171_C",
    BP_Train_8171_vagon_C = "/Game/GEN2/ECS/final/BP_Train_8171_vagon.BP_Train_8171_vagon_C",
    BP_Train_Master_TM_NewOVRDRW_V2_C = "/Game/GEN2/ECS/final/BP_Train_Master_TM_NewOVRDRW_V2.BP_Train_Master_TM_NewOVRDRW_V2_C",
}
local LIGHTS = {
    {"svetlo_dopredu", "SpotLight", "lights"}, {"svetlo_dopredu1", "SpotLight", "lights"},
    {"doplnkova_shadowoff1", "PointLight", "saloon_light"},
}
local NAME_FONT_PATH = "/Game/GEN3/FONT/Fira/FiraSans-Regular_Font1.FiraSans-Regular_Font1"
local primitive = {cube = true, sphere = true, cylinder = true, capsule = true, cone = true, plane = true}
local origin = {x = 0, y = 0, z = 0}
local unit_scale = {x = 1, y = 1, z = 1}
local identity = {point = origin, rotation = {pitch = 0, yaw = 0, roll = 0}, scale = unit_scale}
local ready, queued, missing, queue, worker = {}, {}, {}, {}, nil

function train.reset()
    ready, queued, missing, queue, worker = {}, {}, {}, {}, nil
end

local function source_frame(actor)
    if not ue.valid(actor) then return nil end
    -- The Blueprint moves its body independently of the actor root on AI
    -- consists. Telemetry uses this same component as the rendered origin.
    local body = ue.get(actor, "train")
    local point, rotation
    if ue.valid(body) then
        point = motion.point(ue.result(body, "K2_GetComponentLocation"))
        rotation = motion.rotation(ue.result(body, "K2_GetComponentRotation"))
    else
        point = motion.point(ue.result(actor, "K2_GetActorLocation"))
        rotation = motion.rotation(ue.result(actor, "K2_GetActorRotation"))
    end
    if point and rotation then return {point = point, rotation = rotation} end
end

local function materials(component, mesh)
    local out = {}
    local count = math.min(ue.result(component, "GetNumMaterials") or 0, 16)
    for slot = 0, count - 1 do
        local material = ue.result(component, "GetMaterial", slot)
        if ue.valid(material) then
            local default = ue.result(mesh, "GetMaterial", slot)
            if not ue.valid(default) or ue.key(default) ~= ue.key(material) then
                -- A local material instance can change with the local train.
                -- Use its parent rather than sharing live per-car parameters.
                local class = ue.name(ue.result(material, "GetClass"))
                if class == "MaterialInstanceDynamic" then material = ue.get(material, "Parent") end
                if ue.valid(material) then out[#out + 1] = {slot = slot, material = material} end
            end
        end
    end
    return out
end

local function mesh_part(component, relative, scale, component_name, door)
    if not relative or motion.distance_squared(relative.point, origin) > 4000 ^ 2 then return nil end
    local mesh = ue.get(component, "StaticMesh")
    if not ue.valid(mesh) or ue.get(component, "bHiddenInGame") == true or ue.get(component, "bVisible") == false then return nil end
    local name = (ue.name(mesh) or ""):lower()
    if name == "" or primitive[name] or name:find("basicshape", 1, true) then return nil end
    local bounds = ue.result(mesh, "GetBounds")
    local radius = tonumber(ue.get(bounds, "SphereRadius")) or 1
    local score = radius * math.max(math.abs(scale.x), math.abs(scale.y), math.abs(scale.z))
    if component_name == "train" then
        score = score + 1000000
    elseif component_name == "whelltop 1" or component_name == "whelltop 2"
        or component_name:find("wheel", 1, true) == 1 or name:find("podvozek", 1, true) then
        -- Bogies carry the train on the rails. They were frequently displaced
        -- by the 44-part selection budget and their track geometry disappeared.
        score = score + 2000
    elseif door and door.priority then
        -- The cab end and inter-car transition doors are functionally and
        -- visually prominent, even though their collision bounds are smaller
        -- than the open passenger-door wings. Without this Ečs templates spend
        -- their 44 part budget on the wings before these doors.
        score = score + 1500
    elseif name:find("kastle", 1, true) or name:find("body", 1, true) or name:find("karoser", 1, true) then
        if score >= 180 then score = score + 1000 end
    end
    if name:find("svetla", 1, true) then score = score + 450 end
    local part = {mesh = mesh, name = name, pose = relative, scale = scale, score = score, source = component}
    if door and (component_name:find("doorleft", 1, true) or component_name:find("doorright", 1, true)) then
        door.leaves[#door.leaves + 1] = part
    end
    return part
end

local function queue_actor(task, actor, depth, door)
    if depth > 3 or not ue.valid(actor) then return end
    local key = ue.key(actor)
    if task.seen[key] then return end
    task.seen[key] = true
    task.actors[#task.actors + 1] = {actor = actor, depth = depth, door = door, index = 1}
end

local function finish_door(group)
    if not group or #group.leaves ~= 2 then return end
    local first, last = group.leaves[1], group.leaves[2]
    if first.pose.point.x > last.pose.point.x then first, last = last, first end
    local y = first.pose.point.y + last.pose.point.y
    for _, part in ipairs(group.leaves) do
        part.door = (group.name:find("prave", 1, true) or (not group.name:find("leve", 1, true) and y > 0))
            and "right_door" or "left_door"
        part.travel = part == first and -46 or 46
        if group.open then part.pose.point.x = part.pose.point.x - part.travel end
        part.score = part.score + 180
    end
end

local function collect_parts(task, anchor)
    local remaining = 16
    while remaining > 0 do
        local row = task.actors[task.actor_index]
        if not row then return true end
        local actor = row.actor
        if not row.components then row.components = ue.valid(actor) and ue.components(actor, "StaticMeshComponent") or {} end
        local component = row.components[row.index]
        if component then
            if ue.valid(component) then
                local part = mesh_part(component, ue.relative_pose(component, anchor),
                    motion.point(ue.result(component, "K2_GetComponentScale")) or unit_scale,
                    (ue.name(component) or ""):lower(), row.door)
                if part then task.parts[#task.parts + 1] = part end
            end
            row.index = row.index + 1
        else
            finish_door(row.door)
            for _, child_component in ipairs(ue.valid(actor) and ue.components(actor, "ChildActorComponent") or {}) do
                local child = ue.get(child_component, "ChildActor")
                if ue.valid(child) then
                    local class = ue.name(ue.result(child, "GetClass")) or ""
                    if not known[class] and not class:lower():find("bp_train", 1, true) then
                        local name = (ue.name(child_component) or class):lower()
                        local door = nil
                        if name:find("door_double", 1, true) then
                            door = {name = name, leaves = {}, open = ue.get(child, "isOpen?") == true}
                        elseif name:find("front", 1, true) or name:find("back", 1, true)
                            or name:find("inner", 1, true) or name:find("interior", 1, true) then
                            -- Cab/front-transition doors use their own actors, not the
                            -- double-wing passenger doors. A priority marker makes
                            -- mesh_part keep all of their real mesh components.
                            door = {name = name, leaves = {}, open = false, priority = true}
                        end
                        queue_actor(task, child, row.depth + 1, door)
                    end
                end
            end
            task.actor_index = task.actor_index + 1
        end
        remaining = remaining - 1
    end
    return false
end

local function choose_parts(parts)
    table.sort(parts, function(a, b) return a.score > b.score end)
    local selected, seen = {}, {}
    for _, part in ipairs(parts) do
        local p, r = part.pose.point, part.pose.rotation
        local key = string.format("%s|%.1f,%.1f,%.1f|%.1f,%.1f,%.1f|%.3f,%.3f,%.3f",
            ue.key(part.mesh), p.x, p.y, p.z, r.yaw, r.pitch, r.roll, part.scale.x, part.scale.y, part.scale.z)
        if not seen[key] then
            seen[key] = true
            selected[#selected + 1] = part
            if #selected == 44 then break end
        end
    end
    return selected
end

local function make_model(selected, part_for)
    local extras = {}
    local board, sign_pose = part_for("Poradove_cislo")
    if sign_pose then
        extras[#extras + 1] = {kind = "sign", pose = sign_pose, field = "code",
            size = ue.get(board, "WorldSize") or 16, font = ue.get(board, "Font")}
    end
    local destination, destination_pose = part_for("VEVC_front")
    if not destination_pose and sign_pose then
        local point = sign_pose.point
        destination_pose = {point = {x = point.x, y = point.y, z = point.z - 24}, rotation = sign_pose.rotation}
    end
    if destination_pose then
        extras[#extras + 1] = {kind = "sign", pose = destination_pose, field = "destination",
            size = 15, font = ue.get(destination, "Font") or ue.get(board, "Font")}
    end
    for _, definition in ipairs(LIGHTS) do
        local source, pose = part_for(definition[1])
        if pose then
            extras[#extras + 1] = {kind = "light", pose = pose, class = definition[2], field = definition[3],
                intensity = math.max(0, tonumber(ue.get(source, "Intensity")) or 0),
                radius = tonumber(ue.get(source, "AttenuationRadius")),
                inner = tonumber(ue.get(source, "InnerConeAngle")), outer = tonumber(ue.get(source, "OuterConeAngle"))}
        end
    end
    local driver, driver_pose = part_for("ridic")
    local driver_mesh = ue.result(driver, "GetSkeletalMeshAsset")
    return {parts = selected, extras = extras, driver_pose = driver_pose, driver_mesh = driver_mesh}
end

local function template_pose(component, frame)
    local position = motion.point(ue.get(component, "RelativeLocation"))
    local rotation = motion.rotation(ue.get(component, "RelativeRotation"))
    local scale = motion.point(ue.get(component, "RelativeScale3D"))
    if position and rotation and scale then return ue.compose_pose(frame, position, rotation, scale) end
end

local function blueprint_rows(task, nodes, parent, depth, door, roots_only)
    if depth > 14 then return end
    for index = 1, math.min(ue.result(nodes, "GetArrayNum") or 0, 512) do
        local node = ue.get(nodes, index)
        if ue.valid(node) then
            local name = ue.result(ue.get(node, "InternalVariableName"), "ToString")
            local key = type(name) == "string" and name:lower() or ""
            if not roots_only or key == "train" or key == "long wheel" or key:find("whelltop", 1, true) == 1 then
                task.nodes[#task.nodes + 1] = {node = node, key = key, parent = parent, depth = depth, door = door}
            end
        end
    end
end

local function start_blueprint(class, role)
    if class == "BP_Train_8171_C" and role ~= "cab" or class == "BP_Train_8171_vagon_C" and role ~= "wagon" then return nil end
    local path = ASSETS[class]
    if not path then return nil end
    local blueprint = ue.object(path)
    if not blueprint and LoadAsset then
        local ok, asset = pcall(LoadAsset, path)
        if ok and ue.valid(asset) then blueprint = asset end
    end
    local script = ue.get(blueprint, "SimpleConstructionScript")
    if not ue.valid(script) then return nil end
    -- These are cooked component templates, not actors. Reading them never
    -- constructs a train Blueprint or runs its gameplay events.
    local task = {nodes = {}, parts = {}, details = {}, doors = {}, cursor = 1, material_index = 1}
    blueprint_rows(task, ue.get(script, "RootNodes"), identity, 0, nil, true)
    for _, row in ipairs(task.nodes) do
        if row.key == "train" then task.anchor = template_pose(ue.get(row.node, "ComponentTemplate"), identity); break end
    end
    if task.anchor then return task end
end

local function collect_blueprint(task)
    for _ = 1, 16 do
        local row = task.nodes[task.cursor]
        if not row then
            for _, door in ipairs(task.doors) do finish_door(door) end
            return true
        end
        task.cursor = task.cursor + 1
        local component = ue.get(row.node, "ComponentTemplate")
        local frame = ue.valid(component) and template_pose(component, row.parent)
        if frame then
            local pose = ue.pose_in_frame(frame, task.anchor)
            if ue.valid(ue.get(component, "StaticMesh")) then
                local part = mesh_part(component, pose, frame.scale, row.key, row.door)
                if part then task.parts[#task.parts + 1] = part end
            end
            task.details[row.key] = {component = component, pose = pose}
            blueprint_rows(task, ue.get(row.node, "ChildNodes"), frame, row.depth + 1, row.door)
            if row.key:find("door", 1, true) and row.depth < 8 then
                local child = ue.get(component, "ChildActorClass")
                local script = ue.get(child, "SimpleConstructionScript")
                if ue.valid(script) then
                    local door = nil
                    if row.key:find("door_double", 1, true) then
                        door = {name = row.key, leaves = {}}
                    elseif row.key:find("front", 1, true) or row.key:find("back", 1, true)
                        or row.key:find("inner", 1, true) or row.key:find("interior", 1, true) then
                        door = {name = row.key, leaves = {}, priority = true}
                    end
                    if door then task.doors[#task.doors + 1] = door end
                    blueprint_rows(task, ue.get(script, "RootNodes"), frame, row.depth + 1, door)
                end
            end
        end
    end
    return false
end

local function matches_role(actor, class, role)
    local wagon = ue.get(actor, "isWagon?")
    if type(wagon) == "boolean" then return wagon == (role == "wagon") end
    if class == "BP_Train_8171_vagon_C" then return role == "wagon" end
    return role == "cab"
end

local function sources(request)
    local candidates = {}
    local target_world = ue.key(request.world)
    for _, class in ipairs(request.class and {request.class} or CLASSES) do
        for index, actor in ipairs(ue.find_all(class)) do
            if index > 64 then break end
            if ue.valid(actor) and ue.key(ue.result(actor, "GetWorld")) == target_world
                and matches_role(actor, class, request.role) then
                candidates[#candidates + 1] = actor
            end
        end
    end
    return candidates
end

function train.get_template(class, role, now, world)
    if class and not known[class] then return nil end
    local key = (class or "") .. "/" .. role
    if ready[key] then return ready[key] end
    if not queued[key] and now >= (missing[key] or 0) then
        queued[key] = true
        queue[#queue + 1] = {key = key, class = class, role = role, world = world}
    end
end

function train.build_template(now)
    if not worker then
        local request = table.remove(queue, 1)
        if not request then return end
        worker = {key = request.key, class = request.class, role = request.role, sources = sources(request), index = 1}
    end
    local actor = worker.sources[worker.index]
    local task, part_for
    local found
    if actor then
        local anchor = source_frame(actor)
        if not anchor then worker.index, worker.task = worker.index + 1, nil; return end
        if not worker.task then
            worker.task = {actors = {}, seen = {}, parts = {}, actor_index = 1, material_index = 1}
            queue_actor(worker.task, actor, 0)
        end
        task = worker.task
        if not task.selected and not collect_parts(task, anchor) then return end
        part_for = function(name)
            local component = ue.get(actor, name)
            return component, ue.relative_pose(component, anchor)
        end
    else
        if not worker.fallback then worker.fallback = start_blueprint(worker.class, worker.role) end
        task = worker.fallback
        if task then
            if not task.selected and not collect_blueprint(task) then return end
            part_for = function(name)
                local row = task.details[name:lower()]
                if row then return row.component, row.pose end
            end
        end
    end
    if task then
        if not task.selected then task.selected = choose_parts(task.parts) end
        if #task.selected == 0 and actor then worker.index, worker.task = worker.index + 1, nil; return end
        local last = math.min(#task.selected, task.material_index + 5)
        for index = task.material_index, last do
            local part = task.selected[index]
            part.materials = ue.valid(part.source) and materials(part.source, part.mesh) or {}
            part.source = nil
        end
        task.material_index = last + 1
        if last < #task.selected then return end
        if last > 0 then found = make_model(task.selected, part_for) end
    end
    if found then
        ready[worker.key] = found
        print(string.format("[BisGhost] %s: %d real mesh parts available (%s)", worker.key, #found.parts,
            actor and "scene" or "Blueprint"))
    elseif not missing[worker.key] then
        print("[BisGhost] no usable one-car template for " .. worker.key)
    end
    missing[worker.key] = now + 3000
    queued[worker.key], worker = nil, nil
end

function train.create(world, pose, model)
    -- A stock actor owns its registered root at unit scale. The body and
    -- details are stock actors attached through Unreal, not new components
    -- constructed via UE4SS's reflected AddComponentByClass path.
    local actor = ue.spawn(world, "StaticMeshActor", pose)
    if not actor then return nil end
    local root = ue.get(actor, "StaticMeshComponent")
    if not ue.valid(root) or not ue.call(root, "SetMobility", 2) then
        ue.destroy(actor)
        return nil
    end
    return {actor = actor, pose = pose, model = model, meshes = {}, extras = {}, odds = {}, mesh_count = 0, collision = false}
end

local function set_actor_collision(actor, enabled)
    if not ue.valid(actor) then return end
    ue.call(actor, "SetActorEnableCollision", enabled)
    local component = ue.get(actor, "StaticMeshComponent")
    if ue.valid(component) then
        ue.call(component, "SetCollisionEnabled", enabled and 2 or 0)
        ue.call(component, "SetGenerateOverlapEvents", false)
    end
end

function train.set_collisions(slot, enabled)
    if slot.collision == enabled then return end
    slot.collision = enabled
    set_actor_collision(slot.actor, enabled)
    for _, mesh in pairs(slot.meshes) do set_actor_collision(mesh.actor, enabled) end
end

function train.destroy(slot)
    for _, mesh in pairs(slot.meshes) do ue.destroy(mesh.actor) end
    for _, extra in pairs(slot.extras) do ue.destroy(extra.actor) end
    ue.destroy(slot.actor)
end

local function show(visual, visible)
    if visual and visual.visible ~= visible then
        ue.call(visual.actor, "SetActorHiddenInGame", not visible)
        visual.visible = visible
    end
end

function train.set_lod(slot, count)
    if slot.lod == count then return end
    slot.lod = count
    for index, item in pairs(slot.meshes) do show(item, index <= count) end
end

function train.add_mesh(world, slot)
    local index = slot.mesh_count + 1
    local part = slot.model.parts[index]
    local actor = ue.spawn(world, "StaticMeshActor", slot.pose)
    if not actor then return false end
    local component = ue.get(actor, "StaticMeshComponent")
    if not ue.valid(component) or not ue.valid(part.mesh) or not ue.attach(actor, slot.actor, part.pose) then
        ue.destroy(actor)
        return false
    end
    ue.call(component, "SetCollisionEnabled", slot.collision == true and 2 or 0)
    ue.call(component, "SetGenerateOverlapEvents", false)
    local ok, assigned = ue.call(component, "SetStaticMesh", part.mesh)
    if not ok or assigned == false then
        ue.destroy(actor)
        return false
    end
    ue.call(actor, "SetActorScale3D", ue.xyz(part.scale))
    for _, item in ipairs(part.materials) do ue.call(component, "SetMaterial", item.slot, item.material) end
    slot.meshes[index] = {actor = actor, visible = true, door = part.door and part or nil}
    slot.mesh_count = index
    if slot.collision == true then set_actor_collision(actor, true) end
    if part.door then slot.odds[#slot.odds + 1] = slot.meshes[index] end
    return true
end

function train.text(component, text)
    local ok, value = pcall(function() return FText(text) end)
    return ok and value ~= nil and ue.call(component, "SetText", value)
end

function train.label(world, pose, text, size)
    local actor = ue.spawn(world, "TextRenderActor", pose)
    if not actor then return nil end
    local component = ue.get(actor, "TextRender")
    if not ue.valid(component) or not train.text(component, text) then
        ue.destroy(actor)
        return nil
    end
    ue.call(component, "SetMobility", 2)
    -- The bundled RobotoDistanceField font has no Latin Extended glyphs, so
    -- Czech player names and destination text become boxes. FiraSans Regular
    -- is already shipped by the game and supports them.
    local font = ue.object(NAME_FONT_PATH)
    if font then ue.call(component, "SetFont", font) end
    ue.call(component, "SetTextRenderColor", {R = 1, G = 1, B = 1, A = 1})
    ue.call(component, "SetWorldSize", size)
    ue.call(component, "SetHorizontalAlignment", 1)
    ue.call(component, "SetVerticalAlignment", 1)
    return {actor = actor, component = component, pose = pose, text = text, visible = true}
end

local function add_extra(world, slot, definition, value)
    if definition.kind == "sign" then
        local label = train.label(world, slot.pose, value, definition.size)
        if not label then return nil end
        if ue.attach(label.actor, slot.actor, definition.pose) then
            if ue.valid(definition.font) then ue.call(label.component, "SetFont", definition.font) end
            return label
        end
        ue.destroy(label.actor)
        return nil
    end
    local actor = ue.spawn(world, definition.class, slot.pose)
    if not actor then return nil end
    local light = ue.get(actor, "LightComponent")
    if not ue.valid(light) or not ue.attach(actor, slot.actor, definition.pose) then
        ue.destroy(actor)
        return nil
    end
    ue.call(light, "SetCastShadows", false)
    ue.call(light, "SetIntensity", definition.intensity > 0 and definition.intensity or 600)
    if definition.radius then ue.call(light, "SetAttenuationRadius", math.min(definition.radius, 4500)) end
    if definition.inner then ue.call(light, "SetInnerConeAngle", definition.inner) end
    if definition.outer then ue.call(light, "SetOuterConeAngle", definition.outer) end
    return {actor = actor, component = light, visible = true}
end

function train.update_details(world, slot, details, light, signs, dt, budget)
    for _, door in ipairs(slot.odds) do
        if door.visible then
            local part = door.door
            local target = details[part.door] == true and 1 or 0
            local old = door.open or 0
            local amount = math.max(old - dt / 430, math.min(old + dt / 430, target))
            if amount ~= old then
                local point = part.pose.point
                local eased = amount * amount * (3 - 2 * amount)
                ue.call(door.actor, "K2_SetActorRelativeLocation", {X = point.x + part.travel * eased, Y = point.y, Z = point.z}, false, {}, true)
                door.open = amount
            end
        end
    end
    for index, definition in ipairs(slot.model.extras) do
        local value = details[definition.field]
        local visible = (definition.kind == "light" and light and value == true)
            or (definition.kind == "sign" and signs and type(value) == "string" and value ~= "")
        local item = slot.extras[index]
        if visible and item == nil and budget > 0 then
            item = add_extra(world, slot, definition, value)
            -- A failed spawn should be retried on a later frame, not latched
            -- as a permanent missing sign or light.
            slot.extras[index] = item
            budget = budget - 1
        end
        if item then
            if visible and definition.kind == "sign" and value ~= item.text and train.text(item.component, value) then
                item.text = value
            end
            if definition.kind == "light" and item.visible ~= visible then
                ue.call(item.component, "SetVisibility", visible, false)
            end
            show(item, visible)
        end
    end
    return budget
end

return train
