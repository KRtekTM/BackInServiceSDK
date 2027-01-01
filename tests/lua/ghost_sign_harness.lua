-- The destination on the player's own train in the letters the font of the board has.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path

local function object(name, fields)
    local item = fields or {}
    function item:IsValid() return not self.dead end
    function item:GetAddress() return tostring(self) end
    function item:GetFName() return {ToString = function() return name end} end
    return item
end
FText = function(text) return {ToString = function() return text end} end
FName = function(name) return {ToString = function() return name end} end
StaticFindObject = function() return nil end
FindFirstOf = function() return nil end
local cars = {}
FindAllOf = function(name) return name == "BP_train_master_BASE_C" and cars or {} end

local train, sign = require("ghost_train"), require("ghost_sign")
for text, shown in pairs({["ZKÓŠKA"] = "ZKóŠKA", ["ŽELIVSKÉHO"] = "ŽELIVSKéHO", ["ĎÁBLICE"] = "DÁBLICE", ["Depo Hostivař"] = "Depo Hostivař",
    ["NÝŘANY"] = "NýŘANY", ["KÖLN"] = "KOLN", ["A/B"] = "A-B", [""] = ""}) do
    assert(train.legible(text) == shown, text .. " -> " .. train.legible(text))
    assert(train.legible(shown) == shown, "once is enough")
end

local writes = 0
local function car(font, text)
    local board = object("TextRender", {Font = object(font), Text = FText(text)})
    function board:SetText(value) self.Text = value writes = writes + 1 end
    local item = object("car", {door_front_front_BP1 = object("door", {ChildActor = object("child", {TextRender = board})})})
    cars[#cars + 1] = item
    return item, board
end
local loco, front = car("FiraSans-Regular_Font2", "ZKÓŠKA")
local _, back = car("FiraSans-Regular_Font2", "ZKÓŠKA")
local _, other_font = car("RobotoDistanceField", "ZKÓŠKA")
cars[4] = object("wagon")
for _, one in ipairs(cars) do one.Loco = loco end
local walker = object("walker")
local context = object("controller", {Pawn = walker})
local now = 1000
local function run() for _ = 1, 10 do now = now + 500 sign.tick(context, now) end end
run()
assert(writes == 0, "a train of nobody")
context.Pawn = loco
run()
assert(front.Text:ToString() == "ZKóŠKA" and back.Text:ToString() == "ZKóŠKA" and other_font.Text:ToString() == "ZKÓŠKA")
assert(writes == 2, "written only once")
context.Pawn = walker
front.Text = FText("ŽELIVSKÉHO")
run()
assert(front.Text:ToString() == "ŽELIVSKéHO" and writes == 3, "also a new one, after he has left the cab")

print("BisGhost sign harness passed")
