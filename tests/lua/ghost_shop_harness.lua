-- The shop with the torch also sells the marker, the can and the radio: the
-- conversation is walked through the way the game does it.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path

local function name(text) return {text = text, ToString = function() return text end} end
FName = name
local function object(kind, fields)
    local item = fields or {}
    function item:IsValid() return not self.dead end
    function item:GetAddress() return tostring(self) end
    function item:GetFName() return name(kind) end
    function item:GetClass() return object(kind) end
    return item
end
local texts = {}
package.preload.ghost_widget = function() return {
    create = function(_, text) local item = {text = text}; texts[#texts + 1] = item; return item end,
    remove = function(item) if item then item.removed = true end end,
    valid = function(item) return item ~= nil and not item.removed end,
} end

-- The structures of the game, which make their fields by themselves.
local OTHER, PLAYER, NAME = "Other_2_4E70A0EA4CDD8A52455123B9E7FB3DD4", "Player_5_0395007944AB0B28CB387C886D347592", "DialogName_9_F9D156C54AD0A5A4A071FF96F37A987B"
local TEXT, COMMAND, CALL = "TextSegment_11_383CD3A84A20D975BB951D9C0F9C953A", "Command_5_9362E5044BA85A2CA710DF9EE5FA5B47", "CallDialog_7_BF1AAACA4CA41B701F6430AEEA52BC98"
local function array(make)
    return setmetatable({}, {__newindex = function(self, index, value)
        assert(index == #self + 1, "an array grows by one")
        rawset(self, index, make(value))
    end})
end
local function option() return {[TEXT] = array(function(text) return name(text) end), [COMMAND] = name("None"), [CALL] = name("None")} end
local function branch() return {[OTHER] = option(), [PLAYER] = array(option), [NAME] = name("None")} end

local inventory, money = {}, 0
local pawn = object("BP_FirstPersonCharacter_C", {InDialog = false, AC_Inventory = object("inventory")})
function pawn.AC_Inventory:InventoryContainsItem(id, count, found) found.ContainsNumber = (inventory[id.text] or 0) >= count end
local dialogs, opened = {}, 0
FindAllOf = function(class) return class == "BP_Dialog_V2_C" and dialogs or {} end

local function conversation(npc, answers)
    local dialog = object("dialog", {Dialogs = array(branch), DialogIndex = 0, Player = pawn, NPC = object(npc),
        Widget = object("widget", {IsVisible = function() return true end})})
    dialog.Dialogs[1] = {}
    dialog.Dialogs[1][NAME] = name("0")
    dialog.Dialogs[1][OTHER][TEXT][1] = "Pěkný den pane strojvůdce."
    for index = 1, answers do
        dialog.Dialogs[1][PLAYER][index] = {}
        dialog.Dialogs[1][PLAYER][index][TEXT][1] = "answer"
    end
    function dialog:MakeNameList()
        self.names = {}
        for index = 1, #self.Dialogs do
            local text = self.Dialogs[index][NAME].text
            assert(not self.names[text], "every branch has its own name")
            self.names[text] = index
        end
    end
    local function run(command)
        local yes
        for part in command:gmatch("[^;]+") do
            local verb, what, count = part:match("^(%S+) (%S+) ?(%S*)$")
            if verb == "ItemCheck" then yes = (inventory[what] or 0) >= tonumber(count)
            elseif verb == "ItemAdd" then inventory[what] = (inventory[what] or 0) + tonumber(count)
            elseif verb == "MoneyCheck" then yes = money >= tonumber(what)
            elseif verb == "MoneyRemove" then money = money - tonumber(what)
            else assert(command == "None", command) end
        end
        return yes
    end
    function dialog:OpenBranch(id)
        opened = opened + 1
        local index = self.names[id.text]
        if not index then assert(id.text == "None", id.text); self.over = true; pawn.InDialog = false; return end
        self.DialogIndex = index - 1
        local at = self.Dialogs[index]
        local yes = run(at[OTHER][COMMAND].text)
        assert(#at[PLAYER] >= 1 and #at[PLAYER] <= 3, "the game has three buttons")
        if at[OTHER][TEXT][1].text == "if" then return self:choose(yes and 1 or 2) end
        if id.text:find("^Bis") then for language = 1, 6 do assert(#at[OTHER][TEXT][language].text > 3) end end
    end
    function dialog:choose(number)
        local answer = self.Dialogs[self.DialogIndex + 1][PLAYER][number]
        run(answer[COMMAND].text)
        self:OpenBranch(answer[CALL])
    end
    function dialog:pick(part)
        local at = self.Dialogs[self.DialogIndex + 1]
        for index = 1, #at[PLAYER] do
            if at[PLAYER][index][TEXT][1].text:find(part, 1, true) then return self:choose(index) end
        end
        error("no answer with " .. part)
    end
    function dialog:says(part) return self.Dialogs[self.DialogIndex + 1][OTHER][TEXT][1].text:find(part, 1, true) ~= nil end
    dialogs[#dialogs + 1] = dialog
    return dialog
end

local shop = require("ghost_shop")
local context, payload, now = object("controller", {Pawn = pawn}), {config = {buy_equipment = true}}, 0
local function tick(count) for _ = 1, count or 1 do now = now + 20; shop.tick(object("world"), context, payload, now) end end
local function shown() return #texts > 0 and not texts[#texts].removed end

assert(shop.GOODS.marker.price < shop.GOODS.can.price and shop.GOODS.can.price < shop.GOODS.radio.price and shop.GOODS.radio.price == 500)
assert(not shop.owns(pawn, "marker", payload, now) and shop.owns(pawn, "marker", {config = {}}, now) and shop.owns(pawn, "radio", {}, now))

-- An older conversation is still in the world.
local old = conversation("BP_UE5_clerk_C", 2)
old.Widget.dead = true
local talk = conversation("BP_UE5_clerk_C", 2)
tick()
assert(#talk.Dialogs == 1, "nobody talks yet")
pawn.InDialog = true
tick(3)
assert(#old.Dialogs == 1 and #talk.Dialogs[1][PLAYER] == 3 and opened == 1, "it is shown again once")
money = 100
talk:pick("Nemáte fix")
assert(talk:says("80 Kč") and talk:says("200 Kč") and talk:says("500 Kč"))
talk:pick("vysílačku")
talk:pick("beru")
assert(talk:says("peníze") and money == 100 and not inventory.BisRadio)
talk:pick("levnějšího")
talk:pick("fix")
talk:pick("beru")
assert(talk:says("Tady je") and money == 20 and inventory.BisMarker == 1)
talk:pick("ještě něco")
talk:pick("fix")
assert(talk:says("už přece máte"))
talk:pick("nashledanou")
assert(talk.over and money == 20 and inventory.BisMarker == 1)
tick(60)
assert(shop.owns(pawn, "marker", payload, now) and not shop.owns(pawn, "can", payload, now))

-- The next visit, with money for everything.
money, dialogs = 1000, {}
talk = conversation("BP_UE5_clerk_C", 2)
pawn.InDialog = true
tick(2)
talk:pick("Nemáte fix")
talk:pick("sprej")
talk:pick("beru")
talk:pick("ještě něco")
talk:pick("vysílačku")
talk:pick("beru")
talk:pick("Díky")
assert(money == 300 and inventory.BisSpray == 1 and inventory.BisRadio == 1)

-- Other people, a conversation without room for it, and a room that gives everything.
for _, case in ipairs({{"ridic__2__C", 2, true}, {"BP_UE5_clerk_C", 3, true}, {"BP_UE5_clerk_C", 2, false}}) do
    pawn.InDialog, dialogs = false, {}
    tick()
    talk = conversation(case[1], case[2])
    payload.config.buy_equipment, pawn.InDialog = case[3], true
    tick(3)
    assert(#talk.Dialogs == 1 and #talk.Dialogs[1][PLAYER] == case[2])
end

-- Where to buy it.
payload.config.buy_equipment = true
assert(not shown())
shop.missing(now)
tick(2)
assert(shown() and texts[#texts].text:find("Dejvická", 1, true))
tick(400)
assert(not shown())
print("BisGhost shop harness passed")
