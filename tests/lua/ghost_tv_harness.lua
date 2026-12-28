-- The television: where it is, who drives, what the others see and what is drawn.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. script_path:gsub("ue4ss.*", "") .. "tests/lua/?.lua;" .. package.path
FName = function(text) return text end

local function object(name, fields)
    local item = fields or {}
    item.name, item.dead = name, false
    function item:IsValid() return not self.dead end
    function item:GetFName() return {ToString = function() return name end} end
    return item
end

local ue, can, widget = require("ghost_unreal"), require("ghost_can"), require("ghost_widget")
local tv, vlak, levels = require("ghost_tv"), require("ghost_vlak"), require("ghost_vlak_levels")
local solutions = require("vlak_solutions")

local body = object("StaticMeshActor_83103", {StaticMeshComponent = object("c", {StaticMesh = object("SM_Television")})})
function body:K2_GetActorLocation() return {X = 0, Y = 0, Z = 0} end
function body:K2_GetActorRotation() return {Pitch = 0, Yaw = 0, Roll = 0} end
local draws, frames, targets, sheets = {}, 0, 0, {}
local library = object("library")
function library:CreateRenderTarget2D() targets = targets + 1; return object("target") end
function library:BeginDrawCanvasToRenderTarget(_, _, canvas)
    frames = frames + 1
    canvas.Canvas = {K2_DrawTexture = function(_, _, at, size, from) draws[#draws + 1] = {at, size, from} end}
end
local cleared = 0
function library:ClearRenderTarget2D() cleared = cleared + 1 end
function library:EndDrawCanvasToRenderTarget() end
StaticFindObject = function(path)
    if path:find("StaticMeshActor_83103", 1, true) then return body end
    if path:find("KismetRenderingLibrary", 1, true) then return library end
    return object(path)
end
function ue.spawn()
    local made = object("sheet")
    function made:K2_DestroyActor() self.dead = true end
    function made:AddComponentByClass()
        return setmetatable(object("mesh"), {__index = function(_, key)
            if key == "CreateDynamicMaterialInstance" then return function() return object("paint", {SetTextureParameterValue = function() end, SetVectorParameterValue = function() end}) end end
            return function() end
        end})
    end
    sheets[#sheets + 1] = made
    return made
end
function can.picture() return object("atlas") end
local hints = {}
function widget.create(_, text) hints[#hints + 1] = {text = text, visible = true}; return hints[#hints] end
function widget.valid(item) return item ~= nil end
function widget.set_text(item, text) item.text = text end
function widget.show(item, visible) item.visible = visible end
function widget.remove() end

local key
local X, Y, Z = tv.sets[1].point.x, tv.sets[1].point.y, tv.sets[1].point.z
local context = object("controller", {bShowMouseCursor = false, Pawn = object("pawn")})
function context:WasInputKeyJustPressed(asked) return asked.KeyName == key end
local now, here = 1000, {x = X + 100, y = Y, z = Z}
local payload = {tv_tiles = "tiles.png"}
local function tick(pressed, times, map)
    for _ = 1, times or 1 do
        now, key = now + vlak.TICK_MS, pressed
        tv.tick({}, map or "Metromap_03_23", context, payload, here, now)
        pressed = nil
    end
end
local function sent()
    local id, level, run, moves = tv.export():match('^,"tv":{"set":"([a-z0-9_]+)","level":(%d+),"run":(%d+),"moves":"(%u*)"}$')
    return tonumber(level), tonumber(run), moves, id
end

-- Off until somebody near on foot turns it on.
tick(nil, 5)
assert(tv.export() == "" and targets == 0 and #hints == 0)
here = {x = X + 1000, y = Y, z = Z}
tick("NumPadFive")
here = {x = X + 100, y = Y, z = Z}
context.Pawn.Loco = object("train")
tick("NumPadFive")
context.Pawn.Loco, context.bShowMouseCursor = nil, true
tick("NumPadFive")
context.bShowMouseCursor = false
tick("NumPadFive", 1, "Another_map")
assert(tv.export() == "", "far away, in a cab, in a menu and on another map the keys do nothing")
tick("NumPadZero")
assert(tv.export() == "")
now, key = now + 100, "NumPadFive"
tv.tick({}, "Metromap_03_23", context, payload, here, now, true)
assert(tv.export() == "", "with the map open the numeric keyboard belongs to it")
tick("NumPadFive")
local level, run, moves = sent()
assert(level == 1 and run > 0 and moves == "" and targets == 2 and frames == 2 and hints[1].visible)
assert(#draws > 20 * 12, "the whole board and the text")
for _, item in ipairs(draws) do
    local limit = item[2].Y == 16 and {320, 208} or {1104, 720}
    assert(item[1].X + item[2].X <= limit[1] and item[1].Y + item[2].Y <= limit[2] and item[1].Y >= 0 and item[3].X < 1 and item[3].Y < 1)
end

-- The face covers the tube and never leaves the picture with its margin.
local vertices, triangles, normals, uvs = tv.face()
assert(#vertices == #normals and #vertices == #uvs and #triangles % 3 == 0)
for _, corner in ipairs(triangles) do assert(vertices[corner + 1]) end
for index, vertex in ipairs(vertices) do
    assert(uvs[index].X >= 0 and uvs[index].X <= 1 and uvs[index].Y >= 0 and uvs[index].Y <= 1)
    assert(vertex.X >= 12.5 and vertex.X <= 16.9 and math.abs(vertex.Y) < 16)
end
assert(vertices[1].X > 16.6 and uvs[1].X == 0.5)

-- Only changes are drawn later.
draws = {}
tick(nil)
assert(#draws < 100)

-- The waves and hops are seen but the picture stays within the margin of the screen.
local widest, highest, moved = 0, 0, 0
for time = 0, 60000, 30 do
    for row = 0, 25 do
        local sway = tv.sway(row / 26, time)
        widest = math.max(widest, math.abs(sway))
        moved = math.max(moved, math.abs(sway - tv.sway(row / 26, time + 30)))
        assert(math.abs(sway - tv.sway((row + 1) / 26, time)) < 6, "the lines are not torn apart")
    end
    highest = math.max(highest, math.abs(tv.hop(time)))
end
assert(widest > 3 and widest < 6 and highest > 5 and highest < 10 and moved < 1)

-- The grain moves for those near, a far picture is drawn only when it changes.
local before = cleared
tick(nil, 4)
assert(cleared == before + 4)
here = {x = X - 2000, y = Y, z = Z}
-- Six pictures of the animation in a second, not one for every moment of the grain.
before = cleared
for _ = 1, 100 do
    now = now + 10
    tv.tick({}, "Metromap_03_23", context, payload, here, now)
end
assert(cleared - before >= 5 and cleared - before <= 8)
here = {x = X + 100, y = Y, z = Z}

-- The author's solution opens the gate and the next level follows by itself.
local names = {U = "NumPadEight", L = "NumPadFour", R = "NumPadSix", D = "NumPadTwo"}
local solution = solutions[1]
local guard = 0
while sent() == 1 do
    local _, _, done = sent()
    guard = guard + 1
    assert(guard < 5000 and solution:sub(1, #done) == done, "the train goes as it is told")
    tick(names[solution:sub(#done + 1, #done + 1)])
end
level = sent()
assert(level == 2)
tick("NumPadThree")
local _, second = sent()
assert(sent() == 1 and second > run, "every start has a higher number")
tick("NumPadThree")
assert(sent() == #levels)
tick("NumPadZero")
level, run = sent()
assert(level == 0 and run > second and sheets[1].dead, "switched off for the others too")

-- In a room: what somebody else plays is only watched while they play.
tv.release()
payload = {tv_tiles = "tiles.png", room = {}, player_id = "me",
    tv = {{set = "dejvicka", world_id = "Metromap_03_23", by = "other", level = 1, run = 5, moves = solution:sub(1, 3), busy = true}}}
draws = {}
tick(names.R, 3)
assert(tv.export() == "" and #draws > 200)
payload.tv[1].busy = false
tick(names[solution:sub(4, 4)], 4)
level, run, moves = sent()
assert(level == 1 and run == 5 and moves:sub(1, 4) == solution:sub(1, 4), "the game goes on where the other left it")
tick(nil, 12)
assert(tv.export() == "", "the relay kept the game of the other")
payload.tv[1].world_id = "elsewhere"
tick()
payload.tv = nil
tick()
assert(sheets[#sheets].dead, "nobody plays any more")
tv.release()
-- The clock starts again with every map.
now, payload = 10, {tv_tiles = "tiles.png"}
local before = #hints
tick("NumPadFive")
assert(#hints == before + 1 and sent() == #levels, "the last level is remembered")
tick(nil, 80)
assert(not hints[#hints].visible, "the keys are told only at the beginning")
tv.release()

-- The monitors on the platforms: from the camera to the game and back.
local names_seen = {}
for index, item in ipairs(tv.sets) do
    assert(not names_seen[item.id] and item.id:match("^[a-z0-9_]+$") and #item.id <= 32)
    names_seen[item.id] = true
    for other = 1, index - 1 do
        local a, b = item.point, tv.sets[other].point
        assert((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2 > 1000 ^ 2, "only the nearest one is watched")
    end
end
assert(#tv.sets == 24)
local materials, screens = {}, {}
local function monitor(path)
    if screens[path] then return screens[path] end
    local component = object("c", {StaticMesh = object("MALO_props_V2_CCTV")})
    function component:SetMaterial(_, material) materials[path] = material.name end
    function component:CreateDynamicMaterialInstance()
        materials[path] = "game"
        return object("paint", {SetTextureParameterValue = function() end, SetVectorParameterValue = function() end})
    end
    screens[path] = object("actor", {StaticMeshComponent = component})
    return screens[path]
end
local plain = StaticFindObject
StaticFindObject = function(path)
    for index = 2, #tv.sets do if tv.sets[index].path == path then return monitor(path) end end
    return plain(path)
end
local first, second_one = tv.sets[2], tv.sets[3]
local function below(item) here = {x = item.point.x - 130, y = item.point.y, z = item.point.z - 157} end
local view = {Pitch = 30, Yaw = 180, Roll = 0}
function context:GetControlRotation() return view end
hints, payload, now = {}, {tv_tiles = "tiles.png", room = {}, player_id = "me"}, 10
below(first)
tick(nil, 3)
assert(#hints == 0 and tv.export() == "", "who does not look at it is not told")
view = {Pitch = 30, Yaw = 0, Roll = 0}
tick(nil, 3)
assert(hints[1].visible and hints[1].text:find("5 přepne", 1, true))
tick("NumPadSix")
assert(tv.export() == "")
tick("NumPadFive")
local _, _, _, id = sent()
assert(id == first.id and materials[first.path] == "game" and hints[1].text:find("na kameru", 1, true))
payload.tv = {{set = first.id, world_id = "Metromap_03_23", by = "me", level = #levels, run = 1, moves = "", busy = true},
    {set = second_one.id, world_id = "Metromap_03_23", by = "other", level = 1, run = 5, moves = solution:sub(1, 3), busy = true}}
below(second_one)
tick(nil, 2)
assert(materials[first.path]:find("NewTextureRenderTarget2D_Mat", 1, true) and materials[second_one.path] == "game", "each has its own game")
_, _, _, id = sent()
assert(id == first.id, "the own game is not taken for that of the other television")
tick(names.R, 2)
assert(select(4, sent()) == first.id, "somebody else drives here")
below(first)
tick(nil, 2)
assert(materials[first.path] == "game" and materials[second_one.path] ~= "game")
tick("NumPadZero")
assert(sent() == 0 and materials[first.path] ~= "game" and hints[1].text:find("5 přepne", 1, true), "back on the camera")
tick("NumPadFive")
tv.release()
assert(materials[first.path] ~= "game")
print("BisGhost tv harness passed")
