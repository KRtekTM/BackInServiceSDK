-- What is really seen where a painting in Brno was made. The marker and the can hit the plain
-- walls that stop the player (kolize.lua). What he sees behind them can lie deeper than the
-- decal reaches, and the engine shows no decal on what shines by itself, as the shop windows
-- by night, nor on glass. Both are listed in malby.lua by _analysis/build_brno_walls.py.
-- Only the look is counted here: the place of the painting stays as it was sent, so everybody
-- sees the same, also an old painting, and the brush finds it where it was made.
local place = require("brno_place")
local ue = require("ghost_unreal")
local wall = {}

local BRNO_CM = 60000                   -- as in brno_chore.lua
wall.BEFORE_CM, wall.REACH_CM = 14, 30  -- what the decal of a wall covers, see ghost_graffiti.lua
local ABOVE_CM = 0.6                    -- the letters BRNO have a skin of their own 0.2 cm above them
local BESIDE_CM = 15                    -- how far from the wall that was hit a measured place still belongs to it
local NEXT_CM = 13                      -- they are 25 cm from each other, so one just beside the painting counts too
local SAME = 0.9                        -- cosine between a measured wall and this one
local FACING = 0.3                      -- a surface seen nearly from its side would only smear the letters
local LARGE_CM2, HIDDEN_CM = 400, 3
local EMPTY_CM, ASIDE_CM = 75, 40       -- how near a measured place decides, and how far from each other a wide picture is tried
local TAG_CM = 40                       -- lower is a tag of the marker, higher a graffiti
local glass, hollows, empties

function wall.reset() glass, hollows, empties = nil, nil, nil end

function wall.here(point)
    local o = place.origin
    return math.abs(point.x - o.x) < BRNO_CM and math.abs(point.y - o.y) < BRNO_CM
end

-- True when the walls are known, or cannot be; before the square is made nothing is.
local function ready()
    if glass then return true end
    if type(place.folder) ~= "string" then return false end
    glass, hollows, empties = {}, {}, {}
    local ok, data = pcall(place.data, "malby")
    if not ok then
        print("[BisGhost] Brno walls: " .. tostring(data))
        return true
    end
    hollows, empties = data.hloubky, data.prazdno or {}
    for index, t in ipairs(data.skla) do
        glass[index] = {t = t, x = (t[1] + t[4] + t[7]) / 3, y = (t[2] + t[5] + t[8]) / 3, z = (t[3] + t[6] + t[9]) / 3}
        local item, far = glass[index], 0
        for n = 1, 7, 3 do far = math.max(far, (t[n] - item.x) ^ 2 + (t[n + 1] - item.y) ^ 2 + (t[n + 2] - item.z) ^ 2) end
        item.far = math.sqrt(far)
    end
    return true
end

-- The axes of a decal: X into the wall, Y down, Z to the right.
local function frame(pose)
    local turn, o, p = ue.quaternion(pose.rotation), place.origin, pose.point
    return {x = p.x - o.x, y = p.y - o.y, z = p.z - o.z, into = ue.rotate(turn, {x = 1, y = 0, z = 0}),
        down = ue.rotate(turn, {x = 0, y = 1, z = 0}), right = ue.rotate(turn, {x = 0, y = 0, z = 1})}
end
local function inside(f, x, y, z)
    x, y, z = x - f.x, y - f.y, z - f.z
    return x * f.into.x + y * f.into.y + z * f.into.z, x * f.down.x + y * f.down.y + z * f.down.z, x * f.right.x + y * f.right.y + z * f.right.z
end

-- How deep behind the hit what is seen lies, or nil where the usual decal is enough.
function wall.depth(pose, half, height)
    if not wall.here(pose.point) or not ready() then return nil end
    local f, deep = frame(pose), nil
    for _, item in ipairs(hollows) do
        if math.abs(item[1] - f.x) < half + 2 * BESIDE_CM and math.abs(item[2] - f.y) < half + 2 * BESIDE_CM
            and -(item[4] * f.into.x + item[5] * f.into.y + item[6] * f.into.z) > SAME then
            local x, y, z = inside(f, item[1], item[2], item[3])
            if math.abs(x) < BESIDE_CM and math.abs(y) < height / 2 + NEXT_CM and math.abs(z) < half + NEXT_CM then deep = math.max(deep or 0, item[7]) end
        end
    end
    return deep and deep > wall.REACH_CM - 4 and deep or nil
end

-- Whether there is nothing to see behind this place: true, false, or nil where nothing was measured.
-- Both variants of the square have the same answer, so nobody pays for what another one sees.
local function nothing(f, aside, height)
    local x0, y0, z0 = f.x + f.right.x * aside, f.y + f.right.y * aside, f.z + f.right.z * aside
    local best, least = nil, EMPTY_CM ^ 2
    for _, item in ipairs(empties) do
        local x, y, z = item[1] - x0, item[2] - y0, item[3] - z0
        local far = x * x + y * y + z * z
        if far < least and -(item[4] * f.into.x + item[5] * f.into.y + item[6] * f.into.z) > SAME
            and math.abs(x * f.into.x + y * f.into.y + z * f.into.z) < BESIDE_CM then best, least = item, far end
    end
    if not best then return nil end
    return best[7] // (height < TAG_CM and 1 or 2) % 2 == 1
end

