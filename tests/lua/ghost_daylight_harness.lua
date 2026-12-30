-- The light of the sky for a passenger of another player's train and after a jump.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path

local SUN, MOON, SKY = "Sun Light Intensity", "Moon Light Intensity", "Sky Light Intensity"
local sky, searches, writes
local function new_sky(lit)
    local values = lit and {[SUN] = 2, [MOON] = 0.05, [SKY] = 0.5} or {[SUN] = 0, [MOON] = 0, [SKY] = 0}
    return setmetatable({}, {__index = values, __newindex = function(_, name, value) writes = writes + 1 values[name] = value end}), values
end
package.loaded.ghost_unreal = {
    find_first = function(class) searches = searches + 1 return class == "Ultra_Dynamic_Sky_C" and sky or nil end,
    get = function(item, name) return item and item[name] end,
}
local daylight = require("ghost_daylight")

local LEVEL = "Metromap_03_23"
local SKALKA, GAP, YARD, GRASS = {x = -365794, y = 806000}, {x = -350000, y = 840000}, {x = -304860, y = 874500}, {x = -314972, y = 879402}
local DEJVICKA, GARDEN, BRNO = {x = 123341, y = -152900}, {x = 13166, y = -21000}, {x = 948100, y = -949400}
local now, values
local function begin(lit)
    daylight.reset()
    now, searches, writes = 0, 0, 0
    sky, values = new_sky(lit)
end
local function stay(point, seconds, carried, away, level)
    for _ = 1, seconds * 10 do now = now + 100 daylight.tick(level or LEVEL, point, carried, away, now) end
end
-- At 20 m/s, as a train goes; ``pass`` runs when the camera is over the middle.
local function ride(from, to, carried, pass)
    local length = math.sqrt((to.x - from.x) ^ 2 + (to.y - from.y) ^ 2)
    local steps = math.ceil(length / 200)
    for step = 1, steps do
        now = now + 100
        local part = step / steps
        if pass and part > 0.5 then pass() pass = nil end
        daylight.tick(LEVEL, {x = from.x + (to.x - from.x) * part, y = from.y + (to.y - from.y) * part}, carried, false, now)
    end
end
local function lit() return values[SUN] == 2 and values[MOON] == 0.05 and values[SKY] == 0.5 end
local function dark() return values[SUN] == 0 and values[MOON] == 0 and values[SKY] == 0 end

-- Where the game starts the player its light is right, whatever it is.
begin(true) stay(YARD, 20) assert(lit() and writes == 0 and searches == 0)
begin(false) stay(YARD, 20) assert(dark() and writes == 0, "the game started him there with this light")
begin(false) stay({x = 0, y = 0}, 3) stay(YARD, 20) assert(writes == 0, "the camera before the player is there")
begin(false) stay(DEJVICKA, 20) assert(dark() and writes == 0 and searches == 0)

-- A passenger of the copy, when the game does not notice him: out and back in.
begin(false) stay(SKALKA, 10, true) ride(SKALKA, YARD, true) stay(YARD, 8, true)
assert(lit(), "no passenger stays in the dark at the depot")
assert(writes == 3, "written once, not again and again")
ride(YARD, SKALKA, true) stay(SKALKA, 8, true)
assert(dark(), "no sun under the ground")

-- A passenger whom the game does notice.
begin(false) stay(SKALKA, 10, true) ride(SKALKA, YARD, true, function() values[SUN], values[MOON], values[SKY] = 2, 0.05, 0.5 end) stay(YARD, 8, true)
assert(lit() and writes == 0)

-- He got off before he was looked at: he did come in the copy.
begin(false) stay(SKALKA, 10, true) ride(SKALKA, YARD, true) stay(YARD, 8, false) assert(lit())

-- By himself he is left to the game, both ways, even when it does something else.
begin(false) stay(SKALKA, 10) ride(SKALKA, YARD) stay(YARD, 20) assert(dark() and writes == 0)
begin(true) stay(YARD, 10) ride(YARD, SKALKA) stay(SKALKA, 20) assert(lit() and writes == 0)

-- After a correction the switch of the game may count the other way round.
begin(false) stay(SKALKA, 10, true) ride(SKALKA, YARD, true) stay(YARD, 8) assert(lit())
ride(YARD, SKALKA) stay(SKALKA, 8) assert(dark(), "watched also when he drives back by himself")

-- While the light changes the game is at it.
begin(false) stay(SKALKA, 10, true) stay(GAP, 10, true)
for step = 1, 80 do values[SUN] = step / 40 stay(YARD, 0.1, true) end
assert(writes == 0, "nobody takes the light from the game while it fades it")

-- The game comes late and puts the light out again: once more, but then it has its way.
begin(false) stay(SKALKA, 10, true) stay(GAP, 10, true) stay(YARD, 8, true) assert(lit())
values[SUN], values[MOON], values[SKY] = 0, 0, 0 stay(YARD, 25, true) assert(lit() and writes == 6)
values[SUN], values[MOON], values[SKY] = 0, 0, 0 stay(YARD, 90, true) assert(dark() and writes == 6)

-- A jump from the station to the depot, as Hostibar's guest has it, and back.
begin(false) stay(DEJVICKA, 10) stay(GRASS, 8) assert(lit())
stay(DEJVICKA, 8) assert(dark())

-- Between Skalka and the yard and at the way out of Malostranska nothing is decided.
begin(false) stay(SKALKA, 10, true) stay(GAP, 60, true) assert(writes == 0)
begin(true) stay(YARD, 10) stay(GARDEN, 60) assert(lit() and writes == 0)

-- Brno has a sky of its own; after it the light has to fit the place again.
begin(false) stay(DEJVICKA, 10) stay(BRNO, 30, false, true) assert(writes == 0)
stay(GRASS, 8) assert(lit())
begin(true) stay(GRASS, 10) stay(BRNO, 30, false, true) stay(GRASS, 8) assert(lit() and writes == 0)

-- Another map, a sky that is not there, and a new map after a correction.
begin(false) stay(SKALKA, 10, true, false, "Byt") stay(YARD, 10, true, false, "Byt") assert(searches == 0)
begin(false) sky = nil stay(SKALKA, 10, true) ride(SKALKA, YARD, true) stay(YARD, 8, true)
begin(false) stay(YARD, 60) assert(searches == 0, "nothing is looked for while he stays")

print("BisGhost daylight harness passed")
