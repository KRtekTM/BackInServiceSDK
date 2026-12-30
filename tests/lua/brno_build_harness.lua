-- The square is really put together from its files: what throws a shadow, and what the light
-- variant leaves out. With high graphics nothing at all may be different.
local scripts = assert(arg[1]):match("^(.*[/\\])")
package.path = scripts .. "?.lua;" .. package.path
local calls, live, wave = {}, 0, nil
local function thing(kind)
    local own = {kind = kind, alive = true, sections = {}}
    local methods = {
        IsValid = function(self) return self.alive end,
        SpawnActor = function(_, class) live = live + 1 return thing(class.kind:match("%.(%w+)$")) end,
        K2_DestroyActor = function(self) assert(self.alive) self.alive = false live = live - 1 end,
        AddComponentByClass = function(self) self.mesh = thing("mesh") return self.mesh end,
        SetCastShadow = function(self, on) self.shadow = on end,
        SetCastHiddenShadow = function(self, on) self.unseen = on end,
        SetVisibility = function(self, on) self.visible = on end,
        SetMobility = function(self, value) self.mobility = value end,
        SetCastShadows = function(self, on) self.casts = on end,
        SetActorHiddenInGame = function(self, on) self.hidden = on end,
        SetIntensity = function(self, value) self.power = value end,
        SetAttenuationRadius = function(self, value) self.reach = value end,
        ImportFileAsTexture2D = function(_, _, file) calls[#calls + 1] = file return thing("picture") end,
        CreateDynamicMaterialInstance = function(self, section) local item = thing("material") self.sections[section].material = item return item end,
        SetMaterial = function(self, section, material) if self.sections[section] then self.sections[section].material = material end end,
        CreateMeshSection_LinearColor = function(self, section, points, corners)
            assert(not self.sections[section])
            for _, corner in ipairs(corners) do assert(points[corner + 1], "a corner without a point") end
            self.sections[section] = {points = #points, corners = #corners}
        end,
        GetWorld = function(self) return self end,
    }
    return setmetatable(own, {__index = function(self, key)
        if methods[key] then return methods[key] end
        if key == "RootComponent" or key == "PointLightComponent" or key == "SpotLightComponent" or key == "Settings" or key == "Pawn" or key == "StaticMeshComponent" then
            rawset(self, key, thing(key))
            return rawget(self, key)
        end
        if type(key) == "string" and key:find("^%u%w+") and key ~= "Ticks" then return function() end end
    end})
end
local assets = {}
StaticFindObject = function(path)
    if path:find("GameUserSettings", 1, true) then return nil end
    assets[path] = assets[path] or thing(path)
    return assets[path]
end
LoadAsset, FindAllOf, FName = function() end, function() return {} end, function(name) return name end
local player = thing("player")
FindFirstOf = function(name) return name == "playerController_C" and player or nil end
local ue = require("ghost_unreal")
local place, build, easy = require("brno_place"), require("brno_build"), require("brno_easy")
place.folder = scripts .. "../../../src/bis_telemetry/static/brno/"
print = function() end

-- What the settings of the game say.
assert(easy.low({overall = 0}) and easy.low({overall = 1, textures = 3, shadows = 3}) and not easy.low({overall = 2, textures = 0, shadows = 0}))
assert(easy.low({overall = -1, textures = 1, shadows = 0}) and not easy.low({overall = -1, textures = 1, shadows = 2}))
assert(not easy.low(nil) and not easy.low({}) and not easy.low({overall = -1, textures = 0}), "what is not known is not low")
assert(easy.decide(nil) == false and easy.decide(true) == true and easy.decide(false) == false)
assert(easy.decide(nil, true) == true and easy.decide(nil, false) == false and easy.decide(false, true) == false and easy.decide(true, false) == true, "the card, but what the player says goes first")
local real = easy.settings
easy.settings = function() return {overall = 0} end
assert(easy.decide(nil) == true and easy.on.people and easy.decide(false) == false and not easy.on.people)
easy.settings = function() error("no such thing") end
assert(easy.decide(nil) == false)
easy.settings = real
local out = 0
for number = 1, 100 do assert(not easy.missing(number)) end
easy.on.people = true
for number = 1, 100 do assert(not easy.missing(number), "all of them are back") end
easy.back.people = false
for number = 1, 100 do if easy.missing(number) then out = out + 1 end end
assert(out == 40)
easy.back.people = true

-- A part that cannot be made: nothing goes on, so nobody is let in, and what is there can be cleared
-- also when the game has thrown a part of it away.
do
    easy.set(false)
    build.reset()
    build.start({"d024", "neni", "v024"})
    for _ = 1, 100000 do if not build.frame then break end build.frame() end
    assert(build.failed and not build.done and build.frame == nil and build.state():find("ERROR build"), build.state())
    assert(#build.actors > 0)
    local lost, destroy = build.actors[1].actor, build.actors[1].actor.K2_DestroyActor
    lost.K2_DestroyActor = function() error("thrown away") end
    build.clear()
    assert(#build.actors == 0)
    destroy(lost)
end
local function made(night, set, pieces)
    easy.set(false)
    set()
    calls = {}
    build.mode, build.frame_s = night, 60
    build.reset()
    build.start(pieces or {"d024", "v024"})
    while not build.done do build.frame() end
    assert(not build.state():find("ERROR"), build.state())
    build.here = true
    for _ = 1, 120 do build.frame() end
    assert(not build.state():find("ERROR"), build.state())
    local sum = {points = 0, shadow = 0, bare = 0, sections = 0, small = 0, lamps = 0, casting = 0, still = 0, mains = 0, all = 0, pictures = #calls}
    for _, item in ipairs(build.actors) do
        if item.component.mobility == 1 then sum.still = sum.still + 1 end
        assert(item.kind ~= "kolize" or item.component.mobility ~= 1)
        for _, section in pairs(item.component.sections) do
            assert(section.material, "without a look")
            sum.points, sum.sections = sum.points + section.points, sum.sections + 1
            local key = item.component.shadow == false and "bare" or "shadow"
            sum[key] = sum[key] + section.corners
        end
    end
    for _, file in ipairs(calls) do if file:find("pictures-lehce/", 1, true) then sum.small = sum.small + 1 end end
    for _, light in pairs(build.lights()) do
        assert(light.component.casts ~= nil, "nobody said whether it throws shadows")
        if light.component.casts then sum.casting = sum.casting + 1 end
        assert(not light.main or light.main.casts == false and light.main.visible == light.on)
        if light.main then sum.mains = sum.mains + 1 end
        if light.on then sum.all = sum.all + light.component.power + (light.main and light.main.power or 0) end
        if light.lamp.k == "pasaz" then assert(light.component.reach < light.lamp.r, "it reaches behind the wall") end
        if light.on then sum.lamps = sum.lamps + 1 end
    end
    build.clear()
    require("brno_keep").release()
    assert(live == 0, live .. " things stay behind")
    return sum
end
local function item(name) return function() easy.on[name] = true end end
local shade, glow, fire = require("brno_shade"), require("brno_glow"), require("brno_show")
assert(shade.COUNT == 2 and glow.SHADOWS and fire.LIGHT_SHADOWS == 1, "what the measurement allowed")
easy.set(false)
assert(build.stands() == true)
easy.set(true)
assert(build.stands() == false, "no shadow of a lamp in the light variant")
easy.set(false)
shade.COUNT, glow.SHADOWS, fire.LIGHT_SHADOWS = 0, false, 0
local full = made(true, function() end)
assert(full.small == 0 and full.lamps == 160 and full.shadow > 0)
for _, name in ipairs(easy.ITEMS) do
    local less = made(true, item(name))
    assert((less.points < full.points) == (name == "branches"), name)
    assert((less.shadow < full.shadow) == (name == "shadows"), name)
    assert((less.small > 0) == (name == "pictures") and less.pictures == full.pictures, name)
    assert((less.lamps < full.lamps) == (name == "lamps") and less.sections == full.sections, name)
    if name == "shadows" then assert(less.points == full.points and less.shadow + less.bare == full.shadow + full.bare) end
    if name == "lamps" then assert(less.lamps == 160 - 41 - 2 - 26 + 2 and less.all < full.all) end
end
-- Plain lamps never throw shadows. Pieces are still only for those that do (brno_shade.lua).
assert(full.casting == 0 and full.still == 0)
shade.COUNT = 4
local shaded = made(true, function() end)
assert(shaded.casting == 0 and shaded.still > 0 and shaded.lamps == full.lamps and shaded.sections == full.sections)
for _, name in ipairs(easy.ITEMS) do assert(made(true, item(name)).still == 0, name) end
shade.COUNT = 0
-- The lamps like in the game: every one of the three can be switched off alone, and the light
-- variant gets the color but no lights more.
local lamps = require("brno_lamps")
assert(full.mains == 19)
for _, name in ipairs(easy.ITEMS) do assert(made(true, item(name)).mains == 0, name) end
-- Some lamps are turned from the walls (smery.lua); every line there belongs to a lamp.
local ways, turned = dofile(place.folder .. "smery.lua"), 0
for spot in pairs(ways) do
    local found = false
    for _, list in ipairs({dofile(place.folder .. "svetla.lua"), lamps.BETWEEN}) do
        for _, lamp in ipairs(list) do found = found or lamp.x .. " " .. lamp.y == spot end
    end
    assert(found, spot)
    turned = turned + 1
end
assert(turned > 5)
for name in pairs({main = 1, source = 1, white = 1, aim = 1}) do
    lamps.on[name] = false
    local without = made(true, function() end)
    assert(without.mains == (name == "main" and 0 or 19) and without.lamps == full.lamps, name)
    assert(name == "white" or math.abs(without.all - full.all) < 0.01, name)
    lamps.on[name] = true
end
-- Switched while the square stands.
easy.set(false)
build.mode, build.frame_s = true, 60
build.reset()
build.start({"d024"})
while not build.done do build.frame() end
build.here = true
local function mains()
    for _ = 1, 120 do build.frame() end
    assert(not build.state():find("ERROR"), build.state())
    local count = 0
    for _, light in pairs(build.lights()) do if light.main then count = count + 1 end end
    return count
end
assert(mains() == 19)
local before = live
local function aimed()
    mains()
    local count = 0
    for _, light in pairs(build.lights()) do if light.kind == "SpotLight" then count = count + 1 end end
    return count
end
assert(aimed() >= 4)
lamps.on.aim = false
assert(aimed() == 0 and live == before)
lamps.on.aim = true
assert(aimed() >= 4 and live == before)
lamps.on.main, lamps.on.white = false, false
assert(mains() == 0 and live == before - 19)
lamps.on.main, lamps.on.white = true, true
assert(mains() == 19 and live == before)
-- During the fireworks only the lamps of the streets are turned down, and with them their heads.
do
    local function strong()
        mains()
        local street, others = 0, 0
        for _, light in pairs(build.lights()) do
            local power = light.component.power + (light.main and light.main.power or 0)
            if lamps.street(light.lamp) then street = street + power else others = others + power end
        end
        return street, others
    end
    local street, others = strong()
    lamps.dim = 0.3
    local less, same = strong()
    assert(street > 0 and others > 0 and math.abs(less / street - 0.3) < 0.001 and same == others, "turned down")
    lamps.dim = 1
    less, same = strong()
    assert(less == street and same == others and live == before, "and up again")
end
-- A lamp that lights nothing the player can see goes out little by little, and comes back when he moves.
do
    local seen, there = require("brno_seen"), {X = place.origin.x + 1e7, Y = place.origin.y, Z = place.origin.z}
    local controller, wall = place.player, os.clock
    place.player = function() return player, {K2_GetActorLocation = function() return there end} end
    local slow = 0
    os.clock = function() slow = slow + 0.004 return slow end
    local function count() mains() return build.unseen() end
    assert(count() == 0, "nothing is known about this place")
    there = {X = place.origin.x - 1900, Y = place.origin.y + 600, Z = place.origin.z + 200}
    assert(count() > 50 and live >= before, "from the place of the arrival: " .. build.unseen())
    for _, light in pairs(build.lights()) do
        if light.level == 0 then
            assert(not seen.needed(light.lamp) and light.component.visible == false and light.component.power == 0)
        else assert(light.level == 1 and light.component.visible ~= false and light.component.power > 0) end
        assert(light.lamp.k ~= "stozar" or light.level == 1, "those on masts are seen from the square")
    end
    -- While they are turned down for the fireworks, those that are out stay out.
    lamps.dim = 0.3
    mains()
    for _, light in pairs(build.lights()) do assert(light.level > 0 or light.component.power == 0) end
    lamps.dim = 1
    easy.save.lamps = false
    assert(count() == 0)
    for _, light in pairs(build.lights()) do assert(light.component.visible ~= false and light.component.power > 0) end
    easy.save.lamps = true
    assert(count() > 50)
    -- Nothing jumps: each step of the way is a small one.
    there, seen = {X = place.origin.x + 1e7, Y = there.Y, Z = there.Z}, {}
    for _, light in pairs(build.lights()) do seen[light] = light.level end
    for _ = 1, 3000 do
        build.frame()
        for light, level in pairs(seen) do assert(math.abs(light.level - level) < 0.2) seen[light] = light.level end
    end
    assert(build.unseen() == 0)
    place.player, os.clock = controller, wall
end
build.clear()
require("brno_keep").release()
assert(live == 0)
-- After the fireworks every lamp shines as before, however the clock went: to the end, with a
-- jump there and back, out of the middle of them, and also when the square was built in the middle.
do
    local evening = require("brno_evening")
    local sounds, eight = {bells = {seconds = 20}, fanfare = {seconds = 10}}, 20 * 3600
    local controller, wall, there = place.player, os.clock, {X = place.origin.x - 1900, Y = place.origin.y + 600, Z = place.origin.z + 200}
    local slow = 0
    os.clock = function() slow = slow + 0.02 return slow end
    place.player = function() return player, {K2_GetActorLocation = function() return there end} end
    local function at(seconds)
        lamps.dim = evening.dims(seconds, sounds, lamps.DIM)
        for _ = 1, 80 do build.frame() end
        local list = {}
        for index, light in pairs(build.lights()) do
            assert(light.on, "a lamp is out at night")
            list[index] = (light.component.power + (light.main and light.main.power or 0)) * (light.component.visible == false and 0 or 1)
        end
        return list
    end
    local function same(a, b, what)
        local count = 0
        for index, power in pairs(a) do count = count + 1 assert(math.abs(power - b[index]) < 1e-6 * (1 + power), what) end
        assert(count > 50, what)
    end
    for _, light_variant in ipairs({false, true}) do
        local whole
        for _, built_at in ipairs({eight - 600, eight + 150}) do      -- before them and in the middle
            build.clear()
            easy.set(light_variant)
            build.mode = true
            build.reset()
            lamps.dim = evening.dims(built_at, sounds, lamps.DIM)
            build.start({"d024"})
            while not build.done do build.frame() end
            build.here = true
            if not whole then whole = at(eight - 600) end
            local down = at(eight + 150)
            assert(lamps.dim == lamps.DIM)
            local less = 0
            for index, light in pairs(build.lights()) do if down[index] < whole[index] * 0.31 and lamps.street(light.lamp) then less = less + 1 end end
            assert(less > 10, "turned down")
            same(whole, at(eight + 900), "after the fireworks")
            at(eight + 150)
            same(whole, at(eight - 600), "a jump back before them")
            at(eight + 60) at(eight + 150)
            same(whole, at(23 * 3600), "a jump out of the middle of them")
        end
    end
    lamps.dim, place.player, os.clock = 1, controller, wall
end
build.clear()
easy.set(true)
require("brno_keep").release()
assert(live == 0, live .. " things stay behind")
-- The other lights of the square never throw any.
for file, count in pairs({lights = 2, panel = 1, police = 1}) do
    local text = assert(io.open(scripts .. "brno_" .. file .. ".lua")):read("a")
    assert(select(2, text:gsub('"SetCastShadows"', "")) == count and select(2, text:gsub('"SetCastShadows", false', "")) == count, file)
end
assert(require("brno_show").LIGHT_SHADOWS == 0, "not measured yet")
-- By day the lamps of the passage only, and those go away as well.
assert(made(false, function() end).lamps == 11)
-- For measuring everything is there, only more apart.
local split = made(true, function() easy.split = true end)
easy.split = false
assert(split.points == full.points and split.shadow == full.shadow and split.bare == full.bare and split.sections > full.sections)
-- The house Omega: a plain picture by day, by night the one that shines from below, and no other lamps than before.
local function omega(night)
    local sum, shown = made(night, function() end, {"d032"}), {}
    for _, file in ipairs(calls) do shown[file:match("[^/]+$")] = true end
    return sum, shown
end
local by_day, plain = omega(false)
local by_night, glowing = omega(true)
assert(plain["c031.png"] and not plain["omega_prechod.png"] and glowing["omega_prechod.png"] and by_night.lamps == full.lamps and by_day.lamps == 11)
-- The light variant can have pieces of its own; the full one never looks at them, and what
-- one walks on comes from the full one.
local open, data = io.open, place.data
local files = {["l01.bin"] = "d024.bin", ["l02.bin"] = "v024.bin", ["stin_01.bin"] = "d024.bin", ["dily.lua"] = "dily.lua", ["plna.png"] = "dily.lua"}
local asked, casts = {}, {"l02/lampa_hlava", "strecha_svetla"}
io.open = function(path, mode)
    local name = path:match("/lehce/([^/]+)$")
    if not name then return open(path, mode) end
    asked[#asked + 1] = name
    return files[name] and open(place.folder .. files[name], mode)
end
place.data = function(name)
    if name == "dily" then return {"kolize", "d024"} end
    if name == "lehce/dily" then return {"l01", "l02", "stin_01"} end
    if name == "lehce/stiny" then return casts end
    assert(name ~= "lehce" or not easy.any() or not files["dily.lua"] or not build.own, "the twigs of other pieces")
    return data(name)
end
local function own(set)
    easy.set(false)
    set()
    asked, calls, build.mode, build.frame_s = {}, {}, true, 60
    build.reset()
    build.start()
    while not build.done do build.frame() end
    assert(not build.state():find("ERROR"), build.state())
    local palette = {}
    for _, file in ipairs(calls) do if file:find("/o?_?plna%.png$") then palette[#palette + 1] = file:sub(#place.folder + 1) end end
    table.sort(palette)
    local kinds = {palette = table.concat(palette, " ")}
    for _, item in ipairs(build.actors) do
        local one = kinds[item.kind] or {seen = 0, casting = 0, hidden = item.component.unseen == true and item.component.visible == false}
        kinds[item.kind] = one
        for _, section in pairs(item.component.sections) do
            one.seen = one.seen + 1
            if item.component.shadow ~= false then one.casting = one.casting + 1 end
        end
    end
    build.clear()
    require("brno_keep").release()
    assert(live == 0)
    return kinds
end
local kinds = own(function() end)
assert(#asked == 0 and kinds.palette == "pictures/o_plna.png pictures/plna.png" and kinds.kolize and kinds.d024 and not kinds.l01)
kinds = own(function() easy.set(true) end)
assert(kinds.kolize and not kinds.d024 and kinds.l01.seen > 0 and kinds.stin_01.seen == kinds.l01.seen)
assert(kinds.palette == "lehce/plna.png pictures/o_plna.png", kinds.palette)
assert(kinds.stin_01.hidden and kinds.stin_01.casting == kinds.stin_01.seen and not kinds.l01.hidden)
assert(kinds.l01.casting < kinds.l01.seen and kinds.l02.casting < kinds.l02.seen)
casts = {"l01"}
kinds = own(function() easy.set(true) end)
assert(kinds.l01.casting > 0 and kinds.l01.casting < kinds.l01.seen and kinds.l02.casting == 0, "a piece keeps its thin things without one")
-- The rest of the twigs: a piece for each tree, seen only from near and never with a shadow.
do
    local plain, player_of = place.data, place.player
    files["vet_00.bin"], files["vet_01.bin"] = files["l01.bin"], files["l01.bin"]
    place.data = function(name)
        if name == "lehce/dily_vetve" then return {{"vet_00", 0, 0}, {"vet_01", 4500, 0}, {"vet_02", 0, 0}} end
        return plain(name)
    end
    local at = {X = place.origin.x, Y = place.origin.y, Z = place.origin.z}
    place.player = function() return player, {K2_GetActorLocation = function() return at end} end
    easy.set(true)
    build.reset()
    build.start()
    while not build.done do build.frame() end
    build.here = true
    local function near(x)
        at.X = place.origin.x + x
        for _ = 1, 3 do build.frame() end
        assert(not build.state():find("ERROR"), build.state())
        local out = {}
        for _, item in ipairs(build.actors) do if item.kind:find("^vet_") then
            for _ in pairs(item.component.sections) do assert(item.component.shadow == false) end
            assert(out[item.kind] == nil or out[item.kind] == not item.actor.hidden)
            out[item.kind] = not item.actor.hidden
        end end
        assert(out.vet_02 == nil, "a piece that is not there")
        return out.vet_00, out.vet_01
    end
    local function is(x, a, b) local c, d = near(x) assert(c == a and d == b, x) end
    is(0, true, false) is(2200, true, false) is(2290, true, false) is(2350, false, false) is(2450, false, false) is(2550, false, true) is(2250, false, true) is(1900, true, false)
    place.player = player_of
    build.clear()
    require("brno_keep").release()
    assert(live == 0)
    place.data = plain
end
build.own = false
kinds = own(function() easy.set(true) end)
assert(kinds.d024 and not kinds.l01, "for measuring")
build.own = true
files["dily.lua"] = nil
kinds = own(function() easy.set(true) end)
assert(kinds.palette == "pictures/o_plna.png pictures/plna.png")
assert(kinds.d024 and not kinds.l01, "without the folder everything is as before")
io.open, place.data = open, data
io.write("BisGhost Brno build harness passed\n")
