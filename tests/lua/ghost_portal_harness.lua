-- The mushroom in Brno is made from its real files, and pictures go from the camera and into it.
local scripts = assert(arg[1]):match("^(.*[/\\])")
local stubborn, context, mushroom = false, nil, false
package.path = scripts .. "?.lua;" .. package.path
local folder = os.tmpname()
os.remove(folder)
assert(os.execute('mkdir "' .. folder .. '" "' .. folder .. '/out" "' .. folder .. '/in"'))
folder = folder .. "/"
local clock, slow, writes, broken = 0, 0.001, true, false
os.clock = function() clock = clock + 0.0001 return clock end
local captured, late, moving, look = 0, 0, false, {Yaw = 0, Pitch = 0}
-- How many frames the game needs to write a picture meanwhile; nil when it has nothing for that.
local meanwhile, writing, ordered = nil, nil, 0
local live, exported, released, screens = {}, 0, 0, {}
local function count(kind) local n = 0 for item in pairs(live) do if not kind or item.kind == kind then n = n + 1 end end return n end
local function thing(kind)
    local methods = {
        IsValid = function(self) return self.alive end,
        SpawnActor = function(_, class, at)
            local item = thing(class.kind:match("%.(%w+)$"))
            if item.kind == "SceneCapture2D" and broken then return nil end
            live[item] = true
            return item
        end,
        K2_DestroyActor = function(self) assert(self.alive) self.alive = false live[self] = nil end,
        AddComponentByClass = function(self) self.mesh = thing("mesh") return self.mesh end,
        SetActorHiddenInGame = function(self, on) self.bHidden = on end,
        SetOwner = function(self, owner) self.owner = owner end,
        SetCastShadow = function(self, on) self.CastShadow = on end,
        SetVisibleInSceneCaptureOnly = function(self, on) self.only_lens = on end,
        SetOwnerNoSee = function(self, on) if not stubborn then self.bOwnerNoSee = on end end,
        K2_GetActorLocation = function(self) return self.at end,
        GetClass = function(self) return thing(self.kind) end,
        GetFName = function(self) return {ToString = function() return self.kind end} end,
        ImportFileAsTexture2D = function(_, _, file)
            local found = assert(io.open(file, "rb"), file)
            found:close()
            local texture = thing("picture")
            texture.file = file
            return texture
        end,
        CreateDynamicMaterialInstance = function() return thing("material") end,
        SetTextureParameterValue = function(self, slot, texture) if slot == "SlateUI" or slot == "base_color" then self.shows = texture.file end end,
        SetMaterial = function(self, section, material) self.worn = self.worn or {} self.worn[section] = material end,
        CreateMeshSection_LinearColor = function(_, _, points, corners) for _, corner in ipairs(corners) do assert(points[corner + 1]) end end,
        CreateRenderTarget2D = function(_, _, width, height) local target = thing("target") target.size = width .. "x" .. height return target end,
        ReleaseRenderTarget2D = function(_, target) target.alive = false released = released + 1 end,
        CaptureScene = function(self) assert(self.TextureTarget.alive and self.FOVAngle == 70 and self.bCaptureEveryFrame == false) captured = captured + 1 end,
        ExportToDisk = function(_, target, path, options)
            assert(target.alive and options.bAsync and options.Format == 1 and path:find("/out/draft.jpg", 1, true))
            ordered, writing = ordered + 1, {left = meanwhile, path = path}
        end,
        ExportRenderTarget = function(_, _, target, where, name)
            assert(target.alive and target.size == "320x288")
            clock, exported, late = clock + slow, exported + 1, slow * 1000
            if writes then local file = assert(io.open(where .. "/" .. name, "wb")) file:write("png") file:close() end
        end,
    }
    return setmetatable({kind = kind, alive = true}, {__index = function(self, key)
        if methods[key] then return methods[key] end
        if key == "RootComponent" or key == "PointLightComponent" or key == "SpotLightComponent" or key == "StaticMeshComponent" or key == "CaptureComponent2D" or key == "SkeletalMeshComponent" then
            rawset(self, key, thing(key))
            return rawget(self, key)
        end
        if type(key) == "string" and key:find("^%u%w+") and key ~= "Ticks" then return function() end end
    end})
