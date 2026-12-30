-- Paintings in Brno on the real walls of the square: what lies deep, shines or is of glass.
local scripts = assert(arg[1]):match("^(.*[/\\])")
package.path = scripts .. "?.lua;" .. package.path
FName = function(name) return name end
StaticFindObject = function() return nil end
local place, wall, graffiti = require("brno_place"), require("brno_wall"), require("ghost_graffiti")
local ue = require("ghost_unreal")
local o = place.origin
local HALF, HEIGHT = 30, 24     -- a tag of a longer name
local function spot(x, y, z, nx, ny)
    return {point = {x = o.x + x, y = o.y + y, z = o.z + z}, rotation = graffiti.rotation({x = nx, y = ny, z = 0}, {x = 0, y = 0, z = 1})}
end
local function size(part)
    local sum, a = 0, part[1]
    for n = 2, #part - 1 do
        local b, c = part[n], part[n + 1]
        sum = sum + ((b[2] - a[2]) * (c[3] - a[3]) - (b[3] - a[3]) * (c[2] - a[2])) / 2
    end
    return sum
end
local function covered(pose, half, height)
    local sum, near, far = 0, math.huge, -math.huge
    for _, part in ipairs(wall.parts(pose, half or HALF, height or HEIGHT, wall.depth(pose, half or HALF, height or HEIGHT))) do
        sum = sum + size(part)
        for _, p in ipairs(part) do near, far = math.min(near, p[1]), math.max(far, p[1]) end
    end
    return sum / (4 * (half or HALF) * (height or HEIGHT) / 2), near, far
end

