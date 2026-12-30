-- The panels of diodes, the small one in the shop window and the big billboard: order of the adverts, the lenses near to it, the light.
local scripts = assert(arg[1]):match("^(.*[/\\])")
package.path = scripts .. "?.lua;" .. package.path
FName = function(name) return name end
local ue, alive, calls = require("ghost_unreal"), 0, {}
local function thing(kind) alive = alive + 1 return {kind = kind} end
ue.valid = function(one) return one ~= nil and not one.gone end
ue.object = function(path) return {kind = path} end
ue.destroy = function(one) if one and not one.gone then one.gone = true alive = alive - 1 end end
local lamp
ue.spawn = function(_, class) lamp = thing(class) return lamp end
ue.straighten = function() end
ue.get = function(one, name) one[name] = one[name] or {kind = name, of = one} return one[name] end
local blur = -1                          -- how much the game smears what moves
ue.result = function(one, name, what)
    if name == "CreateDynamicMaterialInstance" then one.look = {kind = "look"} return one.look end
    if name == "GetConsoleVariableFloatValue" and what == "r.MotionBlur.Amount" then return blur end
end
ue.call = function(one, name, ...)
    one[name] = {...} calls[name] = (calls[name] or 0) + 1
    if name == "ExecuteConsoleCommand" then blur = assert(tonumber(select(2, ...):match("^r%.MotionBlur%.Amount (%S+)$"))) end
    return true
