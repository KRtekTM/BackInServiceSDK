-- Some of the mushrooms from Hóstibař lead to Brno, and every one eaten there
-- leads back to Prague. Which one it is, every player draws alone.
local motion = require("ghost_motion")
local ue = require("ghost_unreal")
local landing = require("ghost_landing")
local curtain = require("ghost_curtain")
local ground = require("brno_ground")
local arrival = require("brno_arrival")
local brno = {}

-- One eaten mushroom in this many leads to Brno, the others turn into a mushroom.
brno.ONE_IN = 5

-- The square: ready() says that it can be stood on, arrival is where the player
-- appears, forager where Hóstibař sits; all of them in the world of the game.
local square, home
local trip             -- the way that is just under way

function brno.use(value) square = value end
function brno.here() return home ~= nil end
-- Whether he really stands there: not any more once he was put back to Prague, though the floor
-- under him is only being waited for and he may still return.
function brno.there() return home ~= nil and not (trip and trip.to == "prague" and trip.moved) end
-- Where a player is put who falls again and again.
function brno.safe() return home and square.arrival and square.arrival.point or nil end
-- How low one can stand on the square, for landing.tick; nil in Prague.
function brno.level() return home and ground.level or nil end
function brno.forager() return home and square and square.forager or nil end

-- ``always`` is for trying it out, see BIS_BRNO in mushroom.py.
function brno.leads(always, roll)
    if home or not square then return false end
    return always == true or (roll or math.random(brno.ONE_IN)) == 1
end

-- The way there and back goes on under a loading screen: first a while for his words,
-- then the screen, the square, the move, the floor under his feet, and when the game
-- runs smoothly again, the view. The rest of the room notices nothing, no clock stops.
-- He gives up only when nothing has gone on for LONGEST_MS: how long the making takes
-- depends on the computer, 30 s on a fast one.
local WORDS_MS, LONGEST_MS, SETTLE_MS = 1800, 60000, 8000
-- Who lives on the square is waited for longer than for a smooth run.
local PEOPLE_MS = 20000
local STEADY, CALM, CALM_MS = 3, 12, 45      -- looks for the floor and quiet frames in a row

local function begin(to, now, words)
    trip = {to = to, began = now, alive = now, dark_at = now + (words and WORDS_MS or 0), steady = 0, calm = 0, times = {}}
end

-- Eaten: true when this one leads there. The square is made only when nothing is seen,
-- so in Prague nothing stutters. ``look`` are the files of it, see brno.py. ``surely``
-- when no other one can come out.
function brno.eat(now, look, surely)
    if trip or type(look) ~= "table" or not brno.leads(surely or look.always) then return false end
    begin("brno", now, true)
    trip.look = look
    return true
end
function brno.waiting() return trip ~= nil end
-- On the way there, already behind the loading screen.
function brno.leaving() return trip ~= nil and trip.to == "brno" and trip.dark ~= nil end

local function put(context, pawn, place)
    local ok, moved = ue.call(pawn, "K2_TeleportTo", {X = place.point.x, Y = place.point.y, Z = place.point.z},
        {Pitch = 0, Yaw = place.yaw, Roll = 0})
    if not ok or moved == false then return false end
    ue.call(context, "SetControlRotation", {Pitch = 0, Yaw = place.yaw, Roll = 0})
    return true
end

-- Back to where the trip began, and nothing half made stays.
local function give_up(context, pawn)
    local failed = trip
    trip = nil
    if failed.to == "brno" then
        if failed.moved then
            print("[BisGhost] Brno: back to Prague, the square was not finished")
            put(context, pawn, failed.from)
            home = nil
            if square.left then square.left() end
        end
        square.release()
    elseif failed.moved then
        put(context, pawn, square.arrival)
    end
    curtain.close()
    return failed.to == "brno" and "failed" or "stays"
end

local function move(context, pawn, now, payload)
    if trip.to == "brno" then
        if square.choose then square.choose(payload) end
        if not square.ready(context) then return end
        local point, turn = motion.point(ue.result(pawn, "K2_GetActorLocation")), ue.result(context, "GetControlRotation")
        if not point then return end
        trip.from = {point = point, yaw = turn and turn.Yaw or 0}
        if not put(context, pawn, square.arrival) then return end
        home, trip.target = trip.from, square.arrival.point
        trip.times.built = now - trip.began
        if square.entered then square.entered() end
    else
        if not put(context, pawn, home) then return end
        trip.target = home.point
    end
    trip.moved, trip.alive, trip.times.moved = now, now, now - trip.began
    curtain.draw(true)
