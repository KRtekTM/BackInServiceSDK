-- The dispatcher's hall in the world of the game: made from hall.bin and the plan, both from
-- _analysis/build_dispatch_hall.py, bit by bit under a loading screen, like the square in Brno.
-- It is a closed round room on the upper floor of the black house by gate 11 of the depot, see
-- ghost_dispatch_house.lua; while somebody is in it, nothing outside is seen.
local ue = require("ghost_unreal")
local kit = require("ghost_dispatch_kit")
local plan = require("ghost_dispatch_plan")
local hall = {}

hall.ORIGIN = {x = -308658.58, y = 884534.34, z = 10175.52}      -- the middle of its floor
-- Everything about the light, to be tuned in the game. Candelas, as in ghost_tunnel.lua, and the
-- same warm white and large soft sources as in the stations. ``pitch`` -90 is straight down.
hall.TUNE = {
    white = {1, 0.8550, 0.5271}, source = 12, soft = 7, shine = 0.8,
    down = {power = 3, reach = 700, cone = {30, 62}, pitch = -90, back = 1.3},
    tray = {power = 2.2, reach = 750, cone = {45, 80}, pitch = -90, color = {1, 0.93, 0.82}},
    wall = {power = 0.25, reach = 420, cone = {40, 80}, pitch = 35},
    desk = {power = 0.35, reach = 260, cone = {35, 70}, pitch = -90, color = {1, 0.62, 0.28}},
    -- What the floor and the walls throw back: the game counts no such light for what is made here.
    -- One light deep under the floor, which has no shadow: even on the whole ceiling and cheap.
    up = {power = 55, reach = 1600, cone = {40, 60}, pitch = 90, shine = 0},
    -- on the way to the hall, over its outside door and on the terrace
    stairs = {power = 3.2, reach = 800, cone = {45, 80}, pitch = -90, color = {1, 0.93, 0.82}},
    under = {power = 40, reach = 1700, cone = {40, 60}, pitch = 90, shine = 0},
    -- The same for the walls of the stairs that look away from the lamps, from far away on four sides.
    fill = {power = 500, reach = 12000, cone = {12, 18}, pitch = 0, shine = 0, color = {1, 0.93, 0.82}},
    porch = {power = 6, reach = 600, cone = {35, 65}, pitch = -90},
    terrace = {power = 2, reach = 400, cone = {35, 65}, pitch = -90},
    shadows = {desk = true, tray = true},
    -- how strongly what shines by itself does so: the material multiplies the picture by it
    glow = {glow_down = {5, 4.3, 3.3}, glow_tray = {1.6, 1.49, 1.31}, glow_desk = {5, 3.1, 1.4}, glow_green = {0.18, 0.38, 0.1},
        televisions = {0.6, 0.6, 0.6}, plan = {0.22, 0.21, 0.18}, signs = {0.45, 0.45, 0.45}, entrance = {0.45, 0.45, 0.45}, screen = {0.22, 0.22, 0.22}},
}
local DEEP_M = 5                                -- nobody who fell under the floor is still in the hall

hall.POSE = {point = hall.ORIGIN, yaw = 15.989 - 105}
local part = kit.new({name = "hall", file = "hall.bin", pose = hall.POSE, lights = plan.lights, look = hall.TUNE,
    bare = {wall = true, ceiling = true, carpet = true}})
local screens, keeper, kept
hall.open, hall.more = kit.open, kit.more
hall.prepare, hall.tick, hall.ready, hall.failed, hall.progress, hall.show = part.prepare, part.tick, part.ready, part.failed, part.progress, part.show

function hall.reset()
    part.reset()
    screens, keeper, kept = {}, nil, 0
end
hall.reset()

-- The glass of a monitor as a mesh: its picture on it is upright for who looks at it.
function hall.quad(monitor)
    local at, right, up, out = monitor.at, monitor.right, monitor.up, monitor.out
    local function corner(a, b)
        a, b = a * monitor.wide / 2, b * monitor.high / 2
        return {X = at[1] + right[1] * a + up[1] * b, Y = at[2] + right[2] * a + up[2] * b, Z = at[3] + right[3] * a + up[3] * b}
    end
    local normal, tangent = {X = out[1], Y = out[2], Z = out[3]}, {TangentX = {X = right[1], Y = right[2], Z = right[3]}, bFlipTangentY = false}
    return {vertices = {corner(-1, 1), corner(1, 1), corner(1, -1), corner(-1, -1)}, triangles = {0, 2, 1, 0, 3, 2},
        normals = {normal, normal, normal, normal}, uvs = {{X = 0, Y = 0}, {X = 1, Y = 0}, {X = 1, Y = 1}, {X = 0, Y = 1}}, tangents = {tangent, tangent, tangent, tangent}}
end

