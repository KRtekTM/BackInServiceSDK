-- The smoke of the Brno fireworks: as much as is shot, along the ways of the stars and of the rocket,
-- never one opaque cloud, and gone in time.
package.path = "ue4ss/BisGhost/Scripts/?.lua;" .. package.path
StaticFindObject = function() return nil end
FName = function(name) return name end
local ue, mushroom = require("ghost_unreal"), require("ghost_mushroom")
local stock = {}
ue.valid = function(one) return type(one) == "table" and not one.gone end
ue.object = function(path) return {path = path} end
ue.destroy = function(one) if one then one.gone = true end end
ue.spawn = function() return {PointLightComponent = {}} end
ue.get = function(one, name) return one[name] end
ue.find_all = function() return {{["Time of Day"] = 2000}} end
ue.result = function(one, name, section)
    if name == "CreateDynamicMaterialInstance" then one.looks[section] = {alpha = 0} return one.looks[section] end
end
ue.call = function(one, name, a, b)
    if name == "SetActorHiddenInGame" then one.hidden = a
    elseif name == "SetVectorParameterValue" then one.alpha = b.A
    elseif name == "K2_TeleportTo" then one.at = {a.X, a.Y, a.Z}
    elseif name == "SetTranslucentSortPriority" then one.behind = a < 0
    elseif name == "SetActorScale3D" then one.scale = {a.X, a.Y, a.Z} end
    return true
