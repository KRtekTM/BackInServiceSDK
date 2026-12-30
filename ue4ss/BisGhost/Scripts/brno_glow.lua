-- The light that big shining things throw on the paving, the houses and the people around: the
-- letters BRNO, the front of the Omega house, the ball by the fountain, the floodlights of the
-- plague column and neon signs near to the player. The things themselves look as before. The game
-- has no bounced light, so each has one light of its own size: large and soft, no sharp point in
-- the wet paving. Places are cm from the middle of the square.
local ue = require("ghost_unreal")
local easy, letters, shade, egg = require("brno_easy"), require("brno_letters"), require("brno_shade"), require("brno_egg")
local glow = {}

-- Every one can be switched off, also while the square stands. ``billboard`` and ``stage`` have
-- their lights in brno_panel.lua and brno_lights.lua and only shine further with it.
glow.on = {letters = true, omega = true, ball = true, column = true, neon = true, billboard = true, stage = true}
glow.SHADOWS = true         -- of the letters, the ball and the column in the full variant, all seven for 0.3 ms
glow.SHADOW_CM = 5000
glow.FADE_S = 1.5
-- Strength (625 is one candela) and reach; the light variant has the shorter one.
glow.LETTERS = {night = 2400, day = 3300, reach = 900, easy = 700, day_reach = 380}
glow.OMEGA = {power = 9000, reach = 3000, easy = 2200}
glow.BALL = {power = 2400, reach = 1400, easy = 900}       -- its colour is in brno_egg.lua
glow.COLUMN = {power = 4000, reach = 2200, easy = 1600, cone = {20, 48}, color = {0.05, 0.75, 1}}
-- Neon signs: in front of the wall and below the sign, as wide as it, turned out and down and never
-- mirrored. Right at the wall it was a burnt white circle, twenty times brighter than from the lamps.
glow.NEON = {reach = 600, high = 30, pitch = -40, count = 4, near = 2600}
local LETTERS_AT = {{x = -1007.2, y = 2172.0, yaw = 124.7}, {x = -966.2, y = 2112.8, yaw = -55.3}}
local items, neons, last, omega

function glow.reset() items, neons, last, omega = nil, nil, nil, {color = {1, 1, 1}, power = 0} end

-- What brno_build.lua shows on the front just now.
function glow.front(color)
    local most = math.max(color[1], color[2], color[3], 0.001)
    omega.color, omega.power = {color[1] / most, color[2] / most, color[3] / most}, math.min(1, most / 1.5 * 1.2)
end

