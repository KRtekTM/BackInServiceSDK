-- The game takes its loading screen away as soon as the map itself is read; the parts of it
-- around the player come only after that, before his eyes. So the same screen (ghost_curtain)
-- stays until they are there. BIS_NACITANI=0 for the SDK turns it off, see mp.py.
local ue = require("ghost_unreal")
local curtain = require("ghost_curtain")
local landing = require("ghost_landing")
local veil = {}

-- By the clock of the computer, whatever the world or a script does: then it always goes away.
veil.LIMIT_S = 15
local MENU_LEVEL = "StartMenu"
-- Who has already seen the world for a while is not shown a loading screen again.
local LATE_S, SEEK_S = 0.6, 0.1
local CHECK_S = 0.2
-- Nothing is missing for so long, or something is but no part has come for so long: a part
-- the game never brings must not hold the player.
local QUIET_S, STALL_S = 0.8, 4
local CALM, CALM_MS, SETTLE_S = 12, 45, 3      -- quiet frames in a row, waited for at most so long
local armed, sought, state

function veil.reset() armed, sought, state = false, nil, nil end
-- A map is about to be read.
function veil.arm() armed, sought = true, nil end
-- The player of the new map is being looked for; how long until the next try.
function veil.seek(pause)
    if not armed then return pause end
    sought = sought or os.clock()
    return os.clock() - sought < LATE_S and SEEK_S or pause
end
function veil.armed() return armed end
function veil.up() return state ~= nil end

local function drop(why)
    local done = state
    state = nil
    curtain.close()
    print(string.format("[BisGhost] loading screen of %s kept for %.1f s (%s), parts of the map: %d there, %d missing",
        done.level, os.clock() - done.began, why, done.there, done.missing))
end

-- To be called before anything that can fail.
function veil.guard()
    if state and os.clock() - state.began >= veil.LIMIT_S then drop("limit") end
end
function veil.fail() if state then drop("error") end end

local function look(world, time)
    local there, missing = {}, 0
    for package, level in pairs(ue.sublevels(world)) do
        if ue.result(level, "IsLevelVisible") == true then there[#there + 1] = package
        elseif ue.get(level, "bShouldBeVisible") == true and ue.get(level, "bShouldBeLoaded") ~= false then missing = missing + 1 end
    end
    table.sort(there)
    local key = table.concat(there, "|")
    if key ~= state.key then state.key, state.changed = key, time end
    state.there, state.missing = #there, missing
end

function veil.tick(world, context, level, off, now)
    local time = os.clock()
    if armed then
        armed = false
        if off or level == MENU_LEVEL or sought and time - sought > LATE_S or ue.class_name(context) ~= "playerController_C" then return end
        curtain.open(world, context, now, nil, true)
        state = {level = tostring(level), began = time, changed = time, look_at = 0, calm = 0, there = 0, missing = 0}
        if not curtain.shown() then drop("no picture") end
        return
    end
    if not state then return end
    if off then drop("off") return end
    curtain.keep()
    state.calm = state.last and now - state.last < CALM_MS and state.calm + 1 or 0
    state.last = now
    if time >= state.look_at then
        state.look_at = time + CHECK_S
        look(world, time)
    end
    local still = time - state.changed
    if still < QUIET_S or state.missing > 0 and still < STALL_S or not landing.settled(context) then
        state.ready = nil
        return
    end
    state.ready = state.ready or time
    if state.calm >= CALM or time - state.ready >= SETTLE_S then drop(state.missing > 0 and "nothing more comes" or "ready") end
end

veil.reset()
return veil
