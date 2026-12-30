-- Room between the player and the people of the square, who have no collisions. Whoever gets
-- into one of them is slowly led out by the movement of the game itself, so never through a
-- wall and never by a jump. Where that does not help, the one who only stands there gives
-- way. Who has the eye of the player in his head is not drawn. Everybody looks only after
-- his own player.
local ue = require("ghost_unreal")
local space = {}

space.CLOSE_CM, space.EYE_CM = 55, 35     -- from axis to axis; from the eye to the axis
local SPEED, SLOWEST = 150, 40            -- cm/s, at the middle and at the edge
local TALL_CM, NECK_CM, TOP_CM = 150, 125, 200
local STUCK_MS, STUCK_CM = 600, 6
local ASIDE_CM, BACK_CM, STEP_ASIDE, STEP_BACK = 80, 130, 120, 40
local WALKING = 1
local hidden, shifted, stuck

function space.reset() hidden, shifted, stuck = {}, {}, nil end

-- Where the player is to be led from ``crowd`` and how fast (cm/s), and who is the nearest.
function space.way_out(player, crowd)
    local x, y, nearest, least = 0, 0, nil, space.CLOSE_CM
    for _, one in ipairs(crowd) do
        local shift = shifted[one.actor]
        local dx, dy = player.x - one.x - (shift and shift.x or 0), player.y - one.y - (shift and shift.y or 0)
        local far = math.sqrt(dx * dx + dy * dy)
        if far < space.CLOSE_CM and math.abs(player.z - one.z - 90) < TALL_CM then
            if far < 1 then dx, dy, far = 1, 0, 1 end
            local power = 1 - far / space.CLOSE_CM
            x, y = x + dx / far * power, y + dy / far * power
            if far < least then nearest, least = one, far end
        end
    end
    local long = math.sqrt(x * x + y * y)
    if not nearest or long < 1e-4 then return nil, nil, nearest end
    local speed = math.min(SPEED, SLOWEST + (SPEED - SLOWEST) * math.min(1, long * 2))
    return x / long * speed, y / long * speed, nearest
end

-- True for the one who stands and is to give way: the player is led and does not get out.
local function trapped(player, nearest, now)
    if not nearest then stuck = nil return false end
    if not stuck or stuck.actor ~= nearest.actor or (player.x - stuck.x) ^ 2 + (player.y - stuck.y) ^ 2 > STUCK_CM * STUCK_CM then
        stuck = {actor = nearest.actor, x = player.x, y = player.y, at = now}
    end
    return now - stuck.at > STUCK_MS
end

local function toward(shift, x, y, most)
    local dx, dy = x - shift.x, y - shift.y
    local far = math.sqrt(dx * dx + dy * dy)
    local part = far > most and most / far or 1
    shift.x, shift.y = shift.x + dx * part, shift.y + dy * part
    return far > 0.01
end

local function give_way(player, crowd, nearest, is_stuck, dt)
    for _, one in ipairs(crowd) do
        local shift = shifted[one.actor]
        if one.figure then
            local dx, dy = one.x - player.x, one.y - player.y
            local moved = false
            if is_stuck and one == nearest then
                shift = shift or {x = 0, y = 0}
                shifted[one.actor] = shift
                local ax, ay = dx + shift.x, dy + shift.y
                local far = math.sqrt(ax * ax + ay * ay)
                if far < 1 then ax, ay, far = 1, 0, 1 end
                local x, y = shift.x + ax / far * ASIDE_CM, shift.y + ay / far * ASIDE_CM
                local long = math.sqrt(x * x + y * y)
                if long > ASIDE_CM then x, y = x / long * ASIDE_CM, y / long * ASIDE_CM end
                moved = toward(shift, x, y, STEP_ASIDE * dt)
            elseif shift and dx * dx + dy * dy > BACK_CM * BACK_CM then
                moved = toward(shift, 0, 0, STEP_BACK * dt)
                if not moved then shifted[one.actor] = nil end
            end
            if moved then
                local pose = one.figure.pose
                ue.move(one.figure, {point = {x = one.x + shift.x, y = one.y + shift.y, z = one.z}, rotation = pose.rotation})
            end
        end
    end
end

local function hide(eye, crowd)
    for _, one in ipairs(crowd) do
        local shift = shifted[one.actor]
        local dx, dy, up = eye.x - one.x - (shift and shift.x or 0), eye.y - one.y - (shift and shift.y or 0), eye.z - one.z
        local inside = dx * dx + dy * dy < space.EYE_CM ^ 2 and up > NECK_CM and up < TOP_CM
        if inside ~= (hidden[one.actor] ~= nil) then
            hidden[one.actor] = inside and one or nil
            for _, actor in ipairs({one.actor, table.unpack(one.worn or {})}) do ue.call(actor, "SetActorHiddenInGame", inside) end
        end
    end
end

-- ``crowd`` is a list of {actor, x, y, z (his feet), worn = what is on him, figure = him, when
-- he only stands and can give way}. ``busy`` is a player who must not be moved.
function space.tick(pawn, eye, player, crowd, busy, now, dt)
    hide(eye, crowd)
    local movement = ue.get(pawn, "CharacterMovement")
    local free = not busy and ue.get(movement, "MovementMode") == WALKING
    local x, y, nearest
    if free then x, y, nearest = space.way_out(player, crowd) end
    give_way(player, crowd, nearest, trapped(player, nearest, now), dt)
    if not x then return end
    local most = ue.get(movement, "MaxWalkSpeed")
    most = type(most) == "number" and most > 1 and most or 300
    ue.call(pawn, "AddMovementInput", {X = x / most, Y = y / most, Z = 0}, 1, false)
end

-- One step of ``step`` cm from ``place`` toward ``wanted`` around the player: never closer to
-- him than ``keep``, or, who is closer already, never still closer; nor nearer to ``middle``
-- than ``wide``. nil when there is no way and he has to wait.
local TURNS = {0, 20, -20, 40, -40, 60, -60, 80, -80, 100, -100}
function space.around(place, wanted, player, step, keep, middle, wide)
    local straight = math.atan(wanted.y - place.y, wanted.x - place.x)
    local function far(p, x, y) return math.sqrt((p.x - x) ^ 2 + (p.y - y) ^ 2) end
    local now_far = far(player, place.x, place.y)
    for _, turn in ipairs(TURNS) do
        local a = straight + math.rad(turn)
        local x, y = place.x + math.cos(a) * step, place.y + math.sin(a) * step
        local to_player = far(player, x, y)
        if (to_player >= keep or to_player > now_far) and (not middle or far(middle, x, y) >= math.min(wide, far(middle, place.x, place.y))) then
            return x, y
        end
    end
end

function space.state()
    local a, b = 0, 0
    for _ in pairs(hidden) do a = a + 1 end
    for _ in pairs(shifted) do b = b + 1 end
    return string.format("space hidden %d aside %d", a, b)
end

function space.release() space.reset() end

space.reset()
return space