end
local kept = 0
package.loaded.brno_keep = {picture = function() kept = kept + 1 return true end}
package.loaded.ghost_can = {picture = function(_, path)
    local file = io.open(path, "rb")
    assert(file, "no picture " .. path):close()
    return {path = path}
end}
local sheets = {}
package.loaded.ghost_mushroom = {empty = function()
    local actor, component = thing("sheet"), {kind = "component"}
    component.actor = actor
    sheets[#sheets + 1] = component
    return actor, component
end}
local panel = require("brno_panel")
local folder = scripts .. "../../../src/bis_telemetry/static/brno/"
local plan = dofile(folder .. "led.lua")

-- Every picture is shown and all of them exist.
local seen = {}
for _, one in ipairs(plan.order) do assert(one[1] >= 0 and one[1] < plan.count and one[2] > 0) seen[one[1]] = true end
for n = 0, plan.count - 1 do assert(seen[n], "picture " .. n .. " is never shown") end
assert(#plan.colors == plan.count)
assert(panel.at(plan, 0) == plan.order[1][1] and panel.at(plan, plan.whole) == plan.order[1][1], "it goes round")
assert(panel.at(plan, plan.order[1][2] + 0.01) == plan.order[2][1])
-- The front looks to the square: the game draws the side from which the corners go clockwise.
local v, t, normals = panel.mesh(plan.corners, plan.normal, 0, 1, 1)
local a, b, c = v[t[1] + 1], v[t[2] + 1], v[t[3] + 1]
local e, f = {b.X - a.X, b.Y - a.Y, b.Z - a.Z}, {c.X - a.X, c.Y - a.Y, c.Z - a.Z}
local cross = {e[2] * f[3] - e[3] * f[2], e[3] * f[1] - e[1] * f[3]}
assert(cross[1] * normals[1].X + cross[2] * normals[1].Y < 0, "the panel would be seen only from inside the shop")

local base, now = {x = 1000, y = 2000, z = 300}, 0
local function eye(cm)
    local m, n = plan.middle, plan.normal
    return {x = base.x + m[1] + n[1] * cm, y = base.y + m[2] + n[2] * cm, z = base.z + m[3]}
end
local function run(ms, cm, dark) for _ = 1, ms // 50 do now = now + 50 panel.tick({}, base, folder, eye(cm), dark, now) end end
run(20000, 4000, false)
assert(kept == 2 * plan.count, "all pictures are held, " .. kept)
assert(#sheets == 2 and alive == 3, "the lenses wait for somebody who comes near")
-- Every diode gets its round lens, turned to the square, over its own points of the picture.
local count, made = 0, {}
local plain = ue.call
ue.call = function(one, name, section, vertices, triangles, normals, uvs, ...)
    if name == "CreateMeshSection_LinearColor" and #vertices > 4 then
        made[section] = (made[section] or 0) + 1
        assert(made[section] <= 2 and #vertices < 65536)
        count = count + #vertices // 8 / 2      -- two of everything
        assert(#triangles == #vertices // 8 * 18 and #uvs == #vertices)
        for n = 1, #triangles, 18 do
            local p, q, r = vertices[triangles[n] + 1], vertices[triangles[n + 1] + 1], vertices[triangles[n + 2] + 1]
            local g, h = {q.X - p.X, q.Y - p.Y, q.Z - p.Z}, {r.X - p.X, r.Y - p.Y, r.Z - p.Z}
            assert((g[2] * h[3] - g[3] * h[2]) * normals[1].X + (g[3] * h[1] - g[1] * h[3]) * normals[1].Y < 0, "a lens looks into the shop")
        end
        local low, left, right = plan.corners[1], plan.corners[1], plan.corners[2]
        local wide = (right[1] - left[1]) ^ 2 + (right[2] - left[2]) ^ 2
        for _, p in ipairs(vertices) do
            local along = ((p.X - left[1]) * (right[1] - left[1]) + (p.Y - left[2]) * (right[2] - left[2])) / wide
            assert(along > 0 and along < 1 and p.Z > low[3] and p.Z < plan.corners[4][3], "a lens reaches over the edge of the panel")
        end
        for _, uv in ipairs(uvs) do assert(uv.X > 0 and uv.X < 1 and uv.Y > 0 and uv.Y < 1) end
    end
    return plain(one, name, section, vertices, triangles, normals, uvs, ...)
end
run(10000, 2500, false)
ue.call = plain
assert(count == 96 * 168 and #sheets == 4 and alive == 5, "lenses " .. count)
local front, lens = sheets[1], sheets[3]
-- Of both sheets and of both sets of lenses always one stands in its place and one deep under the
-- ground. They change places in the frame in which the picture changes, and the light with them.
local function up(one) local at = one.actor.K2_TeleportTo return not at or at[1].Z == base.z end
local function turns(cm, ticks, tick)
    local before, showed, changes = up(sheets[1]), sheets[1].look.SetTextureParameterValue[2], 0
    for _ = 1, ticks do
        tick(cm)
        assert(up(sheets[1]) ~= up(sheets[2]) and up(sheets[3]) == up(sheets[1]) and up(sheets[4]) == up(sheets[2]), "one of each")
        local shows = sheets[1].look.SetTextureParameterValue[2]
        assert((shows ~= showed) == (up(sheets[1]) ~= before), "the picture changes without the sheet")
        assert(blur == (shows ~= showed and 0 or -1), "the way of the sheet is smeared, or nothing is any more")
        if shows ~= showed then changes = changes + 1 end
        before, showed = up(sheets[1]), shows
    end
    return changes
end
assert(turns(200, 400, function(cm) run(50, cm, false) end) > 20)
-- The two sets change places only with a new picture, not in every frame.
do
    local frames, moved, before = 0, 0, up(sheets[1])
    for _ = 1, 200 do
        frames = frames + 1
        now = now + 5
        panel.tick({}, base, folder, eye(200), false, now)
        if up(sheets[1]) ~= before then before, moved = up(sheets[1]), moved + 1 end
    end
    assert(moved > 0 and moved < frames / 4, moved .. " in " .. frames)
end
panel.shared.TURNS = false
local place = up(sheets[1])
run(5000, 200, false)
assert(up(sheets[1]) == place, "switched off it stays")
panel.shared.TURNS = true
run(500, 2500, false)
assert(lens.SetVisibility[1] == false, "from far there is the plain picture")
for _, cm in ipairs({1000, 2000, 4000}) do
    run(500, cm, false)
    assert(lens.SetVisibility[1] == false and #panel.actors() == 5, "from " .. cm .. " cm the small panel has only its picture")
end
-- When he goes away just in the frame of a change, the smear of the game comes back too.
repeat run(50, 2500, false) until blur == 0
panel.shared.settle()
assert(blur == -1)
run(1000, 200, false)
assert(lens.SetVisibility[1] == true, "near to it the diodes are seen")
local function power(one) return one.look.SetVectorParameterValue[2].R end
local function path(one) return one.look.SetTextureParameterValue[2].path end
assert(path(lens):find("led_d%d%d"), "near to it every diode has a hot middle")
assert(power(front) < 0.05, "between the lenses the board is almost black")
local close = power(lens)
run(1000, 590, false)
assert(power(lens) > close and close > panel.light.day, "the black board takes light away")
run(1000, 620, false)
assert(lens.SetVisibility[1] == true, "no flicker at the edge")
run(1000, 900, false)
assert(lens.SetVisibility[1] == false and path(front):find("led_%d%d") and power(front) == panel.light.day)
run(1000, 900, true)
assert(power(front) == panel.light.night)
local before = calls.SetTextureParameterValue
run(3000, 20000, true)
assert(calls.SetTextureParameterValue == before, "nobody is near, nothing changes")
run(3000, 3000, true)
assert(calls.SetTextureParameterValue > before)
local light = lamp.RectLightComponent
local night = light.SetIntensity[1]
assert(night > 0 and light.SetLightColor[1].R <= 1)
-- By day the light is weak; the colours follow the adverts.
local day_light, colors = 0, {}
for _ = 1, 60 do run(500, 3000, false) day_light = math.max(day_light, light.SetIntensity[1]) local k = light.SetLightColor[1] colors[string.format("%.2f %.2f %.2f", k.R, k.G, k.B)] = true end
assert(day_light > 0 and day_light < panel.lamp.night * 0.2)
local many = 0
for _ in pairs(colors) do many = many + 1 end
assert(many > 5, "the light keeps one colour")
-- No quick flashing of the whole panel: never more than three flashes in a second.
for n = 1, #plan.order - 2 do
    local a, b, c = plan.order[n], plan.order[n + 1], plan.order[n + 2]
    if a[1] == c[1] and math.abs(plan.colors[a[1] + 1][4] - plan.colors[b[1] + 1][4]) > 0.1 then assert(a[2] + b[2] >= 0.5, "advert " .. a[1] .. " flashes too fast") end
end
panel.release()
assert(alive == 0, "something of the panel stayed")

-- The big one on the house: the same code, but one set of pictures and lenses for the light from farther away.
local small, big, small_state = panel, panel.billboard, panel.state()
panel, plan = big, dofile(folder .. "billboard.lua")
for n = 0, plan.count - 1 do local file = io.open(string.format(plan.picture, folder, n), "rb") assert(file, "no picture " .. n):close() end
local shows = {}
for _, one in ipairs(plan.order) do shows[one[1]] = true assert(plan.colors[one[1] + 1] and one[2] > 0) end
for n = 0, plan.count - 1 do assert(shows[n], "picture " .. n .. " is never shown") end
assert(#plan.colors == plan.count and plan.count == 156)
-- Never more than three flashes of the whole panel in a second.
local flat, k = {}, 0
for _, one in ipairs(plan.order) do for _ = 1, math.floor(one[2] / 0.25 + 0.5) do flat[#flat + 1] = plan.colors[one[1] + 1][4] end end
for n = 1, #flat - 5 do
    local flashes = 0
    for i = n + 1, n + 4 do if flat[i] > flat[i - 1] + 0.1 and flat[i] > flat[i + 1] + 0.1 then flashes = flashes + 1 end end
    k = math.max(k, flashes)
end
assert(k <= 3, "the billboard flashes " .. k .. " times in a second")
v, t, normals = big.mesh(plan.corners, plan.normal, 0, 1, 1)
a, b, c = v[t[1] + 1], v[t[2] + 1], v[t[3] + 1]
assert(((b.Y - a.Y) * (c.Z - a.Z) - (b.Z - a.Z) * (c.Y - a.Y)) * normals[1].X + ((b.Z - a.Z) * (c.X - a.X) - (b.X - a.X) * (c.Z - a.Z)) * normals[1].Y < 0, "the billboard looks into the wall")

sheets, kept = {}, 0
big.lenses = false
run(20000, 1500, false)
assert(kept == 156 and big.state():find("156 of 156") and #sheets == 2 and alive == 3, "one set of pictures, no lenses when they are off")
assert(path(sheets[1]):find("bb_%d%d%d%.png$") and power(sheets[1]) == big.light.day)
big.lenses = true
local sections, vertices, most = 0, 0, 0
ue.call = function(one, name, section, points, ...)
    if name == "CreateMeshSection_LinearColor" then
        sections, vertices, most = sections + 0.5, vertices + #points / 2, math.max(most, #points)
    end
    return plain(one, name, section, points, ...)
end
run(5000, 3200, false)
assert(sections == 0, "too far for the lenses")
run(67 * 50, 2500, false)
assert(vertices // 8 == 288 * 66, "one row in a step")
run(500, 2500, false)
ue.call = plain
assert(vertices == 288 * 68 * 8 and sections == 34 and most == 288 * 2 * 8 and #sheets == 4 and alive == 5, "lenses " .. vertices // 8)
front, lens = sheets[1], sheets[3]
do
    local last
    assert(turns(1500, 400, function(cm)
        local showed, color = path(front), lamp.RectLightComponent.SetLightColor[1]
        run(50, cm, true)
        local number = tonumber(path(front):match("bb_(%d+)")) + 1
        local wanted, now_color = plan.colors[number], lamp.RectLightComponent.SetLightColor[1]
        local most = math.max(wanted[1], wanted[2], wanted[3])
        if showed ~= path(front) and wanted[4] * most > 0.01 then
            assert(math.abs(now_color.R - wanted[1] / most) < 0.02 and math.abs(now_color.B - wanted[3] / most) < 0.02, "the light is late")
        end
    end) > 20)
    run(500, 2500, false)
end
local function seen_lenses(cm) run(500, cm, false) return lens.SetVisibility[1] end
assert(seen_lenses(2050) == false and seen_lenses(1990) == true and seen_lenses(2150) == true and seen_lenses(2250) == false, "from 20 to 22 m")
seen_lenses(1500)
assert(path(lens) == path(front) and power(front) < 0.05 and power(lens) > 1 and kept == 156, "the lenses show the same picture")
big.lenses = false
assert(seen_lenses(1500) == false and power(front) == big.light.day)
before = calls.SetTextureParameterValue
run(3000, 9100, false)
assert(calls.SetTextureParameterValue == before, "farther than 90 m it stands")
-- One gentle light without shadows, its strength is one number.
light = lamp.RectLightComponent
assert(light.SetCastShadows[1] == false and light.SetAttenuationRadius[1] == big.strong.reach and light.SetSourceWidth[1] == plan.wide)
local by_day, by_night = 0, 0
for _ = 1, 40 do run(500, 3000, false) by_day = math.max(by_day, light.SetIntensity[1]) end
for _ = 1, 40 do run(500, 3000, true) by_night = math.max(by_night, light.SetIntensity[1]) end
assert(by_night > 0 and by_night <= big.strong.night and by_day > 0 and by_day < by_night * 0.5)
assert(small.state() == small_state, "the small one does not know of it")
assert(#big.actors() == 5)
big.release()
assert(alive == 0 and #big.actors() == 0, "something of the billboard stayed")

-- Farther than the lenses the big one has a grid of round holes, as strong as the screen can show it.
do
    local shared, F = small.shared, 960         -- 1920 x 1080 with 90 degrees
    assert(shared.focal({}, {}) == nil, "nothing is known of the screen")
    local result, share = ue.result, 0
    ue.result = function(one, name, ...)
        if name == "GetViewportSize" then return one.kind and {X = 1920, Y = 1080} end
        if name == "GetFOVAngle" then return 90 end
        if name == "GetConsoleVariableFloatValue" then return share end
        return result(one, name, ...)
    end
    assert(math.abs(shared.focal({}, {}) - F) < 0.01)
    share = 50
    assert(math.abs(shared.focal({}, {}) - F / 2) < 0.01, "fewer points are drawn than shown")
    ue.result = result
    -- No holes finer than the screen can show, and every picture is there.
    for points = 1, 40 do
        local size, strength = shared.grid(points, 1)
        assert(size <= math.max(3, points) and (strength == 0) == (points <= 2) and (points < 4 or strength == 4), points .. " " .. size .. " " .. strength)
    end
    panel, plan = big, dofile(folder .. "billboard.lua")
    for _, kind in ipairs({"b", "a"}) do
        big.DOTS, big.lenses, sheets = kind, true, {}
        local function stand(ms, cm, focal) for _ = 1, ms // 50 do now = now + 50 big.tick({}, base, folder, eye(cm), false, now, focal) end end
        stand(30000, 2500, F)
        assert(#sheets == 5 and alive == 6 and #big.actors() == 6, "the grid is one more thing")
        local grid
        for _, one in ipairs(sheets) do if one.SetTranslucentSortPriority then grid = one end end
        front = sheets[1]
        local function shown() return grid.SetVisibility[1] == true end
        local boosted = big.light.day / (1 - shared.HOLDS)
        assert(shown() and math.abs(power(front) - boosted) < 1e-6 and big.state():find("dots " .. kind), "the panel adds what the grid takes away")
        assert(path(grid):find("dots_" .. kind .. "_%d%d_4") or kind == "a", path(grid))
        stand(500, 12000, F)
        stand(500, 8900, F)
        assert(not shown() and power(front) == big.light.day, "from far there is the plain picture")
        stand(500, 8900, F * 6)
        assert(shown(), "a finer screen shows it from farther")
        -- Nothing changes while he stands or only sways.
        local said = calls.SetVisibility
        for n = 1, 40 do now = now + 50 big.tick({}, base, folder, eye(8900 + n % 2 * 10), false, now, F * 6) end
        assert(calls.SetVisibility == said)
        -- Near to it the lenses take over, both with the same light at the border.
        stand(1000, 1995, F)
        lens = sheets[3].SetTranslucentSortPriority and sheets[4] or sheets[3]
        assert(shown() and big.state():find("diodes"))
        stand(500, 1500, F)
        assert(not shown() and big.state():find("diodes") and not big.state():find("dots"), "near to it only the lenses")
        stand(500, 3000, F)
        assert(shown())
        stand(500, 3000, nil)
        assert(not shown() and power(front) == big.light.day, "without the size of the screen no grid")
        stand(500, 3000, F)
        big.DOTS = false
        stand(500, 3000, F)
        assert(#big.actors() == 5 and power(front) == big.light.day, "switched off nothing stays")
        big.release()
        assert(alive == 0)
    end
    big.DOTS = "b"
end

-- The light variant has the single diodes near to both of them too, at the billboard from 16 m.
local easy = require("brno_easy")
easy.set(true)
sheets, big.lenses = {}, true
for _, one in ipairs({{big, 1590, 1700}, {small, 590, 650}}) do
    panel, sheets = one[1], {}
    plan = dofile(folder .. (panel == big and "billboard.lua" or "led.lua"))
    run(60000, 2500, false)
    assert(#sheets == 4)
    lens = sheets[3]
    assert(seen_lenses(one[2]) == true and sheets[4].SetVisibility[1] == true and seen_lenses(one[2] * 1.12) == false, "diodes in the light variant")
    panel.release()
end
easy.set(false)
assert(alive == 0)
print("BisGhost Brno panel harness passed")
