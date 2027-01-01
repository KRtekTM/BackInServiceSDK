local ue = require("ghost_unreal")
local chore = require("brno_chore")
local hands = {}

-- Who has the bucket and the brush (brno_chore.lua) has no hand for anything else. The
-- marker, the can and the radio put themselves away and stay there (ghost_spray.lua,
-- ghost_handset.lua, and with the radio its menu in ghost_radio.lua). The torch belongs
-- to the game: its key and its inventory take nothing out while ``equip_busy`` is true.
-- All of them ask chore.holds(), so nothing is locked for longer than the bucket is there.
local TORCH_CLASS = "FLASHLIGHT_IITEM_BP_C"
local mine, stowed

function hands.reset() mine, stowed = nil, false end

-- As the game does it with a player who gets into a train: the light is off at once and
-- the thing is gone within a second. The way of the arm is stopped, or its end would say
-- that the hand is free again.
local function stow(pawn)
    local torch = ue.get(ue.get(pawn, "Equip"), "ChildActor")
    if not ue.valid(torch) or ue.class_name(torch) ~= TORCH_CLASS then stowed = false return end
    if stowed and ue.get(pawn, "equipped") ~= true then return end
    stowed = ue.call(pawn, "UnEquip FAST") == true
    ue.call(ue.get(pawn, "Timeline"), "Stop")
end

function hands.release()
    if ue.valid(mine) then pcall(function() mine.equip_busy = false end) end
    hands.reset()
end

-- To be called after everything that may let the hand go, in every frame.
function hands.tick(context)
    local pawn = ue.get(context, "Pawn")
    if mine and (not chore.holds() or not ue.valid(pawn) or ue.key(mine) ~= ue.key(pawn)) then hands.release() end
    if not chore.holds() or not ue.valid(pawn) or type(ue.get(pawn, "equip_busy")) ~= "boolean" then return end
    stow(pawn)
    if ue.get(pawn, "equip_busy") == false then pcall(function() pawn.equip_busy = true end) end
    mine = pawn
end

hands.reset()
return hands