end
mushroom.picture = function(_, path) return path end
local current
mushroom.empty = function()
    local actor, component = {hidden = true}, {looks = {}}
    current = {actor = actor, component = component}
    stock[#stock + 1] = current
    return actor, component
end
local smoke, sky, show, easy = require("brno_smoke"), require("brno_sky"), require("brno_show"), require("brno_easy")
local shape = sky.shape
sky.shape = function(model, part, seed) current.model, current.seed = model, seed return shape(model, part, seed) end
sky.draw = function() return true end

-- The larger the more, and what only cracks or twinkles leaves almost nothing.
for kind, own in pairs(smoke.KINDS) do
    local last = 0
    for size = 20, 200, 10 do
        local much = smoke.much(kind, size)
        assert(much >= last and much >= smoke.LEAST and much <= smoke.MOST, kind)
        last = much
    end
    assert(smoke.much(kind, 30) < 0.6 * smoke.much(kind, 60) or smoke.much(kind, 30) == smoke.LEAST, kind)
    assert((own.ways ~= nil) == (own.cloud == nil))
end
assert(smoke.much("twinkle", 60) < 0.2 * smoke.much("willow", 60) and smoke.much("none", 60) == 0)

-- The wind is one, away from the square, stronger high up, and at the beginning the smoke goes with the stars.
local lx, ly = smoke.drift(10, 0)
local hx, hy = smoke.drift(10, 300)
assert(ly > 0 and hy > 2 * ly and math.abs(lx / ly - hx / hy) < 1e-9 and ly > 4 * lx)
local sx, sy = smoke.drift(0.1, 100, {x = 90, y = -170, z = -45})
assert(math.abs(sx - 9) < 2 and math.abs(sy + 17) < 3)

-- A cloud spreads and thins at least as fast, a trace never grows ahead of its rocket.
local one = {much = 1, pattern = 1, trace = 1, clouds = {{comes = 5, full = 9, stays = 18}}}
local mass, wide = math.huge, 0
for tenth = 90, 180 do
    local size, much = smoke.cloud(one, 1, "peony", 60, tenth / 10)
    assert(size >= wide and much * size * size <= mass + 1e-6)
    mass, wide = much * size * size, size
end
assert(mass < 1e-6 and not smoke.cloud(one, 1, "peony", 60, 18.1) and not smoke.cloud(one, 1, "peony", 60, 4.9))
for step = 1, smoke.STEPS do
    local rise = 2.4
    for hundredth = 0, 240 do
        local since = hundredth / 100
        local up = 1 - (1 - since / rise) ^ 1.8
        if up < step / smoke.STEPS - 1e-9 then assert(smoke.trace(one, step, since, rise) == 0, "ahead of the rocket") end
    end
    assert(smoke.trace(one, step, rise + 1, rise) > 0 and smoke.trace(one, step, rise + smoke.GONE, rise) == 0)
end
assert(smoke.girth(90, 3) > smoke.girth(30, 3) and smoke.girth(30, 9) > smoke.girth(30, 1))

-- However many are in one place, together they cover no more than the limit.
local crowd = {}
for number = 1, 50 do crowd[number] = {x = 1, y = 0, z = number / 5000, wide = 0.1, much = 0.2} end
local sum = 0
for _, cloud in ipairs(crowd) do sum = sum + cloud.much * smoke.share(crowd, cloud) end
assert(math.abs(sum - smoke.VEIL) < 1e-9)
assert(smoke.share({crowd[1]}, crowd[1]) == 1)

-- The large clouds high up come out of bursts, more and more of them, and are gone in time.
for _, light in ipairs({false, true}) do
    local list = show.COURSES[1]
    local bank, own = smoke.bank(list, light, show.LENGTH_S), smoke.BANK
    local function seen(t)
        local count, much = 0, 0
        for _, cloud in ipairs(bank) do
            local size, one = smoke.large(cloud, t)
            if size then count, much = count + 1, much + one end
        end
        return count, much
    end
    local taken = {}
    for _, cloud in ipairs(bank) do
        local age = cloud.from - list[cloud.shot].at
        assert(age >= own.after[1] and age <= own.after[2] and not taken[cloud.shot])
        taken[cloud.shot] = true
        assert(cloud.from + cloud.lives <= show.LENGTH_S + smoke.LAST_S + 1e-9)
        assert(smoke.large(cloud, cloud.from + 30) == nil or smoke.large(cloud, cloud.from + 30) > smoke.large(cloud, cloud.from + 5))
    end
    for t = 0, 262 do assert(seen(t) <= (light and own.light or own.full)) end
    local _, soon = seen(26) local _, middle = seen(100) local _, finale = seen(208)
    assert(soon < 0.1 * finale and middle > 0.2 * finale and middle < 0.7 * finale, soon .. " " .. middle .. " " .. finale)
    assert(seen(show.LENGTH_S + smoke.LAST_S) == 0)
end

-- The whole show.
for _, light in ipairs({false, true}) do
    easy.set(light)
    local caps = light and smoke.LIGHT or smoke.FULL
    sky.release()
    stock = {}
    sky.use(show)
    sky.begin((3 * 86400 + 72000) * 1000)
    local plan, now = sky.plan(), 0
    local list = show.COURSES[1]
    for index, own in pairs(plan) do
        assert(own.ends <= smoke.LAST_S and (list[index].at >= smoke.LAST_FROM or own.ends <= smoke.STAYS[2] + 1e-9))
        assert(not own.trace or list[index].high > 0)
        if smoke.KINDS[list[index].kind].cloud then assert(not own.pattern) end
    end
    repeat now = now + 3000 until sky.prepare({}, {sparks = "a", smoke = "b"}, {x = 0, y = 0, z = 0}, now, 0)
    local kinds = {smoke = "clouds", wake = "traces", bank = "large"}
    local shown, seeds, wrong, all = {}, 0, 0, 0
    for tick = 0, math.floor((show.LENGTH_S + show.SMOKE_S + 2) * 10) do
        now = now + 100
        sky.tick(tick / 10, show.BOXES, {x = 0, y = 1}, {x = 1, y = 0}, {x = -2540, y = 1100, z = 300}, now)
        local count = {clouds = 0, traces = 0, patterns = 0, large = 0}
        for _, item in ipairs(stock) do
            local mist = item.model:match("^mist (%S+)")
            local kind = mist and "patterns" or kinds[item.model]
            if kind and not item.actor.hidden then
                if kind == "large" then assert(item.component.behind and item.actor.at[3] > 20000, "before the stars or low") end
                count[kind], all = count[kind] + 1, all + 1
                for _, look in pairs(item.component.looks) do assert(look.alpha <= smoke.VEIL + 1e-6, item.model .. " " .. look.alpha) end
                -- It has the ways of the very stars which it follows.
                if mist and not shown[item] then
                    local best, least
                    for _, other in ipairs(stock) do
                        if other.model == mist .. " heads" and not other.actor.hidden then
                            local far = 0
                            for part = 1, 3 do far = far + math.abs(other.actor.at[part] - item.actor.at[part]) end
                            if far < 1000 and (not least or far < least) then best, least = other, far end
                        end
                    end
                    if best then seeds, wrong = seeds + 1, wrong + (best.seed == item.seed and 0 or 1) end
                end
            end
            shown[item] = kind and not item.actor.hidden or nil
        end
        for kind, number in pairs(count) do assert(number <= (caps[kind] or light and smoke.BANK.light or smoke.BANK.full), kind .. " " .. number) end
        if tick < 20 then assert(count.clouds + count.patterns == 0) end
        if tick / 10 > show.LENGTH_S + show.SMOKE_S then assert(count.clouds + count.traces + count.patterns + count.large == 0, "stays too long") end
    end
    print(string.format("%s: %d patterns, %d of them with other stars", light and "light" or "full", seeds, wrong))
    assert(seeds > (light and 60 or 150) and wrong == 0 and all > 0)
end
-- The fireworks in Prague have a sky of their own.
for _, name in ipairs({"ghost_fireworks", "ghost_fireworks_sky", "ghost_fireworks_show"}) do
    local file = io.open("ue4ss/BisGhost/Scripts/" .. name .. ".lua", "rb")
    if file then assert(not file:read("a"):find("brno", 1, true), name) file:close() end
end
print("BisGhost Brno smoke harness passed")
