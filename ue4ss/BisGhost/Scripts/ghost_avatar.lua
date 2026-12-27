local ue = require("ghost_unreal")
local avatar = {}

-- The uniformed driver the game puts into its own trains. His skeleton comes
-- with an idle, a walk and a run, and a blend space that mixes them by speed.
local FOLDER = "/Game/GEN2/characters/ridic/"
local MESH = FOLDER .. "ridic__2_.ridic__2_"
local MOVE = FOLDER .. "animations/UE_Pose_ThirdPerson_IdleRun_2D.UE_Pose_ThirdPerson_IdleRun_2D"
local SIT = FOLDER .. "animations/Sitting_Idle.Sitting_Idle"
local RUN_SPEED = 375       -- the last sample of the blend space, cm/s
local VEHICLE_SPEED = 900   -- nobody runs this fast: a ride or a correction
local SMOOTHING_MS = 110
local missing = {}

local function asset(path, now)
    local found = ue.object(path)
    if found or now < (missing[path] or 0) then return found end
    missing[path] = now + 5000
    if LoadAsset then pcall(LoadAsset, (path:match("^[^.]+"))) end
    return ue.object(path)
end

function avatar.reset()
    missing = {}
end

local function play(item, name, now)
    if item.playing == name then return end
    local animation = asset(name == "sit" and SIT or MOVE, now)
    if not animation or not ue.call(item.component, "PlayAnimation", animation, true) then return end
    item.playing, item.shown_speed = name, nil
    -- A group standing together should not breathe in step.
    if name == "sit" then ue.call(item.component, "SetPosition", math.random() * 2.5, false) end
end

function avatar.create(world, pose, parent, seat, now, to_component)
    local mesh = asset(MESH, now)
    if not mesh then return nil end
    local actor = ue.spawn(world, "SkeletalMeshActor", pose)
    if not actor then return nil end
    local component = ue.get(actor, "SkeletalMeshComponent")
    local assigned = ue.valid(component) and ue.call(component, "SetSkeletalMeshAsset", mesh)
    if not assigned or (parent and not ue.attach(actor, parent, seat, to_component)) then
        ue.destroy(actor)
        return nil
    end
    ue.call(component, "SetCollisionEnabled", 0)
    ue.call(component, "SetReceivesDecals", false) -- graffiti belongs on the wall behind
    return {actor = actor, component = component, pose = pose, parent = parent and ue.key(parent), speed = 0}
end

-- ``point`` is where the player is drawn in this frame, so the feet follow
-- the movement that is really seen. ``still`` is a passenger of a train.
function avatar.animate(item, point, sitting, still, dt, now)
    play(item, sitting and "sit" or "move", now)
    if item.playing ~= "move" then return end
    local last, speed = item.last_point, 0
    if last and dt > 0 and not still then
        speed = math.sqrt((point.x - last.x) ^ 2 + (point.y - last.y) ^ 2) * 1000 / dt
        if speed > VEHICLE_SPEED then speed = 0 end
    end
    if dt > 0 or not last then item.last_point = point end
    item.speed = item.speed + (math.min(speed, RUN_SPEED) - item.speed) * (1 - math.exp(-dt / SMOOTHING_MS))
    local shown = item.speed < 8 and 0 or item.speed
    if item.shown_speed and math.abs(shown - item.shown_speed) < 4 and (shown > 0 or item.shown_speed == 0) then return end
    local instance = ue.result(item.component, "GetAnimInstance")
    if ue.valid(instance) and ue.call(instance, "SetBlendSpacePosition", {X = shown, Y = 0, Z = 0}) then
        item.shown_speed = shown
    end
end

return avatar
