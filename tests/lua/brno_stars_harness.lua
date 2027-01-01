-- The fireworks are seen: in both variants, all the time, and by who comes a moment before
-- them, in the middle of them, or whose clock is set, also on a computer with 22 frames a second.
package.path = assert(arg[1]):match("^(.*[/\\])") .. "?.lua;" .. package.path
StaticFindObject = function() return nil end
FName = function(name) return name end
local ue, mushroom, recording = require("ghost_unreal"), require("ghost_mushroom"), require("ghost_recording")
recording.usable, recording.waiting, recording.again = function() return false end, function() return false end, function() return false end
-- On the slower test computer the stock took 135 to 150 s with 4 ms of every frame: about 8 millionths of a second for a point.
local FRAME_MS, VERTEX_S = 45, 8e-6
local spent, stock, lamps = 0, {}, {}
os.clock = function() return spent end
ue.valid = function(one) return type(one) == "table" and not one.gone end
ue.object = function(path) return {path = path} end
ue.destroy = function(one) if one then one.gone = true end end
ue.spawn = function() local lamp = {} lamps[#lamps + 1] = lamp return {PointLightComponent = lamp} end
ue.get = function(one, name) return one[name] end
ue.find_all = function() return {{["Time of Day"] = 2000}} end
ue.result = function(one, name, section)
    if name == "CreateDynamicMaterialInstance" then one.looks[section] = {alpha = 0, power = 0} return one.looks[section] end
end
ue.call = function(one, name, a, b)
    if name == "SetActorHiddenInGame" then one.hidden = a
    elseif name == "SetMeshSectionVisible" then one.off[a] = not b
    elseif name == "SetVectorParameterValue" then one.alpha, one.power = b.A, math.max(b.R, b.G, b.B)
    elseif name == "CreateMeshSection_LinearColor" then spent = spent + #b * VERTEX_S
    elseif name == "SetIntensity" then one.shines = a end
    return true
end
mushroom.empty = function()
    local actor, component = {hidden = false}, {looks = {}, off = {}}
    stock[#stock + 1] = {actor = actor, component = component}
    return actor, component
end
mushroom.picture = function() return {} end
local evening, sky, show, easy = require("brno_evening"), require("brno_sky"), require("brno_show"), require("brno_easy")
-- Every item of the stock knows its model by the number of its parts and vertices only, so stars
-- are told from smoke by their strength: by night smoke is never this bright.
local STOCK = {full = 915, light = 800}
local BRIGHT = 0.5
local function seen()
    local count, light = 0, 0
    for _, item in ipairs(stock) do
        if not item.actor.gone and not item.actor.hidden then
            for section, look in pairs(item.component.looks) do
                if not item.component.off[section] and look.alpha > 0.01 and look.power > BRIGHT then count = count + 1 end
            end
        end
    end
    for _, lamp in ipairs(lamps) do light = light + (lamp.shines or 0) end
    return count, light
end

local sounds = {bells = {seconds = 24}, fanfare = {seconds = 12}}
local EIGHT, BASE, EYE = 72000, {x = 0, y = 0, z = 0}, {x = -2540, y = 1100, z = 300}
local starts = EIGHT + evening.plan(sounds).show
local now = 0
local function frame(seconds)
    now = now + FRAME_MS
    evening.tick({}, {sparks = "a", smoke = "b"}, sounds, BASE, EYE, {seconds = seconds, day = 3}, now)
end
local function fresh() evening.release() stock, lamps = {}, {} end
-- Goes on from one second of the day to another; gives what is seen at the end of every second.
local function watch(from, to, slip_at, slip)
    local list, seconds, shift, next = {}, from, 0, from + 1
    while seconds < to do
        if slip_at and seconds >= slip_at then shift, slip_at = slip, nil end
        frame(seconds + shift)
        seconds = seconds + FRAME_MS / 1000
        if seconds >= next then list[#list + 1], next = {seen()}, next + 1 end
    end
    return list
end

for _, light in ipairs({false, true}) do
    easy.set(light)
    local name = light and "light" or "full"
    -- By noon nothing of it is there. It is made in the last minutes before the show and given back after it.
    fresh()
    local before = spent
    FRAME_MS = 45
    watch(43200, 43210)
    assert(#stock == 0 and not evening.state():find("stock true"))
    for second = math.floor(starts) - 880, math.floor(starts) - 580 do
        if evening.state():find("stock true") then break end
        watch(second, second + 1)
    end
    assert(evening.state():find("stock true"), "not ready in five minutes")
    local all, whole = #stock, spent - before
    assert(#stock == (light and STOCK.light or STOCK.full), #stock)
    -- The whole show, second by second.
    FRAME_MS = 200
    local usual = watch(starts, starts + show.LENGTH_S)
    FRAME_MS = 45
    for second = 4, math.floor(show.LENGTH_S) - 1 do assert(usual[second][1] >= 10, name .. ": nothing is seen in second " .. second) end
    assert(#stock == all)
    watch(starts + show.LENGTH_S + show.SMOKE_S + 1, starts + show.LENGTH_S + show.SMOKE_S + 2)
    assert(seen() == 0)
    for _, item in ipairs(stock) do assert(item.actor.gone, "given back") end
    print(string.format("%s: %d things, %.1f s of work, light in second 60: %.0f", name, all, whole, usual[60][2]))

    -- Ten seconds before eight.
    fresh()
    FRAME_MS = 90
    local list = watch(EIGHT - 10, starts + 20)
    local first = math.floor(starts - EIGHT + 10 + 0.5)
    for second = 6, 19 do assert(list[first + second][1] >= 0.8 * usual[second][1], "came before eight, second " .. second) end
    FRAME_MS = 45
    -- In the middle, at every moment: something within a second, most of it within ten.
    local soon, most = 1, 1
    for at = light and 45 or 5, 205, light and 80 or 50 do
        fresh()
        list = watch(starts + at, starts + at + 12)
        assert(list[1][1] > 0, name .. ": came in second " .. at .. " and sees nothing")
        -- The finale is over before all of it could be made.
        if at <= 160 then soon, most = math.min(soon, list[3][1] / usual[at + 3][1]), math.min(most, list[10][1] / usual[at + 10][1]) end
    end
    print(string.format("%s: who comes in the middle sees at least %.0f %% after 3 s, %.0f %% after 10 s", name, 100 * soon, 100 * most))
    assert(most > 0.5)
    -- Under the loading screen most of the next shots are made, so it stays a little longer, never more than
    -- four seconds, and what is left takes less of every frame.
    fresh()
    evening.hidden = true
    local at, from = starts + 60, now
    repeat frame(at) at = at + FRAME_MS / 1000 until not evening.waits(now)
    evening.hidden = false
    assert(now - from <= 4100 and sky.made() > 100, sky.made())
    local first = {seen()}
    print(string.format("%s: comes in the middle after %.1f s of waiting to %d things", name, (now - from) / 1000, sky.made()))
    assert(first[1] > 0.5 * usual[62][1])
    local before_frame = spent
    frame(at)
    assert(spent - before_frame < 0.030)
    evening.hidden = true
    fresh()
    frame(43200)
    assert(not evening.waits(now), "by noon nobody waits")
    evening.hidden = false
    -- The clock is set by a minute forwards while it is still being made, and back.
    fresh()
    list = watch(starts + 10, starts + 25, starts + 15, 60)
    assert(list[6][1] > 0 and list[7][1] > 0, "after the clock was set")
    fresh()
    list = watch(starts + 100, starts + 115, starts + 105, -60)
    assert(list[6][1] > 0 and list[7][1] > 0, "after the clock was set back")
    -- From noon right into the show.
    fresh()
    list = watch(43200, 43215, 43205, starts + 60 - 43205)
    assert(list[6][1] > 0, "from noon into the show")
end
evening.release()
print("BisGhost Brno stars harness passed")
