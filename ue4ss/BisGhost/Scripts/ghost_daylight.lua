-- The light of the sky for whoever comes out of the tunnel or goes into it in a way the
-- game knows nothing of. Under the ground the game keeps the sun and the sky dark and it
-- lights them on the way to the depot by itself. The train of another player is only our
-- copy without the logic of the game, so its passenger could stay in the dark in the open,
-- or keep the sun under the ground; the same after a jump from one place to another.
-- Whoever walks or drives by himself is left to the game.
local ue = require("ghost_unreal")
local daylight = {}

local LEVEL = "Metromap_03_23"
local NAMES = {"Sun Light Intensity", "Moon Light Intensity", "Sky Light Intensity"}
local OPEN = {2, 0.05, 0.5}               -- what the game has at the depot
-- Between Skalka and the yard nobody knows where exactly the game switches, so there
-- nothing is decided. In centimetres of the game.
local YARD = {x_from = -340000, x_to = -290000, y_from = 863000, y_to = 900000}
local TUNNEL_Y = 812000                   -- just behind Skalka, on the way to the depot
local GARDEN, GARDEN_CM = {x = 13166, y = -21517}, 30000 -- a way out at Malostranska with a switch of the game
local LOOK_MS, WAIT_MS, AGAIN_MS = 1000, 4000, 20000 -- the game fades its light, so it has time first
local JUMP_CM = 30000                     -- in one look; no train is that fast

local place, place_at, last, unknown, corrected, before, again, next_look

function daylight.reset()
    place, place_at, last, unknown, corrected, before, again, next_look = nil, nil, nil, false, false, nil, true, 0
end
daylight.reset()
daylight.LEVEL, daylight.OPEN, daylight.NAMES = LEVEL, OPEN, NAMES

-- "open", "tunnel", or nothing where it is not sure.
function daylight.place(point)
    if point.y > YARD.y_from and point.y < YARD.y_to and point.x > YARD.x_from and point.x < YARD.x_to then return "open" end
    if point.y > TUNNEL_Y or point.y ~= point.y then return nil end
    if (point.x - GARDEN.x) ^ 2 + (point.y - GARDEN.y) ^ 2 < GARDEN_CM ^ 2 then return nil end
    return "tunnel"
end

local function read(sky)
    local values = {}
    for index, name in ipairs(NAMES) do
        values[index] = ue.get(sky, name)
        if type(values[index]) ~= "number" then return nil end
    end
    return values
end

local function same(a, b)
    for index in ipairs(NAMES) do if math.abs(a[index] - b[index]) > 0.0001 then return false end end
    return true
end

-- ``point`` is the camera, ``carried`` whether he rides in the train of another player,
-- ``away`` whether he is in Brno, which has a sky of its own.
function daylight.tick(level, point, carried, away, now)
    if level ~= LEVEL or not point then return daylight.reset() end
    if carried then unknown = true end
    if now < next_look then return end
    next_look = now + LOOK_MS
    if away then
        place, last, before = nil, nil, nil
        unknown = true
        return
    end
    if place and last and (last.x - point.x) ^ 2 + (last.y - point.y) ^ 2 > JUMP_CM ^ 2 then unknown = true end
    last = {x = point.x, y = point.y}
    local here = daylight.place(point)
    if not here then return end
    if here ~= place then
        -- The first place is where the game has put him, with the right light.
        place_at = (place or unknown) and now or nil
        place, before, again = here, nil, true
        return
    end
    if not place_at or now - place_at < WAIT_MS then return end
    if not unknown and not corrected then place_at = nil return end
    local sky = ue.find_first("Ultra_Dynamic_Sky_C")
    local values = sky and read(sky)
    if not values then return end
    -- While it changes, the game is just at it.
    if not before or not same(before, values) then before = values return end
    local dark = same(values, {0, 0, 0})
    if here == "open" and dark or here == "tunnel" and not dark then
        for index, name in ipairs(NAMES) do
            pcall(function() sky[name] = here == "open" and OPEN[index] or 0 end)
        end
        -- The switch of the game may now count the other way round, so it is watched
        -- from now on, even when he drives by himself.
        corrected = true
        -- It may also have come late and undone it: one more look, never a fight.
        if again then
            place_at, before, again = now + AGAIN_MS - WAIT_MS, nil, false
            return
        end
    end
    place_at, before, unknown = nil, nil, false
end

return daylight
