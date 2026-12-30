local ue = require("ghost_unreal")
local widget = require("ghost_widget")
local lang = require("ghost_lang")
local ask = {}

-- What the players ask the administrator of the room for, in the middle of the
-- screen like the offer of Hóstibař. Not with his keys: the administrator may be
-- driving, and there Q puts the lever to neutral. The game uses neither of these.
local ACCEPT, REFUSE = "U", "X"
local shown, shown_id, answered
local names = {}

local function pressed(context, name)
    names[name] = names[name] or {KeyName = FName(name)}
    return ue.result(context, "WasInputKeyJustPressed", names[name]) == true
end

function ask.reset()
    widget.remove(shown)
    shown, shown_id = nil, nil
end

-- True or false when the player has just answered the question, otherwise nil.
-- "held" says that something else is asked or written now.
function ask.tick(world, context, question, held)
    local id = type(question) == "table" and type(question.text) == "string" and question.id or nil
    if shown and (id ~= shown_id or not widget.valid(shown)) then ask.reset() end
    -- The room needs a moment to learn the answer.
    if not id or id == answered then return ask.reset() end
    if held or ue.get(context, "bShowMouseCursor") == true then return ask.reset() end
    if not shown then
        shown = widget.create(world, question.text .. "\n" .. lang.text("game.radio.ask_keys"), {size = 24, order = 100, centered = true,
            anchor = {X = 0.5, Y = 0.5}, alignment = {X = 0.5, Y = 0.5}})
        shown_id = id
        return nil
    end
    local yes = pressed(context, ACCEPT)
    if not yes and not pressed(context, REFUSE) then return nil end
    answered = id
    ask.reset()
    return yes
end

return ask
