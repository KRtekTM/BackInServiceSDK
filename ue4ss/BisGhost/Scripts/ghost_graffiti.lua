local decode = require("ghost_json")
local ue = require("ghost_unreal")
local motion = require("ghost_motion")
local ride = require("ghost_ride")
local can = require("ghost_can")
local window = require("ghost_window")
local wall = require("brno_wall")
local graffiti = {}

-- Paintings of all players on walls and trains. The SDK draws the pictures and
-- lists them in a file, the feed only says when that file has changed. The
-- game's own graffiti material lets the concrete show through the paint.
local MATERIALS = {
    "/Game/ASSETS/Hostivar/Materials/Graffiti/MI_Grafitti_DH_Decal2.MI_Grafitti_DH_Decal2",
    "/Game/Subway_Tunnel/Materials/Decals/MI_Grafitti_10a.MI_Grafitti_10a",
}
local HEIGHT_CM = 70
local PICTURE_HEIGHT = 256
-- Walls of a tunnel are curved, sides of a car thin. What stops the player at a
-- pillar of a station is a plain box around its rail too, and the wall that is
-- seen lies up to 25 cm behind it: so the paint reaches deeper there.
local WALL_DEPTH_CM, WALL_INTO_CM, TRAIN_DEPTH_CM = 22, 8, 6
local DRAW_CM, KEEP_CM = 25000, 30000
local CHECKS_PER_FRAME = 6
local OVERLAP_CM = 300
local GLASS_CM, GLASS_AGAIN_MS = 6000, 2000   -- from where one sees through a window
graffiti.SPRAY_MS = 5000                      -- how long one painting takes to spray
graffiti.WRITE_MS = 2200                      -- and a tag to write with the marker
local path, revision, pieces, order, cursor, next_read, next_load

function graffiti.reset()
    -- The components belong to the old world, which destroys them itself.
    revision, pieces, order, cursor, next_read, next_load = nil, {}, {}, 1, 0, 0
    window.reset()
    wall.reset()
end

function graffiti.setup(feed_path)
    path = feed_path:gsub("[^/\\]+$", "") .. "graffiti.json"
end

local function wipe(piece)
    if ue.valid(piece.decal) then ue.call(piece.decal, "K2_DestroyComponent", piece.decal) end
    for _, item in ipairs(piece.sheets or {}) do ue.destroy(item.actor) end
    piece.decal, piece.material, piece.sheets, piece.glazed, piece.glass_at, piece.deep = nil, nil, nil, nil, nil, nil
end

function graffiti.release()
    for _, piece in pairs(pieces) do wipe(piece) end
    graffiti.reset()
end

local function number(value, limit)
    return type(value) == "number" and value == value and math.abs(value) <= limit
end

-- The sheets on the windows lie on top of each other in the order of painting,
-- which is the order of the list and so the same for everybody.
local function layer_of(piece)
    local layer = 0
    for _, older in ipairs(order) do
        if older.car == piece.car and older.with == piece.with
            and motion.distance_squared(older.place.point, piece.place.point) < OVERLAP_CM ^ 2 then
            layer = math.max(layer, older.layer + 1)
        end
    end
    return layer
end

