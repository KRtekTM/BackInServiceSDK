local ue = require("ghost_unreal")
local widget = require("ghost_widget")
local shop = {}

-- The marker, the spray can and the hand-held radio are sold where the game sells
-- its torch: by the shop assistant in the vestibule of Dejvická. Her conversation
-- gets a few more branches each time it is opened, the game itself then takes the
-- money and puts the thing into the inventory, which it saves with everything else.
-- An id the game does not know is only a name there, so the save stays good for a
-- game without the SDK. A room may also give the equipment to everybody at once.
local CLERK, DIALOG = "BP_UE5_clerk_C", "BP_Dialog_V2_C"
-- The torch costs 500.
shop.GOODS = {
    marker = {id = "BisMarker", price = 80, name = "Fix", ask = "Vezmu si fix.", owned = "Jeden fix už přece máte, a ten hned tak nevypíšete.",
        sold = "Tady je. A po zdech mi s ním nečmárejte!"},
    can = {id = "BisSpray", price = 200, name = "Sprej", ask = "Vezmu si sprej.", owned = "Sprej už ode mě máte. Kolik toho chcete natírat?",
        sold = "Prosím. Před použitím důkladně protřepat."},
    radio = {id = "BisRadio", price = 500, name = "Ruční vysílačka", ask = "Vezmu si vysílačku.", owned = "Vysílačku už máte. S kým byste mluvil tou druhou?",
        sold = "Tady je, i s baterkami. Ať vás je dobře slyšet."},
}
local ORDER = {"marker", "can", "radio"}
local WHERE = "Fix, sprej a ruční vysílačku si můžeš koupit v obchodě ve vestibulu stanice Dejvická."
local TELL_MS, ASK_MS, FIND_MS = 6000, 1000, 2000
local LANGUAGES = 6
-- The names of the fields of the game's structures.
local OTHER, PLAYER, NAME = "Other_2_4E70A0EA4CDD8A52455123B9E7FB3DD4", "Player_5_0395007944AB0B28CB387C886D347592", "DialogName_9_F9D156C54AD0A5A4A071FF96F37A987B"
local TEXT, COMMAND, CALL = "TextSegment_11_383CD3A84A20D975BB951D9C0F9C953A", "Command_5_9362E5044BA85A2CA710DF9EE5FA5B47", "CallDialog_7_BF1AAACA4CA41B701F6430AEEA52BC98"
local FIRST, MENU = "0", "BisGoods"

local owned, message, tell_until, talking, found

function shop.reset()
    owned, message, tell_until, talking, found = {}, nil, 0, nil, false
end

function shop.release()
    widget.remove(message)
    shop.reset()
end

-- Whether this player may use the thing: "marker", "can" or "radio".
function shop.owns(pawn, what, payload, now)
    if type(payload.config) ~= "table" or payload.config.buy_equipment ~= true then return true end
    local known, who = owned[what], ue.key(pawn)
    if known and known.who == who and now < known.ask then return known.yes end
    local goods, inventory, result = shop.GOODS[what], ue.get(pawn, "AC_Inventory"), {}
    goods.key = goods.key or FName(goods.id)
    local yes = ue.valid(inventory) and ue.call(inventory, "InventoryContainsItem", goods.key, 1, result, {}, {}, {}) and result.ContainsNumber == true
    owned[what] = {who = who, ask = now + ASK_MS, yes = yes == true}
    return yes == true
end

-- The player wanted something that has to be bought first.
function shop.missing(now) tell_until = now + TELL_MS end

