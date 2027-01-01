local ue = require("ghost_unreal")
local keys = {}

-- The keys of the map. In the cab the game has a step of power on the numeric 2
-- and a step of the brake on 8. While the map is open they only move the map: a
-- list of keys of our own goes before the game's lists and takes them away. The
-- mod still sees them, and all the other keys go on driving. Escape closes the map
-- and does not open the menu of the game.
local TAKEN = {"NumPadTwo", "NumPadFour", "NumPadFive", "NumPadSix", "NumPadEight", "NumPadZero", "Decimal", "Add", "Subtract", "Escape"}
local FIRST, CHECK_MS = 1000, 500
local OPTIONS = {bIgnoreAllPressedKeysUntilRelease = true}
-- A held key goes on after a while, like on a keyboard.
local WAIT_MS, REPEAT_MS = 350, 90
local names, system, list, next_check, held = {}, nil, nil, 0, {}

local function key(name)
    names[name] = names[name] or {KeyName = FName(name)}
    return names[name]
end

function keys.pressed(context, name)
    return ue.result(context, "WasInputKeyJustPressed", key(name)) == true
end

function keys.down(context, name)
    return ue.result(context, "IsInputKeyDown", key(name)) == true
end

-- True when the key is pressed and then again and again while it is held.
function keys.again(context, name, now)
    if keys.pressed(context, name) then held[name] = now + WAIT_MS return true end
    if not held[name] then return false end
    if not keys.down(context, name) then held[name] = nil return false end
    if now < held[name] then return false end
    held[name] = now + REPEAT_MS
    return true
end

local function construct(class, outer)
    local kind = ue.object("/Script/EnhancedInput." .. class)
    if not kind or not ue.valid(outer) then return nil end
    local ok, object = pcall(StaticConstructObject, kind, outer)
    return ok and ue.valid(object) and object or nil
end

local function applied()
    return ue.valid(system) and ue.valid(list) and ue.result(system, "HasMappingContext", list, {}) == true
end

-- The game can set its lists again when the player sits down or stands up.
function keys.take(now)
    if now < next_check then return end
    next_check = now + CHECK_MS
    if applied() then return end
    system, list = ue.find_first("EnhancedInputLocalPlayerSubsystem"), nil
    local action = system and construct("InputAction", system)
    local made = action and construct("InputMappingContext", system)
    if not made then return end
    pcall(function() action.bConsumeInput = true end)
    for _, name in ipairs(TAKEN) do ue.call(made, "MapKey", action, key(name)) end
    -- From now on the game keeps the list alive, until it is given back.
    if ue.call(system, "AddMappingContext", made, FIRST, OPTIONS) then list = made end
end

function keys.give_back()
    if ue.valid(system) and ue.valid(list) then ue.call(system, "RemoveMappingContext", list, OPTIONS) end
    system, list, next_check, held = nil, nil, 0, {}
end

return keys
