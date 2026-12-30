local ue = require("ghost_unreal")
local mushroom = require("ghost_mushroom")
local sky = {}

-- Everything that flies and shines. The game has no effect that could do it, so
-- the way of every star is worked out here: air slows it down, gravity pulls it,
-- and each one has its own speed and life. With the same drag for all stars of a
-- burst they stay a ball that only grows and falls, so the stars are one model
-- that is scaled and moved. What they leave behind hangs in the air: the ways are
-- cut into short times, each a part of a second model that lights up when the
-- stars pass, then cools down and goes out. So a frame costs a few colors only.
-- Time alone says what is where: all games show the same, and somebody who comes
-- late joins in the middle.
local show = require("ghost_fireworks_show")
local SHINING = "/Engine/EngineMaterials/Widget3DPassThrough_Translucent.Widget3DPassThrough_Translucent"
local SHINING_SPARE = "/Engine/EngineMaterials/Widget3DPassThrough.Widget3DPassThrough"

-- The colors of the salts that burn in real stars.
local COLORS = {
    red = {1, 0.055, 0.03}, amber = {1, 0.27, 0.045}, gold = {1, 0.47, 0.13}, lemon = {1, 0.76, 0.16}, green = {0.16, 1, 0.16},
    teal = {0.05, 0.85, 0.66}, blue = {0.09, 0.25, 1}, violet = {0.45, 0.12, 1}, pink = {1, 0.17, 0.42}, silver = {0.88, 0.92, 1},
}
local WHITE, EMBER = {1, 0.90, 0.74}, {1, 0.20, 0.03}
-- ``drag`` is how fast the air stops the stars (1/s), ``life`` how long they burn,
-- ``slots`` the number of times their ways are cut into, ``fade`` how long (s) the
-- trail glows and ``trail`` how strongly; ``wide`` and ``head`` are sizes of the trail
-- and of a star to the radius of the burst, ``far`` that radius in m.
local KINDS = {
    peony = {stars = 132, drag = 2.3, life = 1.9, slots = 14, fade = 0.10, trail = 0.45, wide = 0.010, head = 0.030, shine = 3, far = 18},
    chrysanthemum = {stars = 120, drag = 2.0, life = 2.2, slots = 22, fade = 0.36, trail = 1.5, wide = 0.013, head = 0.022, shine = 3, far = 23, haze = 2.0},
    willow = {stars = 104, drag = 1.25, life = 2.9, slots = 28, fade = 0.62, trail = 1.7, wide = 0.012, head = 0.012, shine = 2.8, far = 29, haze = 2.3},
    palm = {stars = 17, drag = 1.7, life = 2.2, slots = 22, fade = 0.46, trail = 2.4, wide = 0.034, head = 0.036, shine = 3.4, far = 25, haze = 2.0},
    dahlia = {stars = 36, drag = 2.1, life = 2.1, slots = 14, fade = 0.15, trail = 0.8, wide = 0.017, head = 0.046, shine = 3.2, far = 18},
    ring = {stars = 84, drag = 2.2, life = 1.9, slots = 12, fade = 0.12, trail = 0.5, wide = 0.010, head = 0.034, shine = 3, far = 17},
    crackle = {stars = 90, drag = 2.2, life = 1.25, slots = 12, fade = 0.20, trail = 0.8, wide = 0.010, head = 0.018, shine = 2.8, far = 17, pops = 1.3},
    salute = {stars = 70, drag = 6, life = 0.45, slots = 6, fade = 0.10, trail = 1.2, wide = 0.020, head = 0.030, shine = 5, far = 8},
    mine = {stars = 56, drag = 1.7, life = 1.35, slots = 16, fade = 0.32, trail = 1.6, wide = 0.012, head = 0.018, shine = 3, far = 17, haze = 2.0},
}
sky.KINDS = KINDS
local HEADS, POPS = 4, 10        -- groups that go out, or crack, together
local GRAVITY = 9.81
local COMET_SLOTS = 10
local LIGHTS, LIGHT_REACH, LIGHT_POWER = 3, 16000, 26000
local SMOKE_S, WIND = 60, {x = 12, y = -7}   -- the clouds hardly move either
sky.SMOKE_S = SMOKE_S
sky.BANGERS, sky.BANGERS_STEP = 14, 0.085

function sky.rise(shot) return shot.high > 0 and 0.55 + shot.high / 110 or 0 end

-- ``haze`` is how long the smoke of the trails hangs in the air when they are out.
local function ends(kind) return kind.life + math.max((kind.pops or 0) + 0.1, kind.fade * 4 + 0.2, kind.haze or 0) end

-- The show that is on, its course and since when.
local shots, course, began = {}, 1, nil

