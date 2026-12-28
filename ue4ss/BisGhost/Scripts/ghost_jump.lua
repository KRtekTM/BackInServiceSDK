local ue = require("ghost_unreal")
local motion = require("ghost_motion")
local jump = {}

-- Who fell on the track could not get out: the platforms are 140 to 155 cm above it
-- and the jump of the game is 90 cm. The player jumps higher only when standing right
-- in front of such an edge, facing it. Everywhere else the jump of the game stays, so
-- railings, counters and turnstiles are as high as they were.
local LOWEST_CM, HIGHEST_CM = 85, 165
local OVER_CM = 18           -- how far above the edge the feet get; 6 was not always enough
local CHECK_MS = 100
local REACH = {50, 85}       -- from the player to the edge; he has a radius of 25 cm
local INSIDE = {30, 65, 100} -- the platform goes on behind the edge, a counter does not
local LEVEL_CM = 12
local WALKING = {[1] = true, [2] = true}
local movement, usual, next_check

function jump.reset() movement, usual, next_check = nil, nil, 0 end

function jump.release()
    if usual and ue.valid(movement) then pcall(function() movement.JumpZVelocity = usual end) end
    jump.reset()
end

-- Height of the edge ahead above the feet, or nil.
local function edge(world, pawn, feet, yaw)
    local system, none = ue.object("/Script/Engine.Default__KismetSystemLibrary"), {R = 0, G = 0, B = 0, A = 0}
    local ahead = {x = math.cos(math.rad(yaw)), y = math.sin(math.rad(yaw))}
    local function height(distance)
        local x, y, hit = feet.x + ahead.x * distance, feet.y + ahead.y * distance, {}
        local ok = ue.result(system, "LineTraceSingle", world, {X = x, Y = y, Z = feet.z + HIGHEST_CM + 40}, {X = x, Y = y, Z = feet.z + LOWEST_CM},
            0, false, {pawn}, 0, hit, true, none, none, 0)
        local place = ok == true and motion.point(hit.ImpactPoint)
        return place and place.z - feet.z or nil
    end
    for _, reach in ipairs(REACH) do
        local first = height(reach)
        if first then
            if first < LOWEST_CM or first > HIGHEST_CM then return nil end
            for _, further in ipairs(INSIDE) do
                local other = height(reach + further)
                if not other or math.abs(other - first) > LEVEL_CM then return nil end
            end
            return first
        end
    end
end

-- Call before the characters move in this frame.
function jump.tick(world, context, now)
    if now < next_check then return end
    next_check = now + CHECK_MS
    local pawn = ue.get(context, "Pawn")
    -- The same signs of a walking player as when crouching.
    local able = ue.valid(pawn) and not ue.valid(ue.get(pawn, "Loco")) and type(ue.get(pawn, "equip_busy")) == "boolean"
        and ue.get(pawn, "IsSitting") ~= true and ue.get(pawn, "bIsCrouched") ~= true
    local own = able and ue.get(pawn, "CharacterMovement")
    if not ue.valid(own) then
        if movement then jump.release() end
        return
    end
    if not ue.valid(movement) or ue.key(movement) ~= ue.key(own) then
        if movement then jump.release() end
        movement, usual = own, ue.get(own, "JumpZVelocity")
        next_check = now + CHECK_MS
    end
    if type(usual) ~= "number" or not WALKING[ue.get(own, "MovementMode")] then return end
    local place, half = motion.point(ue.result(pawn, "K2_GetActorLocation")), ue.get(ue.get(pawn, "CapsuleComponent"), "CapsuleHalfHeight")
    local view = ue.result(context, "GetControlRotation")
    local yaw, gravity = view and ue.get(view, "Yaw"), ue.get(own, "GravityScale")
    if not place or type(half) ~= "number" or type(yaw) ~= "number" or type(gravity) ~= "number" then return end
    local height = edge(world, pawn, {x = place.x, y = place.y, z = place.z - half}, yaw)
    local wanted = height and math.max(usual, math.sqrt(2 * 980 * gravity * (height + OVER_CM))) or usual
    if math.abs((ue.get(own, "JumpZVelocity") or 0) - wanted) > 0.5 then
        pcall(function() own.JumpZVelocity = wanted end)
    end
end

jump.reset()
return jump
