local ue = require("ghost_unreal")
local inventory = {}

-- Half a second after a map starts, the game pads the player's inventory to 99999
-- compartments and saves every one of them. The save then has 26 MB instead of a few
-- kB, Steam takes no more than 10 MB for this game and removes it from the cloud.
-- So the empty compartments go away here, in memory only: the file is written by the
-- game itself when it saves next, and a game without the SDK reads it as any other.
-- The things are put back by the game's own functions, which also ignore the order.
local ID = "ItemTypeID_9_5A920DFF419CF2547A352E8BF363BB46"
local ASK_MS = 500
-- More kinds of things than the game has. A new kind needs a free compartment.
local FREE = 100
local BIG = 1000

local next_ask, given_up = 0, false

function inventory.reset() next_ask, given_up = 0, false end

-- What the player has: every compartment with something in it. The game adds the
-- same thing to one compartment, so two of them with one name count together.
local function things(items, quantity, count)
    local list, known = {}, {}
    for index = 1, count do
        local amount = quantity[index]
        if amount ~= 0 then
            local text = items[index][ID]:ToString()
            local thing = known[text]
            if thing then
                thing.amount = thing.amount + amount
            else
                thing = {text = text, amount = amount}
                list[#list + 1], known[text] = thing, thing
            end
        end
    end
    return list
end

local function rebuild(component, list, slots)
    component.InventorySlotCount = slots
    component.Items:Empty()
    component.Quantity:Empty()
    if #component.Items ~= 0 or #component.Quantity ~= 0 then error("the inventory cannot be emptied") end
    component:InventoryResize()
    for _, thing in ipairs(list) do component:InventoryItemAdd(FName(thing.text), thing.amount, {}) end
end

local function complete(component, list, slots)
    if #component.Items ~= slots or #component.Quantity ~= slots then return false end
    for _, thing in ipairs(list) do
        local found = {}
        component:InventoryContainsItem(FName(thing.text), thing.amount, {}, {}, {}, found)
        if found.ContainsAmount ~= thing.amount then return false end
    end
    return true
end

local function trim(component, count)
    local before = component.InventorySlotCount
    local list = things(component.Items, component.Quantity, count)
    local slots = #list + FREE
    local ok, why = pcall(rebuild, component, list, slots)
    if ok and complete(component, list, slots) then
        print(string.format("[BisGhost] inventory: %d compartments instead of %d, %d kinds of things kept", slots, count, #list))
        return
    end
    given_up = true
    if #component.Items == count then
        component.InventorySlotCount = before
    else
        rebuild(component, list, count)
    end
    print("[BisGhost] inventory left as the game made it: " .. tostring(why or "something was missing"))
end

function inventory.tick(context, now)
    if given_up or now < next_ask then return end
    next_ask = now + ASK_MS
    local component = ue.get(ue.get(context, "Pawn"), "AC_Inventory")
    if not ue.valid(component) then return end
    local ok, count = pcall(function() return #component.Quantity end)
    if not ok or type(count) ~= "number" or count <= BIG then return end
    local done, why = pcall(trim, component, count)
    if not done then
        given_up = true
        print("[BisGhost] inventory: " .. tostring(why))
    end
end

return inventory