-- Gets the show of a launch ready and says which course it has.
function sky.begin(start)
    if began ~= start then
        began = start
        shots, course = show.make(start)
    end
    return course
end

-- The end of its last shot in seconds.
function sky.length()
    local last = 0
    for _, shot in ipairs(shots) do last = math.max(last, shot.at + (KINDS[shot.kind] and KINDS[shot.kind].life or 1.3)) end
    return last
end

-- The first and the last shot, in the same seconds.
function sky.span()
    local first, last = math.huge, 0
    for _, shot in ipairs(shots) do first, last = math.min(first, shot.at), math.max(last, shot.at) end
    return math.min(first, last), last
end

-- How far the drag lets a star get by ``t``, to its whole way, and how far it has
-- fallen, to the radius of the burst.
local function opened(kind, t) return 1 - math.exp(-kind.drag * t) end
local function fallen(kind, t) return GRAVITY / kind.drag * (t - opened(kind, t) / kind.drag) / kind.far end

local function builder() return {vertices = {}, normals = {}, uvs = {}, tangents = {}, triangles = {}} end
-- Places in sparks.png: eight pieces of a trail with their grains, a star, a crack, a glow.
local function grains(index) return {0, (index % 8) / 8, 0.5, (index % 8 + 1) / 8} end
local STAR, CRACK, GLOW = {0.5, 0, 0.75, 0.5}, {0.75, 0, 1, 0.5}, {0.5, 0.5, 0.75, 1}

-- A flat piece seen from both sides, by its middle and two half edges.
local function sheet(mesh, m, a, b, picture)
    local first, list = #mesh.vertices, mesh.triangles
    local n = first
    for corner = 0, 3 do
        local s, t = (corner == 0 or corner == 3) and -1 or 1, corner < 2 and -1 or 1
        n = n + 1
        mesh.vertices[n] = {X = m[1] + s * a[1] + t * b[1], Y = m[2] + s * a[2] + t * b[2], Z = m[3] + s * a[3] + t * b[3]}
        mesh.uvs[n] = {X = s < 0 and picture[1] or picture[3], Y = t < 0 and picture[4] or picture[2]}
    end
    local i = #list
    list[i + 1], list[i + 2], list[i + 3], list[i + 4], list[i + 5], list[i + 6] = first, first + 1, first + 2, first, first + 2, first + 3
    list[i + 7], list[i + 8], list[i + 9], list[i + 10], list[i + 11], list[i + 12] = first, first + 2, first + 1, first, first + 3, first + 2
end

local function chance(index, n) return (math.sin(index * 12.9898 + n * 78.233) * 43758.5453) % 1 end

-- Direction and speed of a star: evenly over a ball, but not exactly, and those
-- of one burst are not all as fast. ``seed`` makes every model another one.
local WAYS = {}
local function ball(index, count, seed, uneven)
    local z = 1 - 2 * (index - 0.5) / count
    local r, turn = math.sqrt(1 - z * z), index * 2.39996 + 0.5 * chance(index + seed, 1)
    local speed = 1 - uneven * chance(index + seed, 2)
    return r * math.cos(turn) * speed, r * math.sin(turn) * speed, z * speed
end
function WAYS.peony(index, count, seed)
    -- Every sixth is slower and makes the heart of the flower.
    if index % 6 == 0 then
        local x, y, z = ball(index, count, seed, 0.15)
        return x * 0.45, y * 0.45, z * 0.45
    end
    return ball(index, count, seed, 0.13)
end
function WAYS.chrysanthemum(index, count, seed) return ball(index, count, seed, 0.16) end
function WAYS.dahlia(index, count, seed) return ball(index, count, seed, 0.08) end
function WAYS.willow(index, count, seed)
    local x, y, z = ball(index, count, seed, 0.34)
    return x, y, z * 0.85 + 0.12
end
function WAYS.palm(index, count, seed)
    local turn, up = 2 * math.pi * (index + 0.35 * chance(index + seed, 5)) / count, 0.05 + 0.85 * chance(index + seed, 6)
    local flat, speed = math.sqrt(1 - up * up), 0.82 + 0.18 * chance(index + seed, 7)
    return flat * math.cos(turn) * speed, flat * math.sin(turn) * speed, up * speed
end
function WAYS.ring(index, count, seed)
    if index % 3 == 0 then
        local x, y, z = ball(index, count, seed, 0.2)
        return x * 0.42, y * 0.42, z * 0.42
    end
    local turn, speed = 2 * math.pi * index / count * 1.0, 0.97 + 0.05 * chance(index + seed, 8)
    local lean = seed % 2 == 0 and 0.62 or -0.62
    return math.cos(turn) * speed, math.sin(turn) * math.cos(lean) * speed, math.sin(turn) * math.sin(lean) * speed
