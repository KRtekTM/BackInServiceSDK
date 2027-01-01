-- The mushroom of "Brno teleportem" on the square in Brno: a small piece of its own, made with the
-- same code as Kaprova street from files in a folder of its own, so nothing of the square changes.
local square = require("brno_place")
local ue, outside, easy = require("ghost_unreal"), require("street_outside"), require("brno_easy")
local place = {origin = square.origin, folder = nil}
function place.data(name) return dofile(place.folder .. name .. ".lua") end

-- A second builder: the first one holds the street.
local builder, street = package.loaded.street_build, package.loaded.street_place
package.loaded.street_build, package.loaded.street_place = nil, place
local build = require("street_build")
package.loaded.street_build, package.loaded.street_place = builder, street

local mushroom = {build = build, place = place}
local tried = false

function mushroom.reset() tried = false build.reset() end

-- ``here``: the player is on the square, and it is ready.
function mushroom.tick(world, folder, here, now)
    if not here then
        if build.done or build.working() then build.clear() end
        tried = false
        return
    end
    local dark = outside.dark(outside.seconds())
    if not tried and type(folder) == "string" then
        tried, place.folder = true, folder
        local ok, settings = pcall(easy.settings)
        build.start(ok and easy.low(settings), dark)
    end
    if build.done and not build.shown then build.show(true) end
    if build.done or build.working() then build.tick(world, dark, now) end
end

function mushroom.release() build.clear() mushroom.reset() end

return mushroom