-- What the shop assistant says and what the player can answer: at most three things.
function shop.branches()
    local bye = {"Nic, nashledanou."}
    local offer = {}
    for index, what in ipairs(ORDER) do offer[index] = {shop.GOODS[what].ask, "Bis" .. index} end
    local list = {{MENU, string.format("Něco by se našlo. Fix je za %d Kč, sprej za %d Kč a ruční vysílačka za %d Kč.",
        shop.GOODS.marker.price, shop.GOODS.can.price, shop.GOODS.radio.price), offer}}
    for index, what in ipairs(ORDER) do
        local goods, branch = shop.GOODS[what], "Bis" .. index
        local function add(suffix, text, answers, command) list[#list + 1] = {branch .. suffix, text, answers, command} end
        add("", "if", {{"true", branch .. "Owned"}, {"false", branch .. "Offer"}}, "ItemCheck " .. goods.id .. " 1")
        add("Owned", goods.owned, {{"Tak něco jiného.", MENU}, bye})
        add("Offer", goods.name .. " bude za " .. goods.price .. " Kč.", {{"Dobře, beru.", branch .. "Pay"}, {"Radši něco jiného.", MENU}, bye})
        add("Pay", "if", {{"true", branch .. "Sold"}, {"false", branch .. "Poor"}}, "MoneyCheck " .. goods.price)
        add("Sold", goods.sold, {{"Vezmu si ještě něco.", MENU}, {"Díky, nashledanou."}}, "ItemAdd " .. goods.id .. " 1;MoneyRemove " .. goods.price)
        add("Poor", "Tak kde jsou ty peníze?", {{"Tak něco levnějšího.", MENU}, {"Aha, já vlastně ani tolik nemám, tak nic."}})
    end
    return list
end

local function word(value) return ue.result(value, "ToString") end

-- Every language of the game gets the Czech text, as everywhere in the SDK.
local function put(option, text, command, call)
    for index = 1, LANGUAGES do option[TEXT][index] = text end
    option[COMMAND] = FName(command or "None")
    if call ~= false then option[CALL] = FName(call or "None") end
end

local function extend(dialog)
    local dialogs = dialog.Dialogs
    local count, first = #dialogs, nil
    for index = 1, count do
        local name = word(dialogs[index][NAME])
        if name == MENU then return false end
        if name == FIRST then first = index end
    end
    -- The question of the goods is one more answer to her greeting.
    local answers = first and #dialogs[first][PLAYER]
    if not answers or answers > 2 then return false end
    for number, branch in ipairs(shop.branches()) do
        local index = count + number
        dialogs[index] = {}
        dialogs[index][NAME] = FName(branch[1])
        put(dialogs[index][OTHER], branch[2], branch[4])
        for place, answer in ipairs(branch[3]) do
            dialogs[index][PLAYER][place] = {}
            put(dialogs[index][PLAYER][place], answer[1], nil, answer[2])
        end
    end
    dialogs[first][PLAYER][answers + 1] = {}
    put(dialogs[first][PLAYER][answers + 1], "Nemáte fix, sprej nebo vysílačku?", nil, MENU)
    return true
end

-- The conversation that is going on: the game leaves the old ones in the world.
local function current(pawn)
    for _, dialog in ipairs(ue.find_all(DIALOG)) do
        local face = ue.get(dialog, "Widget")
        if ue.valid(face) and ue.result(face, "IsVisible") == true and ue.key(ue.get(dialog, "Player")) == ue.key(pawn) then return dialog end
    end
end

local function serve(pawn, now)
    if ue.get(pawn, "InDialog") ~= true then
        talking, found = nil, false
        return
    end
    talking = talking or now
    if found or now - talking > FIND_MS then return end
    local dialog = current(pawn)
    if not dialog then return end
    found = true
    if ue.class_name(ue.get(dialog, "NPC")) ~= CLERK then return end
    local ok, longer = pcall(extend, dialog)
    if not ok or not longer then return end
    ue.call(dialog, "MakeNameList")
    if ue.get(dialog, "DialogIndex") == 0 then ue.call(dialog, "OpenBranch", FName(FIRST)) end
end

function shop.tick(world, context, payload, now)
    local selling = type(payload.config) == "table" and payload.config.buy_equipment == true
    local pawn = ue.get(context, "Pawn")
    if selling and ue.valid(pawn) then serve(pawn, now) end
    if selling and now < tell_until then
        if not widget.valid(message) then
            message = widget.create(world, WHERE, {size = 20, order = 100, front = true, centered = true, anchor = {X = 0.5, Y = 0.7}, alignment = {X = 0.5, Y = 0.5}})
        end
    elseif message then
        widget.remove(message)
        message = nil
    end
end

shop.reset()
return shop