local function gather(folder)
    items = {}
    local function add(item) items[#items + 1], item.share = item, 0 return item end
    local L = glow.LETTERS
    for _, p in ipairs(LETTERS_AT) do
        add({name = "letters", kind = "RectLight", x = p.x, y = p.y, z = 211, yaw = p.yaw, wide = 928, high = 242, always = true, shadow = true,
            reach = function(at) return (easy.less("reach") and L.easy or L.reach) * at.night + L.day_reach * (1 - at.night) end,
            power = function(at) return L.night * at.night + L.day * (1 - at.night) end,
            color = function(at) return letters.light(at.part) end})
    end
    add({name = "omega", kind = "RectLight", x = 3670, y = 3664, z = 1400, yaw = -174.1, wide = 2000, high = 1900,
        reach = function() return easy.less("reach") and glow.OMEGA.easy or glow.OMEGA.reach end,
        power = function() return glow.OMEGA.power * omega.power end, color = function() return omega.color end})
    add({name = "ball", kind = "PointLight", x = 1620, y = -1260, z = 256, radius = 190, shadow = true,
        reach = function() return easy.less("reach") and glow.BALL.easy or glow.BALL.reach end,
        power = function() return glow.BALL.power * egg.power() end, color = egg.light, out = function() return egg.level() == 0 end})
    local count = 0
    for _, p in ipairs(dofile(folder .. "paprsky.lua")) do
        if p.kind == "sloup" then
            count = count + 1
            -- The light variant can do with every other one.
            add({name = "column", kind = "SpotLight", x = p.x + p.dx * 25, y = p.y + p.dy * 25, z = p.z + p.dz * 25, spare = count % 2 == 0, shadow = true, radius = 15,
                yaw = math.deg(math.atan(p.dy, p.dx)), pitch = math.deg(math.atan(p.dz, math.sqrt(p.dx ^ 2 + p.dy ^ 2))), cone = glow.COLUMN.cone,
                reach = function() return easy.less("column") and glow.COLUMN.easy or glow.COLUMN.reach end,
                power = function() return glow.COLUMN.power * (easy.less("column") and 1.6 or 1) end, color = function() return glow.COLUMN.color end})
        end
    end
    for _, p in ipairs(dofile(folder .. "neony.lua")) do
        add({name = "neon", kind = "RectLight", x = p.x, y = p.y, z = p.z, yaw = p.yaw, pitch = glow.NEON.pitch, wide = p.wide, high = glow.NEON.high, near = true, matte = true,
            reach = function() return glow.NEON.reach end, power = function() return p.w end, color = function() return p.c end})
    end
end

local function make(world, base, item)
    local pose = {point = {x = base.x + item.x, y = base.y + item.y, z = base.z + item.z}, rotation = {pitch = item.pitch or 0, yaw = item.yaw or 0, roll = 0}}
    local actor = ue.spawn(world, item.kind, pose)
    local light = actor and ue.get(actor, item.kind .. "Component")
    if not ue.valid(light) then ue.destroy(actor) return false end
    ue.call(light, "SetIntensity", 0)
    ue.call(light, "SetMobility", 2)
    if item.yaw then ue.straighten(actor, pose) end
    ue.call(light, "SetCastShadows", false)
    if item.wide then
        ue.call(light, "SetSourceWidth", item.wide)
        ue.call(light, "SetSourceHeight", item.high)
    end
    if item.matte then ue.call(light, "SetSpecularScale", 0) end
    if item.radius then ue.call(light, "SetSourceRadius", item.radius) end
    if item.cone then
        ue.call(light, "SetInnerConeAngle", item.cone[1])
        ue.call(light, "SetOuterConeAngle", item.cone[2])
    end
    pcall(function() light.ShadowResolutionScale = 0.5 end)
    item.actor, item.light, item.was = actor, light, {}
    return true
end

local function drop(item)
    if item.actor then ue.destroy(item.actor) end
    item.actor, item.light, item.was = nil, nil, nil
end

-- Only what has changed is told to the game.
local function dress(item, at, now)
    local was, power, reach, c = item.was, item.power(at) * item.share, item.reach(at), item.color(at)
    if not was.power or math.abs(power - was.power) > 0.004 * math.max(power, was.power) then
        was.power = power
        ue.call(item.light, "SetIntensity", power)
    end
    if not was.reach or math.abs(reach - was.reach) > 5 then
        was.reach = reach
        ue.call(item.light, "SetAttenuationRadius", reach)
    end
    if not was.c or math.abs(c[1] - was.c[1]) + math.abs(c[2] - was.c[2]) + math.abs(c[3] - was.c[3]) > 0.004 then
        was.c = c
        ue.call(item.light, "SetLightColor", {R = c[1], G = c[2], B = c[3], A = 1}, true)
    end
    local casts = glow.SHADOWS and item.shadow and not easy.any() and at.night > 0.5 and item.away < glow.SHADOW_CM + (was.casts and 500 or 0) or false
    if casts ~= (was.casts or false) and (not casts or shade.turn(now)) then
        was.casts = casts
        ue.call(item.light, "SetCastShadows", casts)
    end
end

-- ``at``: seconds of the room, eye from the middle of the square, dark, night (0 to 1) and
-- part (how white the letters are); ``now`` in seconds.
function glow.tick(world, base, folder, at, now)
    if not items then gather(folder) end
    local step = math.max(0, math.min(0.1, now - (last or now))) / glow.FADE_S
    last = now
    local near = {}
    for _, item in ipairs(items) do
        item.away = math.sqrt((item.x - at.eye.x) ^ 2 + (item.y - at.eye.y) ^ 2)
        item.wanted = glow.on[item.name] and (item.always or at.dark) and not (item.out and item.out()) and not (item.spare and easy.less("column") or item.near and easy.less("neon")) or false
        if item.near and item.wanted then
            item.wanted = false
            if item.away < glow.NEON.near then near[#near + 1] = item end
        end
    end
    table.sort(near, function(a, b) return a.away - (a.share > 0 and 200 or 0) < b.away - (b.share > 0 and 200 or 0) end)
    for n = 1, math.min(#near, glow.NEON.count) do near[n].wanted = true end
    local made = false
    for _, item in ipairs(items) do
        item.share = math.max(0, math.min(1, item.share + (item.wanted and step or -step)))
        if item.wanted and not ue.valid(item.light) and not made then
            made, item.share = true, 0
            if not make(world, base, item) then item.share = 0 end
        end
        if ue.valid(item.light) then
            if item.share == 0 and not item.wanted then drop(item) else dress(item, at, now) end
        else item.share = 0 end
    end
end

function glow.lights()
    local list = {}
    for _, item in ipairs(items or {}) do if item.light then list[#list + 1] = item.light end end
    return list
end
function glow.count()
    local count = 0
    for _, item in ipairs(items or {}) do if item.actor then count = count + 1 end end
    return count
end
function glow.state() return string.format("glow %d lights%s", glow.count(), glow.SHADOWS and ", shadows" or "") end

function glow.release()
    for _, item in ipairs(items or {}) do drop(item) end
    glow.reset()
end

glow.reset()
return glow
