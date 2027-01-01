-- The light of the sky around a trip to Brno: Hóstibař stands outside, so there must be
-- light after the return even when the game had not lit the sky before the trip.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path

local sky = {values = {}}
local ue = {
    valid = function(item) return item ~= nil end,
    find_first = function(class) return class == "Ultra_Dynamic_Sky_C" and sky.values or nil end,
    get = function(item, name) return item and item[name] end,
    result = function() end,
    destroy = function() end,
    call = function(item, name, value) if name == "SetActorHiddenInGame" then item.bHidden = value end end,
}
local function nothing() end
local build = {done = true, frame = nothing, prague = nothing, start = nothing, clear = nothing, reset = nothing, changing = function() return false end}
for name, module in pairs({
    ghost_unreal = ue, brno_build = build, ghost_landing = {}, ghost_brno = {lost = nothing}, brno_asset = {reset = nothing}, brno_keep = {reset = nothing, release = nothing},
    brno_life = {hurry = nothing, hush = nothing, release = nothing, reset = nothing, count = function() return 0 end},
    brno_place = {origin = {x = 0, y = 0, z = 0}, data = function()
        return {prilet = {point = {x = 0, y = 0, z = 0}, yaw = 0}, ridic = {point = {x = 0, y = 0, z = 0}, yaw = 0}, nuse = {point = {x = 0, y = 0, z = 0}, yaw = 0}}
    end},
}) do package.loaded[name] = module end
local square = require("ghost_brno_square")

local SUN, MOON, SKY, HOUR = "Sun Light Intensity", "Moon Light Intensity", "Sky Light Intensity", "Time of Day"
local function trip(before, away)
    sky.values = before
    build.clock = {["Current Time"] = {Ticks = 20 * 3600 * 1e7}}
    square.reset()
    square.prepare({folder = "somewhere/"})
    square.entered()
    square.tick(nil, {}, nil, false, nil, 1000)
    assert(sky.values[SUN] == 2 and sky.values[SKY] == 0.5 and sky.values.bHidden == false, "it is light in Brno")
    assert(math.abs(sky.values[HOUR] - 2000) < 1)
    square.left(away)
    return sky.values
end

local after = trip({[SUN] = 7, [MOON] = 0.2, [SKY] = 1.5, [HOUR] = 1600, bHidden = false})
assert(after[SUN] == 7 and after[MOON] == 0.2 and after[SKY] == 1.5 and after[HOUR] == 1600, "what the game had set comes back")
after = trip({[SUN] = 0, [MOON] = 0, [SKY] = 0, [HOUR] = 1600, bHidden = false})
assert(after[SUN] == 2 and after[MOON] == 0.05 and after[SKY] == 0.5, "nobody comes back outside into the dark")
assert(after[HOUR] == 1600, "the hour of the game comes back anyway")
after = trip({[SUN] = 0, [MOON] = 0, [SKY] = 0, [HOUR] = 1600, bHidden = true})
assert(after[SUN] == 2 and after.bHidden == false, "a hidden sky would be dark as well")
after = trip({[SUN] = 0, [MOON] = 0, [SKY] = 0, [HOUR] = 1600, bHidden = true}, true)
assert(after[SUN] == 0 and after[SKY] == 0 and after.bHidden == true, "somebody moved elsewhere, maybe under the ground")
print("BisGhost Brno light harness passed")
