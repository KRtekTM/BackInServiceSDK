local ue = require("ghost_unreal")
local mushroom = {}

-- The game has neither a mushroom nor a pack basket, so both are shaped here and
-- dressed in the pictures of static/mushroom (made by _analysis/build_mushroom.py).
-- The mushroom stands on z = 0 and is as tall as a person.
local MATERIAL = "/Game/60sLivingRoom/Materials/M_Master.M_Master"
local SPARE_MATERIAL = "/Game/Electrical_Boxes_PBR/Materials/BaseMaterial.BaseMaterial"
local NAMES = {[MATERIAL] = {"base_color", "Normal", "OccRoughMetal"},
    [SPARE_MATERIAL] = {"Base Color", "Normal", "OcclusionRoughnessMetallic"}}
local IDENTITY = {Rotation = {X = 0, Y = 0, Z = 0, W = 1}, Translation = {X = 0, Y = 0, Z = 0}, Scale3D = {X = 1, Y = 1, Z = 1}}
mushroom.HEIGHT = 173
local SITTING_SCALE = 0.7   -- the cap has to fit into a cab
local VEHICLE_SPEED, FULL_SPEED = 900, 375
local SMOOTHING_MS = 110
local CROUCHING_SCALE, CROUCH_MS = 0.55, 240   -- a crouched one squats and gets wider

-- Bands of the pictures, from 0 at the top to 1.
local function band(first, last) return {(first + 5) / 1024, (last - 5) / 1024} end
local CAP, PORES, STEM = band(0, 470), band(490, 640), band(660, 1024)
local WEAVE, RIM, STRAP = band(0, 800), band(816, 900), band(916, 1024)

-- Radius and height of points on the outline, joined by a smooth curve.
local STEM_LINE = {{0.1, 0}, {15, 0.4}, {23, 5}, {26.5, 16}, {25.5, 30}, {21.5, 50}, {18, 74}, {16.5, 97}, {17, 112}, {20, 121}}
local PORES_LINE = {{14, 119}, {27, 113.5}, {41, 110.5}, {49, 112}, {53, 116.5}}
local CAP_LINE = {{53, 116.5}, {56.2, 121.5}, {56.5, 129}, {52.5, 141}, {44, 153}, {31, 163.5}, {16, 170.5}, {0.1, 173}}