end
function WAYS.crackle(index, count, seed) return ball(index, count, seed, 0.55) end
function WAYS.salute(index, count, seed) return ball(index, count, seed, 0.6) end
function WAYS.mine(index, count, seed)
    local turn, lean, speed = index * 2.39996, 0.40 * math.sqrt(chance(index + seed, 7)), 0.5 + 0.5 * chance(index + seed, 8)
    return math.sin(lean) * math.cos(turn) * speed, math.sin(lean) * math.sin(turn) * speed, math.cos(lean) * speed
end

-- How long this star burns, to the life of its kind.
local function burns(index, seed) return 0.70 + 0.10 * ((index * 7 + seed) % HEADS) end

-- The times the ways are cut at: pieces of about the same length.
local cuts = {}
local function times(name)
    if cuts[name] then return cuts[name] end
    local kind, long, steps = KINDS[name], {0}, 400
    for step = 1, steps do
        local a, b = kind.life * (step - 1) / steps, kind.life * step / steps
        local out, down = opened(kind, b) - opened(kind, a), fallen(kind, b) - fallen(kind, a)
        long[step + 1] = long[step] + math.sqrt(out * out + down * down) + 0.25 / steps
    end
    local list, step = {0}, 1
    for slot = 1, kind.slots do
        while step < steps and long[step + 1] < long[steps + 1] * slot / kind.slots do step = step + 1 end
        list[slot + 1] = kind.life * step / steps
    end
    cuts[name] = list
    return list
end
sky.times = times

local function place(kind, x, y, z, t)
    local open = opened(kind, t)
    return x * open, y * open, z * open - fallen(kind, t)
end

-- One time of the trails of all stars.
local function trail_part(name, slot, seed)
    local mesh, kind, list = builder(), KINDS[name], times(name)
    local from, to = list[slot], list[slot + 1]
    for index = 1, kind.stars do
        local life = burns(index, seed) * kind.life
        if from < life then
            local x, y, z = WAYS[name](index, kind.stars, seed)
            local ax, ay, az = place(kind, x, y, z, from)
            local bx, by, bz = place(kind, x, y, z, math.min(to, life))
            local dx, dy, dz = bx - ax, by - ay, bz - az
            local long = math.sqrt(dx * dx + dy * dy + dz * dz)
            if long > 1e-5 then
                -- Two pieces across each other, so one is always seen.
                local ux, uy, uz = dx / long, dy / long, dz / long
                local flat = math.sqrt(ux * ux + uy * uy)
                local sx, sy, sz = 1, 0, 0
                if flat > 1e-4 then sx, sy = -uy / flat, ux / flat end
                local qx, qy, qz = uy * sz - uz * sy, uz * sx - ux * sz, ux * sy - uy * sx
                -- Sparks spread as they fall behind.
                local wide = kind.wide * (0.75 + 0.5 * chance(index + slot * 31 + seed, 9))
                local over = 0.56   -- the pieces reach a little into each other
                local middle, half, picture = {(ax + bx) / 2, (ay + by) / 2, (az + bz) / 2}, {dx * over, dy * over, dz * over}, grains(index * 5 + slot * 3 + seed)
                sheet(mesh, middle, half, {sx * wide, sy * wide, sz * wide}, picture)
                sheet(mesh, middle, half, {qx * wide, qy * wide, qz * wide}, picture)
            end
        end
    end
    return mesh
end

-- The stars themselves; they are scaled, so their size is made for the open burst.
local function head_part(name, group, seed)
    local mesh, kind = builder(), KINDS[name]
    for index = 1, kind.stars do
        if (index * 7 + seed) % HEADS == group - 1 then
            local x, y, z = WAYS[name](index, kind.stars, seed)
            local size = kind.head * (0.8 + 0.4 * chance(index + seed, 10))
            sheet(mesh, {x, y, z}, {size, 0, 0}, {0, 0, size}, STAR)
            sheet(mesh, {x, y, z}, {0, size, 0}, {0, 0, size}, STAR)
            sheet(mesh, {x, y, z}, {size, 0, 0}, {0, size, 0}, STAR)
        end
    end
    return mesh
end

-- The cracks at the ends of the ways.
local function pop_part(name, group, seed)
    local mesh, kind = builder(), KINDS[name]
    for index = group, kind.stars * 2, POPS do
        local star = (index - 1) % kind.stars + 1
        local x, y, z = WAYS[name](star, kind.stars, seed)
        local px, py, pz = place(kind, x, y, z, kind.life * burns(star, seed) + 0.3 * chance(index + seed, 11))
        local spread, size = 0.10, 0.017 + 0.016 * chance(index + seed, 12)
        px, py, pz = px + spread * (chance(index, 13) - 0.5), py + spread * (chance(index, 14) - 0.5), pz + spread * (chance(index, 15) - 0.5)
        sheet(mesh, {px, py, pz}, {size, 0, 0}, {0, 0, size}, CRACK)
        sheet(mesh, {px, py, pz}, {0, size, 0}, {0, 0, size}, CRACK)
        sheet(mesh, {px, py, pz}, {size * 0.7, size * 0.7, 0}, {-size * 0.7, size * 0.7, 0}, CRACK)
    end
    return mesh