-- Which monitor is looked at and where on it, both from 0 to 1 from its upper left corner.
-- ``eye`` in the world, ``way`` a direction of any length.
function hall.pointed(eye, way)
    local from
    from, way = kit.within(hall.POSE, eye), kit.turn_back(hall.POSE, way)
    local best, found, u, v
    local ex, ey, ez = from.x, from.y, from.z
    for index, monitor in ipairs(plan.monitors) do
        local at, right, up, out = monitor.at, monitor.right, monitor.up, monitor.out
        local against = way.x * out[1] + way.y * out[2] + way.z * out[3]
        if against < -1e-6 then
            local far = ((at[1] - ex) * out[1] + (at[2] - ey) * out[2] + (at[3] - ez) * out[3]) / against
            local x, y, z = ex + way.x * far - at[1], ey + way.y * far - at[2], ez + way.z * far - at[3]
            local a, b = (x * right[1] + y * right[2] + z * right[3]) / monitor.wide + 0.5, 0.5 - (x * up[1] + y * up[2] + z * up[3]) / monitor.high
            if far > 0 and a >= 0 and a <= 1 and b >= 0 and b <= 1 and (not best or far < best) then best, found, u, v = far, index, a, b end
        end
    end
    return found, u, v, best
end

-- Whether he looks at the radio on the desk: its box or its microphone.
function hall.at_radio(eye, way)
    local from, to = kit.within(hall.POSE, eye), kit.turn_back(hall.POSE, way)
    for _, ball in ipairs(plan.radio) do
        local x, y, z = ball.x - from.x, ball.y - from.y, ball.z - from.z
        local ahead = x * to.x + y * to.y + z * to.z
        if ahead > 0 and x * x + y * y + z * z - ahead * ahead <= ball.r * ball.r then return true end
    end
    return false
end

-- Whether he looks at one of the televisions that show something, about: within 15 degrees.
local LOOKS = math.cos(math.rad(15))
function hall.at_televisions(eye, way)
    local from, to = kit.within(hall.POSE, eye), kit.turn_back(hall.POSE, way)
    for _, one in ipairs(plan.televisions) do
        local x, y, z = one.x - from.x, one.y - from.y, one.z - from.z
        if x * to.x + y * to.y + z * to.z >= LOOKS * math.sqrt(x * x + y * y + z * z) then return true end
    end
    return false
end

local function world_place(p) return kit.place(hall.POSE, p) end
hall.place = world_place
hall.HALF_BODY_CM = 95
-- Where one appears: before the door, looking at the desks.
function hall.arrival()
    local place = world_place({x = plan.door.x, y = plan.door.y - 90, z = hall.HALF_BODY_CM})
    return {point = place, yaw = hall.POSE.yaw - 90, way = "hall"}
end
function hall.inside(point)
    local x, y, z = point.x - hall.ORIGIN.x, point.y - hall.ORIGIN.y, point.z - hall.ORIGIN.z
    return x * x + y * y < (plan.radius + 100) ^ 2 and z > -DEEP_M * 100 and z < plan.high + 200
end
-- By its door one goes out to the stairs, by the one up the steps to the terrace.
hall.TERRACE = plan.terrace.turn
function hall.terrace_way(far, z)
    local turn = math.rad(hall.TERRACE)
    return world_place({x = far * math.cos(turn), y = -far * math.sin(turn), z = z or 0})
end
function hall.at_door(point)
    local door, terrace = world_place({x = plan.door.x, y = plan.radius, z = 0}), hall.terrace_way(plan.radius)
    if (point.x - door.x) ^ 2 + (point.y - door.y) ^ 2 < hall.DOOR_CM ^ 2 then return "stairs" end
    return (point.x - terrace.x) ^ 2 + (point.y - terrace.y) ^ 2 < hall.DOOR_CM ^ 2 and "terrace" or nil
end
-- Who comes in from the terrace stands under the steps with his back to the door.
function hall.from_terrace()
    return {point = hall.terrace_way(plan.radius - 175, hall.HALF_BODY_CM), yaw = hall.POSE.yaw - hall.TERRACE + 180, way = "hall_terrace"}
end
-- Who comes to the chair of line A can sit down on it.
hall.SEAT_CM, hall.EYE_CM, hall.DOOR_CM = 130, 118, 170
function hall.seat() return world_place(plan.seat) end
function hall.at_desk(point)
    local seat = hall.seat()
    return (point.x - seat.x) ^ 2 + (point.y - seat.y) ^ 2 < hall.SEAT_CM ^ 2 and math.abs(point.z - seat.z) < 250
end

-- Puts a picture that is painted to on the monitor of this number.
function hall.screen(world, index, texture)
    local mesh = hall.quad(plan.monitors[index])
    local component = part.spawn(world)
    component:SetCollisionEnabled(0)
    component:SetCastShadow(false)
    component:CreateMeshSection_LinearColor(0, mesh.vertices, mesh.triangles, mesh.normals, mesh.uvs, {}, {}, {}, {}, mesh.tangents, false, false)
    screens[index] = part.glowing(component, 0, texture, hall.TUNE.glow.screen)
end

-- The engine keeps only what something in the world uses: a hidden thing uses these pictures.
function hall.hold(world, texture)
    if not ue.valid(keeper) then
        keeper, kept = part.spawn(world), 0
        keeper:SetVisibility(false, false)
    end
    local item = ue.result(keeper, "CreateDynamicMaterialInstance", kept, ue.object(kit.GLOW), FName("None"))
    if ue.valid(item) then
        ue.call(item, "SetTextureParameterValue", FName("SlateUI"), texture)
        kept = kept + 1
    end
end

-- The televisions under the ceiling show this picture, four and four in two rows.
function hall.televise(texture)
    if not ue.valid(part.televisions) then return false end
    return ue.call(part.televisions, "SetTextureParameterValue", FName("SlateUI"), texture)
end

function hall.release()
    part.release()
    hall.reset()
end

return hall
