-- The passenger doors of the train of another player slide, also when they open for the first time.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path
StaticFindObject = function() end
FName = function(name) return name end
local train = require("ghost_train")

local function car()
    local leaf = {place = 100}
    function leaf:IsValid() return true end
    function leaf:K2_SetActorRelativeLocation(point) self.place = point.X end
    return leaf, {odds = {{visible = true, actor = leaf, door = {door = "left_door", travel = 60, pose = {point = {x = 100, y = 0, z = 0}}}}},
        swung = {}, swinging = {}, switched = {}, model = {extras = {}}, details_at = math.huge, mesh_count = 0}
end
local function run(slot, open, ms)
    for _ = 1, ms // 20 do train.update_details(nil, slot, {left_door = open}, 0, true, 0, 20, 0) end
end

local leaf, slot = car()
run(slot, false, 1000)
assert(leaf.place == 100)
run(slot, true, 40)
assert(leaf.place > 100 and leaf.place < 110, "the first opening is not a jump: " .. leaf.place)
run(slot, true, 1160)
assert(leaf.place > 105 and leaf.place < 150, "half way after half of the time: " .. leaf.place)
run(slot, true, 1200)
assert(leaf.place == 160)
run(slot, false, 40)
assert(leaf.place < 160 and leaf.place > 130)
run(slot, false, 2400)
assert(leaf.place == 100)

leaf, slot = car()
run(slot, true, 20)
assert(leaf.place == 160, "a car that comes into sight with its doors open does not open them now")
io.write("BisGhost train doors harness passed\n")
