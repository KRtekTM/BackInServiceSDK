-- What shines by itself has a material that takes no light at all, so the fireworks did not touch it
-- while the plaster beside it lit up. Here is worked out what they would add to such a surface, and
-- that is added to its own shine: no light and no pass more, and without fireworks nothing changes.
-- The lights are those of brno_sky.lua, so a surface gets just what the houses around it get.
local burst = {}

-- Can be switched off, also during the show.
burst.on = true
-- Place from the middle of the square (cm), which way it faces (nil is a ball or many signs that face
-- every way, those get ``share`` of it) and how much of the light it gives back. The ball shines so
-- strongly itself that it gets twice its share, or nobody would see the fireworks on it.
burst.SURFACES = {
    omega = {x = 3670, y = 3664, z = 1400, yaw = -174.1, back = {0.9, 0.9, 0.9}},
    letters = {x = -987, y = 2142, z = 211, share = 0.35, back = {0.5, 0.45, 0.42}},
    ball_red = {x = 1620, y = -1260, z = 256, share = 0.7, back = {0.6, 0.04, 0.03}},
    ball_white = {x = 1620, y = -1260, z = 256, share = 0.7, back = {0.6, 0.58, 0.55}},
    neon = {x = 0, y = 0, z = 500, share = 0.2, back = {0.3, 0.3, 0.3}},
}
-- Which looks of brno_build.lua are painted by it; the front of the house, the letters and the egg add it themselves.
burst.LOOKS = {
    neon_modra = "neon", neon_bila = "neon", neon_zluta = "neon", neon_ruzova = "neon", neon_cervena = "neon", neon_zelena = "neon"}
local LEAST = 0.0005            -- weaker than this nobody sees
local NOTHING = {0, 0, 0}
burst.NOTHING = NOTHING

-- ``lights``: {x, y, z from the middle of the square, color, power in candela}, ``reach`` in cm.
-- The same as the engine does: weaker with the square of the distance, gone at the reach.
function burst.light(surface, lights, reach)
    if not burst.on or #lights == 0 then return NOTHING end
    local out = {0, 0, 0}
    for _, light in ipairs(lights) do
        local x, y, z = light.x - surface.x, light.y - surface.y, light.z - surface.z
        local away = math.sqrt(x * x + y * y + z * z)
        if away > 1 and away < reach then
            local facing = surface.share
            if surface.yaw then
                local r = math.rad(surface.yaw)
                facing = math.max(0, (x * math.cos(r) + y * math.sin(r)) / away)
            end
            local all = light.power / (away / 100) ^ 2 * (1 - (away / reach) ^ 4) ^ 2 * facing / math.pi
            for n = 1, 3 do out[n] = out[n] + all * light.color[n] * surface.back[n] end
        end
    end
    if math.max(out[1], out[2], out[3]) < LEAST then return NOTHING end
    return out
end

-- For every surface at once; the very table NOTHING where nothing falls.
function burst.all(lights, reach)
    local list = {}
    for name, surface in pairs(burst.SURFACES) do list[name] = burst.light(surface, lights, reach) end
    return list
end

return burst
