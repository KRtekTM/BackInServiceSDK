-- Panels of coloured diodes with joking adverts that take turns: a small one in a shop window
-- by the fountain and a big one behind glass on the house Rozkvetly & syn. From far it is a plain
-- picture. Near to it the picture is shown on small round lenses before an almost black board, so
-- the single diodes are seen, the dark ones too; the small one has a second set of pictures for it,
-- with a hot middle in every diode. The lenses are real shapes, no see-through mask: the game did
-- not draw one. From far away they would only flicker. Pictures and their order: led.lua and
-- pictures/led_*.png, made by led_panel.py; billboard.lua and pictures/bb_*.png, made by billboard.py.
local ue = require("ghost_unreal")
local can = require("ghost_can")
local keep = require("brno_keep")
local mushroom = require("ghost_mushroom")
local thrown, easy = require("brno_glow"), require("brno_easy")
local panels = {}
-- What stands still keeps something of its last pictures: the game smooths the edges over some
-- twenty frames, and between bright lenses and a black board it cannot tell an old picture from
-- the new one. So there are two of everything that shows the picture, one in its place and one deep
-- under the ground, and with every new picture they change places: for the one that comes the game
-- has nothing to mix in, only there and only in that frame. false: one stays, as it was before.
panels.TURNS, panels.AWAY_CM = true, 30000
-- The game would smear that long way over the panel as if it flew there: stripes over its edges with every
-- picture. So nothing is smeared in the one frame in which they change places, then it is as it was.
local SYSTEM = "/Script/Engine.Default__KismetSystemLibrary"
local sharp                              -- in that frame: world, now, what was set before
local function smear(world, value)
    ue.call(ue.object(SYSTEM), "ExecuteConsoleCommand", world, string.format("r.MotionBlur.Amount %g", value), nil)
end
local function no_smear(world, now)
    if sharp then sharp.now = now return true end
    local before = ue.result(ue.object(SYSTEM), "GetConsoleVariableFloatValue", "r.MotionBlur.Amount")
    if type(before) ~= "number" then return false end
    sharp = {world = world, now = now, before = before}
    smear(world, 0)
    return true
end
-- Every frame before the panels, and with no ``now`` when they go away.
function panels.settle(now)
    if not sharp or now == sharp.now then return end
    local was = sharp
    sharp = nil
    -- When the whole world has gone meanwhile, the next one gets it back.
    local world = was.world
    if not ue.valid(world) then
        local player = FindFirstOf and FindFirstOf("PlayerController")
        world = ue.valid(player) and player or nil
    end
    if world then smear(world, was.before) else sharp = was end
end

-- Farther than the lenses single diodes are smaller than a point of the screen. So that the big panel still
-- looks made of round lights, a dark grid with round holes lies before its glass, one hole over 2 x 2 (a) or
-- 3 x 3 (b) diodes. The game makes no mipmaps of our pictures, so the grid is there in several sizes, each in
-- four strengths, and every strip of the panel gets the one that fits its size on the screen; where a hole
-- has only some two points, nothing is left of the grid. All of them take away the same light, which the
-- panel adds, so the changes are not seen. Pictures/dots_*.png are made by tecky.py, HOLDS is its MEAN.
panels.GRIDS = {a = {across = 144, down = 34}, b = {across = 96, down = 23}}
panels.STRIPS, panels.SIZES, panels.STRENGTHS = 16, {16, 12, 8, 6, 4, 3}, 4
panels.NONE_PX, panels.WHOLE_PX = 2.5, 3.7     -- points of the screen between two holes: no grid, whole grid
panels.HOLDS = 0.3567
panels.MOVED_CM = 25
local TRANSLUCENT = "/Engine/EngineMaterials/Widget3DPassThrough_Translucent.Widget3DPassThrough_Translucent"

