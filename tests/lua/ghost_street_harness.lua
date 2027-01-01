-- Kaprova is made from its real files and somebody walks there and back.
local scripts = assert(arg[1]):match("^(.*[/\\])")
package.path = scripts .. "?.lua;" .. package.path
local live, spawned, files_read, dead_picture = {}, 0, {}, false
local clock, hour = 0, 12
os.clock = function() clock = clock + 0.0001 return clock end
local ground, pawn, player
local function thing(kind)
    local own = {kind = kind, alive = true, sections = {}, calls = {}}
    local methods = {
        IsValid = function(self) return self.alive end,
        SpawnActor = function(_, class, at) spawned = spawned + 1 local item = thing(class.kind:match("%.(%w+)$")) live[item] = true return item end,
        K2_DestroyActor = function(self) assert(self.alive) self.alive = false live[self] = nil end,
        AddComponentByClass = function(self) self.mesh = thing("mesh") return self.mesh end,
        SetCastShadow = function(self, on) self.shadow = on end,
        SetCastShadows = function(self, on) self.casts = on end,
        SetLightingChannels = function(self, a, b, c) self.channels = tostring(a) .. " " .. tostring(b) .. " " .. tostring(c) end,
        SetVisibility = function(self, on) self.visible = on end,
        SetCollisionEnabled = function(self, value) self.collision = value end,
        SetStaticMesh = function(self, mesh) self.tree = mesh end,
        SetActorEnableCollision = function(self, on) self.asks = on end,
        GetFullName = function(self) return self.path end,
        SetActorHiddenInGame = function(self, on) self.bHidden = on end,
        ImportFileAsTexture2D = function(_, _, file)
            local found = io.open(file, "rb")
            assert(found, file) found:close()
            files_read[#files_read + 1] = file
            return not dead_picture and thing("picture") or nil
        end,
        CreateDynamicMaterialInstance = function() return thing("material") end,
        SetMaterial = function(self, section, material) if self.sections[section] then self.sections[section].material = material end end,
        CreateMeshSection_LinearColor = function(self, section, points, corners)
            assert(not self.sections[section])
            for _, corner in ipairs(corners) do assert(points[corner + 1], "a corner without a point") end
            self.sections[section] = {points = #points, corners = #corners}
        end,
        GetWorld = function(self) return self end,
        K2_GetActorLocation = function(self) local p = self.at or {x = 0, y = 0, z = 0} return {X = p.x, Y = p.y, Z = p.z} end,
        K2_TeleportTo = function(self, p, r) self.at, self.turned = {x = p.X, y = p.Y, z = p.Z}, r.Yaw return true end,
        GetControlRotation = function(self) return {Pitch = 0, Yaw = self.turned or 0, Roll = 0} end,
        SetControlRotation = function(self, r) self.turned = r.Yaw end,
        SetIgnoreMoveInput = function(self, on) self.held = (self.held or 0) + (on and 1 or -1) assert(self.held >= 0) end,
        StartCameraFade = function(self, from, to, _, _, _, hold) assert(hold == false, "a fade that holds") self.level = to end,
        DisableMovement = function(self) self.walks = false end,
        SetMovementMode = function(self) self.walks = true end,
        LineTraceSingle = function() return ground end,
    }
    return setmetatable(own, {__index = function(self, key)
        if methods[key] then return methods[key] end
        if key == "RootComponent" or key == "PointLightComponent" or key == "SpotLightComponent" or key == "StaticMeshComponent" or key == "CharacterMovement" or key == "PlayerCameraManager" then
            rawset(self, key, thing(key))
            return rawget(self, key)
        end
        if type(key) == "string" and key:find("^%u%w+") and key ~= "Ticks" and key ~= "Pawn" then return function() end end
    end})
end
local assets, sky, far_actor = {}, thing("sky"), thing("Tunnel")
-- The wall at the end of the hall belongs to the level of the station, and is read anew with it.
local wall
local function new_wall()
    if wall then wall.alive = false end
    wall = thing("wall")
    wall.at, wall.bHidden, wall.asks = {x = -51438, y = 46759, z = 3743}, false, true
    wall.StaticMeshComponent = thing("component")
    wall.StaticMeshComponent.StaticMesh = thing("cube")
    wall.StaticMeshComponent.StaticMesh.path = "StaticMesh /Engine/BasicShapes/Cube.Cube"
end
new_wall()
StaticFindObject = function(path)
    if path:find("StaticMeshActor_146", 1, true) then assert(path == "/Game/Maps/STARO.STARO:PersistentLevel.StaticMeshActor_146", path) return wall end
    assets[path] = assets[path] or thing(path)
    return assets[path]
end
sky.bHidden, sky["Time of Day"], sky["Sun Light Intensity"], sky["Moon Light Intensity"], sky["Sky Light Intensity"] = true, 300, 0, 0, 0
far_actor.bHidden = false
player, pawn = thing("player"), thing("pawn")
player.Pawn, player.PlayerCameraManager = pawn, thing("camera")
local time = thing("time")
LoadAsset, FName = function() end, function(name) return name end
local function question(station, x, y)
    local item = thing("BP_leave_metro_C")
    item.path = "BP_leave_metro_C /Game/Maps/" .. station .. "." .. station .. ":PersistentLevel.BP_leave_metro_C_1"
    item.at, item.asks = {x = x, y = y, z = 2865}, true
    return item
end
local ours, other = question("STARO", -52428, 49046), question("MUSTEK", -52428, 49046)
local questions = {other, ours}
FindAllOf = function(name) return name == "Actor" and {far_actor, pawn} or name == "BP_leave_metro_C" and questions or {} end
FindFirstOf = function(name)
    if name == "GLOBAL_TIME_C" then return time end
    return name == "Ultra_Dynamic_Sky_C" and sky or name == "playerController_C" and player or nil
end
local ue = require("ghost_unreal")
local kinds = {[pawn] = "BP_FirstPersonCharacter_C", [far_actor] = "StaticMeshActor"}
ue.class_name = function(item) return kinds[item] end
print = function() end
local shared = require("brno_keep")
local street, place, build = require("ghost_street"), require("street_place"), require("street_build")
assert(package.loaded.brno_keep == shared, "Brno has its own keeper")

local DOOR = {x = -51791, y = 47573, z = 3622, yaw = 115}
local given = {folder = scripts .. "../../../src/bis_telemetry/static/brno/kaprova/", door = DOOR, weak = false, easy = false}
local world, now, busy, visits = thing("world"), 0, false, 0
require("ghost_crowd").visit = function() visits = visits + 1 end
local function frames(count, what, data)
    for _ = 1, count do
        now = now + 16
        time["Current Time"] = {Ticks = hour * 3600 * 1e7}
        street.tick(world, player, data == nil and given or data or nil, busy, now)
        if what and what() then return true end
    end
    return not what
end
local function at(x, y, z) pawn.at = {x = x, y = y, z = z} end
local function count() local n = 0 for _ in pairs(live) do n = n + 1 end return n end
local function up() return street.here() and not street.waiting() end
local function down() return not street.here() and not street.waiting() end
local function reset() street.reset() for item in pairs(live) do live[item] = nil end player.held, now = 0, now + 1000 end

-- Without a door nothing at all happens, wherever he is.
ground = true
at(DOOR.x, DOOR.y, DOOR.z)
for _ = 1, 200 do now = now + 16 street.tick(world, player, nil, false, now) end
assert(spawned == 0 and not street.waiting() and ours.asks, "without a street the game asks as ever")

-- Far from the station neither.
at(0, 0, 0)
frames(200)
assert(spawned == 0 and ours.asks)

-- In the hall it is made in the background and unseen: first the corridor, and with it the wall of
-- the game goes away; then the street.
at(DOOR.x, DOOR.y, DOOR.z)
assert(frames(200000, function() return build.opened end), tostring(build.failed))
assert(not build.done and wall.bHidden and not wall.asks)
assert(frames(200000, function() return build.done end), tostring(build.failed))
assert(not street.waiting() and not street.here())
assert(not ours.asks and other.asks, "only the question of our station is silent")
-- The corridor begins where the hall of the game ends, on the same floor.
local STATION = "stanice"
local function along(a, n) return {x = -51728 + 0.42265739 * a + 0.90628954 * n, y = 47437 - 0.90628954 * a + 0.42265739 * n, z = 3532} end
local first = build.back(along(800, 22), STATION)
local bend = build.places.ohyb
local function across(p) return (p.x - bend.x) * bend.vx + (p.y - bend.y) * bend.vy end
local function deep(p) return (p.x - bend.x) * bend.ux + (p.y - bend.y) * bend.uy end
assert(math.abs(across(first) - 1350) < 1 and math.abs(deep(first) - 3830) < 1 and math.abs(first.z + 592) < 1)
local again = build.world(first, STATION)
assert(math.abs(again.x - along(800, 22).x) < 0.01 and math.abs(again.y - along(800, 22).y) < 0.01)
-- A point of the corridor by the way along the stairs and across them.
local function spot(s, o, z) return {x = bend.x + bend.ux * s + bend.vx * o, y = bend.y + bend.uy * s + bend.vy * o, z = z} end
local function stand(s, o, z, site) local p = build.world(spot(s, o, z), site) at(p.x, p.y, p.z) end
-- The station is read anew, and its question with it.
ours.alive = false
ours = question("STARO", -52428, 49046)
questions[2] = ours
new_wall()
frames(200)
assert(not ours.asks and wall.bHidden and not wall.asks)
-- While he is still down on the platform only the corridor is to be seen; in the hall the street is ready too.
local function seen() local n, lamps = 0, 0
    for item in pairs(live) do
        if item.kind == "StaticMeshActor" and not item.bHidden then n = n + 1 end
        for _, name in ipairs({"PointLightComponent", "SpotLightComponent"}) do if rawget(item, name) and item[name].visible then lamps = lamps + 1 end end
    end
    return n, lamps
end
at(DOOR.x - 1500, DOOR.y + 4000, 2359)
frames(200)
local few, few_lamps = seen()
assert(few >= 3 and few <= 6 and few_lamps == 11, few .. " " .. few_lamps)
at(DOOR.x, DOOR.y, DOOR.z)
do  -- It comes one by one, all of it in one frame stopped the game.
    local last, most = few, 0
    for _ = 1, 300 do
        frames(1)
        local n = seen()
        last, most = n, math.max(most, n - last)
    end
    assert(last > 60 and most == 1 and not build.changing(), last .. " " .. most)
end
local full, pictures = count(), #files_read
local sections, solid, trees = 0, 0, 0
for item in pairs(live) do
    if item.mesh then
        for _, section in pairs(item.mesh.sections) do
            sections = sections + 1
            if item.mesh.collision == 3 then solid = solid + 1 assert(item.mesh.visible == false) else assert(section.material, "without a look") end
        end
    elseif item.StaticMeshComponent.tree then trees = trees + 1 end
end
assert(sections > 200 and solid >= 3 and trees == 67, sections .. " " .. solid .. " " .. trees)

-- The picture in the mushroom has no part over another and is only on the side of the camera.
do
    local line, middle = build.places.portal.outline, {0, 210}
    for index = 1, #line do
        local p, q = line[index], line[index % #line + 1]
        assert((p[1] - middle[1]) * (q[2] - middle[2]) - (q[1] - middle[1]) * (p[2] - middle[2]) > -1, "turned over")
    end
end

-- Up the corridor nothing happens before the bend. Round it he is at the same place in the street with
-- the same look, held until there is a floor.
stand(3830, 1000, -400, STATION)
frames(5)
assert(not street.waiting())
stand(3830, 440, -290, STATION)
frames(5)
assert(not street.waiting(), "in the bend itself neither")
local function lies(site, s, o, z)
    local p = build.world(spot(s, o, z), site)
    return math.abs(pawn.at.x - p.x) < 1 and math.abs(pawn.at.y - p.y) < 1 and math.abs(pawn.at.z - p.z) < 1
end
local function shining() local n = 0 for item in pairs(live) do local c = rawget(item, "PointLightComponent") or rawget(item, "SpotLightComponent") if c and c.visible then n = n + 1 end end return n end
player.turned = 200
stand(3600, 440, -290, STATION)
frames(1)
assert(up() and lies(nil, 3600, 440, -290) and (player.held or 0) == 0 and (player.PlayerCameraManager.level or 0) == 0, "he walks on")
assert(math.abs(player.turned - 200 + build.places.stanice.yaw) < 0.01)
frames(100)
assert(up() and sky.bHidden == true and sky["Time of Day"] == 1200 and sky["Sun Light Intensity"] == 0, "deep in the passage it is lit as in the station")
stand(2900, 440, -290)
frames(1)
assert(sky.bHidden == false and math.abs(sky["Sun Light Intensity"] - 1) < 0.01)
assert(far_actor.bHidden == false, "in the passage nothing of Prague is in sight")
local deep_down = shining()
-- Neither the sun nor the lamps of the street shine through the pavement.
local below, lit = 0, 0
for item in pairs(live) do
    if item.mesh and item.mesh.channels == "false true false" then below = below + 1 end
    for _, name in ipairs({"PointLightComponent", "SpotLightComponent"}) do if rawget(item, name) and item[name].channels == "true true false" then lit = lit + 1 end end
end
assert(below >= 1 and lit == 19, below .. " " .. lit)
local o, start = place.origin
start = build.places.vstup.point
at(o.x + start.x - 600, o.y + start.y, o.z + 90)
frames(5)
assert(far_actor.bHidden == true and not ours.asks)
assert(sky["Sun Light Intensity"] == 2)
assert(street.safe().x == o.x + start.x)

-- He stays when the SDK says nothing more, and in the evening the lamps light up.
frames(600, nil, false)
assert(up())
local by_day = shining()
assert(deep_down == by_day + 3, "the hall at the end of the passage is lit only for who is down there")
-- Far from the stairs the lamps down there and the corridor in the station rest.
at(o.x - 2800, o.y - 1500, o.z + 90)
frames(20)
assert(shining() == by_day - 7 - 11, by_day .. " " .. shining())
at(o.x + start.x - 600, o.y + start.y, o.z + 90)
frames(20)
assert(shining() == by_day)
-- Beside the stairs on the pavement they rest too, in front of them not.
local function pavement(s, a) local p = spot(s, a, 90) at(o.x + p.x, o.y + p.y, o.z + 90) frames(20) return shining() end
assert(pavement(2300, 1200) == by_day - 7 - 11 and pavement(1200, 440) == by_day and pavement(2000, 700) == by_day)
at(o.x + start.x - 600, o.y + start.y, o.z + 90)
frames(20)
hour = 22
frames(600)
assert(not build.changing() and build.dark and shining() > by_day and shining() == 32, by_day .. " " .. shining())
hour = 12
frames(600)
assert(not build.dark and shining() == by_day)

-- Back round the bend: to the same place in the station, everything as before. The station was read
-- anew meanwhile, and its wall is gone again before he sees.
stand(3700, 470, -290)
frames(5)
assert(not street.waiting())
wall.alive, ours.alive = false, false
player.turned = 100
stand(3830, 620, -290)
frames(1)
assert(down() and lies(STATION, 3830, 620, -290) and (player.held or 0) == 0, "he walks on")
assert(math.abs(player.turned - 100 - build.places.stanice.yaw) < 0.01)
assert(sky.bHidden == true and sky["Time of Day"] == 300 and sky["Sun Light Intensity"] == 0 and far_actor.bHidden == false)
assert(build.standing and build.opened)
local function hall_lamps() local n = 0
    for item in pairs(live) do local c = rawget(item, "PointLightComponent") if c and c.visible and (c.channels == "true false false" or c.channels == "false false true") then n = n + 1 end end
    return n
end
assert(hall_lamps() == 1 + 2 + 2, "the copy of the hall is lit at once " .. hall_lamps())
frames(30)
assert(down() and build.standing and build.opened)
-- He is faster than the disk: held in the dark until the station is there.
stand(3830, 1450, -500, STATION)
frames(1)
assert(street.waiting())
frames(100)
assert(street.waiting() and player.held == 1 and player.PlayerCameraManager.level == 1)
new_wall()
ours = question("STARO", -52428, 49046)
questions[2] = ours
assert(frames(100, down))
assert(wall.bHidden and not build.standing and build.opened and player.held == 0 and lies(STATION, 3830, 1450, -500))
-- And once more, now it comes in time.
stand(3600, 440, -290, STATION)
frames(1)
assert(up())
wall.alive, ours.alive = false, false
stand(3830, 620, -290)
frames(1)
assert(down() and build.standing)
new_wall()
ours = question("STARO", -52428, 49046)
questions[2] = ours
frames(1)
assert(wall.bHidden and not build.standing and build.opened and not street.waiting(), "the wall is never seen")
frames(100)
assert(down(), "he is not taken up again at once")
assert(visits == 0)
frames(100)
assert(visits == 1, "a new visit for the entrance of the station")
frames(400)
assert(visits == 1 and hall_lamps() == 2)
-- Away from the station nothing stays.
at(0, 0, 0)
frames(2200)
assert(not build.done and count() == 0, count() .. " things stay behind")
assert(ours.asks and not wall.bHidden and wall.asks, "the station is as before")

-- Too fast for it: it stays dark until the street is there. While somebody else moves him, nothing starts.
at(DOOR.x, DOOR.y, DOOR.z)
busy = true
frames(50)
assert(not build.working())
busy = false
assert(frames(20000, function() return build.opened end))
stand(3600, 440, -290, STATION)
frames(1)
assert(street.waiting() and not build.done)
assert(frames(4000, up), "he never came")
-- Something else takes him away: the sky and Prague come back.
at(500, 500, 0)
frames(1)
assert(down() and sky.bHidden == true and far_actor.bHidden == false)
-- The mod ends while he is up, or in the corridor.
at(DOOR.x, DOOR.y, DOOR.z)
frames(100)
stand(3600, 440, -290, STATION)
assert(frames(4000, up))
street.release()
assert(pawn.at.x == DOOR.x and count() == 0 and down() and sky.bHidden == true and ours.asks and not wall.bHidden)
at(DOOR.x, DOOR.y, DOOR.z)
frames(3)
assert(frames(200000, function() return build.done and build.opened end))
stand(3830, 1000, -400, STATION)
frames(2)
street.release()
assert(pawn.at.x == DOOR.x and pawn.at.y == DOOR.y and count() == 0, "he fell")

-- A picture that cannot be read: the station stays as it is in the game, and it is not tried for ever.
reset()
dead_picture = true
at(DOOR.x, DOOR.y, DOOR.z)
frames(4000)
assert(down() and (player.held or 0) == 0 and pawn.at.x == DOOR.x and count() == 0 and not wall.bHidden and wall.asks)
local tried = #files_read
frames(2000)
assert(#files_read == tried and ours.asks, "no way up, so the game asks again")
dead_picture = false

-- The light variant: smaller pictures, fewer trees, shadows only of the houses.
reset()
given.easy, files_read = true, {}
at(DOOR.x, DOOR.y, DOOR.z)
assert(frames(200000, function() return build.done end))
local small, easy_trees, easy_sections, shades = 0, 0, 0, 0
for _, file in ipairs(files_read) do if file:find("pictures-lehce/", 1, true) then small = small + 1 end end
for item in pairs(live) do
    if item.mesh then for _ in pairs(item.mesh.sections) do easy_sections = easy_sections + 1 end elseif item.StaticMeshComponent.tree then easy_trees = easy_trees + 1 assert(item.StaticMeshComponent.shadow == false) end
    for _, name in ipairs({"PointLightComponent", "SpotLightComponent"}) do if rawget(item, name) and item[name].casts then shades = shades + 1 end end
end
assert(small > 40 and #files_read == pictures and easy_trees == 34 and easy_sections == sections and shades == 0, small .. " " .. easy_trees .. " " .. shades)

-- Louder by day than by night.
assert(math.abs(street.loudness(12 * 3600) - street.LOUD) < 1e-9 and street.loudness(3 * 3600) < street.LOUD * 0.5)
io.write("BisGhost street harness passed\n")