local window = spot(-6979, -3945, 279, 0.471, 0.882)
assert(#wall.parts(window, HALF, HEIGHT) == 0 and not wall.depth(window, HALF, HEIGHT), "nothing is known before the square is made")
place.folder = scripts .. "../../../src/bis_telemetry/static/brno/"

-- The shop window where a tag was not seen (0.3.237): the pane is 27 cm behind the wall that was hit.
local part, near, far = covered(window)
assert(part > 0.95 and near > 26 and far < 28, string.format("%.2f %.1f %.1f", part, near, far))
-- The other place is the end of the street: a wall that is not seen, with nothing near behind it.
local nothing = spot(-7958, -2834, 278, 0.913, 0.407)
assert(covered(nothing) == 0 and not wall.depth(nothing, HALF, HEIGHT))

-- One place of each kind: x, y, z, normal, how much of the tag, how deep it is.
for name, c in pairs({
    interiery = {-2898.3, -5302.9, 159.8, -0.073, 0.997, 0.4, 27}, zast_sklo = {-8624.4, 704.8, 204.8, 0.609, 0.793, 0.9, 5},
    plakat = {-516.5, 2600.8, 269.4, -0.788, 0.616, 0.5, 4}, zast_reklama = {-328.7, -5258.4, 245, 0.149, 0.989, 0.5, 8.2},
    pismena_sviti = {-1193.2, 1949.6, 239, 0.571, -0.821, 0.1, 11.3}, trolejbus = {-839.9, -5069.2, 252.9, 0.989, -0.148, 0.5, 7.4},
    policie = {2464.3, 9806, 390.6, 0.423, -0.906, 0.3, 14.7},
}) do
    local part, near, far = covered(spot(c[1], c[2], c[3], c[4], c[5]))
    assert(part >= c[6] and part < 1.3 and near - 1 < c[7] and far + 1 > c[7], string.format("%s %.2f %.1f %.1f", name, part, near, far))
end
-- What is solid but deep: the decal goes there, no sheet is needed.
for name, c in pairs({pasaz = {-9195.2, 1881.8, 192.3, 0.793, -0.609, 130}, orloj = {1456.5, 3783.6, 223.9, -0.793, 0.609, 149.7}, sloup = {-3931.5, -2424.4, 278.4, -0.991, -0.131, 53}}) do
    local deep = wall.depth(spot(c[1], c[2], c[3], c[4], c[5]), HALF, HEIGHT)
    assert(deep and deep > c[6] - 8 and deep <= 200, name .. " " .. tostring(deep))
end
-- A usual wall of a house stays as it was, and nothing is seen from behind it.
local plain = spot(3465.2, 6030.6, 335.3, -0.9965, -0.0837)
assert(not wall.depth(plain, HALF, HEIGHT) and covered(plain) == 0)
assert(covered(spot(-6979, -3945, 279, -0.471, -0.882)) == 0, "the pane has only one side")

-- A painting over the edge of the pane: only the pane gets the sheet, and the picture is not moved.
local mesh = assert(wall.mesh(window, 200, 70, nil, 0.1))
local part = covered(window, 200, 70)
assert(part > 0.2 and part < 0.98, "the frame has the decal")
local half = #mesh.vertices / 2
for n, v in ipairs(mesh.vertices) do
    local uv = mesh.uvs[n]
    assert(math.abs((uv.X * 2 - 1) * 200 - v.Z) < 1e-6 and math.abs((uv.Y - 0.5) * 70 - v.Y) < 1e-6 and uv.X > -1e-9 and uv.X < 1 + 1e-9)
    assert(v.X < 27 and mesh.normals[n].X == (n <= half and -1 or 1), "in front of the pane, with a face to each side")
end
-- The faces look the way of their normals; the game takes the front from the other side.
for n = 1, #mesh.triangles, 3 do
    local a, b, c = mesh.vertices[mesh.triangles[n] + 1], mesh.vertices[mesh.triangles[n + 1] + 1], mesh.vertices[mesh.triangles[n + 2] + 1]
    local x = (b.Y - a.Y) * (c.Z - a.Z) - (b.Z - a.Z) * (c.Y - a.Y)
    assert(x * mesh.normals[mesh.triangles[n] + 1].X <= 1e-9)
end
-- Where one can write at all. ``hit`` is what stops the player there.
local spray, hit, traced = require("ghost_spray"), nil, 0
local component = {IsValid = function() return true end, GetOwner = function() return nil end}
local system = {IsValid = function() return true end}
function system:LineTraceSingle(_, _, _, _, _, _, _, out)
    traced = traced + 1
    if not hit then return false end
    out.ImpactPoint, out.ImpactNormal = {X = o.x + hit[1], Y = o.y + hit[2], Z = o.z + hit[3]}, {X = hit[4], Y = hit[5], Z = 0}
    out.Component = {Get = function() return component end}
    return true
end
StaticFindObject = function(path) return path:find("KismetSystemLibrary", 1, true) and system or nil end
local function aim(x, y, z, nx, ny, tool)
    hit = {x, y, z, nx, ny}
    local eye, turn = {x = o.x + x + nx * 60, y = o.y + y + ny * 60, z = o.z + z}, {pitch = 0, yaw = math.deg(math.atan(-ny, -nx)), roll = 0}
    local target = spray.aim({}, {}, eye, turn, {}, "me", true, 0, tool)
    assert((target == nil) == spray.nothing({}, {}, eye, turn, tool), "the start and the way on have the same rule")
    return target
end
for _, tool in ipairs({"marker", "can"}) do
    assert(not aim(-7958, -2834, 278, 0.913, 0.407, tool), "the end of the street by the PASÁŽ is not seen")
    assert(aim(-6979, -3945, 279, 0.471, 0.882, tool), "the shop window")
    assert(aim(3465.2, 6030.6, 335.3, -0.9965, -0.0837, tool), "a usual wall")
    assert(aim(-9195.2, 1881.8, 192.3, 0.793, -0.609, tool), "a recess")
    assert(aim(1456.5, 3783.6, 223.9, -0.793, 0.609, tool), "the clock behind its fence")
end
assert(not aim(1500, 4923, 105, 0.976, -0.218, "marker"), "a gap in a fence")
-- What an older version has written there is not shown, but no part that can be seen is lost.
assert(wall.unseen(nothing, HALF, HEIGHT) == true and wall.unseen(window, HALF, HEIGHT) == false and wall.unseen(plain, 100, 70) == false)

-- In Prague nothing is even looked for.
wall.reset()
place.folder = "nowhere/"
local prague = {point = {x = -5000, y = 3000, z = -2000}, rotation = {pitch = 0, yaw = 0, roll = 90}}
assert(not wall.here(prague.point) and not wall.depth(prague, HALF, HEIGHT) and not wall.mesh(prague, HALF, HEIGHT, nil, 0))
hit, traced = {0, 0, 0, 1, 0}, 0
assert(wall.unseen(prague, HALF, HEIGHT) == false and not wall.empty(prague, HEIGHT))
assert(not spray.nothing({}, {}, prague.point, prague.rotation, "marker") and traced == 0, "not even a ray more")
-- Without the file the paintings are as they were, and one can write everywhere.
local said = print
print = function() end
assert(not wall.depth(window, HALF, HEIGHT) and not wall.mesh(window, HALF, HEIGHT, nil, 0))
assert(aim(-7958, -2834, 278, 0.913, 0.407, "marker") and wall.unseen(nothing, HALF, HEIGHT) == false)
print = said
place.folder = nil
wall.reset()
assert(aim(-7958, -2834, 278, 0.913, 0.407, "marker") and wall.unseen(nothing, HALF, HEIGHT) == nil, "not decided before the walls are known")
print("BisGhost Brno wall harness passed")
