-- The game pads the inventory to 99999 compartments and saves them all. Its component
-- is played here by the same steps as its own functions, read from the game's files.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path

local ID = "ItemTypeID_9_5A920DFF419CF2547A352E8BF363BB46"
local function name(text) return {text = text, ToString = function() return text end} end
FName = name
local function array()
    local item = {}
    return setmetatable(item, {__index = {Empty = function(self)
        if self.stuck then error("the array cannot be emptied") end
        for index = #self, 1, -1 do rawset(self, index, nil) end
    end}})
end

local function component()
    local item = {InventorySlotCount = 99999, Items = array(), Quantity = array(), full = false}
    local function find(id)
        for index = 1, #item.Items do if item.Items[index][ID].text == id then return index end end
    end
    function item:IsValid() return true end
    function item:GetAddress() return tostring(self) end
    function item:InventoryResize()
        if #self.Quantity == self.InventorySlotCount then return end
        for index = 1, self.InventorySlotCount do
            if not self.Items[index] then
                self.Items[#self.Items + 1] = {[ID] = name("None")}
                self.Quantity[#self.Quantity + 1] = 0
            end
        end
    end
    function item:InventoryItemAdd(id, count, result)
        assert(type(count) == "number")
        result.Success = false
        if self.refuse == id.text then return end
        local place = find(id.text)
        if place then
            self.Quantity[place] = self.Quantity[place] + count
        else
            for index = 1, #self.Quantity do if self.Quantity[index] == 0 then place = index break end end
            if not place then return end
            self.Items[place], self.Quantity[place] = {[ID] = id}, count
        end
        result.Success = true
    end
    function item:InventoryContainsItem(id, count, number, some, index, amount)
        local place = find(id.text)
        number.ContainsNumber = place ~= nil and self.Quantity[place] >= count
        amount.ContainsAmount = place and self.Quantity[place] or 0
    end
    function item:LoadInventory(saved)
        self.InventorySlotCount = 99999
        self.Items:Empty()
        self.Quantity = array()
        for index, id in ipairs(saved.IDs) do
            self.Items[index], self.Quantity[index] = {[ID] = name(id)}, saved.Quantities[index]
        end
    end
    function item:SaveInventory()
        local saved = {IDs = {}, Quantities = {}}
        for index = 1, #self.Items do
            saved.IDs[index], saved.Quantities[index] = self.Items[index][ID].text, self.Quantity[index]
        end
        return saved
    end
    return item
end

local function holds(item)
    local list = {}
    for index = 1, #item.Items do
        if item.Quantity[index] ~= 0 then list[#list + 1] = item.Items[index][ID].text .. "=" .. item.Quantity[index] end
    end
    return table.concat(list, " ")
end

local inventory = require("ghost_inventory")
local now = 0
local function run(item, times)
    local pawn = {AC_Inventory = item, IsValid = function() return true end}
    for _ = 1, times or 3 do now = now + 1000; inventory.tick({Pawn = pawn}, now) end
end
local THINGS = "0=1 2=2 1=1 1002=4 BisSpray=1"
local function big()
    local item = component()
    item:LoadInventory({IDs = {"0", "2", "1", "1002", "BisSpray"}, Quantities = {1, 2, 1, 4, 1}})
    item:InventoryResize()
    assert(#item.Items == 99999 and #item.Quantity == 99999, "the game pads it")
    return item
end

-- Nothing is lost and the game may save a few compartments only.
local item = big()
run(item)
assert(#item.Items == 105 and #item.Quantity == 105, "the empty compartments are gone: " .. #item.Items)
assert(holds(item) == THINGS, holds(item))
item:InventoryResize()
assert(#item.Items == 105, "the late padding of the game finds nothing to do")

-- The small save loads again, with the SDK and without it, and is trimmed again.
local saved = item:SaveInventory()
assert(#saved.IDs == 105)
local again = component()
again:LoadInventory(saved)
assert(holds(again) == THINGS)
again:InventoryResize()
assert(#again.Items == 99999 and holds(again) == THINGS)
inventory.reset()
run(again)
assert(#again.Items == 105 and holds(again) == THINGS)

-- There is room for new things, and more of the old ones still add up.
for index = 1, 100 do
    local result = {}
    again:InventoryItemAdd(name("new" .. index), 1, result)
    assert(result.Success, "there is room for thing " .. index)
end
again:InventoryItemAdd(name("1002"), 3, {})
assert(again.Quantity[4] == 7)

-- A hole after something used up, and a thing at the very end.
inventory.reset()
local holes = big()
holes.Items[2], holes.Quantity[2] = {[ID] = name("None")}, 0
holes.Items[99999], holes.Quantity[99999] = {[ID] = name("last")}, 9
run(holes)
assert(holds(holes) == "0=1 1=1 1002=4 BisSpray=1 last=9", holds(holes))

-- One thing in two compartments.
inventory.reset()
local double = big()
double.Items[8], double.Quantity[8] = {[ID] = name("1002")}, 2
run(double)
assert(#double.Items == 105 and holds(double) == "0=1 2=2 1=1 1002=6 BisSpray=1", holds(double))

-- An empty inventory of a new player.
inventory.reset()
local new = component()
new:InventoryResize()
run(new)
assert(#new.Items == 100 and holds(new) == "")

-- The inventory of an older game is left as it is.
inventory.reset()
local old = component()
old:LoadInventory({IDs = {"0", "None"}, Quantities = {1, 0}})
run(old)
assert(#old.Items == 2 and old.InventorySlotCount == 99999)

-- When the array cannot be emptied, nothing changes and nobody tries again.
inventory.reset()
local stuck = big()
rawset(stuck.Items, "stuck", true)
run(stuck)
assert(#stuck.Items == 99999 and holds(stuck) == THINGS and stuck.InventorySlotCount == 99999)

-- When the game does not take a thing back, the player is not left without it.
inventory.reset()
local refused = big()
refused.refuse = "1002"
local add, asked = refused.InventoryItemAdd, 0
function refused:InventoryItemAdd(id, count, result)
    if id.text == "1002" then asked = asked + 1; if asked > 1 then self.refuse = nil end end
    return add(self, id, count, result)
end
run(refused)
assert(holds(refused) == THINGS and #refused.Items == 99999, "everything is back in the big inventory: " .. holds(refused))

-- No figure, no inventory.
inventory.tick(nil, now + 5000)
inventory.tick({}, now + 9000)
print("BisGhost inventory harness passed")