end
local assets, hour, time = {}, 12, thing("time")
StaticFindObject = function(path) if path:find("ImageWrite") and not meanwhile then return nil end assets[path] = assets[path] or thing(path) return assets[path] end
LoadAsset, FName = function() end, function(name) return name end
FindFirstOf = function(name) return name == "GLOBAL_TIME_C" and time or nil end
FindAllOf = function() return {} end
local said = {}
print = function(text) said[#said + 1] = text end

local street, street_place = require("street_build"), require("street_place")
local brno, portal = require("portal_brno"), require("ghost_portal")
assert(brno.build ~= street and package.loaded.street_build == street and package.loaded.street_place == street_place, "two builders")
assert(brno.place.origin.x == require("brno_place").origin.x and street_place.origin.x == -950000)
local spots = {praha = {place = street_place, build = street}, brno = brno}
local files = scripts .. "../../../src/bis_telemetry/static/brno/hrib/"
local world, now, here = thing("world"), 0, false
local function frames(n, given, until_true)
    for _ = 1, n do
        now, late = now + 16 + late, 0
        if writing then
            writing.left = writing.left - 1
            if writing.left == 2 or writing.left == 0 then
                local file = assert(io.open(writing.path, "wb"))
                file:write(string.rep("x", 200), writing.left == 0 and "\xff\xd9" or "") file:close()
            end
            if writing.left == 0 then writing = nil end
        end
        if moving then look.Yaw = (look.Yaw + 2) % 360 end
        time["Current Time"] = {Ticks = hour * 3600 * 1e7}
        brno.tick(world, given and given.brno, here, now)
        portal.tick(world, given, spots, now, {x = 0, y = 0, z = 0}, look, context, mushroom)
        if until_true and until_true() then return true end
    end
    return not until_true
end
local function screen()
    local found
    for item in pairs(live) do
        for _, material in pairs(item.mesh and item.mesh.worn or {}) do
            local file = material.shows
            if file and (file:find("vypnuto.png", 1, true) or file:find("/in/", 1, true)) then found = file:match("[^/]+$") end
        end
    end
    return found
end
local function given(take, there) return {brno = files, folder = folder, side = "brno", live = there == true, take = take and {width = 320, height = 288, fps = 3} or nil} end
local function exists(name) local file = io.open(folder .. name, "rb") if file then file:close() end return file ~= nil end
local function send(number, name)
    local file = assert(io.open(folder .. "in/" .. name, "wb")) file:write("jpg") file:close()
    file = assert(io.open(folder .. "in/number.txt", "w")) file:write(number, " ", name, "\n") file:close()
end

-- Away from Brno, without files or without the SDK nothing is made.
frames(50, {brno = files})
here = true
frames(50, nil)
assert(count() == 0)
-- On the square it stands with its display switched off, without a camera.
assert(frames(5000, {brno = files}, function() return brno.build.done and brno.build.shown and not brno.build.changing() end), tostring(brno.build.failed))
assert(not brno.build.failed and screen() == "vypnuto.png" and count("SceneCapture2D") == 0 and not portal.working())
for item in pairs(live) do assert(not item.mesh or item.bHidden == false, "hidden") end

-- Nobody on the other side: still the same.
frames(100, given())
assert(exported == 0 and screen() == "vypnuto.png")

-- Somebody looks: the first picture comes at once, with one before it for the eye of the camera. A
-- picture that holds nothing may come three times a second; each has its own name, and the lens is only one.
frames(12, given(true, true))
assert(exported == 1 and captured == 2 and count("SceneCapture2D") == 1, exported)
frames(400, given(true, true))
assert(exported >= 8 and exported <= 16 and captured == exported + 1 + (portal.taking() and 1 or 0), exported)
assert(exists("out/00000001.png") and exists("out/00000005.png") and not exists("out/draft.png"))
-- And what comes from there is shown; when nobody is there any more, the display goes black.
send(1, "01.jpg")
frames(5, given(true))
assert(screen() == "01.jpg")
send(2, "02.jpg")
frames(5, given(true))
assert(screen() == "02.jpg")
-- By night it stays the live one.
hour = 23
frames(60, given(true))
assert(brno.build.dark and screen() == "02.jpg", tostring(screen()))
-- However far apart the pictures are, the last one stays as long as somebody is there.
frames(2000, given(true, true))
assert(screen() == "02.jpg")
frames(300, given())
assert(screen() == "vypnuto.png")
-- Nobody looks any more: the camera goes away.
frames(250, given())
assert(count("SceneCapture2D") == 0 and released == 1 and not portal.working())

-- Who makes the pictures stands in them, but does not see the figure, and it goes when no pictures are made.
local function figure() for item in pairs(live) do if item.kind == "SkeletalMeshActor" then return item end end end
local pawn = thing("BP_FirstPersonCharacter_C")
pawn.at, pawn.CapsuleComponent = {X = 100, Y = 200, Z = 300}, {CapsuleHalfHeight = 84, IsValid = function() return true end}
context = thing("playerController_C")
context.Pawn = pawn
portal.release()
frames(5, given(false, true))
assert(not figure(), "no pictures, no figure")
frames(5, given(true, true))
local own = assert(figure(), "no figure")
local part = own.SkeletalMeshComponent
assert(own.owner == pawn and part.bOwnerNoSee and part.only_lens and part.CastShadow == false and part.VisibilityBasedAnimTickOption == 0)
assert(count("SkeletalMeshActor") == 1)
mushroom = true
frames(2, given(true, true))
assert(not figure(), "a mushroom has a body")
mushroom = false
frames(100, given(true, true))
assert(figure())
frames(400, given(false, true))
assert(not figure() and not portal.working())
frames(100, given(true, true))
assert(figure())
pawn.kind = "BP_Train_8171_C"
frames(2, given(true, true))
assert(not figure(), "he sits in a train")
pawn.kind = "BP_FirstPersonCharacter_C"
-- When it cannot be hidden from him, there is rather none, and the pictures go on.
portal.release()
stubborn = true
frames(200, given(true, true))
assert(not figure() and portal.working())
stubborn = false
portal.release()
frames(100, given(true, true))
assert(figure())
frames(5, {brno = files})
assert(not figure())
context = nil

-- Pictures that hold the game are made less often, still less when he walks or looks around, but they never end.
local function pace(held, turning)
    slow, moving = held, turning
    frames(5, {brno = files})
    frames(2500, given(true, true))
    local before, from = exported, now
    frames(6000, given(true, true))
    assert(portal.working())
    return (now - from) / 1000 / (exported - before)
end
for _, one in ipairs({{0.040, false, 2.0, 2.6}, {0.040, true, 5.8, 7}, {0.083, false, 4, 5}, {0.083, true, 12, 14}, {0.6, true, 19, 25}}) do
    local every = pace(one[1], one[2])
    assert(every >= one[3] and every <= one[4], string.format("%.0f ms: every %.1f s", one[1] * 1000, every))
end
moving = false
local before = exported
-- He goes away and comes again: a new try. A game that writes no file stops at once.
frames(5, {brno = files})
slow, writes = 0.001, false
os.remove(folder .. "out/draft.png")
frames(200, given(true))
assert(exported == before + 1 and not portal.working())
frames(5, {brno = files})
broken = true
frames(100, given(true))
assert(exported == before + 1 and not portal.working(), "no camera")
broken, writes = false, true
frames(5, {brno = files})
frames(60, given(true))
assert(portal.working())

-- A game that writes the pictures meanwhile is not held, so they come often, and only whole ones get a name.
frames(5, {brno = files})
portal.release()
assert(portal.waits, "it knows that nobody writes them")
portal.waits, meanwhile, before = false, 6, exported
frames(1000, given(true, true))
assert(exported == before and ordered > 20 and not portal.waits, ordered)
local whole = 0
for number = 1, ordered do
    local file = io.open(string.format("%sout/%08d.jpg", folder, number), "rb")
    if file then whole = whole + 1 assert(file:read("a"):sub(-2) == "\xff\xd9") file:close() end
end
assert(whole >= ordered - 1, whole)
-- When none comes, the game waits for them as before, and it is not tried again.
meanwhile = 1e9
frames(400, given(true, true))
assert(portal.waits and exported > before and portal.working())
local tried = ordered
frames(5, {brno = files})
frames(300, given(true, true))
assert(ordered == tried)

-- Away from Brno everything disappears, and next time it is made again.
here = false
frames(5, {brno = files})
assert(count() == 0 and not portal.working(), count())
here = true
assert(frames(5000, {brno = files}, function() return brno.build.shown end))
brno.release()
portal.release()
assert(count() == 0)
os.execute('rm -r "' .. folder .. '"')
io.write("BisGhost portal harness passed\n")