end

-- "there" or "back" once the player can walk again, "failed" when he stays in Prague and
-- "stays" when he stays in Brno. To be called in every frame. ``payload`` tells who else is in the room.
function brno.travel(world, context, pawn, now, payload)
    if not trip then return nil end
    curtain.keep()
    local dt = trip.last and now - trip.last or 0
    trip.last = now
    local progress = trip.to == "brno" and trip.dark and square.progress and square.progress() or nil
    if progress ~= trip.progress then trip.progress, trip.alive = progress, now end
    if not pawn then
        -- He got into a train meanwhile, or the game took his body.
        if now - trip.alive > LONGEST_MS then
            local gone = trip
            trip = nil
            curtain.close()
            if gone.to == "brno" then home = nil square.release() end
            return "failed"
        end
        return nil
    end
    -- Once he stands in Prague the square is gone and there is nothing to give up.
    local home_again = trip.to == "prague" and trip.steady >= STEADY
    if now - trip.alive > LONGEST_MS and not home_again or not trip.moved and square.failed and square.failed() then return give_up(context, pawn) end
    if not trip.dark then
        if now < trip.dark_at then return nil end
        trip.dark = now
        curtain.open(world, context, now, trip.look and trip.look.screen)
        return nil
    end
    -- The screen was taken away meanwhile. Without a floor there is nothing to wait for; who has one stays there.
    local lost = not curtain.up()
    if lost and trip.steady < STEADY then return give_up(context, pawn) end
    if not lost and not curtain.covered(now) then return nil end
    if not trip.moved then
        if trip.look then square.prepare(trip.look) trip.look = nil curtain.draw(false) end
        move(context, pawn, now, payload)
        return nil
    end
    if trip.steady < STEADY then
        trip.steady = landing.solid(context, trip.target) and trip.steady + 1 or 0
        if trip.steady < STEADY then return nil end
        trip.floor, trip.times.floor = now, now - trip.began
        if trip.to == "prague" then
            local aside = arrival.aside(context, home.point, payload)
            if aside then put(context, pawn, {point = aside, yaw = home.yaw}) end
            home = nil
            if square.left then square.left() end
        end
        return nil
    end
    local settled = trip.to == "prague" or not square.settled or square.settled(now)
    trip.calm = dt < CALM_MS and settled and trip.calm + 1 or 0
    if not lost and trip.calm < CALM and now - trip.floor < (settled and SETTLE_MS or PEOPLE_MS) then return nil end
    local done = trip
    trip = nil
    curtain.close()
    print(string.format("[BisGhost] to %s: dark after %.1f s, moved %.1f s, floor %.1f s, seen %.1f s", done.to,
        (done.dark - done.began) / 1000, done.times.moved / 1000, done.times.floor / 1000, (now - done.began) / 1000))
    return done.to == "brno" and "there" or "back"
end

local function log(why) print("[BisGhost] Brno: back to Prague, " .. why) end

-- ``quiet`` when nobody has said anything before, so the screen comes at once. ``why`` is for the log.
function brno.back(now, quiet, why)
    if trip or not home then return false end
    log(why or "no reason given")
    begin("prague", now, not quiet)
    return true
end

-- The room is gone before he has left Prague.
function brno.cancel()
    if not trip or trip.to ~= "brno" or trip.moved then return end
    trip = nil
    curtain.close()
    square.release()
end

-- A new map begins in Prague.
function brno.reset()
    home, trip = nil, nil
    curtain.reset()
    if square and square.reset then square.reset() end
end

-- The mod ends: the square goes away, so nobody may stay on it.
function brno.release()
    local context = ue.find_first("playerController_C")
    local pawn = context and ue.get(context, "Pawn")
    if home and ue.valid(pawn) then
        log("the mod ends")
        put(context, pawn, home)
    end
    if square and home and square.left then square.left() end
    if square then square.release() end
    home, trip = nil, nil
    curtain.close()
end

-- The game itself took the player away from the square.
function brno.lost()
    if trip then return end
    log("the game itself took the player away")
    home = nil
    if square.left then square.left(true) end
end

return brno