end

-- A rising shot leaves its sparks along a way one unit long up the X axis.
local function comet_part(slot)
    local mesh = builder()
    if slot > COMET_SLOTS then
        for _, pair in ipairs({{{1, 0, 0}, {0, 0, 1}}, {{0, 1, 0}, {0, 0, 1}}, {{1, 0, 0}, {0, 1, 0}}}) do
            local function scaled(v) return {v[1] * 0.0065, v[2] * 0.0065, v[3] * 0.0065} end
            sheet(mesh, {0, 0, 0}, scaled(pair[1]), scaled(pair[2]), STAR)
        end
        return mesh
    end
    for piece = 0, 3 do
        local x = (slot - 1 + (piece + 0.5) / 4) / COMET_SLOTS
        local wide = 0.0042
        local half = {0.56 / 4 / COMET_SLOTS, 0, 0}
        sheet(mesh, {x, 0, 0}, half, {0, wide, 0}, grains(slot * 4 + piece))
        sheet(mesh, {x, 0, 0}, half, {0, 0, wide}, grains(slot * 4 + piece + 3))
    end
    return mesh
end

-- The parts of a model by its name, for instance "peony trail".
local function parts_of(model)
    local name, what = model:match("^(%S+) ?(%S*)$")
    if name == "comet" then return COMET_SLOTS end
    if name == "tip" or name == "glow" or name == "smoke" or name == "crack" then return 1 end
    return what == "trail" and KINDS[name].slots or what == "pops" and POPS or HEADS
end

function sky.shape(model, part, seed)
    local name, what = model:match("^(%S+) ?(%S*)$")
    if name == "comet" then return comet_part(part) end
    if name == "tip" then return comet_part(COMET_SLOTS + 1) end
    -- These are turned to the camera, which they look at along X.
    if name == "glow" or name == "smoke" or name == "crack" then
        local mesh = builder()
        local left, top = seed % 2 / 2, math.floor(seed / 2) % 2 / 2
        local puff = {left, top, left + 0.5, top + 0.5}   -- one of the four in smoke.png
        sheet(mesh, {0, 0, 0}, {0, 1, 0}, {0, 0, 1}, name == "glow" and GLOW or name == "crack" and CRACK or puff)
        return mesh
    end
    return (what == "trail" and trail_part or what == "pops" and pop_part or head_part)(name, part, seed)
end

