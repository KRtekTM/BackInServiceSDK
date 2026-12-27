-- Paintings: the list of the SDK, their growth, order, windows and washing.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path
FName = function(text) return text end

local function object(name, fields)
    local item = fields or {}
    item.name, item.calls = name, {}
    function item:IsValid() return not self.dead end
    function item:GetAddress() return self.name end
    return setmetatable(item, {__index = function(self, key)
        if type(key) ~= "string" or not key:match("^Set") then return nil end
        return function(_, ...) self.calls[key] = {...} end
    end})
end

local ue, can, window, ride = require("ghost_unreal"), require("ghost_can"), require("ghost_window"), require("ghost_ride")
local graffiti = require("ghost_graffiti")

-- A decal on a wall: X into it, the top of the letters up, readable from the
-- side of the painter (Z of the decal to the painter's right).
for _, case in ipairs({{{x = 1, y = 0, z = 0}}, {{x = 0, y = -1, z = 0}}, {{x = 0.6, y = 0.8, z = 0}}, {{x = 0, y = 0, z = 1}, {x = 0, y = 1, z = 0}}}) do
    local normal, up = case[1], case[2] or {x = 0, y = 0, z = 1}
    local turn = ue.quaternion(graffiti.rotation(normal, up))
    local into, down = ue.rotate(turn, {x = 1, y = 0, z = 0}), ue.rotate(turn, {x = 0, y = 1, z = 0})
    for _, axis in ipairs({"x", "y", "z"}) do
        assert(math.abs(into[axis] + normal[axis]) < 1e-6 and math.abs(down[axis] + up[axis]) < 1e-6)
    end
end
assert(not graffiti.rotation({x = 0, y = 0, z = 1}, {x = 0, y = 0, z = 1}))

-- The columns of a picture over a wall, a closed door and an open one.
local body, leaf, plate = object("body"), object("leaf"), object("plate")
local car, door = object("car"), object("door")
function body:GetOwner() return car end
function plate:GetOwner() return car end
function leaf:GetOwner() return door end
local behind = {}
local system = object("system")
function system:LineTraceSingle(_, from, _, _, _, _, _, hit)
    local found = behind(from.Y)
    if not found then return false end
    hit.Component, hit.Distance = {Get = function() return found[1] end}, 10 + found[2]
    return true
end
StaticFindObject = function(path)
    if path:find("KismetSystemLibrary", 1, true) then return system end
    return object(path)
end
local pose = {point = {x = 0, y = 0, z = 0}, rotation = {pitch = 0, yaw = 0, roll = 90}}
behind = function(y) return math.abs(y) > 30 and {body, 0} or math.abs(y) < 5 and {plate, -0.3} or {body, 0} end
local runs, gap = window.runs({}, pose, 50, body)
assert(#runs == 1 and not gap and runs[1].body and runs[1].first == 0 and runs[1].last == 1 and math.abs(runs[1].depth) < 1e-9)
behind = function(y) return y > 0 and {body, 0} or {leaf, 3.9} end
runs, gap = window.runs({}, pose, 50, body)
assert(#runs == 2 and not gap and runs[1].body ~= runs[2].body)
for _, run in ipairs(runs) do assert(run.last - run.first == 0.5 and run.parent == (run.body and body or leaf)) end
behind = function(y) return y > 0 and {body, 0} or nil end
runs, gap = window.runs({}, pose, 50, body)
assert(#runs == 1 and gap)

-- The list in the file.
local folder = os.tmpname()
os.remove(folder)
folder = folder:gsub("\\", "/"):match("[^/]+$"):gsub("%.", "") .. "-"
graffiti.setup(folder .. "feed.json")
local listed = "graffiti.json"
assert(not io.open(listed, "rb"), "run it in a folder without graffiti.json")
local function write(text)
    local file = assert(io.open(listed, "wb"))
    file:write(text)
    file:close()
end
local loaded, decals, sheets = {}, {}, {}
function can.picture(_, path) loaded[#loaded + 1] = path; return object(path) end
local statics = object("statics")
local function decal(kind)
    return function(_, _, _, size, at)
        local made = object(kind .. #decals)
        local material = object("material")
        function material:SetTextureParameterValue(_, texture) self.texture = texture end
        function material:K2_GetTextureParameterValue() return self.texture end
        function made:CreateDynamicMaterialInstance() return material end
        function made:K2_DestroyComponent() self.dead = true end
        made.material, made.size, made.at = material, size, at
        decals[#decals + 1] = made
        return made
    end
end
statics.SpawnDecalAtLocation, statics.SpawnDecalAttached = decal("wall"), decal("car")
StaticFindObject = function(path) return path:find("GameplayStatics", 1, true) and statics or object(path) end
function ride.car(seat) if seat.car == "A" then return {point = {x = 0, y = 0, z = 0}, rotation = {pitch = 0, yaw = 0, roll = 0}}, body end end
local open = true
function window.runs()
    if open then return {{body = true}}, true end
    return {{body = true}, {body = false}}, false
end
function window.create(_, _, _, _, _, _, run, layer)
    local made = {actor = object("sheet"), layer = layer, body = run.body}
    function made.actor:K2_DestroyActor() self.dead = true end
    sheets[#sheets + 1] = made
    return made
end
function window.picture(item, texture) item.texture = texture end

local function item(id, more)
    return ('{"id":%d,"at":[1,2,3,0,0,90],"image":"a.png","width":500,"stages":4%s}'):format(id, more or "")
end
write('{"revision":7,"pieces":[' .. item(11) .. "," .. item(12, ',"with":"p","car":"A"') .. "," .. item(13, ',"with":"p","car":"A"')
    .. "," .. item(14, ',"with":"p","car":"gone"') .. "," .. item(15, ',"world_id":"other"') .. ',{"id":16,"at":["x"]}]}')
local now = 1000
local payload = {graffiti = 7, painting = {["11"] = 0, ["12"] = 0.5}, spray = {}}
local function tick()
    now = now + 2500
    graffiti.tick({}, "here", payload, {}, {}, {x = 0, y = 0, z = 0}, now)
end
tick()
assert(#decals == 2, "a bare wall, a car that is away and another map show nothing")
assert(loaded[1] == "a-2.png" and loaded[2] == "a.png", "as much of the picture as was painted")
assert(decals[1].calls.SetSortOrder[1] < decals[2].calls.SetSortOrder[1], "newer paint is on top")
assert(#sheets == 2 and sheets[1].body and sheets[1].layer < sheets[2].layer, "the door is open")
open = false
tick()
assert(#sheets == 4 and not sheets[3].body and not sheets[4].body)
tick()
assert(#sheets == 4)
payload.painting = {["11"] = 0.3, ["12"] = 0.75}
tick()
assert(#decals == 3 and decals[1].material.texture.name == "a-3.png" and sheets[1].texture.name == "a-3.png")
assert(decals[3].at.X + decals[3].size.X >= 26 and decals[3].at.X - decals[3].size.X <= 1 - 14 + 1e-6, "deep enough for a wall behind its box")
payload.painting = {}
tick()
assert(decals[1].material.texture.name == "a.png" and decals[3].material.texture.name == "a.png")

-- Washed, and the other player is gone from the room.
write('{"revision":8,"pieces":[]}')
payload.graffiti = 8
tick()
for _, made in ipairs(decals) do assert(made.dead) end
for _, made in ipairs(sheets) do assert(made.actor.dead) end
graffiti.tick({}, "here", {}, {}, {}, {x = 0, y = 0, z = 0}, now)
os.remove(listed)
io.write("BisGhost graffiti harness passed\n")
