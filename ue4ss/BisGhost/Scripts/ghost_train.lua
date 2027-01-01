local ue = require("ghost_unreal")
local motion = require("ghost_motion")
local train = {MAX_PARTS = 60}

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
-- Component, actor, state, intensity while lit, and visible range. The other
-- settings are copied from the vehicle; its intensity is zero while it is off.
local LIGHTS = {
    {"svetlo_dopredu", "SpotLight", "low_beam", 0.1, 35000}, {"svetlo_dopredu1", "SpotLight", "low_beam", 0.1, 35000},
    {"dalkove", "SpotLight", "high_beam", 0.0045, 35000}, {"dalkove_leve", "SpotLight", "high_beam", 0.0045, 35000},
    {"doplnkova_shadowoff1", "PointLight", "saloon_light", 250, 4500},
    {"doplnkova_shadowoff2", "PointLight", "saloon_light", 250, 4500},
    {"doplnkova_shadowoff3", "PointLight", "saloon_light", 250, 4500},
    {"doplnkova_shadowoff4", "PointLight", "saloon_light", 250, 4500},
    {"doplnkova_shadowoff5", "PointLight", "saloon_light", 250, 4500},
    {"cablight", "PointLight", "cab_light", 45, 4500}, {"cablight_filler", "PointLight", "cab_light", 60, 4500},
}
-- Glowing lamp bodies the vehicle shows only while they are lit.
local LAMPS = {
    obrysove_svetlo = "low_beam", obrysove_svetlo1 = "low_beam", obrysove_svetlo_nap_kolejnice = "low_beam",
    ecs_light_cone2 = "low_beam", ecs_light_cone3 = "low_beam",
    brzdove_svetlo = "tail_lights", brzdove_svetlo1 = "tail_lights",
}
local LAMP_ORDER = {"brzdove_svetlo", "brzdove_svetlo1", "obrysove_svetlo", "obrysove_svetlo1",
    "obrysove_svetlo_nap_kolejnice", "ECS_light_Cone2", "ECS_light_Cone3"}
local LAMP_RANGE = 120000
-- Lamps drawn as a part of a larger mesh: another material, or a parameter.
local ECS_LAMPS = "/Game/GEN3/ECS/PARTS/LIGHTS/M_ECSpart_LIGHTS"
local SWITCHES = {
    ["sm_ecspart_17-3_svetla"] = {{slot = 0, field = "saloon_light",
        on = ECS_LAMPS .. ".M_ECSpart_LIGHTS", off = ECS_LAMPS .. "_off.M_ECSpart_LIGHTS_off"}},
    svetla = {{slot = 0, field = "saloon_light", parameter = "svitivost", material = "8171"}},
    train = {
        {slot = 1, field = "low_beam", parameter = "klopene", material = "8171_KastleNewTex"},
        {slot = 1, field = "high_beam", parameter = "dalky", material = "8171_KastleNewTex"},
        {slot = 1, field = "never", parameter = "destroy", material = "8171_KastleNewTex"},
    },
    ["8171_trojsvetlo"] = {{slot = 0, field = "never", parameter = "trojsvetlo", material = "8171_KastleNewTex"}},
}
-- Doors opened by hand turn around the origin of their leaf: the name the
-- sender uses, how far they turn, and the yaw of the closed leaf.
local SWING_DOORS = {
    bp_door_inner = {name = "driver", angle = 90, closed = 0},
    door_front_front_bp1 = {name = "front", angle = -80, closed = 0},
    door_back_vagon_bp2 = {name = "back", angle = -79, closed = 180},
    door_back_vagon_bp3 = {name = "back_2", angle = -79, closed = 180},
    door_interior = {name = "cab", angle = 90, closed = 0},
}
local SWING_NAMES = {"driver", "front", "back", "back_2", "cab"}
local SWING_MS = 1000
local DESTINATION_BOARD = "door_front_front_BP1"
-- TextRenderComponent draws only fonts with a pre-baked atlas. The game ships
-- one with Czech letters, but it lacks some capitals and most punctuation.
local CZECH_FONT = "/Game/GEN3/FONT/Fira/FiraSans-Regular_Font2.FiraSans-Regular_Font2"
local LATIN_FONT = "/Engine/EngineFonts/RobotoDistanceField.RobotoDistanceField"
local CZECH_GLYPHS = {}
for _, code in utf8.codes(" ()+,-.0123456789:=ABCDEFGHIJKLMNOPQRSTUVWXYZ_abcdefghijklmnopqrstuvwxyz§´ÁÍÚáéíóúýČčďĚěŇňŘřŠšŤťŮůŽž") do
    CZECH_GLYPHS[code] = true