-- How many points of the screen a thing has that is as large as its distance; nil when the game does not say.
-- On a wide screen the smaller possible answer: a weaker grid is better than one that flickers.
function panels.focal(context, camera)
    local size = ue.result(ue.object("/Script/UMG.Default__WidgetLayoutLibrary"), "GetViewportSize", context)
    if not size or not camera then return nil end
    local wide, high, angle = ue.get(size, "X"), ue.get(size, "Y"), ue.result(camera, "GetFOVAngle")
    if type(wide) ~= "number" or type(high) ~= "number" or type(angle) ~= "number" or wide < 1 or high < 1 or angle < 5 or angle > 170 then return nil end
    local share = ue.result(ue.object("/Script/Engine.Default__KismetSystemLibrary"), "GetConsoleVariableFloatValue", "r.ScreenPercentage")
    share = type(share) == "number" and share > 0 and share < 100 and share / 100 or 1
    return math.min(wide / 2, high * 8 / 9) / math.tan(math.rad(angle / 2)) * share
end

-- Which picture of the grid (size, strength; strength 0: none) for this many points between two holes.
function panels.grid(points, share)
    local strength = math.max(0, math.min(1, (points - panels.NONE_PX) / (panels.WHOLE_PX - panels.NONE_PX))) * share
    local size = panels.SIZES[#panels.SIZES]
    for _, one in ipairs(panels.SIZES) do if one <= points then size = one break end end
    return size, math.floor(strength * panels.STRENGTHS + 0.5)
end

local OPAQUE = "/Engine/EngineMaterials/Widget3DPassThrough_Opaque.Widget3DPassThrough_Opaque"
local LOAD_MS, RETRY_MS = 60, 5000

-- What each panel is like; to be tuned in the game.
local SMALL = {
    name = "panel", data = "led.lua", picture = "%spictures/led_%02d.png", close = "%spictures/led_d%02d.png",
    light = {day = 1.0, night = 0.9},           -- how much it shines
    lenses = true,                              -- false: always only the plain picture
    LENS_CM = 600, LEAVE_CM = 640,              -- nearer than this the diodes are seen, farther no more
    BUILD_CM = 3000,                            -- the lenses are made when somebody comes this near
    SEEN_CM = 9000,                             -- from farther away it stands still
    -- The black board between the lenses takes light away. So the diodes shine more, near to the panel (``from`` cm)
    -- less than farther away, where the change to the plain picture must not be seen.
    diodes = {near = 1.9, far = 3.3, board = 0.012, from = 150},
    ACROSS = 96, DOWN = 168, LENS = 0.345,      -- diodes, and the radius of a lens in their spacing
    ROWS = 6, ROWS_AT_ONCE = 2, OUT_CM = 0.4,   -- rows of diodes in one section, and in one step; the lenses before the board
    -- The light it throws on the paving, the sides of the window and the people before it. It has
    -- the size of the panel, so the wet paving mirrors a tall stripe, and the colour and the
    -- strength of what is just shown. ``day`` is a share of ``night``.
    lamp = {night = 900, day = 0.1, reach = 1100, out = 4},
}
-- One set of pictures, two points for a diode: a second one would take another 50 MB. Its pictures have no gaps
-- between the diodes, so by night it shines less. The glass is 20 cm from the diodes and the letters
-- of the sign below end 55 cm from them. The light stands before the letters, or they would flicker with every picture.
local BILLBOARD = {
    name = "billboard", data = "billboard.lua",
    light = {day = 1.0, night = 0.6},
    lenses = true,
    LENS_CM = 2000, LEAVE_CM = 2200, BUILD_CM = 3000, SEEN_CM = 9000,
    EASY_LENS_CM = 1600,                        -- the diodes of the light variant
    diodes = {near = 1.9, far = 3.0, board = 0.012, from = 1000},
    LENS = 0.345, ROWS = 2, ROWS_AT_ONCE = 1, OUT_CM = 1,
    lamp = {night = 1500, day = 0.03, reach = 1800, out = 62},
    -- So far and strongly it shines on the houses and the paving around, by day too; the light
    -- changes in the same frame as the picture.
    strong = {night = 9000, day = 0.25, reach = 3000, easy = 2200},
    -- "a", "b" or false. The glass ends 20.5 cm before the picture and its frame 24. Over the lenses the grid
    -- comes on between ``DOTS_FROM`` of their reach and all of it.
    DOTS = "b", DOTS_OUT_CM = 22.5, DOTS_FROM = 0.85,
}

function panels.new(panel)
    local across, down, count               -- diodes in a row and rows, pictures of all sets
    local plan, pictures, close, actor, front, lenses, glow, spot, look, row, part, shown, retry, load_at, began, masked, bright, lit, soft, twin, twin_lenses, turned
    local dots                              -- the grid: kind, pictures, actor, strips, seen, eye, focal

    function panel.reset()
        plan, pictures, close, actor, front, lenses, glow, spot, look, row, part, shown = nil, {}, {}, nil, nil, nil, nil, nil, nil, 0, nil, nil
        retry, load_at, began, masked, bright, lit, soft = 0, 0, nil, nil, nil, nil, nil
        twin, twin_lenses, turned, dots = nil, nil, false, nil
    end

    -- Which picture belongs to the time in seconds since the panel was switched on.
    function panel.at(list, seconds)
        if not list.whole then
            list.whole = 0
            for _, one in ipairs(list.order) do list.whole = list.whole + one[2] end
        end
        local rest = seconds % list.whole
        for _, one in ipairs(list.order) do
            if rest < one[2] then return one[1] end
            rest = rest - one[2]
        end
        return list.order[#list.order][1]
    end

    -- One rectangle; ``out`` pushes it from the window, ``across`` and ``down`` say how many
    -- times the picture repeats.
    function panel.mesh(corners, normal, out, across, down)
        local vertices, normals = {}, {}
        for n, c in ipairs(corners) do
            vertices[n] = {X = c[1] + normal[1] * out, Y = c[2] + normal[2] * out, Z = c[3]}
            normals[n] = {X = normal[1], Y = normal[2], Z = 0}
        end
        -- Left below, right below, right above, left above as seen from the square.
        local uvs = {{X = 0, Y = down}, {X = across, Y = down}, {X = across, Y = 0}, {X = 0, Y = 0}}
        return vertices, {0, 1, 2, 0, 2, 3}, normals, uvs
    end

    local function sheet(world, base, parent, picture, out, across, down, ready)
        local one, component = mushroom.empty(world, {point = base, rotation = {pitch = 0, yaw = 0, roll = 0}})
        if not one then return end
        local vertices, triangles, normals, uvs = panel.mesh(plan.corners, plan.normal, out, across, down)
        ue.call(component, "CreateMeshSection_LinearColor", 0, vertices, triangles, normals, uvs, {}, {}, {}, {}, {}, false, false)
        ue.call(component, "SetCastShadow", false)
        ue.call(component, "SetCollisionEnabled", 0)
        if ready then ue.call(component, "SetMaterial", 0, ready) return one, component, ready end
        local material = ue.result(component, "CreateDynamicMaterialInstance", 0, parent, FName("None"))
        if not ue.valid(material) then ue.destroy(one) return end
        ue.call(material, "SetTextureParameterValue", FName("SlateUI"), picture)
        return one, component, material
    end

    local function material_of(path)
        local parent = ue.object(path)
        if not parent and LoadAsset then
            pcall(LoadAsset, path)
            parent = ue.object(path)
        end
        return parent
    end

    -- Round lenses of one row of diodes, counted from above, are added to ``mesh``. Every lens is
    -- an octagon that shows its own four by four points of the picture.
    function panel.lens_row(mesh, line)
        local a, b, d, n = plan.corners[1], plan.corners[2], plan.corners[4], plan.normal
        local wide, high = across, down
        for column = 0, wide - 1 do
            local first = #mesh.vertices
            for k = 0, 7 do
                local turn = (k + 0.5) * math.pi / 4
                local u = (column + 0.5 + panel.LENS * math.cos(turn)) / wide
                local v = (line + 0.5 - panel.LENS * math.sin(turn)) / high
                mesh.vertices[first + k + 1] = {X = a[1] + (b[1] - a[1]) * u + n[1] * panel.OUT_CM, Y = a[2] + (b[2] - a[2]) * u + n[2] * panel.OUT_CM, Z = a[3] + (d[3] - a[3]) * (1 - v)}
                mesh.normals[first + k + 1] = {X = n[1], Y = n[2], Z = 0}
                mesh.uvs[first + k + 1] = {X = u, Y = v}
            end
            for k = 1, 6 do
                local t = #mesh.triangles
                mesh.triangles[t + 1], mesh.triangles[t + 2], mesh.triangles[t + 3] = first, first + k, first + k + 1
            end
        end
        return mesh
    end

    local function put(one, base, away)
        if one then ue.call(one, "K2_TeleportTo", {X = base.x, Y = base.y, Z = base.z - (away and panels.AWAY_CM or 0)}, {Pitch = 0, Yaw = 0, Roll = 0}) end
    end
    -- The two sets change places; what is made later goes where its set is.
    local function turn(base)
        turned = not turned
        put(actor[1], base, turned)
        put(actor[2], base, not turned)
        put(actor[3], base, turned)
        put(actor[4], base, not turned)
    end

    local function empty_lenses(world, base, away)
        local one, component = mushroom.empty(world, {point = base, rotation = {pitch = 0, yaw = 0, roll = 0}})
        if not one then return end
        ue.call(component, "SetCastShadow", false)
        ue.call(component, "SetCollisionEnabled", 0)
        ue.call(component, "SetVisibility", false, false)
        put(one, base, away)
        return one, component
    end

    -- A few rows at a time, so that nothing jerks. True when all of them are there.
    local function grow(world, base)
        if row >= down then return true end
        if not lenses then
            local one, component = empty_lenses(world, base, turned)
            local other, second = empty_lenses(world, base, not turned)
            if not one or not other then ue.destroy(one) ue.destroy(other) return false end
            actor[3], actor[4], lenses, twin_lenses = one, other, component, second
        end
        part = part or {vertices = {}, normals = {}, uvs = {}, triangles = {}}
        for _ = 1, panel.ROWS_AT_ONCE do if row < down then panel.lens_row(part, row) row = row + 1 end end
        if row % panel.ROWS == 0 or row >= down then
            local section = math.ceil(row / panel.ROWS) - 1
            for _, component in ipairs({lenses, twin_lenses}) do
                ue.call(component, "CreateMeshSection_LinearColor", section, part.vertices, part.triangles, part.normals, part.uvs, {}, {}, {}, {}, {}, false, false)
            end
            if not glow then
                glow = ue.result(lenses, "CreateDynamicMaterialInstance", 0, material_of(OPAQUE), FName("None"))
            else
                ue.call(lenses, "SetMaterial", section, glow)
            end
            ue.call(twin_lenses, "SetMaterial", section, glow)
            part = nil
        end
        return row >= down
    end

    local function make(world, base, folder)
        local first, solid = pictures[1], material_of(OPAQUE)
        if not first or not solid then return false end
        local one, component, material = sheet(world, base, solid, first, 0, 1, 1)
        if not one then return false end
        local other, second = sheet(world, base, solid, first, 0, 1, 1, material)
        if not other then ue.destroy(one) return false end
        actor, front, twin, look, masked, turned = {one, other}, component, second, material, false, false
        put(other, base, true)
        local p, n = plan.middle, plan.normal
        local pose = {point = {x = base.x + p[1] + n[1] * panel.lamp.out, y = base.y + p[2] + n[2] * panel.lamp.out, z = base.z + p[3]},
            rotation = {pitch = 0, yaw = math.deg(math.atan(n[2], n[1])), roll = 0}}
        spot = ue.spawn(world, "RectLight", pose)
        local light = spot and ue.get(spot, "RectLightComponent")
        if ue.valid(light) then
            ue.call(light, "SetMobility", 2)
            ue.straighten(spot, pose)
            ue.call(light, "SetCastShadows", false)
            ue.call(light, "SetSourceWidth", plan.wide)
            ue.call(light, "SetSourceHeight", plan.high)
            ue.call(light, "SetAttenuationRadius", panel.lamp.reach)
            ue.call(light, "SetIntensity", 0)
            spot = {actor = spot, light = light}
        else
            ue.destroy(spot)
            spot = nil
        end
        return true
    end

    local function drop_dots()
        if dots then ue.destroy(dots.actor) end
        dots = nil
    end
    local function make_dots(world, base)
        local parent = material_of(TRANSLUCENT)
        local one, component = nil, nil
        if parent then one, component = mushroom.empty(world, {point = base, rotation = {pitch = 0, yaw = 0, roll = 0}}) end
        if not one then return false end
        ue.call(component, "SetCastShadow", false)
        ue.call(component, "SetCollisionEnabled", 0)
        ue.call(component, "SetTranslucentSortPriority", 1)
        ue.call(component, "SetVisibility", false, false)
        local a, b, c, d, strips = plan.corners[1], plan.corners[2], plan.corners[3], plan.corners[4], {}
        local function between(p, q, part) return {p[1] + (q[1] - p[1]) * part, p[2] + (q[2] - p[2]) * part, p[3] + (q[3] - p[3]) * part} end
        for n = 1, panels.STRIPS do
            local from, to = (n - 1) / panels.STRIPS, n / panels.STRIPS
            local corners = {between(a, b, from), between(a, b, to), between(d, c, to), between(d, c, from)}
            local vertices, triangles, normals, uvs = panel.mesh(corners, plan.normal, panel.DOTS_OUT_CM, 1, 1)
            ue.call(component, "CreateMeshSection_LinearColor", n - 1, vertices, triangles, normals, uvs, {}, {}, {}, {}, {}, false, false)
            local material = ue.result(component, "CreateDynamicMaterialInstance", n - 1, parent, FName("None"))
            if not ue.valid(material) then ue.destroy(one) return false end
            ue.call(material, "SetVectorParameterValue", FName("TintColorAndOpacity"), {R = 0, G = 0, B = 0, A = 1})
            ue.call(material, "SetScalarParameterValue", FName("OpacityFromTexture"), 1)
            local m = between(between(a, b, (from + to) / 2), between(d, c, (from + to) / 2), 0.5)
            strips[n] = {component = component, material = material, middle = m}
        end
        dots.actor, dots.component, dots.strips, dots.seen, dots.eye = one, component, strips, false, nil
        return true
    end
    -- True when the grid is seen, so the panel has to add the light it takes away.
    local function tend_dots(world, base, folder, eye, far, near, seen_cm, now, focal)
        if dots and dots.kind ~= panel.DOTS then drop_dots() end
        if not panel.DOTS or not focal then
            if dots and dots.seen then ue.call(dots.component, "SetVisibility", false, false) dots.seen, dots.eye = false, nil end
            return false
        end
        dots = dots or {kind = panel.DOTS, pictures = {}, count = 0, retry = 0}
        local all = #panels.SIZES * panels.STRENGTHS + 1
        if dots.count < all then
            if now < load_at or now < dots.retry then return false end
            load_at = now + LOAD_MS
            local size, strength = panels.SIZES[dots.count // panels.STRENGTHS + 1], dots.count % panels.STRENGTHS + 1
            if not size then size, strength = panels.SIZES[#panels.SIZES], 0 end
            local picture = can.picture(world, string.format("%spictures/dots_%s_%02d_%d.png", folder, dots.kind, size, strength))
            if not picture then dots.retry = now + RETRY_MS return false end
            keep.picture(world, picture)
            dots.pictures[size * 10 + strength], dots.count = picture, dots.count + 1
            return false
        end
        if not dots.actor or not ue.valid(dots.component) then
            if now < dots.retry then return false end
            ue.destroy(dots.actor)
            dots.actor = nil
            if not make_dots(world, base) then dots.retry = now + RETRY_MS return false end
        end
        -- Only a player who really goes somewhere changes the grid.
        local e = dots.eye
        if e and dots.near == near and math.abs(focal / dots.focal - 1) < 0.02
            and (e.x - eye.x) ^ 2 + (e.y - eye.y) ^ 2 + (e.z - eye.z) ^ 2 < panels.MOVED_CM ^ 2 then return dots.seen end
        dots.eye, dots.near, dots.focal = {x = eye.x, y = eye.y, z = eye.z}, near, focal
        local share = near and math.max(0, math.min(1, (far / seen_cm - panel.DOTS_FROM) / (1 - panel.DOTS_FROM))) or 1
        local pitch, seen, wanted = plan.wide / panels.GRIDS[dots.kind].across, false, {}
        for n, strip in ipairs(dots.strips) do
            local x, y, z = eye.x - base.x - strip.middle[1], eye.y - base.y - strip.middle[2], eye.z - base.z - strip.middle[3]
            local away = math.max(1, math.sqrt(x * x + y * y + z * z))
            local aside = math.max(0, (x * plan.normal[1] + y * plan.normal[2]) / away)
            local size, strength = panels.grid(pitch * focal * aside / away, share)
            wanted[n] = {size, strength}
            seen = seen or strength > 0
        end
        -- A strip with nothing left of its holes keeps an even veil, or it would shine more than the others.
        for n, strip in ipairs(dots.strips) do
            local key = (wanted[n][2] > 0 and wanted[n][1] or panels.SIZES[#panels.SIZES]) * 10 + wanted[n][2]
            if seen and strip.key ~= key then
                strip.key = key
                ue.call(strip.material, "SetTextureParameterValue", FName("SlateUI"), dots.pictures[key])
            end
        end
        if seen ~= dots.seen then
            dots.seen = seen
            ue.call(dots.component, "SetVisibility", seen, false)
        end
        return seen
    end

    -- ``eye`` is the place of the camera, ``now`` milliseconds, ``focal`` see panels.focal.
    function panel.tick(world, base, folder, eye, dark, now, focal)
        panels.settle(now)
        if now < retry then return end
        if not plan then
            plan = dofile(folder .. panel.data)
            across, down, count = plan.across or panel.ACROSS, plan.down or panel.DOWN, (panel.close and 2 or 1) * plan.count
        end
        -- A picture at a time, so that nothing jerks.
        if #pictures + #close < count then
            if now < load_at then return end
            load_at = now + LOAD_MS
            local list, name = pictures, panel.picture or plan.picture
            if #pictures == plan.count then list, name = close, panel.close end
            local picture = can.picture(world, string.format(name, folder, #list))
            if not picture then retry = now + RETRY_MS return end
            keep.picture(world, picture)
            list[#list + 1] = picture
            if #pictures < plan.count then return end
        end
        if not actor or not ue.valid(front) or not ue.valid(twin) then
            for _, one in ipairs(actor or {}) do ue.destroy(one) end
            if spot then ue.destroy(spot.actor) end
            actor, spot, shown, bright, lit, lenses, twin_lenses, glow, row, part = nil, nil, nil, nil, nil, nil, nil, nil, 0, nil
            if not make(world, base, folder) then retry = now + RETRY_MS return end
            began = began or now
        end
        local x, y, z = eye.x - base.x - plan.middle[1], eye.y - base.y - plan.middle[2], eye.z - base.z - plan.middle[3]
        local far = math.sqrt(x * x + y * y + z * z)
        local ready = panel.lenses and #pictures + #close == count and far < panel.BUILD_CM and grow(world, base)
        local seen_cm = easy.on.lenses and panel.EASY_LENS_CM or panel.LENS_CM
        local near = ready and ue.valid(glow) and far < (masked and seen_cm * panel.LEAVE_CM / panel.LENS_CM or seen_cm)
        if (near or false) ~= masked then
            masked, shown, bright = near or false, nil, nil
            ue.call(lenses, "SetVisibility", masked, false)
            ue.call(twin_lenses, "SetVisibility", masked, false)
        end
        local power = dark and panel.light.night or panel.light.day
        local grid = tend_dots(world, base, folder, eye, far, near or false, seen_cm, now, focal)
        if grid then power = power / (1 - panels.HOLDS) end
        if near then
            local away = math.max(0, math.min(1, (far - panel.diodes.from) / (seen_cm - panel.diodes.from)))
            power = power * (panel.diodes.near + (panel.diodes.far - panel.diodes.near) * math.floor(away * 20 + 0.5) / 20)
        end
        if power ~= bright then
            bright = power
            local function tint(material, value) ue.call(material, "SetVectorParameterValue", FName("TintColorAndOpacity"), {R = value, G = value, B = value, A = 1}) end
            if near then tint(glow, power) end
            tint(look, near and power * panel.diodes.board or power)
        end
        if far > panel.SEEN_CM then return end
        local wanted = panel.at(plan, (now - began) / 1000)
        if panel.strong and spot then panel.shine(spot.light, plan.colors[wanted + 1], dark, now) end
        if wanted ~= shown or dark ~= lit then
            if panels.TURNS and shown and wanted ~= shown and no_smear(world, now) then turn(base) end
            shown, lit = wanted, dark
            ue.call(look, "SetTextureParameterValue", FName("SlateUI"), pictures[wanted + 1])
            if near then ue.call(glow, "SetTextureParameterValue", FName("SlateUI"), (panel.close and close or pictures)[wanted + 1]) end
            local c = plan.colors[wanted + 1]
            if spot and not panel.strong then
                ue.call(spot.light, "SetLightColor", {R = c[1], G = c[2], B = c[3], A = 1}, true)
                ue.call(spot.light, "SetIntensity", panel.lamp.night * (dark and 1 or panel.lamp.day) * c[4])
            end
        end
    end

    function panel.shine(light, color, dark, now)
        local kind = thrown.on.billboard and panel.strong or panel.lamp
        local power, wanted = kind.night * (dark and 1 or kind.day) * color[4], {}
        for n = 1, 3 do wanted[n] = color[n] * power end
        if not soft or soft.light ~= light then soft = {light = light} end
        local reach = easy.any() and kind.easy or kind.reach
        if reach ~= soft.reach then
            soft.reach = reach
            ue.call(light, "SetAttenuationRadius", reach)
        end
        -- The light variant can do without it by day, in the sun it is hardly seen.
        local off = easy.less("panel") and not dark
        if off ~= (soft.off or false) then
            soft.off = off
            ue.call(light, "SetVisibility", not off, false)
        end
        local most = math.max(wanted[1], wanted[2], wanted[3], 0.01)
        local said = string.format("%.0f %.0f %.0f", wanted[1], wanted[2], wanted[3])
        if off or said == soft.said then return end
        soft.said = said
        ue.call(light, "SetLightColor", {R = wanted[1] / most, G = wanted[2] / most, B = wanted[3] / most, A = 1}, true)
        ue.call(light, "SetIntensity", most)
    end

    -- What it is made of now: the picture, the lenses when they are there, and the light.
    function panel.actors()
        local list = {table.unpack(actor or {})}
        if spot then list[#list + 1] = spot.actor end
        if dots and dots.actor then list[#list + 1] = dots.actor end
        return list
    end

    function panel.state()
        return string.format("%s %d of %d pictures, shows %s%s%s", panel.name, #pictures + #close, count or 0, tostring(shown), masked and ", diodes" or "", dots and dots.seen and ", dots " .. dots.kind or "")
    end

    function panel.release()
        for _, one in ipairs(actor or {}) do ue.destroy(one) end
        if spot then ue.destroy(spot.actor) end
        drop_dots()
        panels.settle()
        panel.reset()
    end

    panel.reset()
    return panel
end

local panel = panels.new(SMALL)
panel.shared = panels
panel.billboard = panels.new(BILLBOARD)
return panel