local function read(now)
    local file = io.open(path, "rb")
    local raw = file and file:read("*a")
    if file then file:close() end
    local ok, list = pcall(decode, raw or "")
    if not ok or type(list) ~= "table" or type(list.pieces) ~= "table" then return end
    local seen, fresh = {}, {}
    order = {}
    for _, item in ipairs(list.pieces) do
        local at = item.at
        if type(item.id) == "number" and type(item.image) == "string" and number(item.width, 4096) and type(at) == "table"
            and number(at[1], 1e7) and number(at[2], 1e7) and number(at[3], 1e7)
            and number(at[4], 360) and number(at[5], 360) and number(at[6], 360) then
            local piece = pieces[item.id]
            if not piece then
                piece = {id = item.id, key = tostring(item.id):gsub("%.0$", ""), stages = tonumber(item.stages) or 1, by = item.player_id, image = item.image, width = item.width, height = number(item.height, 500) and item.height or HEIGHT_CM, world_id = item.world_id, with = item.with, car = item.car,
                    place = {point = {x = at[1], y = at[2], z = at[3]}, rotation = {pitch = at[4], yaw = at[5], roll = at[6]}}}
            end
            piece.layer = piece.layer or (piece.car or wall.here(piece.place.point)) and layer_of(piece) or 0
            fresh[item.id], seen[item.id] = piece, true
            order[#order + 1] = piece
        end
    end
    for id, piece in pairs(pieces) do if not seen[id] then wipe(piece) end end
    pieces, revision = fresh, list.revision
end

-- A painting in Brno with nothing to see behind it, made by an older version: it hangs nowhere,
-- so it is not shown and nobody has to wash it.
local function void(piece)
    if piece.void == nil then
        piece.void = not piece.car and wall.unseen(piece.place, piece.height / 2 * piece.width / PICTURE_HEIGHT, piece.height)
    end
    return piece.void == true
end

-- What this player has painted and can be seen, the oldest first.
function graffiti.of(player_id)
    local list = {}
    for _, piece in ipairs(order) do if piece.by == player_id and not void(piece) then list[#list + 1] = piece end end
    return list
end

-- The rotation of a decal on a surface: it looks into the wall, and the game's
-- pictures lie on their side in it. ``up`` is where the top of the letters goes.
function graffiti.rotation(normal, up)
    local fx, fy, fz = -normal.x, -normal.y, -normal.z
    local along = up.x * fx + up.y * fy + up.z * fz
    local ux, uy, uz = up.x - along * fx, up.y - along * fy, up.z - along * fz
    local length = math.sqrt(ux * ux + uy * uy + uz * uz)
    if length < 1e-3 then return nil end
    ux, uy, uz = ux / length, uy / length, uz / length
    -- Axes of the decal: X into the wall, Y down, Z to the right.
    local rx, ry, rz = uy * fz - uz * fy, uz * fx - ux * fz, ux * fy - uy * fx
    local flat = math.sqrt(fx * fx + fy * fy)
    local yaw = flat > 1e-4 and math.atan(fy, fx) or 0
    local sy_x, sy_y = -math.sin(yaw), math.cos(yaw)
    return {pitch = math.deg(math.atan(fz, flat)), yaw = math.deg(yaw),
        roll = math.deg(math.atan(rx * sy_x + ry * sy_y, -ux * sy_x - uy * sy_y))}
end

local function material(now)
    for _, name in ipairs(MATERIALS) do
        local found = ue.object(name)
        if found then return found end
    end
    if now >= next_load then
        next_load = now + 5000
        if LoadAsset then pcall(LoadAsset, (MATERIALS[2]:match("^[^.]+"))) end
    end
end

-- Many paintings of one player share one picture.
local function picture(world, piece, stage)
    for _, other in ipairs(order) do
        if other.image == piece.image and other.stage == stage and ue.valid(other.decal) and ue.valid(other.material) then
            local texture = ue.result(other.material, "K2_GetTextureParameterValue", FName("Albedo Texture"))
            if ue.valid(texture) then return texture end
        end
    end
    return can.picture(world, stage == piece.stages and piece.image or (piece.image:gsub("%.png$", "-" .. stage .. ".png")))
end

local function show(world, piece, stage, body, now)
    local statics, base = ue.object("/Script/Engine.Default__GameplayStatics"), material(now)
    if not statics or not base or now < (piece.retry or 0) then return end
    piece.retry = now + 2000
    local texture = picture(world, piece, stage)
    if not texture then return end
    local half = piece.height / 2 * piece.width / PICTURE_HEIGHT
    local size = {X = piece.car and TRAIN_DEPTH_CM or WALL_DEPTH_CM, Y = piece.height / 2, Z = half}
    local place = piece.place
    local decal
    if piece.car then
        decal = ue.result(statics, "SpawnDecalAttached", base, size, body, FName("None"), ue.xyz(place.point), ue.pyr(place.rotation), 0, 0)
    else
        local middle = WALL_INTO_CM
        -- In Brno what is seen can lie deeper: the decal then reaches as far behind it as elsewhere.
        piece.deep = wall.depth(place, half, piece.height)
        if piece.deep then size.X, middle = piece.deep / 2 + wall.BEFORE_CM, piece.deep / 2 end
        local p, into = place.point, ue.rotate(ue.quaternion(place.rotation), {x = middle, y = 0, z = 0})
        decal = ue.result(statics, "SpawnDecalAtLocation", world, base, size, {X = p.x + into.x, Y = p.y + into.y, Z = p.z + into.z}, ue.pyr(place.rotation), 0)
    end
    if not ue.valid(decal) then return end
    piece.decal, piece.body = decal, body and ue.key(body)
    -- The newer paint covers the older one; the numbers only grow.
    ue.call(decal, "SetSortOrder", piece.id % 2 ^ 30 // 1 | 0)
    piece.material = ue.result(decal, "CreateDynamicMaterialInstance")
    ue.call(piece.material, "SetTextureParameterValue", FName("Albedo Texture"), texture)
    ue.call(piece.material, "SetScalarParameterValue", FName("Damage Opacity Power"), 0.6)
    ue.call(piece.material, "SetScalarParameterValue", FName("Opacity Multi"), 1)
    piece.stage = stage
end

-- Paint on the windows. The leaves of the doors wait until they are closed.
local function glaze(world, piece, pose, body, look, now)
    piece.glass_at = now + GLASS_AGAIN_MS
    local texture = ue.result(piece.material, "K2_GetTextureParameterValue", FName("Albedo Texture"))
    if type(look) ~= "table" or not ue.valid(texture) then return end
    local half = piece.height / 2 * piece.width / PICTURE_HEIGHT
    local spot = ride.compose(pose, piece.place)
    local runs, gap = window.runs(world, spot, half, body)
    if #runs == 0 then return end
    local had_body = piece.sheets ~= nil
    piece.sheets = piece.sheets or {}
    for _, run in ipairs(runs) do
        if run.body and not had_body or not run.body and not gap then
            piece.sheets[#piece.sheets + 1] = window.create(world, look, texture, spot, half, piece.height, run, piece.layer, now)
        end
    end
    piece.glazed = not gap
end

-- Paint on the shop windows of Brno and on all else there that shows no decal.
local function lay(world, piece, look, now)
    piece.glass_at = now + GLASS_AGAIN_MS
    local texture = ue.result(piece.material, "K2_GetTextureParameterValue", FName("Albedo Texture"))
    if type(look) ~= "table" or not ue.valid(texture) then return end
    local mesh = wall.mesh(piece.place, piece.height / 2 * piece.width / PICTURE_HEIGHT, piece.height, piece.deep, window.above(piece.layer))
    local made = mesh and window.lay(world, look, texture, piece.place, mesh, now)
    if made then piece.sheets = {made} end
    piece.glazed = made ~= nil or not mesh
end

-- The picture that shows so much of a painting: 0 is a bare wall.
local function stage_of(piece, painting)
    local part = type(painting) == "table" and tonumber(painting[piece.key]) or 1
    return math.max(0, math.min(piece.stages, math.floor(part * piece.stages)))
end

function graffiti.tick(world, level, payload, ghosts, context, point, now)
    local wanted = payload.graffiti
    if type(wanted) ~= "number" then
        if next(pieces) then graffiti.release() end
        return
    end
    if wanted ~= revision and now >= next_read then
        next_read = now + 100
        read(now)
    end
    if not wall.here(point) then wall.reset() end
    local laid = false
    for _ = 1, math.min(CHECKS_PER_FRAME, #order) do
        cursor = cursor < #order and cursor + 1 or 1
        local piece = order[cursor]
        local pose, body = piece.place, nil
        if piece.car then pose, body = ride.car({with = piece.with, car = piece.car}, ghosts, payload.player_id, context, now) end
        local near = pose and (not piece.world_id or piece.world_id == level)
            and motion.distance_squared(pose.point, point) < (piece.decal and KEEP_CM or DRAW_CM) ^ 2
        -- A car can be replaced by another one of the same name.
        if piece.decal and (not near or not ue.valid(piece.decal) or piece.body ~= (body and ue.key(body))) then wipe(piece) end
        local stage = stage_of(piece, payload.painting)
        if near and not piece.decal and stage > 0 and not void(piece) then show(world, piece, stage, body, now) end
        if piece.decal and body and not piece.glazed and now >= (piece.glass_at or 0)
            and motion.distance_squared(pose.point, point) < GLASS_CM ^ 2 then glaze(world, piece, pose, body, payload.spray, now) end
        -- One in a frame, for all of them are there at once when the player comes to Brno.
        if piece.decal and not piece.car and not piece.glazed and not laid and now >= (piece.glass_at or 0) and wall.here(piece.place.point)
            and motion.distance_squared(piece.place.point, point) < GLASS_CM ^ 2 then
            lay(world, piece, payload.spray, now)
            laid = true
        end
    end
    for _, piece in ipairs(order) do
        local stage = piece.decal and stage_of(piece, payload.painting)
        if stage and stage ~= piece.stage and stage > 0 then
            local texture = picture(world, piece, stage)
            if texture then ue.call(piece.material, "SetTextureParameterValue", FName("Albedo Texture"), texture) end
            for _, item in ipairs(texture and piece.sheets or {}) do window.picture(item, texture) end
            piece.stage = stage
        end
    end
end

graffiti.reset()
return graffiti
