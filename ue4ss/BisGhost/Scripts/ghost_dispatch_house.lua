-- The black house by gate 11 of the depot Hostivar with the dispatcher's hall upstairs: the outside
-- door with its steps, the stairs behind it and the terrace on the flat roof. The house of the
-- game is an empty shell that is one solid block for whoever walks, so while somebody is in it, it
-- goes away in his game only, and the light of the sky with it. What is inside and what is
-- outside is never drawn together: every door is a short dark moment.
local ue = require("ghost_unreal")
local kit = require("ghost_dispatch_kit")
local hall = require("ghost_dispatch_hall")
local plan = require("ghost_dispatch_house_plan")
local daylight = require("ghost_daylight")
local house = {}

-- Its corner in the world; x leads into the house, y to the right of who comes to it.
house.POSE = {point = {x = -309044.24, y = 884101.35, z = 9535.52}, yaw = 15.989}
local PART, NAME = "DH_koleje", "StaticMeshActor_UAID_50EBF6563FB5AEC002_2142938936"
house.NEAR_CM, house.LEFT_CM, house.FAR_CM = 15000, 18000, 6000     -- the entrance is made, goes away; the hall goes away
local BUILD_S = 0.003                   -- of a frame, while he walks outside
local SKY_MS, LOOK_MS, LONGEST_MS = 1000, 1000, 16000
local BODY = hall.HALF_BODY_CM

local entrance = kit.new({name = "entrance", file = "entrance.bin", pose = house.POSE, lights = plan.entrance, look = hall.TUNE})
local stairs = kit.new({name = "stairs", file = "stairs.bin", pose = house.POSE, lights = plan.stairs, look = hall.TUNE})
local shell, hidden, sky, was, next_sky, next_look, where, wait, missed

function house.reset()
    entrance.reset()
    stairs.reset()
    shell, hidden, sky, was, next_sky, next_look, where, wait, missed = nil, false, nil, nil, 0, 0, "out", LOOK_MS, false
end
house.reset()

function house.place(p) return kit.place(house.POSE, p) end
local function spot(way, x, y, z, yaw) return {point = house.place({x = x, y = y, z = z + BODY}), yaw = house.POSE.yaw + yaw, way = way} end
-- Where one stands after a door: by the place he comes from and the one he comes to.
house.SPOTS = {
    out = {stairs = spot("out_stairs", -425, 877, 54, 180), hall = spot("out_hall", 490, -560, 716, -90)},
    stairs = {out = spot("stairs_out", -205, 877, 54, 0), hall = spot("stairs_hall", 1235, 140, 640, 90)},
}
-- The doors: where they are and which way one looks at them.
local DOORS = {
    out = {{to = "stairs", x = -350, y = 877, z = 54, yaw = 0}, {to = "hall", x = 490, y = -374, z = 745, yaw = 90}},
    stairs = {{to = "out", x = -300, y = 877, z = 54, yaw = 180}, {to = "hall", x = 1160, y = 140, z = 640, yaw = 180}},
}
local REACH_CM, FACING = 190, math.cos(math.rad(70))

-- The door he stands at and looks at, as the place behind it. ``yaw`` nil: only where he stands.
function house.door(at, yaw)
    for _, door in ipairs(DOORS[where] or {}) do
        local place = kit.place(house.POSE, door)
        local turn = yaw and math.rad(yaw - house.POSE.yaw - door.yaw)
        if (at.x - place.x) ^ 2 + (at.y - place.y) ^ 2 < REACH_CM ^ 2 and math.abs(at.z - BODY - place.z) < 130
            and (not turn or math.cos(turn) > FACING) then return door.to end
    end
end

function house.far(at) return math.sqrt((at.x - house.POSE.point.x) ^ 2 + (at.y - house.POSE.point.y) ^ 2) end
function house.where() return where end
-- Whether he is where he should be on the stairs; the game may take him elsewhere.
function house.on_stairs(at)
    local p = kit.within(house.POSE, at)
    return p.x > -400 and p.x < 1400 and p.y > -140 and p.y < 1150 and p.z > -300 and p.z < 1100
end
-- High above the yard, where nobody can walk down from.
function house.on_terrace(at)
    local p = kit.within(house.POSE, at)
    return p.z > 650 and p.x > -700 and p.x < 900 and p.y > -1050 and p.y < -300
end

