-- The destination on the front door of the player's own train. The font of the board lacks
-- some capitals and the game leaves a gap for them, see train.legible.
local ue = require("ghost_unreal")
local own = require("ghost_own")
local train = require("ghost_train")
local sign = {}

local CHECK_MS = 500
local next_check

function sign.reset() next_check = 0 end

function sign.tick(context, now)
    if now < next_check then return end
    next_check = now + CHECK_MS
    if not own.loco(context) then return end
    for _, car in ipairs(own.cars(now)) do
        local door = ue.valid(car) and ue.get(ue.get(car, train.DESTINATION_BOARD), "ChildActor")
        local board = ue.valid(door) and ue.get(door, "TextRender")
        if ue.valid(board) and train.czech_font(ue.get(board, "Font")) then
            local text = ue.result(ue.get(board, "Text"), "ToString")
            local legible = type(text) == "string" and utf8.len(text) and train.legible(text)
            if legible and legible ~= text then train.text(board, legible) end
        end
    end
end

sign.reset()
return sign