-- For who wants to write there. Where the walls are not known one can write as ever.
function wall.empty(pose, height)
    return wall.here(pose.point) and ready() and nothing(frame(pose), 0, height) == true
end

-- For what is already there, from an older version: true only when no part of it can be seen,
-- nil as long as it is not known.
function wall.unseen(pose, half, height)
    if not wall.here(pose.point) then return false end
    if not ready() then return nil end
    local f = frame(pose)
    if not nothing(f, 0, height) then return false end
    for aside = ASIDE_CM, half, ASIDE_CM do
        if nothing(f, aside, height) == false or nothing(f, -aside, height) == false then return false end
    end
    return true
end

-- What is left of a polygon on one side of a line: ``axis`` 2 is down, 3 to the right.
local function cut(polygon, axis, sign, limit)
    local out = {}
    for n, b in ipairs(polygon) do
        local a = polygon[n == 1 and #polygon or n - 1]
        local da, db = limit - sign * a[axis], limit - sign * b[axis]
        if da >= 0 ~= (db >= 0) then
            local part = da / (da - db)
            out[#out + 1] = {a[1] + (b[1] - a[1]) * part, a[2] + (b[2] - a[2]) * part, a[3] + (b[3] - a[3]) * part}
        end
        if db >= 0 then out[#out + 1] = b end
    end
    return out
end

local function area(polygon)
    local sum, a = 0, polygon[1]
    for n = 2, #polygon - 1 do
        local b, c = polygon[n], polygon[n + 1]
        sum = sum + (b[2] - a[2]) * (c[3] - a[3]) - (b[3] - a[3]) * (c[2] - a[2])
    end
    return sum / 2
end

local function covers(polygon, y, z)
    for n, b in ipairs(polygon) do
        local a = polygon[n == 1 and #polygon or n - 1]
        if (b[2] - a[2]) * (z - a[3]) - (b[3] - a[3]) * (y - a[2]) < 0 then return false end
    end
    return true
end

-- The parts of the painting on glass and on what shines, as polygons in the axes of the decal.
function wall.parts(pose, half, height, deep)
    local parts, large = {}, {}
    if not wall.here(pose.point) or not ready() then return parts end
    local f, last = frame(pose), (deep or wall.REACH_CM - wall.BEFORE_CM) + wall.BEFORE_CM
    local reach = math.sqrt(half ^ 2 + height ^ 2 / 4 + last ^ 2)
    for _, item in ipairs(glass) do
        local r = reach + item.far
        if math.abs(item.x - f.x) < r and math.abs(item.y - f.y) < r and math.abs(item.z - f.z) < r then
            local t, corners = item.t, {}
            for n = 1, 7, 3 do corners[#corners + 1] = {inside(f, t[n], t[n + 1], t[n + 2])} end
            local a, b, c = corners[1], corners[2], corners[3]
            local ux, uy, uz, vx, vy, vz = b[1] - a[1], b[2] - a[2], b[3] - a[3], c[1] - a[1], c[2] - a[2], c[3] - a[3]
            local nx, ny, nz = uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx
            -- Its front is where the painter is.
            if nx > FACING * math.sqrt(nx * nx + ny * ny + nz * nz) then
                for _, edge in ipairs({{1, 1, last}, {1, -1, wall.BEFORE_CM}, {2, 1, height / 2}, {2, -1, height / 2}, {3, 1, half}, {3, -1, half}}) do
                    corners = #corners > 2 and cut(corners, edge[1], edge[2], edge[3]) or {}
                end
                local size = #corners > 2 and area(corners) or 0
                if size > 0.01 then
                    parts[#parts + 1] = corners
                    if size > LARGE_CM2 then large[#large + 1] = corners end
                end
            end
        end
    end
    -- Nothing is painted on what is behind another pane.
    local kept = {}
    for _, part in ipairs(parts) do
        local x, y, z = 0, 0, 0
        for _, p in ipairs(part) do x, y, z = x + p[1] / #part, y + p[2] / #part, z + p[3] / #part end
        local free = true
        for _, other in ipairs(large) do
            free = free and (other == part or not covers(other, y, z) or x - (other[1][1] + other[2][1] + other[3][1]) / 3 < HIDDEN_CM)
        end
        if free then kept[#kept + 1] = part end
    end
    return kept
end

-- These parts as one mesh a hair in front of the surface, with both faces, as ghost_window.lua
-- makes them for the windows of the trains. Nil when there are none.
function wall.mesh(pose, half, height, deep, above)
    local parts = wall.parts(pose, half, height, deep)
    if #parts == 0 then return nil end
    local mesh = {vertices = {}, triangles = {}, normals = {}, uvs = {}}
    for _, normal in ipairs({-1, 1}) do
        for _, part in ipairs(parts) do
            local first = #mesh.vertices
            for _, p in ipairs(part) do
                mesh.vertices[#mesh.vertices + 1] = {X = p[1] - ABOVE_CM - above, Y = p[2], Z = p[3]}
                mesh.normals[#mesh.normals + 1] = {X = normal, Y = 0, Z = 0}
                mesh.uvs[#mesh.uvs + 1] = {X = (p[3] / half + 1) / 2, Y = p[2] / height + 0.5}
            end
            for n = 1, #part - 2 do
                for _, corner in ipairs(normal < 0 and {0, n, n + 1} or {0, n + 1, n}) do mesh.triangles[#mesh.triangles + 1] = first + corner end
            end
        end
    end
    return mesh
end

return wall
