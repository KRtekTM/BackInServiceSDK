-- A small flock of pigeons on náměstí Svobody, the same birds as the game has in the depot.
-- They peck and walk about on two free places aside of the ways of the people, take off
-- when somebody comes near or when the fireworks begin, and are not there at night.
local birds = require("ghost_birds")
local show = require("brno_show")
local here = {}

-- From the collisions of the square: the middle, its height and the slope of the ground.
here.PLACES = {
    {x = -1430, y = 1210, z = 66.2, along = -0.0233, across = 0.0369, count = 6},
    {x = -610, y = 10, z = 15.5, along = -0.0135, across = 0.0280, count = 4},
}
here.WIDE_CM = 230
local MORNING_S, NIGHT_S = 6 * 3600, 23 * 3600
local flock

function here.reset() flock = nil end

-- A place somewhere in the circle, on the ground.
function here.spot(base, place)
    local angle, far = math.random() * 2 * math.pi, here.WIDE_CM * math.sqrt(math.random())
    local x, y = math.cos(angle) * far, math.sin(angle) * far
    return {x = base.x + place.x + x, y = base.y + place.y + y, z = base.z + place.z + x * place.along + y * place.across}
end

-- ``since`` and ``over`` are seconds from the first and the last shot, see brno_evening.lua.
function here.tick(world, base, eye, seconds, since, over, now)
    if not flock then
        flock = birds.flock({x = base.x + show.PYRO.x, y = base.y + show.PYRO.y})
        for _, place in ipairs(here.PLACES) do
            for _ = 1, place.count do
                flock:add({spot = here.spot(base, place), heading = math.random() * 360, ground = function() return here.spot(base, place) end})
            end
        end
    end
    flock:tick({world = world, viewer = eye, now = now, since = since, over = over, night = seconds < MORNING_S or seconds >= NIGHT_S})
end

function here.state() return flock and flock:state() or "birds none" end

function here.release()
    if flock then flock:release() end
    here.reset()
end

return here