local function curve(line, amount)
    local place = amount * (#line - 1)
    local index = math.min(#line - 2, math.floor(place)) + 1
    local t = place - index + 1
    local a, b, c, d = line[index - 1] or line[index], line[index], line[index + 1], line[index + 2] or line[index + 1]
    local out = {}
    for axis = 1, #b do
        out[axis] = 0.5 * (2 * b[axis] + (c[axis] - a[axis]) * t + (2 * a[axis] - 5 * b[axis] + 4 * c[axis] - d[axis]) * t * t
            + (3 * b[axis] - a[axis] - 3 * c[axis] + d[axis]) * t * t * t)
    end
    return out
end

local function builder()
    return {vertices = {}, normals = {}, uvs = {}, tangents = {}, triangles = {}}
end

local function minus(a, b) return {a[1] - b[1], a[2] - b[2], a[3] - b[3]} end
local function cross(a, b)
    return {a[2] * b[3] - a[3] * b[2], a[3] * b[1] - a[1] * b[3], a[1] * b[2] - a[2] * b[1]}
end
local function dot(a, b) return a[1] * b[1] + a[2] * b[2] + a[3] * b[3] end
local function unit(a)
    local length = math.sqrt(dot(a, a))
    return length > 1e-9 and {a[1] / length, a[2] / length, a[3] / length} or {0, 0, 1}
end

local piecemeal   -- the shape is made a row at a time, see mushroom.work

-- A sheet of rows and columns of points; ``point(row, column)``, both from 0 to
-- 1, gives x, y, z, u, v. The outer side is where columns run to the left while
-- rows run up. ``round`` sheets close into a tube.
function mushroom.sheet(mesh, rows, columns, round, point)
    local grid, first = {}, #mesh.vertices
    for i = 0, rows do
        if piecemeal then coroutine.yield() end
        grid[i] = {}
        for j = 0, columns do
            local x, y, z, u, v = point(i / rows, j / columns)
            grid[i][j] = {x, y, z, u, v}
        end
    end
    for i = 0, rows do
        for j = 0, columns do
            local here = grid[i][j]
            local left, right = grid[i][j - 1] or round and grid[i][columns - 1] or here, grid[i][j + 1] or round and grid[i][1] or here
            local low, high = grid[i - 1] and grid[i - 1][j] or here, grid[i + 1] and grid[i + 1][j] or here
            local along, up = minus(right, left), minus(high, low)
            local normal = unit(cross(along, up))
            -- Directions in which the picture runs to the right and down.
            local by_column = math.abs(grid[0][columns][4] - grid[0][0][4]) > math.abs(grid[rows][0][4] - grid[0][0][4])
            local function sign(value) return value < 0 and -1 or 1 end
            local right_way, down_way
            if by_column then
                right_way = grid[0][columns][4] < grid[0][0][4] and minus({0, 0, 0}, along) or along
                down_way = {up[1] * sign(grid[rows][0][5] - grid[0][0][5]), up[2] * sign(grid[rows][0][5] - grid[0][0][5]), up[3] * sign(grid[rows][0][5] - grid[0][0][5])}
            else
                right_way = grid[rows][0][4] < grid[0][0][4] and minus({0, 0, 0}, up) or up
                local s = sign((grid[i][math.min(columns, j + 1)][5]) - grid[i][math.max(0, j - 1)][5])
                down_way = {along[1] * s, along[2] * s, along[3] * s}
            end
            local tangent = unit(right_way)
            local index = #mesh.vertices + 1
            mesh.vertices[index] = {X = here[1], Y = here[2], Z = here[3]}
            mesh.normals[index] = {X = normal[1], Y = normal[2], Z = normal[3]}
            mesh.uvs[index] = {X = here[4], Y = here[5]}
            mesh.tangents[index] = {TangentX = {X = tangent[1], Y = tangent[2], Z = tangent[3]},
                bFlipTangentY = dot(cross(normal, tangent), down_way) < 0}
        end
    end
    local list, wide = mesh.triangles, columns + 1
    for i = 0, rows - 1 do
        for j = 0, columns - 1 do
            local a, b = first + i * wide + j, first + i * wide + j + 1
            local n = #list
            list[n + 1], list[n + 2], list[n + 3] = a, a + wide, b
            list[n + 4], list[n + 5], list[n + 6] = b, a + wide, b + wide
        end
    end
    return mesh
end

-- One mushroom. ``place`` moves its points, ``seed`` gives it its own shape and
-- ``detail`` has the rows of the stem, of the pores and of the cap, and columns.
local function grow(mesh, detail, seed, place)
    local bend, lean = 3.5 * math.sin(seed * 1.7), 2.5 * math.cos(seed * 2.3)
    local function outline(line, picture, top_first, uneven)
        return function(row, column)
            local at = curve(line, row)
            local angle = 2 * math.pi * column
            local wave = 1 + uneven * (math.sin(2 * angle + seed) + 0.7 * math.sin(3 * angle + 2.1 * seed) + 0.35 * math.sin(7 * angle + seed))
            local r, z = at[1] * wave, at[2]
            if uneven > 0.014 then z = z + 1.3 * math.sin(3 * angle + seed) * at[1] / 56 end
            local s = math.sin(z / 173 * math.pi)
            local v = picture[1] + (picture[2] - picture[1]) * (top_first and 1 - row or row)
            local x, y, high = place(r * math.cos(angle) + bend * s, r * math.sin(angle) + lean * s, z)
            return x, y, high, -column, v
        end
    end
    mushroom.sheet(mesh, detail[1], detail[4], true, outline(STEM_LINE, STEM, true, 0.013))
    mushroom.sheet(mesh, detail[2], detail[4], true, outline(PORES_LINE, PORES, true, 0.02))
    mushroom.sheet(mesh, detail[3], detail[4], true, outline(CAP_LINE, CAP, true, 0.02))
    return mesh
end

function mushroom.shape()
    return grow(builder(), {22, 9, 26, 44}, 1, function(x, y, z) return x, y, z end)
end

-- The basket stands on z = 0 and leans with its flat side (x = 0) on the back of
-- its owner, who looks along -X.
local TALL, RIM_CM = 47, 1.7
local function half(z)
    local amount = z / TALL
    return 12.5 + 8.5 * amount ^ 0.8, 9.5 + 6.5 * amount ^ 0.8
end

local function edge(angle, z, thinner)
    local wide, deep = half(z)
    local c, s = math.cos(angle), math.sin(angle)
    local x = (c < 0 and -1 or 1) * math.abs(c) ^ 0.75
    local y = (s < 0 and -1 or 1) * math.abs(s) ^ 0.75
    return deep + x * (deep - thinner), y * (wide - thinner)
end

local function ring(mesh, z, radius, repeats, columns)
    -- Rows go around the basket, columns around the withe.
    mushroom.sheet(mesh, 40, columns, true, function(row, column)
        local angle, around = -2 * math.pi * row, 2 * math.pi * column
        local x, y = edge(angle, z, 0)
        local ahead_x, ahead_y = edge(angle + 0.02, z, 0)
        local along = unit({ahead_x - x, ahead_y - y, 0})
        local out = radius * math.cos(around)
        return x + along[2] * out, y - along[1] * out, z + radius * math.sin(around),
            row * repeats, RIM[1] + (RIM[2] - RIM[1]) * math.abs(2 * column - 1)
    end)
end

-- Over the shoulder and under the arm back to the basket.
local STRAP_LINE = {{-1, 44, 9.5}, {-4, 53.5, 10}, {-9, 60.5, 10.5}, {-14.5, 62.5, 11}, {-20.5, 61.5, 11.5}, {-27, 54.5, 12}, {-31.8, 44, 12.5}, {-34, 32, 13},
    {-34, 19, 14.5}, {-31.5, 9, 17.5}, {-23, 3.5, 20.5}, {-11.5, 2.5, 21}, {-2.5, 3.5, 17.5}, {1.5, 3.5, 12}}
local function strap(mesh, side)
    mushroom.sheet(mesh, 30, 10, true, function(row, column)
        local at, ahead, back = curve(STRAP_LINE, row), curve(STRAP_LINE, math.min(1, row + 0.01)), curve(STRAP_LINE, math.max(0, row - 0.01))
        local along = unit({ahead[1] - back[1], 0, ahead[2] - back[2]})
        local around = -2 * math.pi * column * side
        local flat, thick = 2.2 * math.cos(around), 0.45 * math.sin(around)
        thick = thick - 0.3 * flat * side   -- a shoulder falls away to the side
        return at[1] + along[3] * thick, side * at[3] + flat, at[2] - along[1] * thick,
            row * 2, STRAP[1] + (STRAP[2] - STRAP[1]) * math.abs(2 * column - 1)
    end)
end

function mushroom.basket_shape()
    local mesh = builder()
    local function wall(from, to, thinner, inside)
        mushroom.sheet(mesh, inside and 4 or 12, 44, true, function(row, column)
            local z = from + (to - from) * row
            local x, y = edge(2 * math.pi * column, z, thinner)
            return x, y, z, -2 * column, WEAVE[2] - (WEAVE[2] - WEAVE[1]) * z / TALL
        end)
    end
    local function floor(z, up)
        mushroom.sheet(mesh, 2, 28, true, function(row, column)
            local x, y = edge(2 * math.pi * column, z, 0.5)
            local _, deep = half(z)
            local part = up and math.max(0.01, 1 - row) or math.max(0.01, row)
            return deep + (x - deep) * part, y * part, z, -column, WEAVE[1] + 0.3 * part
        end)
    end
    wall(0, TALL, 0)
    wall(TALL, TALL - 12, 1.2, true)
    floor(0, false)
    floor(TALL - 8, true)
    ring(mesh, 1.2, 1.3, 2, 8)
    ring(mesh, TALL * 0.62, 0.9, 3, 8)
    ring(mesh, TALL, RIM_CM, 2, 10)
    strap(mesh, 1)
    strap(mesh, -1)
    return mesh
end

-- The harvest: small mushrooms heaped above the rim, half of them in each mesh.
local HARVEST = 30
function mushroom.harvest_shape(part)
    local mesh = builder()
    for index = part, HARVEST, 2 do
        local far = math.sqrt((index - 0.5) / HARVEST)
        local turn = index * 2.39996
        local function random(n) return (math.sin(index * 12.9898 + n * 78.233) * 43758.5453) % 1 end
        local size = 0.072 + 0.03 * random(1)
        local z0 = TALL - 11 + 7.5 * (1 - far * far) + 3 * random(2)
        local wide, deep = half(math.min(z0, TALL))   -- the stems stay inside the walls
        local x0, y0 = deep + (deep - 4.5) * far * math.cos(turn), (wide - 4.5) * far * math.sin(turn)
        local tilt = math.rad(38 * far + 30 * (random(3) - 0.4))
        local heading = turn + (random(4) - 0.5)
        local c, s, ch, sh = math.cos(tilt), math.sin(tilt), math.cos(heading), math.sin(heading)
        grow(mesh, {4, 2, 7, 13}, index, function(x, y, z)
            x, y, z = x * size, y * size, z * size
            local out, high = x * c + z * s, z * c - x * s
            return x0 + out * ch - y * sh, y0 + out * sh + y * ch, z0 + high
        end)
    end
    return mesh
end

local shapes, dressed, undressed = {}, {}, {}
local function shape_of(name)
    shapes[name] = shapes[name] or (name == "mushroom" and mushroom.shape() or name == "basket" and mushroom.basket_shape()
        or mushroom.harvest_shape(name == "harvest1" and 1 or 2))
    return shapes[name]
end

-- Everything that takes long is done in small pieces, one in a frame: first the
-- shapes, then the pictures of the models that are already standing.
local SHAPES, SHAPING_S = {"basket", "harvest1", "harvest2", "mushroom"}, 0.002
local shaping
function mushroom.ready(name) return shapes[name] ~= nil end

local function shape_a_while()
    if not shaping then
        for _, name in ipairs(SHAPES) do
            if not shapes[name] then
                shaping = coroutine.create(function() shape_of(name) end)
                break
            end
        end
        if not shaping then return end
    end
    local ends = os.clock() + SHAPING_S
    piecemeal = true
    repeat
        local going = coroutine.resume(shaping)
        if not going or coroutine.status(shaping) == "dead" then
            shaping = nil
            break
        end
    until os.clock() > ends
    piecemeal = false
end

function mushroom.picture(world, path)
    local library = ue.object("/Script/Engine.Default__KismetRenderingLibrary")
    if not library or type(path) ~= "string" or path == "" then return nil end
    local texture = ue.result(library, "ImportFileAsTexture2D", world, path)
    return ue.valid(texture) and texture or nil
end

local function material_now(now)
    for _, path in ipairs({MATERIAL, SPARE_MATERIAL}) do
        local found = ue.object(path)
        if found then return found, NAMES[path] end
    end
    if now >= (mushroom.retry or 0) then
        mushroom.retry = now + 5000
        if LoadAsset then pcall(LoadAsset, (MATERIAL:match("^[^.]+"))) end
    end
end

function mushroom.reset()
    mushroom.retry, dressed, undressed = nil, {}, {}
end

function mushroom.work(world)
    local job = undressed[1]
    if not job then return shape_a_while() end
    local material = ue.name(job.actor) == job.name and ue.valid(job.component)
        and ue.result(job.component, "GetMaterial", job.section)
    local texture = ue.valid(material) and mushroom.picture(world, job.pictures[1])
    if texture then
        ue.call(material, "SetTextureParameterValue", FName(job.names[1]), texture)
        table.remove(job.pictures, 1)
        table.remove(job.names, 1)
    end
    if not texture or #job.pictures == 0 then table.remove(undressed, 1) end
end

-- The material of another model that is still there; the pictures stay in memory
-- only as long as a model wears them.
local function worn(kind)
    local kept, found = {}, nil
    for _, other in ipairs(dressed) do
        if ue.name(other.actor) == other.name and ue.valid(other.component) then
            kept[#kept + 1] = other
            if not found and other.kind == kind then
                local material = ue.result(other.component, "GetMaterial", other.section)
                found = ue.valid(material) and material or nil
            end
        end
    end
    dressed = kept
    return found
end

-- ``kind`` is a set of pictures: "mushroom", "basket", or "boxes" of the fireworks.
local function dress(world, look, actor, component, section, kind, now)
    local material = worn(kind)
    if material then
        if not ue.call(component, "SetMaterial", section, material) then return false end
    else
        local parent, names = material_now(now)
        if not parent then return false end
        local color = mushroom.picture(world, look[kind])
        if not color then return false end
        material = ue.result(component, "CreateDynamicMaterialInstance", section, parent, FName("None"))
        if not ue.valid(material) then return false end
        ue.call(material, "SetTextureParameterValue", FName(names[1]), color)
        undressed[#undressed + 1] = {actor = actor, name = ue.name(actor), component = component, section = section,
            pictures = {look[kind .. "_normal"], look[kind .. "_orm"]}, names = {names[2], names[3]}}
    end
    dressed[#dressed + 1] = {actor = actor, name = ue.name(actor), component = component, section = section, kind = kind}
    return true
end

local function add_section(component, index, mesh)
    return ue.call(component, "CreateMeshSection_LinearColor", index, mesh.vertices, mesh.triangles, mesh.normals, mesh.uvs, {}, {}, {}, {},
        mesh.tangents, false, false)
end

-- An empty model; ``mushroom.add`` gives it its parts.
function mushroom.empty(world, pose)
    local kind = ue.object("/Script/ProceduralMeshComponent.ProceduralMeshComponent")
    local actor = kind and ue.spawn(world, "StaticMeshActor", pose)
    if not actor then return nil end
    ue.call(ue.get(actor, "RootComponent"), "SetMobility", 2)
    local component = ue.result(actor, "AddComponentByClass", kind, false, IDENTITY, false)
    if not ue.valid(component) then
        ue.destroy(actor)
        return nil
    end
    ue.call(component, "SetCollisionEnabled", 0)
    ue.call(component, "SetReceivesDecals", false)
    return actor, component
end

function mushroom.add(world, look, actor, component, section, name, now)
    return mushroom.put_on(world, look, actor, component, section, shape_of(name), name == "basket" and "basket" or "mushroom", now)
end

-- Any other shape made in the same way.
function mushroom.put_on(world, look, actor, component, section, mesh, kind, now)
    return add_section(component, section, mesh) and dress(world, look, actor, component, section, kind, now)
end

-- The same interface as ghost_avatar: a figure standing at the feet of a player.
function mushroom.create(world, look, pose, parent, seat, now, to_component)
    if type(look) ~= "table" then return nil end
    local actor, component = mushroom.empty(world, pose)
    if not actor then return nil end
    if not mushroom.add(world, look, actor, component, 0, "mushroom", now)
        or parent and not ue.attach(actor, parent, seat, to_component) then
        ue.destroy(actor)
        return nil
    end
    return {actor = actor, component = component, pose = pose, parent = parent and ue.key(parent), speed = 0, step = 0, mushroom = true}
end

function mushroom.squat(item, sitting, crouching, dt)
    local low, step = item.low or 0, dt / CROUCH_MS
    low = crouching and math.min(1, low + step) or math.max(0, low - step)
    if item.sitting == sitting and item.low == low then return end
    item.sitting, item.low = sitting, low
    local size = sitting and SITTING_SCALE or 1
    local wide = size * (1 + 0.12 * low)
    ue.call(item.component, "SetRelativeScale3D", {X = wide, Y = wide, Z = size * (1 - (1 - CROUCHING_SCALE) * low)})
end

-- It has no legs, so it waddles and hops along.
function mushroom.animate(item, point, sitting, still, dt, _, crouching)
    mushroom.squat(item, sitting, crouching and not sitting, dt)
    local last, speed = item.last_point, 0
    if last and dt > 0 and not still then
        speed = math.sqrt((point.x - last.x) ^ 2 + (point.y - last.y) ^ 2) * 1000 / dt
        if speed > VEHICLE_SPEED then speed = 0 end
    end
    if dt > 0 or not last then item.last_point = point end
    item.speed = item.speed + (math.min(speed, FULL_SPEED) - item.speed) * (1 - math.exp(-dt / SMOOTHING_MS))
    if item.speed < 4 then
        if item.moved then
            item.moved = false
            ue.call(item.component, "K2_SetRelativeLocationAndRotation", {X = 0, Y = 0, Z = 0}, {Pitch = 0, Yaw = 0, Roll = 0}, false, {}, true)
        end
        return
    end
    item.moved = true
    item.step = (item.step + dt / 1000 * (3.2 + item.speed / 60)) % (2 * math.pi)
    local much = math.min(1, item.speed / 150)
    ue.call(item.component, "K2_SetRelativeLocationAndRotation", {X = 0, Y = 0, Z = 5 * much * math.abs(math.sin(item.step))},
        {Pitch = 6 * much * math.sin(item.step), Yaw = 0, Roll = 2 * much * math.sin(2 * item.step)}, false, {}, true)
end

mushroom.reset()
return mushroom
