-- Shadows of the lamps on masts and of the hanging ones, only of those nearest to the player.
-- Only the main light of a lamp on a mast throws them, its fill never does (brno_lamps.lua).
-- No light is switched: a second one with a shadow stands at the same place and takes over
-- from the plain one little by little. What sees the lamp stays lit all the time and only the
-- light behind the walls fades away.
-- The game keeps the shadows of what stands still (build.still) and draws them again only for
-- a light that has moved. So the lights with shadows are made once and then stay: a lamp whose
-- turn comes gets one that is free, its shadows are drawn while it is still almost dark, and
-- only then it takes over. Never two of them at once.
local ue = require("ghost_unreal")
local easy, lamps = require("brno_easy"), require("brno_lamps")
local shade = {}

shade.COUNT = 2             -- how many lamps throw shadows, in the full variant only
shade.FADE_S = 1.5
shade.MARGIN_CM = 600       -- so much nearer has to be a lamp that replaces another
shade.APART_S = 1           -- between two lights that begin to throw shadows
shade.DARK_S = 0.3          -- for so long its shadows are drawn before it is seen
local GLIMMER = 1           -- a light with nothing at all would be left out
-- Of the largest shadow map: 1024 instead of 2048 is 12.6 MB a hanging lamp and 2 MB one on
-- a mast, and the game keeps 150 MB.
shade.SCALE = 0.5
shade.KINDS = {stozar = true, visuta = true}
local twins, pool, turn_at

function shade.reset() twins, pool, turn_at = {}, {}, nil end

-- Every light that begins to throw shadows asks here first (also those of brno_glow.lua), so
-- that the whole square is never drawn for more of them in one frame.
function shade.turn(now)
    if turn_at and now >= turn_at and now < turn_at + shade.APART_S then return false end
    turn_at = now
    return true
end

function shade.count() return easy.any() and 0 or shade.COUNT end

-- The lamps whose turn it is: the nearest ones, those that have it already a bit longer.
function shade.nearest(lights, eye, count)
    local mine, list = {}, {}
    for _, twin in ipairs(twins) do if twin.wanted then mine[twin.light] = true end end
    for _, light in pairs(lights) do
        local lamp = light.lamp
        if light.on and not light.unseen and (light.level or 1) == 1 and shade.KINDS[lamp.k] and ue.valid(light.component) then
            local away = math.sqrt((lamp.x - eye.x) ^ 2 + (lamp.y - eye.y) ^ 2)
            list[#list + 1] = {light = light, away = away - (mine[light] and shade.MARGIN_CM or 0)}
        end
    end
    table.sort(list, function(a, b) return a.away < b.away end)
    local wanted = {}
    for index = 1, math.min(count, #list) do wanted[list[index].light] = true end
    return wanted
end

local function share_out(twin, share)
    if twin.share == share and twin.dim == lamps.dim then return end
    twin.share, twin.dim = share, lamps.dim
    local power = lamps.power(twin.light.lamp, twin.role)
    if ue.valid(twin.component) then ue.call(twin.component, "SetIntensity", power * share) end
    if ue.valid(twin.plain) then ue.call(twin.plain, "SetIntensity", power * (1 - share)) end
end

-- A light with shadows that is free, the best one that has stood at this lamp the last time.
-- There are never more of a kind than lamps with shadows.
local function make(world, base, light, now)
    local role, lamp = light.main and "main" or "whole", light.lamp
    local kind = lamps.kind(lamp, role)
    local item, count = nil, 0
    for index = #pool, 1, -1 do
        local one = pool[index]
        if not ue.valid(one.component) or not ue.valid(one.actor) then table.remove(pool, index)
        elseif one.role == role and one.kind == kind then
            count = count + 1
            if not one.busy and (not item or one.lamp == lamp) then item = one end
        end
    end
    if not item then
        if count >= shade.count() then return nil end
        local actor, component = lamps.make(world, base, lamp, role)
        if not actor then return nil end
        ue.call(component, "SetIntensity", GLIMMER)
        pcall(function() component.ShadowResolutionScale = shade.SCALE end)
        ue.call(component, "SetCastShadows", true)
        item = {actor = actor, component = component, role = role, kind = kind, lamp = lamp}
        pool[#pool + 1] = item
    else
        if item.lamp ~= lamp then
            item.lamp = lamp
            lamps.move(item.actor, base, lamp, role)
            lamps.dress(item.component, lamp, role)
        end
        ue.call(item.component, "SetIntensity", GLIMMER)
    end
    item.busy = true
    return {actor = item.actor, component = item.component, item = item, light = light, plain = light.main or light.component, role = role, share = 0, dim = lamps.dim, wanted = true, ready = now + shade.DARK_S}
end

-- ``eye`` is the place of the player from the middle of the square, ``now`` are seconds.
function shade.tick(world, base, lights, eye, now)
    local count = shade.count()
    if count == 0 and #twins == 0 then
        if #pool > 0 then shade.release() end
        return
    end
    local step = math.max(0, math.min(0.1, now - (shade.at or now))) / shade.FADE_S
    shade.at = now
    local wanted = shade.nearest(lights, eye, count)
    for index = #twins, 1, -1 do
        local twin = twins[index]
        twin.wanted = wanted[twin.light] == true
        wanted[twin.light] = nil
        local share = math.max(0, math.min(1, twin.share + (twin.wanted and (now >= twin.ready and step or 0) or -step)))
        -- In the morning the lamp is out at once.
        if not twin.light.on or not ue.valid(twin.component) then share, twin.wanted = 0, false end
        share_out(twin, share)
        if share == 0 and not twin.wanted then
            twin.item.busy = false
            if ue.valid(twin.component) then ue.call(twin.component, "SetIntensity", 0) end
            table.remove(twins, index)
        end
    end
    -- Never more than wanted: a new one waits until another has faded away.
    local light = next(wanted)
    if light and #twins < count and shade.turn(now) then twins[#twins + 1] = make(world, base, light, now) end
end

function shade.lamps() return twins end

-- The plain lamps shine alone again.
function shade.release()
    for _, twin in ipairs(twins) do
        share_out(twin, 0)
    end
    for _, item in ipairs(pool) do ue.destroy(item.actor) end
    shade.reset()
end

shade.reset()
return shade
