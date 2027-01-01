-- Who makes the pictures for the other mushroom has no body in their own game, so nobody would see them
-- there. While pictures are made they get the figure that the others see, for the lens alone: they never
-- see it themselves, not even its shadow.
local avatars, motion, ue = require("ghost_avatar"), require("ghost_motion"), require("ghost_unreal")
local own = {}

local WALKER = "BP_FirstPersonCharacter_C"
local HALF_CM = 84                          -- from the middle of who stands down to the feet
local ALWAYS = 0                            -- the bones move also while nobody has drawn the figure
local figure, owner, retry, last, refused

function own.reset() figure, owner, retry, last, refused = nil, nil, 0, nil, false end
own.reset()

function own.release()
    if figure then ue.destroy(figure.actor) end
    figure, owner, last = nil, nil, nil
end

-- True only when it is sure that he does not see it.
local function hide(item, pawn)
    ue.call(item.component, "SetCastShadow", false)
    ue.call(item.component, "SetVisibleInSceneCaptureOnly", true)
    pcall(function() item.component.VisibilityBasedAnimTickOption = ALWAYS end)
    return ue.call(item.actor, "SetOwner", pawn) and ue.call(item.component, "SetOwnerNoSee", true)
        and ue.get(item.component, "bOwnerNoSee") == true and ue.get(item.component, "CastShadow") == false
end

-- ``wanted``: pictures are being made. A mushroom has a body already.
function own.tick(world, context, look, wanted, mushroom, now)
    local pawn = wanted and not mushroom and not refused and ue.get(context, "Pawn")
    local place = pawn and ue.valid(pawn) and ue.class_name(pawn) == WALKER and motion.point(ue.result(pawn, "K2_GetActorLocation"))
    if not place then return own.release() end
    if figure and (owner ~= ue.key(pawn) or not ue.valid(figure.actor)) then own.release() end
    -- Who crouches is held lower above the ground.
    local half = ue.get(ue.get(pawn, "CapsuleComponent"), "CapsuleHalfHeight")
    place = {x = place.x, y = place.y, z = place.z - (type(half) == "number" and half or HALF_CM)}
    -- The front of the model is aside, see update_player in main.lua.
    local pose = {point = place, rotation = {pitch = 0, yaw = ((look and tonumber(look.Yaw) or 0) - 90 + 180) % 360 - 180, roll = 0}}
    if not figure then
        if now < retry then return end
        retry = now + 1000
        figure = avatars.create(world, pose, nil, nil, now)
        if not figure then return end
        if not hide(figure, pawn) then
            print("[BisGhost] Portal: the own figure cannot be hidden from the player, so it is left out")
            refused = true
            return own.release()
        end
        owner = ue.key(pawn)
    else
        ue.move(figure, pose)
    end
    avatars.animate(figure, place, false, false, last and now - last or 0, now)
    last = now
end

return own
