-- The policemen who walk: from the very first moment on the square they are who the uniform was
-- painted for. The holes in the body and the clothes over them fit only that one shape.
local scripts = assert(arg[1]):match("^(.*[/\\])")
package.path = scripts .. "?.lua;" .. package.path
StaticFindObject = function() return nil end
FName = function(name) return name end
local ue, assets = require("ghost_unreal"), require("brno_asset")
local function thing(kind) return {kind = kind} end
ue.valid = function(one) return one ~= nil and not one.gone end
ue.key = function(one) return one end
ue.destroy = function(one) if one then one.gone = true end end
ue.get = function(one, name) one[name] = one[name] or thing(name) return one[name] end
ue.xyz, ue.pyr, ue.move = function(p) return p end, function(p) return p end, function() end
ue.spawn = function(_, class, pose) local one = thing(class) one.pose = pose return one end
ue.call = function(one, name, value) if name == "SetSkeletalMeshAsset" then one.mesh = value.path end return true end
ue.result = function() end
assets.get = function(path) return {path = path} end
local paint, painted = require("brno_paint"), {}
paint.on = function(_, _, _, component, shape) painted[#painted + 1] = {mesh = component.mesh, shape = shape} return true end
local people, police = require("brno_people"), require("brno_police")
people.guitarist.figure = nil
local folder = os.tmpname()
os.remove(folder)
local file = assert(io.open(folder .. "policie.lua", "w"))
file:write("return {vest='vest',cap='cap',blue='blue',red='red',lamps={},people={}}")
file:close()
local base, eye, now = {x = 0, y = 0, z = 0}, {x = 1e6, y = 1e6, z = 0}, 0
local function visit(seconds)
    people.hurry, painted = true, {}
    for _ = 1, 60 do
        now = now + 300
        -- The order in brno_life.lua.
        people.tick({}, base, eye, seconds, true, nil, now, 0.3)
        police.tick({}, base, folder, function(_, parts) return thing(parts) end, false, seconds, now)
    end
    local walkers = people.all()
    for _, one in ipairs(police.WALKERS) do
        local wanted, figure = police.shapes[one.who], walkers[one.walk].figure
        assert(figure, "he walks at every hour")
        assert(figure.component.mesh:find(wanted, 1, true), "walker " .. one.walk .. " at " .. seconds / 3600 .. " h is " .. figure.component.mesh .. ", not " .. wanted)
    end
    assert(#painted == 2)
    for _, one in ipairs(painted) do assert(one.mesh:find(one.shape, 1, true), one.shape .. " painted on " .. one.mesh) end
    people.release()
    police.release()
end
-- The first visit is the one that matters: at every other they were already chosen.
visit(tonumber(arg[2] or 18) * 3600)
visit(3 * 3600)
visit(12 * 3600)
os.remove(folder .. "policie.lua")
print("BisGhost Brno patrol harness passed")