-- How many of each model are seen at once at most.
local function stock_list()
    local list = {{"glow", 7}, {"crack", 3}, {"smoke", 34}}
    local function busiest(uses, from, to)
        local most = 0
        for _, plan in ipairs(show.COURSES) do
            for _, shot in ipairs(plan) do
                if uses(shot) then
                    local count, start = 0, from(shot)
                    for _, other in ipairs(plan) do
                        if uses(other) and from(other) <= start + 0.05 and to(other) > start - 0.05 then count = count + 1 end
                    end
                    most = math.max(most, count)
                end
            end
        end
        return most
    end
    local rising = busiest(function(shot) return shot.high > 0 end, function(shot) return shot.at - sky.rise(shot) end, function(shot) return shot.at + 1 end)
    list[#list + 1] = {"comet", rising}
    list[#list + 1] = {"tip", rising}
    local names = {}
    for name in pairs(KINDS) do names[#names + 1] = name end
    table.sort(names)
    for _, name in ipairs(names) do
        local count = busiest(function(shot) return shot.kind == name or shot.loose and show.LOOSE[name] end, function(shot) return shot.at end,
            function(shot) return shot.at + ends(KINDS[name]) end)
        for _, what in ipairs({"heads", "trail", KINDS[name].pops and "pops" or nil}) do list[#list + 1] = {name .. " " .. what, count} end
    end
    return list
end
local STOCK = stock_list()

local stock, lights, pictures, retry
local haze, thick, dome, next_look = 0.4, 0.5, nil, 0
local dark = 0                   -- 1 at night, when the eyes are used to the dark

function sky.reset()
    stock, lights, pictures, retry = {}, {}, {}, 0
    dome, next_look = nil, 0
end

function sky.release()
    for _, item in ipairs(stock) do ue.destroy(item.actor) end
    for _, item in ipairs(lights) do ue.destroy(item.actor) end
    sky.reset()
end

function sky.material()
    return ue.object(SHINING) or ue.object(SHINING_SPARE)
end

function sky.shine(component, section, material, picture)
    local shining = ue.result(component, "CreateDynamicMaterialInstance", section, material, FName("None"))
    if not ue.valid(shining) then return nil end
    ue.call(shining, "SetTextureParameterValue", FName("SlateUI"), picture)
    return shining
end

function sky.color(material, r, g, b, a)
    ue.call(material, "SetVectorParameterValue", FName("TintColorAndOpacity"), {R = r, G = g, B = b, A = a})
end

function sky.draw(component, section, mesh)
    return ue.call(component, "CreateMeshSection_LinearColor", section, mesh.vertices, mesh.triangles, mesh.normals, mesh.uvs, {}, {}, {}, {},
        mesh.tangents, false, false)
end

function sky.picture(world, look, kind)
    if not ue.valid(pictures[kind]) then pictures[kind] = mushroom.picture(world, look[kind]) end
    return pictures[kind]
end

local function hide(item)
    if item.shown ~= false then
        item.shown = false
        ue.call(item.actor, "SetActorHiddenInGame", true)
    end
end

-- Makes one more part of the stock; true when everything is there. The second
-- answer says that it makes no sense to go on now.
function sky.prepare(world, look, base, now)
    if now < retry then return false, true end
    local item = stock[#stock]
    if item and not ue.valid(item.actor) then sky.release() return false end
    if item and #item.materials < item.parts then
        local material = sky.material()
        local picture = material and sky.picture(world, look, item.model == "smoke" and "smoke" or "sparks")
        local section = #item.materials
        local mesh = sky.shape(item.model, section + 1, item.seed)
        -- An empty part would shift the others.
        if #mesh.vertices == 0 then sheet(mesh, {0, 0, 0}, {1e-4, 0, 0}, {0, 0, 1e-4}, STAR) end
        local shining = picture and sky.draw(item.component, section, mesh) and sky.shine(item.component, section, material, picture)
        if not shining then
            retry = now + 2000
            if not material and LoadAsset then pcall(LoadAsset, SHINING:match("^[^.]+")) end
            return false
        end
        sky.color(shining, 0, 0, 0, 0)
        item.materials[section + 1] = shining
        return false
    end
    local wanted = 0
    for _, entry in ipairs(STOCK) do
        wanted = wanted + entry[2]
        if #stock < wanted then
            local actor, component = mushroom.empty(world, {point = base, rotation = {pitch = 0, yaw = 0, roll = 0}})
            if not actor then retry = now + 2000 return false end
            ue.call(component, "SetCastShadow", false)
            -- The stars and the trail of the same number belong together.
            item = {actor = actor, component = component, model = entry[1], parts = parts_of(entry[1]), seed = 17 * (wanted - #stock), materials = {}, last = {}}
            hide(item)
            stock[#stock + 1] = item
            return false
        end
    end
    if #lights < LIGHTS then
        local actor = ue.spawn(world, "PointLight", {point = base, rotation = {pitch = 0, yaw = 0, roll = 0}})
        local component = actor and ue.get(actor, "PointLightComponent")
        if not ue.valid(component) then
            ue.destroy(actor)
            retry = now + 2000
            return false
        end
        ue.call(component, "SetMobility", 2)
        ue.call(component, "SetIntensity", 0)
        ue.call(component, "SetCastShadows", false)
        ue.call(component, "SetIntensityUnits", 1)
        ue.call(component, "SetAttenuationRadius", LIGHT_REACH)
        lights[#lights + 1] = {actor = actor, component = component, power = 0}
        return false
    end
    return true
end

-- Something from the stock for one thing of the show, the same one while it lasts;
-- ``seed`` asks for the one that belongs to another.
local function take(model, owner, seed)
    local free
    for _, item in ipairs(stock) do
        if item.model == model and #item.materials == item.parts then
            if item.owner == owner then
                item.taken = true
                return item
            end
            if not item.owner and (not seed or item.seed == seed) then free = free or item end
        end
    end
    if free then free.owner, free.taken = owner, true end
    return free
end

local function put(item, x, y, z, size, rotation, still)
    if not still or item.at ~= item.owner or item.shown ~= true then
        item.at = item.owner
        ue.call(item.actor, "K2_TeleportTo", {X = x, Y = y, Z = z}, rotation)
        ue.call(item.actor, "SetActorScale3D", {X = size, Y = size, Z = size})
    end
    if item.shown ~= true then
        item.shown = true
        ue.call(item.actor, "SetActorHiddenInGame", false)
    end
end

-- A color with its strength; one that hardly changed is left as it is.
local function light_up(item, part, color, power, much)
    local last, sum = item.last[part], much <= 0.004 and 0 or much * 1000 + (color[1] + color[2] + color[3]) * power * 100
    if last and (sum == 0 and last == 0 or sum ~= 0 and last ~= 0 and math.abs(sum - last) < 0.02 * last) then return end
    item.last[part] = sum
    sky.color(item.materials[part], color[1] * power, color[2] * power, color[3] * power, math.min(1, much))
end

local function mix(a, b, part)
    part = math.max(0, math.min(1, part))
    return {a[1] + (b[1] - a[1]) * part, a[2] + (b[2] - a[2]) * part, a[3] + (b[3] - a[3]) * part}
end

local function towards(x, y, z, eye)
    local dx, dy, dz = eye.x - x, eye.y - y, eye.z - z
    return {Pitch = math.deg(math.atan(dz, math.sqrt(dx * dx + dy * dy))), Yaw = math.deg(math.atan(dy, dx)), Roll = 0}
end

local LEVEL = {Pitch = 0, Yaw = 0, Roll = 0}

local function glow(owner, x, y, z, size, color, power, much, eye, model, roll)
    if much <= 0.005 then return end
    local item = take(model or "glow", owner)
    if not item then return end
    local turn = towards(x, y, z, eye)
    turn.Roll = roll or 0
    put(item, x, y, z, size, turn)
    -- At night a stronger one would be a white disc with an edge.
    light_up(item, 1, color, power + (math.min(power, 1.1) - power) * dark, much)
end

-- How bright and how thick smoke looks by itself: gray and thin in the sun, almost
-- black at night. The clock
-- of the game's sky goes from 0 to 2400.
local function look_at_sky(now)
    if now < next_look then return end
    next_look = now + 1000
    if not ue.valid(dome) then dome = ue.find_all("Ultra_Dynamic_Sky_C")[1] end
    local clock = ue.valid(dome) and ue.get(dome, "Time of Day")
    if type(clock) ~= "number" then return end
    local sun = math.max(0, math.min(1, (clock - 550) / 200, (2050 - clock) / 200))
    haze, thick, dark = 0.032 + 0.29 * sun, 0.85 - 0.40 * sun, 1 - sun
end

-- Smoke drifts away and is lit by what burns in it, ``lit`` is a color with power,
-- and a little by everything else in the sky.
local around = {0, 0, 0}
local function smoke(owner, x, y, z, age, size, much, eye, lit, power)
    if age < 0 or age > SMOKE_S then return end
    -- It hangs there for long: it spreads, turns a little and gets thinner.
    local old = age / SMOKE_S
    local item = take("smoke", owner)
    if not item then return end
    x, y, z = x + WIND.x * age, y + WIND.y * age, z + 8 * age
    local turn = towards(x, y, z, eye)
    turn.Roll = item.seed * 40 + (item.seed % 2 * 2 - 1) * 40 * old
    put(item, x, y, z, size * (0.45 + 0.55 * (1 - math.exp(-age * 1.1)) + 1.5 * (1 - math.exp(-1.6 * old))), turn)
    local r, g, b = haze + around[1], haze * 1.02 + around[2], haze * 1.08 + around[3]
    if lit then r, g, b = r + lit[1] * power, g + lit[2] * power, b + lit[3] * power end
    sky.color(item.materials[1], r, g, b, thick * much * math.min(1, age * 1.6) * (1 - old) ^ 1.4)
end

local bright
local function flash(x, y, z, color, power)
    if power > 0.01 then bright[#bright + 1] = {x = x, y = y, z = z, color = color, power = power} end
end

-- What shines just above the grass lights it from higher, or everything around the
-- boxes would be white.
local function flash_low(x, y, z, color, power) flash(x, y, z + 350, color, power) end

local function firecrackers(index, from, age, eye)
    for number = 0, sky.BANGERS - 1 do
        local since = age - number * sky.BANGERS_STEP - 0.02 * math.sin(number * 7)
        if since >= 0 and since < 0.10 then
            local bx, by = from.x + 45 * math.sin(number * 2.4), from.y + 45 * math.cos(number * 3.7)
            glow("b" .. number % 3, bx, by, from.z + 14, 34 + 200 * since, WHITE, 5, 1 - since / 0.10, eye, "crack", number * 77)
            flash_low(bx, by, from.z + 60, WHITE, 0.015 * (1 - since / 0.10))
        end
    end
    smoke("s" .. index, from.x, from.y, from.z + 40, age, 330, 0.30, eye)
    smoke("r" .. index, from.x + 60, from.y - 50, from.z + 20, age - 0.6, 380, 0.26, eye)
end

-- The way up, ``p`` from 0 to 1 and then on while its sparks go out.
local function rising(index, from, x, y, z, age, rise, eye)
    local p = 1 + age / rise
    local function height(part) return 1 - (1 - part) ^ 1.8 end
    local dx, dy, dz = x - from.x, y - from.y, z - from.z
    local long = math.sqrt(dx * dx + dy * dy + dz * dz)
    local turn = {Pitch = math.deg(math.asin(dz / long)), Yaw = math.deg(math.atan(dy, dx)), Roll = 0}
    local item = take("comet", "c" .. index)
    if item then
        put(item, from.x, from.y, from.z, long, turn, true)
        for slot = 1, COMET_SLOTS do
            local passed = 1 - (1 - slot / COMET_SLOTS) ^ (1 / 1.8)
            local entered = 1 - (1 - (slot - 1) / COMET_SLOTS) ^ (1 / 1.8)
            local much = 0
            if p > entered then
                local since = math.max(0, p - passed) * rise
                much = math.min(1, (p - entered) / math.max(1e-3, passed - entered)) * math.exp(-since / 0.24) * math.max(0, 1 - math.max(0, age)) * (1 - 0.45 * slot / COMET_SLOTS)
            end
            light_up(item, slot, mix(COLORS.gold, EMBER, much < 0.4 and 0.6 or 0), 3.2, 0.75 * much)
        end
    end
    if p < 1 then
        item = take("tip", "t" .. index)
        if item then
            local up = height(p)
            put(item, from.x + dx * up, from.y + dy * up, from.z + dz * up, long, turn)
            light_up(item, 1, WHITE, 3.5, 0.9 - 0.45 * p)
        end
    end
    local left = rise + age
    if left < 0.14 then
        glow("m" .. index, from.x, from.y, from.z + 15, 130, COLORS.gold, 4, 1 - left / 0.14, eye)
        flash_low(from.x, from.y, from.z + 50, COLORS.gold, 0.015)
    end
end

local function burst(index, shot, kind, x, y, z, age, now, eye)
    local size, color, into = shot.size * 100, COLORS[shot.color], COLORS[shot.into]
    -- Everything sinks and drifts a little with the air.
    local px, py = x + WIND.x * age, y + WIND.y * age
    local heads = take(shot.kind .. " heads", "h" .. index)
    if not heads then return end
    local old = age / kind.life
    -- First white with heat, then the color of the first and of the second salt.
    local star = mix(mix(WHITE, color, (age - 0.06) / 0.22), into, (old - 0.48) / 0.14)
    if old < 1.05 then
        local open = opened(kind, age)
        put(heads, px, py, z - size * fallen(kind, age), math.max(1, size * open), LEVEL)
        for group = 1, HEADS do
            local out = 0.70 + 0.10 * (group - 1)
            -- They do not go out at once: a star dims, reddens and glitters.
            local much = math.max(0, math.min(1, (out - old) / 0.34))
            much = much * much * (3 - 2 * much)
            if old > out - 0.30 then much = much * (0.55 + 0.45 * chance(math.floor(now * 26) + group * 7 + index, 16)) end
            light_up(heads, group, mix(EMBER, star, much * 2.2), kind.shine * (1 + 1.2 * math.exp(-age * 9)), much)
        end
    else
        for group = 1, HEADS do light_up(heads, group, star, 0, 0) end
    end
    local trail = take(shot.kind .. " trail", "t" .. index, heads.seed)
    if trail then
        put(trail, px, py, z - 45 * age, size, LEVEL)
        local list = times(shot.kind)
        for slot = 1, kind.slots do
            local from, to = list[slot], list[slot + 1]
            local much, glowing = 0, color
            if age > from then
                local since = math.max(0, age - to)
                much = kind.trail * math.min(1, (age - from) / math.max(1e-3, to - from)) * math.exp(-since / kind.fade)
                -- The stars were hotter at the beginning; the sparks cool down behind them.
                local mine = from / kind.life
                much = much * (1 - 0.35 * mine)
                glowing = mix(mix(mix(WHITE, color, mine * 5), into, (mine - 0.4) / 0.2), EMBER, since / kind.fade / 2.6 - 0.15)
                if kind.fade > 0.3 and since > 0.15 then much = much * (0.72 + 0.42 * chance(math.floor(now * 22) + slot * 13 + index, 17)) end
            end
            local power = kind.shine * 0.5
            much = much * math.min(1, (ends(kind) - age) / 0.5)
            power, much = much > 1 and power * much or power, math.min(1, much) * 0.85
            if kind.haze and age > from then
                -- What stays is smoke: it takes over as the sparks go out.
                local veil = 0.12 * (1 - age / ends(kind)) * math.min(1, (age - from) * 2)
                local all = much + veil
                local lit = haze
                glowing = {(glowing[1] * power * much + lit * veil) / all, (glowing[2] * power * much + lit * veil) / all, (glowing[3] * power * much + lit * veil) / all}
                power, much = 1, all
            end
            light_up(trail, slot, glowing, power, much)
        end
    end
    if kind.pops then
        local pops = take(shot.kind .. " pops", "p" .. index, heads.seed)
        if pops then
            put(pops, px, py, z - 45 * age, size, LEVEL)
            for group = 1, POPS do
                -- Every group cracks three times.
                local much = 0
                for again = 0, 2 do
                    local since = age - kind.life * 0.72 - kind.pops * chance(group * 3 + again + index, 18)
                    if since >= 0 and since < 0.09 then much = math.max(much, 1 - since / 0.09) end
                end
                light_up(pops, group, mix(WHITE, into, 0.4), 5, much)
            end
        end
    end
    -- The burst itself: a white flash, then a soft shine of the color around it.
    local loud = shot.kind == "salute"
    if age < 0.16 then glow("f" .. index, x, y, z, size * (loud and 1.1 or 0.36) * (0.6 + age * 4), WHITE, loud and 1.5 or 3, (loud and 0.07 or 1) * (1 - age / 0.16) ^ 1.5, eye) end
    glow("a" .. index, px, py, z - size * fallen(kind, age), size * (0.5 + 0.9 * opened(kind, age)), star, 1.3, 0.08 * math.exp(-age * 1.9), eye)
    local shining = (loud and 1.2 or shot.size / 20) * (math.exp(-age * 7) + 0.35 * math.exp(-age * 1.6)) * (old < 1 and 1 or 0)
    if shot.high > 0 then flash(px, py, z, star, shining) else flash_low(px, py, z, star, 0.03 * shining) end
    return star, shining
end

-- One shot ``t`` seconds after the first one; ``from`` is where it leaves, in the world.
local function show_shot(index, shot, t, from, aside, ahead, eye)
    local age, rise = t - shot.at, sky.rise(shot)
    if age < -rise then return end
    if shot.kind == "bangers" then return firecrackers(index, from, age, eye) end
    local x = from.x + 100 * (aside.x * shot.aside + ahead.x * shot.ahead)
    local y = from.y + 100 * (aside.y * shot.aside + ahead.y * shot.ahead)
    local z = from.z + 100 * shot.high
    if rise > 0 then
        if age < 1 then rising(index, from, x, y, z, age, rise, eye) end
        smoke("g" .. index % 3, from.x, from.y, from.z + 30, age + rise, 230, 0.20, eye)
    end
    if age < 0 then return end
    local kind = KINDS[shot.kind]
    local star, shining
    if age < ends(kind) then star, shining = burst(index, shot, kind, x, y, z, age, t, eye) end
    if rise > 0 then
        smoke("a" .. index, x, y, z - 100, age - 0.12, shot.size * 72, 0.30, eye, star, 0.50 * (shining or 0))
    else
        smoke("a" .. index, x, y, z + 60, age, 300, 0.26, eye, star, 0.3 * (shining or 0))
    end
end

-- The whole sky at ``t`` seconds after the first shot. ``boxes`` are the places in
-- the world the shots leave from, ``aside`` and ``ahead`` directions of the set.
function sky.tick(t, boxes, aside, ahead, eye, now)
    bright = {}
    look_at_sky(now)
    for _, item in ipairs(stock) do item.taken = false end
    for index, shot in ipairs(shots) do show_shot(index, shot, t, boxes[shot.box], aside, ahead, eye) end
    for _, item in ipairs(stock) do
        if not item.taken then
            item.owner = nil
            hide(item)
        end
    end
    around = {0, 0, 0}
    for _, lit in ipairs(bright) do
        for part = 1, 3 do around[part] = around[part] + 0.12 * lit.color[part] * lit.power end
    end
    table.sort(bright, function(a, b) return a.power > b.power end)
    for index, light in ipairs(lights) do
        local lit = bright[index]
        if lit then
            ue.call(light.actor, "K2_TeleportTo", {X = lit.x, Y = lit.y, Z = lit.z}, LEVEL)
            ue.call(light.component, "SetLightColor", {R = lit.color[1], G = lit.color[2], B = lit.color[3], A = 1}, true)
            ue.call(light.component, "SetIntensity", LIGHT_POWER * lit.power)
            light.power = lit.power
        elseif light.power ~= 0 then
            light.power = 0
            ue.call(light.component, "SetIntensity", 0)
        end
    end
end

function sky.dark()
    for _, item in ipairs(stock) do
        item.owner = nil
        hide(item)
    end
    for _, light in ipairs(lights) do
        if light.power ~= 0 then
            light.power = 0
            ue.call(light.component, "SetIntensity", 0)
        end
    end
end

sky.reset()
return sky
