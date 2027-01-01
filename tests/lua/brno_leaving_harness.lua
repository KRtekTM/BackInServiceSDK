-- Whoever is washing Brno and leaves it, takes nothing of it with him: whatever way he goes, nobody
-- hears of the bucket any more, his hands are free and next time he begins from the start.
package.path = assert(arg[1]):match("^(.*[/\\])") .. "?.lua;" .. package.path
FName = function(name) return name end
FText = FName
local texts, pressed, talking = {}, {}, false
local origin = {x = 950000, y = -950000, z = 10000}
local drawn = false
local function away() drawn = false end
package.preload.ghost_curtain = function() return {up = function() return drawn end, keep = function() end, open = function() drawn = true end, close = away,
    draw = function() end, covered = function() return drawn end, reset = away} end
local ground = true
package.preload.ghost_landing = function() return {solid = function() return ground end, floor = function() return true end} end
package.preload.ghost_widget = function() return {create = function(_, text) texts[#texts + 1] = text return {} end, remove = function() end, valid = function(item) return item ~= nil end} end
local pawn, context, at
local function newcomer() pawn = {name = "pawn", equip_busy = false, equipped = false, Equip = {}} context.Pawn = pawn end
context = {money = 100000}
newcomer()
package.preload.ghost_unreal = function() return {
    object = function() return nil end, find_first = function(name) return name == "playerController_C" and context or name == "GLOBAL_TIME_C" and {["Current Time"] = {Ticks = 4e11}} or nil end,
    valid = function(item) return item ~= nil and not item.dead end, destroy = function() end, key = function(item) return item end, class_name = function() return "" end,
    get = function(item, name) return item and item[name] end, set = function() end,
    call = function(_, name, a) if name == "K2_TeleportTo" then at = {x = a.X, y = a.Y, z = a.Z} end return true end,
    result = function(_, name, key)
        if name == "WasInputKeyJustPressed" then return pressed[key.KeyName] == true end
        if name == "K2_GetActorLocation" then return {X = at.x, Y = at.y, Z = at.z} end
        if name == "GetControlRotation" then return {Pitch = 0, Yaw = 0, Roll = 0} end
        return false
    end,
    quaternion = function() return {} end, rotate = function(_, v) return v end} end
local wall = {}
package.preload.ghost_graffiti = function() return {of = function() return wall end} end
package.preload.brno_talk = function() return {places = {}, busy = function() return talking end, perform = function() end} end
package.preload.brno_place = function() return {origin = origin, data = function() return {
    prilet = {point = {x = 0, y = 0, z = 0}, yaw = 0}, ridic = {point = {x = 500, y = 0, z = 0}, yaw = 0}, nuse = {point = {x = 480, y = 0, z = 0}, yaw = 0}} end} end
package.preload.brno_asset = function() return {get = function() end, reset = function() end} end
package.preload.brno_keep = function() return {reset = function() end, release = function() end} end
package.preload.brno_easy = function() return {decide = function() end, any = function() return false end} end
local build
build = {steps = 0, prague = function() end, changing = function() return false end, state = function() return "" end, model = function() end,
    start = function() build.frame, build.done = function() end, true end,
    clear = function() build.frame, build.done = nil, false end, reset = function() build.frame, build.done = nil, false end}
package.preload.brno_build = function() return build end
local chore, kit
local police = {standing = {{x = origin.x, y = origin.y, z = origin.z}}, car = {x = origin.x + 9000, y = origin.y, z = origin.z}}
local broken, payload = false, nil
-- The life of the square is only the punishment here, run as brno_life.lua runs it.
package.preload.brno_life = function() return {hurry = function() end, hush = function() end, count = function() return "" end, waits = function() return false end, state = function() return "" end,
    reset = function() end, release = function() pcall(chore.release) end,
    tick = function(now)
        if broken then return end
        now.eye = now.player
        if not pcall(chore.tick, now, police, 0.02) then broken = true pcall(chore.release) end
    end} end
local ue, brno, square, hands = require("ghost_unreal"), require("ghost_brno"), require("ghost_brno_square"), require("ghost_hands")
chore, kit = require("brno_chore"), require("brno_chore_kit")
brno.use(square)
kit.hold = function() end

local now = 0
local function run(ms, key)
    if key then pressed[key] = true end
    for _ = 1, math.max(1, ms // 20) do
        now = now + 20
        brno.travel({}, context, ue.valid(pawn) and pawn or nil, now)
        square.tick({}, context, at, false, payload, now)
        hands.tick(context)
        pressed = {}
    end
end
local function there()
    at = {x = 100, y = 200, z = 0}
    payload = {graffiti = 1, player_id = "me", painting = {}}
    assert(brno.eat(now, {folder = "x/", always = true}))
    run(6000)
    assert(brno.here() and brno.there() and not brno.waiting(), "he is in Brno")
end
local function told() return chore.export():match('"chore":(%d)') end
local function punished()
    there()
    assert(not told() and not chore.holds() and pawn.equip_busy == false, "he comes with empty hands")
    wall = {{id = 1, key = "1", height = 70, place = {point = {x = origin.x + 3000, y = origin.y, z = origin.z}}}}
    run(100) run(50, "E") run(50) run(50, "E") run(1500)
    assert(told() == "1" and chore.holds() and pawn.equip_busy == true and chore.state() == "working", "he has the bucket")
end
local function clean(how)
    assert(chore.export() == "", how .. ": the others still hear of it")
    assert(not chore.holds() and not chore.busy(), how .. ": the bucket stays")
    hands.tick(context)
    assert(pawn.equip_busy == false, how .. ": his hands stay locked")
end
local function home(how)
    clean(how)
    run(3000)
    clean(how .. ", later")
    assert(not brno.here())
    -- What he has painted is still there, so he is guilty, but he begins again.
    there()
    run(500)
    assert(chore.state() == "guilty", how .. ": next time " .. tostring(chore.state()))
    clean(how .. ", next time")
    brno.reset() newcomer() wall = {} run(50)
end

-- By a mushroom, by the trolleybus, out of the room, and when the SDK is silent for too long: all of them end here.
for _, quiet in ipairs({false, true}) do
    punished()
    ground = false
    assert(brno.back(now, quiet, "a trial"))
    run(4000)
    assert(at.x == 100 and brno.here() and not told(), "put back to Prague, the floor is not there yet")
    ground = true
    run(3000)
    home("the way back")
end
-- To the menu or to another map: the engine has thrown everything away, and the player is a new one.
punished() brno.reset() hands.reset() newcomer() clean("the menu") run(3000) home("the menu")
-- The game itself takes him away.
punished() at = {x = 0, y = 0, z = 0} run(50) home("the game took him")
-- The mod ends.
punished() brno.release() home("the end of the mod")
-- The punishment fails, and then even its clearing away.
local tick, clear = chore.tick, kit.release
punished() chore.tick = function() error("broken") end run(50) clean("a failure") chore.tick, broken = tick, false
brno.reset() newcomer()
kit.release = function() error("cannot be cleared") end
punished() brno.back(now, true, "a trial") run(6000) home("cannot be cleared")
kit.release = clear
-- The square that was not finished sends him back with nothing.
ground = false
at = {x = 100, y = 200, z = 0}
assert(brno.eat(now, {folder = "x/", always = true})) run(3000) assert(brno.here())
run(62000) assert(not brno.here() and at.x == 100) ground = true clean("half a square")
-- The end at the police, and at Hóstibař.
punished() wall = {} at = {x = origin.x, y = origin.y, z = origin.z} run(8000) clean("the police")
assert(chore.state() == "forgiven") chore.forgive() assert(chore.state() == nil) brno.reset() newcomer()
punished() at = {x = origin.x + 5000, y = origin.y, z = origin.z} wall = {} run(3000) assert(chore.state() == "done")
chore.forgive() run(2000) clean("Hóstibař") brno.reset() newcomer()
-- Even if something of it stayed, it counts only in Brno.
punished()
local here, inside = brno.here, brno.there
brno.here, brno.there = function() return false end, function() return false end
hands.tick(context)
assert(chore.export() == "" and not chore.holds() and pawn.equip_busy == false, "outside of Brno")
brno.here, brno.there = here, inside
print("BisGhost Brno leaving harness passed")