end
-- The small letter with the same accent is about as high as the capitals beside it.
local PLAIN = {["É"] = "é", ["Ý"] = "ý", ["Ó"] = "ó", ["Ď"] = "D", ["Ľ"] = "L", ["ľ"] = "l", ["Ĺ"] = "L", ["ĺ"] = "l",
    ["Ŕ"] = "R", ["ŕ"] = "r", ["Ô"] = "O", ["ô"] = "o", ["Ä"] = "A", ["ä"] = "a", ["Ö"] = "O", ["ö"] = "o",
    ["Ü"] = "U", ["ü"] = "u", ["ß"] = "ss", ["Ł"] = "L", ["ł"] = "l", ["/"] = "-", ["–"] = "-", ["&"] = "+", ["'"] = "´", ["’"] = "´"}
train.DESTINATION_BOARD = DESTINATION_BOARD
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

-- Bogies hang on the actor root, not on the body, and the game moves the two
-- independently. On AI trains it does not animate, the bogies can be metres to
-- hundreds of metres away from the body. Such a vehicle must not become the
-- template, or every ghost inherits the displaced and twisted undercarriage.
-- On the rails the body also stands 15 cm higher above the bogies than in the
-- Blueprint; a car the game has not set up yet would leave its ghost floating.
local BODY_LIFT = 15
local function assembled(actor, anchor)
    for name, side in pairs({["whelltop 1"] = 1, ["whelltop 2"] = -1}) do
        local pose = ue.relative_pose(ue.get(actor, name), anchor)
        if pose and (math.abs(pose.point.z + BODY_LIFT) > 6 or math.abs(pose.point.x * side - 660) > 40 or math.abs(pose.point.y) > 5
            or math.abs((pose.rotation.yaw + 90) % 180 - 90) > 1.5) then return false end
    end
    return true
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
                local class = ue.class_name(material)
                if class == "MaterialInstanceDynamic" then material = ue.get(material, "Parent") end
                if ue.valid(material) then out[#out + 1] = {slot = slot, material = material, path = ue.path(material)} end
            end
        end
    end
    return out
end

local function mesh_part(component, relative, scale, component_name, door)
    if not relative or motion.distance_squared(relative.point, origin) > 4000 ^ 2 then return nil end
    if LAMPS[component_name] then return nil end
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
    local switches
    for _, switch in ipairs(SWITCHES[component_name] or {}) do
        local material = ue.name(ue.result(mesh, "GetMaterial", switch.slot)) or ""
        if not switch.material or material:find(switch.material, 1, true) then
            switches = switches or {}
            switches[#switches + 1] = switch
        end
    end
    -- Lit windows are what a distant train is recognized by.
    if name:find("svetla", 1, true) then score = score + 100000 end
    local part = {mesh = mesh, name = name, pose = relative, scale = scale, score = score, source = component,
        switches = switches}
    if door and (component_name:find("doorleft", 1, true) or component_name:find("doorright", 1, true)) then
        -- Both leaves share the origin in the middle of the doorway, so only
        -- the shape tells on which side of it a leaf hangs.
        local center, yaw = ue.get(bounds, "Origin"), math.rad(relative.rotation.yaw or 0)
        part.middle = relative.point.x + ((tonumber(ue.get(center, "X")) or 0) * scale.x * math.cos(yaw)
            - (tonumber(ue.get(center, "Y")) or 0) * scale.y * math.sin(yaw))
        door.leaves[#door.leaves + 1] = part
        part.shifted = door.shifted and door.shifted(component_name:find("doorleft", 1, true) and "Left" or "Right") or 0
    elseif door and door.swing then
        door.parts[#door.parts + 1] = part
        if component_name == "door_front_driver" then door.hinge = relative.point end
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

-- The pose turned around a vertical hinge.
local function turned(pose, hinge, angle)
    local yaw, dx, dy = math.rad(angle), pose.point.x - hinge.x, pose.point.y - hinge.y
    return {point = {x = hinge.x + dx * math.cos(yaw) - dy * math.sin(yaw),
            y = hinge.y + dx * math.sin(yaw) + dy * math.cos(yaw), z = pose.point.z},
        rotation = {pitch = pose.rotation.pitch, yaw = pose.rotation.yaw + angle, roll = pose.rotation.roll}}
end

local function swing_door(name, class, actor)
    local swing = SWING_DOORS[name]
    if not swing then return nil end
    -- The driver's door of the 81-71 has its hinge on the other side.
    local angle = name == "bp_door_inner" and class:find("8171", 1, true) and -swing.angle or swing.angle
    local leaf = actor and ue.get(actor, "door_front_driver")
    local yaw = ue.valid(leaf) and tonumber(ue.get(ue.get(leaf, "RelativeRotation"), "Yaw"))
    -- The vehicle that serves as the template may stand with the door open.
    return {name = swing.name, angle = angle, turned = yaw and motion.angle_delta(yaw, swing.closed) or 0}
end

-- The slide of a passenger door as the game does it, measured there: 24 places in 2.3 s,
-- the same way back. The recording of the door is made for it.
local SLIDE_MS = 2300
local SLIDE = {0, 0.027, 0.043, 0.051, 0.055, 0.062, 0.083, 0.101, 0.123, 0.142, 0.163, 0.182,
    0.199, 0.229, 0.274, 0.334, 0.402, 0.477, 0.557, 0.638, 0.717, 0.79, 0.928, 1}
local function slide(amount)
    local at = amount * (#SLIDE - 1)
    local index = math.min(#SLIDE - 1, math.floor(at) + 1)
    return SLIDE[index] + (SLIDE[index + 1] - SLIDE[index]) * (at - index + 1)
end

-- How far each leaf of an open passenger door slides, measured in the game.
local function door_travel(class)
    return class:find("BP_Train_8", 1, true) and 67 or 63.4
end

-- How far a leaf of a passenger door stands from its closed place. "isOpen?"
-- of the door stays false even while it is open.
local function leaf_shift(actor)
    return function(side)
        local leaf = ue.get(actor, "Door" .. side)
        local at = ue.valid(leaf) and motion.point(ue.get(leaf, "RelativeLocation"))
        -- Only the 81-71 remembers the place; the leaves of the Ečs start at zero.
        local closed = motion.point(ue.get(actor, "door" .. side .. "_default_loc")) or origin
        return at and math.sqrt(motion.distance_squared(at, closed)) or 0
    end
end

local function finish_door(group)
    if group and group.swing and group.hinge then
        group.swing.hinge = group.hinge
        for _, part in ipairs(group.parts) do
            part.pose = turned(part.pose, group.hinge, -group.swing.turned)
            part.swing = group.swing
        end
        return
    end
    if not group or #group.leaves ~= 2 then return end
    local first, last = group.leaves[1], group.leaves[2]
    if first.middle > last.middle then first, last = last, first end
    local y = first.pose.point.y + last.pose.point.y
    for _, part in ipairs(group.leaves) do
        part.door = (group.name:find("prave", 1, true) or (not group.name:find("leve", 1, true) and y > 0))
            and "right_door" or "left_door"
        part.travel = part == first and -group.travel or group.travel
        part.pose.point.x = part.pose.point.x - (part == first and -part.shifted or part.shifted)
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
            if row.door and row.door.swing then task.swings[row.door.name] = row.door.swing end
            for _, child_component in ipairs(ue.valid(actor) and ue.components(actor, "ChildActorComponent") or {}) do
                local child = ue.get(child_component, "ChildActor")
                if ue.valid(child) then
                    local class = ue.class_name(child) or ""
                    if not known[class] and not class:lower():find("bp_train", 1, true) then
                        local name = (ue.name(child_component) or class):lower()
                        local door = nil
                        if name:find("door_double", 1, true) then
                            door = {name = name, leaves = {}, travel = door_travel(task.class), shifted = leaf_shift(child)}
                        elseif name:find("front", 1, true) or name:find("back", 1, true)
                            or name:find("inner", 1, true) or name:find("interior", 1, true) then
                            -- Cab/front-transition doors use their own actors, not the
                            -- double-wing passenger doors. A priority marker makes
                            -- mesh_part keep all of their real mesh components.
                            door = {name = name, leaves = {}, parts = {}, priority = true,
                                swing = swing_door(name, task.class, child)}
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
            if #selected == train.MAX_PARTS then break end
        end
    end
    return selected
end

-- Signs reuse the appearance of the lettering on the original vehicle.
local function sign(source, pose, scale, field, range)
    local color = ue.get(source, "TextRenderColor")
    local red, green, blue = ue.get(color, "R"), ue.get(color, "G"), ue.get(color, "B")
    local measured = type(red) == "number" and type(green) == "number" and type(blue) == "number"
    return {kind = "sign", pose = pose, field = field, range = range,
        -- The attached copy has unit scale, the original often has not.
        size = (tonumber(ue.get(source, "WorldSize")) or 16) * math.abs(scale and scale.x or 1),
        font = ue.get(source, "Font"), material = ue.get(source, "TextMaterial"), color = measured and {R = red, G = green, B = blue, A = 255}
            or {R = 255, G = 255, B = 255, A = 255},
        spacing = tonumber(ue.get(source, "HorizSpacingAdjust")) or 0,
        glyph_scale = tonumber(ue.get(source, "InvDefaultSize")),
        font_path = ue.path(ue.get(source, "Font")), material_path = ue.path(ue.get(source, "TextMaterial")),
        horizontal = tonumber(ue.get(source, "HorizontalAlignment")) or 1,
        vertical = tonumber(ue.get(source, "VerticalAlignment")) or 1}
end

local function lamp(source, pose, scale, name, ecs)
    local mesh = ue.get(source, "StaticMesh")
    if not ue.valid(mesh) then return nil end
    local material = ue.result(source, "GetMaterial", 0)
    if ue.class_name(material) == "MaterialInstanceDynamic" then material = ue.get(material, "Parent") end
    if not ue.valid(material) then
        material = name:find("Cone", 1, true) and ue.object("/Game/GlowMat/MM_GlowMat_Inst.MM_GlowMat_Inst") or nil
    end
    return {kind = "lamp", pose = pose, scale = scale or unit_scale, mesh = mesh, material = material,
        mesh_path = ue.path(mesh), material_path = ue.path(material),
        field = LAMPS[name:lower()], range = LAMP_RANGE,
        glow = ecs and name:find("obrysove", 1, true) and 5 or nil}
end

local function make_model(selected, part_for, class, swings)
    local extras = {}
    -- Lamps first: they are what the driver ahead or behind must see.
    for _, name in ipairs(LAMP_ORDER) do
        local source, pose, scale = part_for(name)
        if pose then extras[#extras + 1] = lamp(source, pose, scale, name, class == "BP_Train_Master_TM_NewOVRDRW_V2_C") end
    end
    -- Each value has its own surface: the order number in the right window,
    -- the destination on the board of the front door, and the car's own
    -- number on the front and inside.
    for _, item in ipairs({{"Poradove_cislo", "code", 28000}, {DESTINATION_BOARD .. "/TextRender", "destination", 28000},
        {"VEVC_front", "number", 10000}, {"VEVC_inside", "number", 2500}}) do
        local source, pose, scale = part_for(item[1])
        local swing = swings[(item[1]:match("^(.-)/") or ""):lower()]
        if pose then
            if swing and swing.hinge then pose = turned(pose, swing.hinge, -swing.turned) end
            local extra = sign(source, pose, scale, item[2], item[3])
            extra.swing = swing and swing.hinge and swing or nil
            extras[#extras + 1] = extra
        end
    end
    for _, definition in ipairs(LIGHTS) do
        local source, pose = part_for(definition[1])
        if pose then
            local color = ue.get(source, "LightColor")
            local red, green, blue = ue.get(color, "R"), ue.get(color, "G"), ue.get(color, "B")
            extras[#extras + 1] = {kind = "light", pose = pose, class = definition[2], field = definition[3],
                intensity = definition[4], range = definition[5],
                units = tonumber(ue.get(source, "IntensityUnits")), falloff = tonumber(ue.get(source, "LightFalloffExponent")),
                inverse_squared = ue.get(source, "bUseInverseSquaredFalloff"),
                source_radius = tonumber(ue.get(source, "SourceRadius")),
                color = type(red) == "number" and type(green) == "number" and type(blue) == "number"
                    and {R = red, G = green, B = blue, A = 255} or nil,
                use_temperature = ue.get(source, "bUseTemperature"), temperature = tonumber(ue.get(source, "Temperature")),
                profile = ue.get(source, "IESTexture"),
                profile_path = ue.path(ue.get(source, "IESTexture")), radius = tonumber(ue.get(source, "AttenuationRadius")),
                inner = tonumber(ue.get(source, "InnerConeAngle")), outer = tonumber(ue.get(source, "OuterConeAngle"))}
        end
    end
    local _, driver_pose = part_for("ridic")
    return {parts = selected, extras = extras, driver_pose = driver_pose}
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

-- A part of the game's own train as it was designed, for its settings.
function train.component(class, name)
    return ue.object((ASSETS[class] or ASSETS.BP_Train_8171_C) .. ":" .. name .. "_GEN_VARIABLE")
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
    local task = {nodes = {}, parts = {}, details = {}, doors = {}, swings = {}, class = class, cursor = 1, material_index = 1}
    blueprint_rows(task, ue.get(script, "RootNodes"), identity, 0, nil, true)
    for _, row in ipairs(task.nodes) do
        if row.key == "train" then task.anchor = template_pose(ue.get(row.node, "ComponentTemplate"), identity); break end
    end
    if not task.anchor then return nil end
    -- All that hangs beside the body, not on it, is the undercarriage.
    local lowered = {point = {x = 0, y = 0, z = -BODY_LIFT}, rotation = identity.rotation, scale = unit_scale}
    for _, row in ipairs(task.nodes) do
        if row.key ~= "train" then row.parent = lowered end
    end
    return task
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
            local detail = {component = component, pose = pose, scale = frame.scale}
            task.details[row.key] = task.details[row.key] or detail
            if row.door then task.details[row.door.name .. "/" .. row.key] = detail end
            blueprint_rows(task, ue.get(row.node, "ChildNodes"), frame, row.depth + 1, row.door)
            if row.key:find("door", 1, true) and row.depth < 8 then
                local child = ue.get(component, "ChildActorClass")
                local script = ue.get(child, "SimpleConstructionScript")
                if ue.valid(script) then
                    local door = nil
                    if row.key:find("door_double", 1, true) then
                        door = {name = row.key, leaves = {}, travel = door_travel(task.class)}
                    elseif row.key:find("front", 1, true) or row.key:find("back", 1, true)
                        or row.key:find("inner", 1, true) or row.key:find("interior", 1, true) then
                        door = {name = row.key, leaves = {}, parts = {}, priority = true,
                            swing = swing_door(row.key, task.class)}
                        task.swings[row.key] = door.swing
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
            if ue.valid(actor) and ue.key(ue.world(actor)) == target_world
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
        if not anchor or not assembled(actor, anchor) then
            worker.index, worker.task = worker.index + 1, nil
            return
        end
        if not worker.task then
            worker.task = {class = ue.class_name(actor) or "", actors = {}, seen = {}, parts = {}, swings = {}, actor_index = 1, material_index = 1}
            queue_actor(worker.task, actor, 0)
        end
        task = worker.task
        if not task.selected and not collect_parts(task, anchor) then return end
        part_for = function(name)
            local owner, child = actor, name:match("/(.+)$")
            if child then owner = ue.get(ue.get(actor, name:match("^(.-)/")), "ChildActor") end
            local component = ue.valid(owner) and ue.get(owner, child or name) or nil
            return component, ue.relative_pose(component, anchor), motion.point(ue.result(component, "K2_GetComponentScale"))
        end
    else
        if not worker.fallback then worker.fallback = start_blueprint(worker.class, worker.role) end
        task = worker.fallback
        if task then
            if not task.selected and not collect_blueprint(task) then return end
            part_for = function(name)
                local row = task.details[name:lower()]
                if row then return row.component, row.pose, row.scale end
            end
        end
    end
    if task then
        if not task.selected then task.selected = choose_parts(task.parts) end
        if #task.selected == 0 and actor then worker.index, worker.task = worker.index + 1, nil; return end
        local last = math.min(#task.selected, task.material_index + 5)
        for index = task.material_index, last do
            local part = task.selected[index]
            part.mesh_path = ue.path(part.mesh)
            part.materials = ue.valid(part.source) and materials(part.source, part.mesh) or {}
            part.source = nil
        end
        task.material_index = last + 1
        if last < #task.selected then return end
        if last > 0 then found = make_model(task.selected, part_for, worker.class, task.swings) end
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
    -- A standing car is not moved again, and passengers walk on its floor.
    ue.straighten(actor, pose)
    return {actor = actor, pose = pose, model = model, meshes = {}, extras = {}, odds = {}, swinging = {}, swung = {}, switched = {},
        mesh_count = 0, collision = false, details_at = 0}
end

local function set_actor_collision(actor, enabled)
    if not ue.valid(actor) then return end
    ue.call(actor, "SetActorEnableCollision", enabled)
    local component = ue.get(actor, "StaticMeshComponent")
    if ue.valid(component) then
        if enabled then
            -- The same setup as the body of a train of the game: a vehicle that
            -- blocks everything. Physics without queries (2) does not stop a
            -- walking character.
            ue.call(component, "SetCollisionObjectType", 6)
            ue.call(component, "SetCollisionResponseToAllChannels", 2)
        end
        ue.call(component, "SetCollisionEnabled", enabled and 3 or 0)
        ue.call(component, "SetGenerateOverlapEvents", false)
    end
end

function train.set_collisions(slot, enabled)
    if slot.collision == enabled then return end
    slot.collision = enabled
    -- The root has no shape and must stay without collision: a root that
    -- collides cannot be moved freely.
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
    local mesh = ue.asset(part.mesh, part.mesh_path)
    if not ue.valid(component) or not mesh or not ue.attach(actor, slot.actor, part.pose) then
        ue.destroy(actor)
        return false
    end
    ue.call(component, "SetCollisionEnabled", 0)
    ue.call(component, "SetGenerateOverlapEvents", false)
    ue.call(component, "SetLightingChannels", true, true, false) -- as the game's own trains
    local ok, assigned = ue.call(component, "SetStaticMesh", mesh)
    if not ok or assigned == false then
        ue.destroy(actor)
        return false
    end
    ue.call(actor, "SetActorScale3D", ue.xyz(part.scale))
    for _, item in ipairs(part.materials) do
        local material = ue.asset(item.material, item.path)
        if material then ue.call(component, "SetMaterial", item.slot, material) end
    end
    for _, switch in ipairs(part.switches or {}) do
        slot.switched[#slot.switched + 1] = {component = component, definition = switch}
        slot.details_at = 0
    end
    slot.meshes[index] = {actor = actor, visible = true, door = part.door and part or nil}
    slot.mesh_count = index
    if slot.collision == true then set_actor_collision(actor, true) end
    if part.swing then slot.swinging[#slot.swinging + 1] = {item = slot.meshes[index], part = part} end
    if part.door then slot.odds[#slot.odds + 1] = slot.meshes[index] end
    return true
end

function train.text(component, text)
    local ok, value = pcall(function() return FText(text) end)
    return ok and value ~= nil and ue.call(component, "SetText", value)
end

function train.czech_font(font)
    return ue.valid(font) and (ue.name(font) or ""):find("Fira", 1, true) ~= nil
end

-- The text with only the letters the Czech font of the signs has.
function train.legible(text)
    local drawable = {}
    for _, code in utf8.codes(text) do
        local letter = utf8.char(code)
        drawable[#drawable + 1] = CZECH_GLYPHS[code] and letter or PLAIN[letter] or ""
    end
    return table.concat(drawable)
end

-- Returns the atlas font that covers the text, and the text it can draw.
local function sign_font(text, preferred)
    if not utf8.len(text) then text = text:gsub("[\128-\255]", "") end
    local latin = true
    for _, code in utf8.codes(text) do latin = latin and code < 256 end
    if latin and train.czech_font(preferred) then return preferred, train.legible(text) end
    if latin then return preferred or ue.object(LATIN_FONT), text end
    return ue.object(CZECH_FONT), train.legible(text)
end

local function set_sign_text(component, text, definition)
    local original = ue.asset(definition.font, definition.font_path)
    local font, drawable = sign_font(text, original)
    if font then ue.call(component, "SetFont", font) end
    -- SetFont derives the glyph scale from the font; the signs of the game keep
    -- the scale they were authored with, which is up to three times larger.
    if definition.glyph_scale and original and font and ue.key(font) == ue.key(original) then
        pcall(function() component.InvDefaultSize = definition.glyph_scale end)
    end
    ue.call(component, "SetHorizSpacingAdjust", definition.spacing or 0)
    ue.call(component, "SetWorldSize", definition.size)
    return train.text(component, drawable)
end

function train.label(world, pose, text, definition)
    local actor = ue.spawn(world, "TextRenderActor", pose)
    if not actor then return nil end
    local component = ue.get(actor, "TextRender")
    if not ue.valid(component) or not set_sign_text(component, text, definition) then
        ue.destroy(actor)
        return nil
    end
    ue.call(component, "SetMobility", 2)
    -- FColor channels are bytes: 1 is almost black, not full intensity.
    ue.call(component, "SetTextRenderColor", definition.color)
    -- The Czech font has a material of its own; others share the plain one.
    local material = ue.asset(definition.material, definition.material_path)
    if material and (ue.name(ue.asset(definition.font, definition.font_path)) or ""):find("Fira", 1, true) then
        ue.call(component, "SetTextMaterial", material)
    end
    ue.call(component, "SetHorizontalAlignment", definition.horizontal)
    ue.call(component, "SetVerticalAlignment", definition.vertical)
    return {actor = actor, component = component, pose = pose, text = text, visible = true}
end

-- Several parameters of one slot share the instance.
local function instance_of(component, slot, material)
    if ue.class_name(material) == "MaterialInstanceDynamic" then return material end
    return ue.result(component, "CreateDynamicMaterialInstance", slot, material, FName("None"))
end

local function set_parameter(component, slot, material, name, value)
    local instance = instance_of(component, slot, material)
    if ue.valid(instance) then ue.call(instance, "SetScalarParameterValue", FName(name), value) end
end

local function add_extra(world, slot, definition, value)
    if definition.kind == "sign" then
        local label = train.label(world, slot.pose, value, definition)
        if not label then return nil end
        if ue.attach(label.actor, slot.actor, definition.pose) then
            return label
        end
        ue.destroy(label.actor)
        return nil
    end
    if definition.kind == "lamp" then
        local actor = ue.spawn(world, "StaticMeshActor", slot.pose)
        if not actor then return nil end
        local component = ue.get(actor, "StaticMeshComponent")
        local mesh = ue.asset(definition.mesh, definition.mesh_path)
        local material = ue.asset(definition.material, definition.material_path)
        if not ue.valid(component) or not mesh or not ue.attach(actor, slot.actor, definition.pose) then
            ue.destroy(actor)
            return nil
        end
        ue.call(component, "SetCollisionEnabled", 0)
        ue.call(component, "SetGenerateOverlapEvents", false)
        ue.call(component, "SetCastShadow", false)
        ue.call(component, "SetStaticMesh", mesh)
        ue.call(actor, "SetActorScale3D", ue.xyz(definition.scale))
        if material then
            if definition.glow then set_parameter(component, 0, material, "svitivost_0_5", definition.glow)
            else ue.call(component, "SetMaterial", 0, material) end
        end
        return {actor = actor, component = component, visible = true}
    end
    local actor = ue.spawn(world, definition.class, slot.pose)
    if not actor then return nil end
    local light = ue.get(actor, "LightComponent")
    if not ue.valid(light) or not ue.attach(actor, slot.actor, definition.pose) then
        ue.destroy(actor)
        return nil
    end
    ue.call(light, "SetCastShadows", false)
    if definition.units then ue.call(light, "SetIntensityUnits", definition.units) end
    if type(definition.inverse_squared) == "boolean" then
        ue.call(light, "SetUseInverseSquaredFalloff", definition.inverse_squared)
    end
    if definition.falloff then ue.call(light, "SetLightFalloffExponent", definition.falloff) end
    if definition.source_radius then ue.call(light, "SetSourceRadius", definition.source_radius) end
    if definition.color then ue.call(light, "SetLightFColor", definition.color) end
    if definition.use_temperature == true and definition.temperature then
        ue.call(light, "SetUseTemperature", true)
        ue.call(light, "SetTemperature", definition.temperature)
    end
    local profile = ue.asset(definition.profile, definition.profile_path)
    if profile then ue.call(light, "SetIESTexture", profile) end
    if definition.radius then ue.call(light, "SetAttenuationRadius", definition.radius) end
    if definition.inner then ue.call(light, "SetInnerConeAngle", definition.inner) end
    if definition.outer then ue.call(light, "SetOuterConeAngle", definition.outer) end
    ue.call(light, "SetIntensity", definition.intensity)
    return {actor = actor, component = light, visible = true}
end

local function apply_switch(item, lit)
    local definition = item.definition
    if definition.parameter then
        if not ue.valid(item.instance) then
            item.instance = instance_of(item.component, definition.slot, ue.result(item.component, "GetMaterial", definition.slot))
        end
        return ue.valid(item.instance)
            and ue.call(item.instance, "SetScalarParameterValue", FName(definition.parameter), lit and 1 or 0)
    end
    local material = ue.object(lit and definition.on or definition.off)
    return material ~= nil and ue.call(item.component, "SetMaterial", definition.slot, material)
end

local function swing_to(slot, item, pose, swing)
    local amount = slot.swung[swing.name] or 0
    if (item.open or 0) == amount then return end
    local eased = amount * amount * (3 - 2 * amount)
    ue.move_inside(item, turned(pose, swing.hinge, swing.angle * eased))
    item.open = amount
end

local function swing_doors(slot, open, dt)
    for _, name in ipairs(SWING_NAMES) do
        local old = slot.swung[name] or 0
        local target = open[name] and 1 or 0
        if old ~= target then slot.swung[name] = math.max(old - dt / SWING_MS, math.min(old + dt / SWING_MS, target)) end
    end
    for _, row in ipairs(slot.swinging) do
        if row.item.visible then swing_to(slot, row.item, row.part.pose, row.part.swing) end
    end
    for index, definition in ipairs(slot.model.extras) do
        local item = definition.swing and slot.extras[index]
        if item and item.visible then swing_to(slot, item, definition.pose, definition.swing) end
    end
end

-- Doors move every frame. Lamps, lights and signs are compared a few times a
-- second, which nobody sees and which matters with dozens of trains.
function train.update_details(world, slot, details, distance, light, now, dt, budget)
    for _, door in ipairs(slot.odds) do
        if door.visible then
            local part = door.door
            local target = details[part.door] == true and 1 or 0
            -- A car that comes into sight with its doors open does not open them now.
            local old = door.open or target
            local amount = math.max(old - dt / SLIDE_MS, math.min(old + dt / SLIDE_MS, target))
            if amount ~= (door.open or 0) then
                local point = part.pose.point
                local eased = slide(amount)
                ue.call(door.actor, "K2_SetActorRelativeLocation", {X = point.x + part.travel * eased, Y = point.y, Z = point.z}, false, {}, true)
            end
            door.open = amount -- also a closed one, or its first opening would be a jump
        end
    end
    swing_doors(slot, details.open_doors or {}, dt)
    if now < slot.details_at then return budget end
    local waiting = false
    for _, item in ipairs(slot.switched) do
        local lit = details[item.definition.field] == true
        if item.lit ~= lit and apply_switch(item, lit) then item.lit = lit end
    end
    for index, definition in ipairs(slot.model.extras) do
        local value, item = details[definition.field], slot.extras[index]
        local range = definition.range * (item and item.visible and 1.1 or 1)
        local visible = distance < range * range
        if definition.kind == "sign" then visible = visible and type(value) == "string" and value ~= ""
        else visible = visible and value == true and (light or definition.kind ~= "light") end
        if visible and item == nil then
            if budget > 0 then
                item = add_extra(world, slot, definition, value)
                -- A failed spawn should be retried on a later frame, not latched
                -- as a permanent missing sign or light.
                slot.extras[index] = item
                budget = budget - 1
            else waiting = true end
        end
        if item then
            if visible and definition.kind == "sign" and value ~= item.text
                and set_sign_text(item.component, value, definition) then
                item.text = value
            end
            if definition.kind == "light" and item.visible ~= visible then
                ue.call(item.component, "SetVisibility", visible, false)
            end
            show(item, visible)
        end
    end
    slot.details_at = waiting and now or now + 60 + slot.mesh_count % 8 * 5
    return budget
end

return train