-- The house of the game, once its part of the map is there. Only in that part: looking for an object
-- that does not exist takes the game over 10 ms. The package of a streamed part has a longer name
-- than the world in it: /Temp/Game/GEN3/MAP/DH_koleje_LevelInstance_f60caec2974cadf3_1.
local function find(world)
    if ue.valid(shell) then return shell end
    shell, missed = nil, false
    for package, level in pairs(ue.sublevels(world)) do
        local name = (package:match("([^/]+)$") or ""):gsub("_LevelInstance_.*$", "")
        if name == PART and ue.result(level, "IsLevelLoaded") ~= false then
            shell = ue.object(package .. "." .. name .. ":PersistentLevel." .. NAME)
            if shell then return shell end
            missed = true
        end
    end
end

-- When to look again: rarer and rarer when it is not where it should be.
local function look_later(now)
    wait = missed and math.min(wait * 2, LONGEST_MS) or LOOK_MS
    next_look = now + wait
end

local function shut(world, on)
    if on == hidden and (not on or ue.valid(shell)) then return end
    local actor = find(world)
    if actor then
        ue.call(actor, "SetActorHiddenInGame", on)
        ue.call(actor, "SetActorEnableCollision", not on)
    elseif on then return end
    hidden = on
end

-- The light of the sky does not come in here: its values are kept and given back.
local function dark(now)
    if now < next_sky then return end
    next_sky = now + SKY_MS
    sky = ue.valid(sky) and sky or ue.find_first("Ultra_Dynamic_Sky_C")
    if not sky then return end
    local values, lit = {}, false
    for index, name in ipairs(daylight.NAMES) do
        values[index] = ue.get(sky, name)
        if type(values[index]) ~= "number" then return end
        lit = lit or values[index] > 0.0001
    end
    was = was or values
    if lit then for _, name in ipairs(daylight.NAMES) do pcall(function() sky[name] = 0 end) end end
end

-- ``point``: where he comes out. Under the ground it stays dark.
local function bright(point)
    if not was then return end
    local place = point and daylight.place(point)
    local lit = was[1] > 0.0001 or was[2] > 0.0001 or was[3] > 0.0001
    local values = place == "tunnel" and {0, 0, 0} or place == "open" and not lit and daylight.OPEN or was
    if ue.valid(sky) then for index, name in ipairs(daylight.NAMES) do pcall(function() sky[name] = values[index] end) end end
    was, next_sky = nil, 0
end

-- Everything for this place: "out", "stairs" or "hall". To be called in the dark, before he is moved.
function house.enter(world, place, point, now)
    where = place
    local out = place == "out"
    entrance.show(out)
    stairs.show(place == "stairs")
    hall.show(place == "hall")
    shut(world, not out)
    if out then bright(point) else dark(now) end
end

function house.prepare(folder)
    if not stairs.begun() then stairs.prepare(folder, true) end
    if not entrance.begun() then entrance.prepare(folder, where ~= "out") end
end
function house.build(world, seconds)
    if not stairs.ready() then stairs.tick(world, seconds) else entrance.tick(world, seconds) end
end
function house.ready() return stairs.ready() and entrance.ready() end
function house.failed() return stairs.failed() or entrance.failed() end
function house.progress() return stairs.progress() .. " " .. entrance.progress() end
-- The door to the yard opens only when there is something behind it.
function house.outside() return entrance.ready() end
function house.leave_stairs() stairs.release() end

-- In every frame. ``folder`` nil: the SDK does not want it any more.
function house.tick(world, folder, level, at, now)
    if where ~= "out" then
        if now >= next_look then
            shut(world, true)
            look_later(now)
        end
        dark(now)
        return
    end
    if not at or level ~= daylight.LEVEL then return end
    local far = house.far(at)
    if entrance.begun() then
        if not folder or far > house.LEFT_CM then return entrance.release() end
        entrance.tick(world, BUILD_S)
    elseif folder and far < house.NEAR_CM and not entrance.failed() and now >= next_look then
        -- Without the house there would be only a door in the air.
        if find(world) then entrance.prepare(folder) end
        look_later(now)
    end
end

-- The mod ends or the map does: the house and the sky are as the game had them.
function house.release(world, point)
    if where ~= "out" then house.enter(world, "out", point, 0) end
    entrance.release()
    stairs.release()
    house.reset()
end

return house
