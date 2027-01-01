local ue = require("ghost_unreal")
local easy = require("brno_easy")
local mushroom = require("ghost_mushroom")
local fume = require("brno_smoke")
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
    teal = {0.05, 0.85, 0.66}, blue = {0.09, 0.25, 1}, ice = {0.42, 0.72, 1}, violet = {0.45, 0.12, 1}, pink = {1, 0.17, 0.42}, silver = {0.88, 0.92, 1},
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
    -- For Christmas: shells packed so that their stars fly out in one plane and draw
    -- a picture. ``flat`` is how far (degrees) the picture can be turned in its plane.
    star = {stars = 50, drag = 1.9, life = 2.5, slots = 18, fade = 0.26, trail = 1.0, wide = 0.012, head = 0.030, shine = 3.2, far = 27, haze = 1.6, flat = 180},
    flake = {stars = 72, drag = 1.9, life = 2.6, slots = 18, fade = 0.24, trail = 0.9, wide = 0.010, head = 0.026, shine = 3.2, far = 30, haze = 1.6, flat = 180},
    tree = {stars = 64, drag = 1.9, life = 2.7, slots = 18, fade = 0.24, trail = 0.9, wide = 0.011, head = 0.028, shine = 3.1, far = 30, haze = 1.6, flat = 24},
    brocade = {stars = 110, drag = 1.05, life = 4.3, slots = 30, fade = 1.0, trail = 1.5, wide = 0.010, head = 0.011, shine = 2.6, far = 34, haze = 1.5},
    -- The last ones, over most of the sky.
    giant = {stars = 170, drag = 1.0, life = 4.9, slots = 32, fade = 1.0, trail = 1.8, wide = 0.0075, head = 0.009, shine = 2.8, far = 80, haze = 1.5},
    twinkle = {stars = 84, drag = 1.9, life = 1.1, slots = 10, fade = 0.12, trail = 0.4, wide = 0.008, head = 0.016, shine = 2.4, far = 20, pops = 2.6},
    mine = {stars = 56, drag = 1.7, life = 1.35, slots = 16, fade = 0.32, trail = 1.6, wide = 0.012, head = 0.018, shine = 3, far = 17, haze = 2.0},
}
sky.KINDS = KINDS
local HEADS, POPS = 4, 10        -- groups that go out, or crack, together
local GRAVITY = 9.81
local COMET_SLOTS = 10
local LIGHTS, LIGHT_REACH, LIGHT_POWER = 3, 16000, 26000
local STILL = {x = 12, y = -7}
local WIND = STILL                -- what the stars drift with; the smoke has its own, see brno_smoke.lua
sky.BANGERS, sky.BANGERS_STEP = 14, 0.085

function sky.rise(shot) return shot.high > 0 and 0.75 + shot.high / (show.CLIMB or 72) or 0 end

-- ``haze`` is how long the smoke of the trails hangs in the air when they are out.
local function ends(kind) return kind.life + math.max((kind.pops or 0) + 0.1, kind.fade * 4 + 0.2, kind.haze or 0) end

-- The show that is on, its course and since when.
local shots, course, began = {}, 1, nil
local bank = {}                 -- the large clouds high up
local left, leaves, planned = {}, {}, nil      -- what smoke every shot leaves, the models for it, for which variant
local seen_from = {}
local used, smoking = {}, {}    -- number of a shot: the seed of its stars and the model of their smoke
local seconds = {}              -- second of the show: numbers of the shots that are to be seen in it
local tags = {}                 -- letter: names of owners, so that they are not put together in every frame
local function tag(letter, index)
    local list = tags[letter]
    if not list then list = {} tags[letter] = list end
    local name = list[index]
    if not name then name = letter .. index list[index] = name end
    return name
end

-- Gets the show of a launch ready and says which course it has.
function sky.begin(start)
    if planned ~= easy.any() then sky.plan() began = nil end
    if began ~= start then
        began = start
        shots, course = show.make(start)
        seen_from, seconds, used, smoking = {}, {}, {}, {}
        for index, shot in ipairs(shots) do
            local kind = KINDS[shot.kind]
            local last = shot.at + math.max(kind and ends(kind) or 0, left[index] and left[index].ends + 1 or 0)
            for second = math.floor(shot.at - sky.rise(shot)), math.floor(last) do
                seconds[second] = seconds[second] or {}
                table.insert(seconds[second], index)
            end
        end
    end
    return course
end

-- The end of its last shot in seconds.
function sky.length()
    local last = 0
    for _, shot in ipairs(shots) do last = math.max(last, shot.at + (KINDS[shot.kind] and KINDS[shot.kind].life or 1.3)) end
    return last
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
local function along(points, part)
    -- The place at ``part`` of the way through the points.
    local long, all = {}, 0
    for i = 2, #points do
        long[i] = math.sqrt((points[i][1] - points[i - 1][1]) ^ 2 + (points[i][2] - points[i - 1][2]) ^ 2)
        all = all + long[i]
    end
    local left = part * all
    for i = 2, #points do
        if left <= long[i] or i == #points then
            local p = math.min(1, left / long[i])
            return points[i - 1][1] + (points[i][1] - points[i - 1][1]) * p, points[i - 1][2] + (points[i][2] - points[i - 1][2]) * p
        end
        left = left - long[i]
    end
end
local OUTLINE = {star = {}, tree = {{0, 1}, {0.34, 0.52}, {0.16, 0.52}, {0.54, 0.04}, {0.26, 0.04}, {0.74, -0.56}, {0.12, -0.56}, {0.12, -0.84}, {0, -0.84}}}
for corner = 0, 10 do
    local turn, far = math.pi * corner / 5, corner % 2 == 0 and 1 or 0.42
    OUTLINE.star[corner + 1] = {math.sin(turn) * far, math.cos(turn) * far}
end
-- No shell throws its stars exactly: one is faster, another aside, a few never
-- light. The picture leans and is turned in its plane, every model in its own way;
-- which side it shows is up to the shot.
local function drawn(name, index, seed, y, z)
    local rough = 1 + 0.17 * (chance(index + seed, 3) - 0.5)
    local x = 0.16 * (chance(index + seed, 21) - 0.5)
    y, z = y * rough + 0.075 * (chance(index + seed, 22) - 0.5), z * rough + 0.075 * (chance(index + seed, 23) - 0.5)
    local roll, lean = math.rad(KINDS[name].flat) * (2 * chance(seed, 24) - 1), math.rad(38) * (2 * chance(seed, 25) - 1)
    y, z = y * math.cos(roll) - z * math.sin(roll), y * math.sin(roll) + z * math.cos(roll)
    return x * math.cos(lean) + z * math.sin(lean), y, z * math.cos(lean) - x * math.sin(lean)
end
local function missing(name, index, seed) return KINDS[name].flat and chance(index + seed, 26) < 0.11 end
function WAYS.star(index, count, seed)
    if index > count - 8 then return drawn("star", index, seed, 0.2 * math.sin(index * 0.8), 0.2 * math.cos(index * 0.8)) end
    local y, z = along(OUTLINE.star, (index - 0.5) / (count - 8))
    return drawn("star", index, seed, y, z)
end
function WAYS.tree(index, count, seed)
    local half = (count - 10) / 2
    if index > count - 10 then return drawn("tree", index, seed, 0.7 * (chance(index, 27) - 0.5) * (index % 5) / 5, 0.5 - 0.22 * (index % 5)) end
    local y, z = along(OUTLINE.tree, ((index - 1) % half + 0.5) / half)
    return drawn("tree", index, seed, (index <= half and 1 or -1) * y, z)
end
function WAYS.flake(index, count, seed)
    local arm, step = index % 6, math.floor((index - 1) / 6)       -- 12 on every arm
    local far, off = 0.16 + 0.84 * step / 5, 0
    if step >= 6 then
        local twig, side = math.floor((step - 6) / 2), step % 2 * 2 - 1
        far, off = ({0.52, 0.66, 0.90})[twig + 1], side * ({0.13, 0.27, 0.17})[twig + 1]
    end
    local turn = math.pi * arm / 3
    return drawn("flake", index, seed, far * math.sin(turn) + off * math.cos(turn), far * math.cos(turn) - off * math.sin(turn))
end
function WAYS.brocade(index, count, seed)
    local x, y, z = ball(index, count, seed, 0.30)
    return x, y, z * 0.85 + 0.15
end
function WAYS.giant(index, count, seed)
    local x, y, z = ball(index, count, seed, 0.24)
    return x, y, z * 0.92 + 0.08
end
function WAYS.twinkle(index, count, seed) return ball(index, count, seed, 0.55) end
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
        if from < life and not missing(name, index, seed) then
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
        if (index * 7 + seed) % HEADS == group - 1 and not missing(name, index, seed) then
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
            local function scaled(v) return {v[1] * 0.0050, v[2] * 0.0050, v[3] * 0.0050} end
            sheet(mesh, {0, 0, 0}, scaled(pair[1]), scaled(pair[2]), STAR)
        end
        return mesh
    end
    for piece = 0, 3 do
        local x = (slot - 1 + (piece + 0.5) / 4) / COMET_SLOTS
        local wide = 0.0030
        local half = {0.56 / 4 / COMET_SLOTS, 0, 0}
        sheet(mesh, {x, 0, 0}, half, {0, wide, 0}, grains(slot * 4 + piece))
        sheet(mesh, {x, 0, 0}, half, {0, 0, wide}, grains(slot * 4 + piece + 3))
    end
    return mesh
end

-- Smoke is soft pieces of a picture that reach far into each other. ``a`` and ``b`` are the ends of a
-- piece, ``wide`` half its width; two pieces across each other are seen from everywhere.
local function wisp(mesh, a, b, wide, number, crossed)
    local dx, dy, dz = b[1] - a[1], b[2] - a[2], b[3] - a[3]
    local long = math.sqrt(dx * dx + dy * dy + dz * dz)
    if long < 1e-5 then return end
    local ux, uy, uz = dx / long, dy / long, dz / long
    local flat, sx, sy = math.sqrt(ux * ux + uy * uy), 1, 0
    if flat > 1e-4 then sx, sy = -uy / flat, ux / flat end
    local left_, top = number % 2 / 2, number // 2 % 2 / 2
    local middle, half, picture = {(a[1] + b[1]) / 2, (a[2] + b[2]) / 2, (a[3] + b[3]) / 2}, {dx * 0.85, dy * 0.85, dz * 0.85}, {left_, top, left_ + 0.5, top + 0.5}
    sheet(mesh, middle, half, {sx * wide, sy * wide, 0}, picture)
    if crossed then sheet(mesh, middle, half, {-uz * sy * wide, uz * sx * wide, (ux * sy - uy * sx) * wide}, picture) end
end

-- Through which times of the burst a section of its smoke goes.
local function mist_times(name, part)
    local list, slots = times(name), KINDS[name].slots
    local function at(n) return list[math.floor(slots * n / fume.SECTIONS + 0.5) + 1] end
    return at(part - 1), at(part)
end

-- The smoke of a burst on the very ways of its stars: old and wide in the middle, fresh and thin at the ends.
local mist_part, wake_part, bank_part
function mist_part(name, part, seed)
    local mesh, kind, own = builder(), KINDS[name], fume.KINDS[name]
    local thinner = easy.any()
    local ways = math.min(kind.stars, thinner and math.ceil(own.ways * 0.5) or own.ways)
    local from, to = mist_times(name, part)
    local first = -math.log(1 - fume.FROM) / kind.drag
    for number = 1, ways do
        local index = math.floor((number - 0.5) * kind.stars / ways) + 1
        if name == "ring" and index % 3 == 0 then index = index + 1 end       -- the ring, not what is in it
        local life = burns(index, seed) * kind.life
        if index <= kind.stars and not missing(name, index, seed) then
            local x, y, z = WAYS[name](index, kind.stars, seed)
            for piece = 1, fume.PIECES do
                local a = math.max(first, from + (to - from) * (piece - 1) / fume.PIECES)
                local b = math.min(life, from + (to - from) * piece / fume.PIECES)
                if b > a then
                    local old = 1 - 0.68 * opened(kind, (a + b) / 2) / opened(kind, kind.life)
                    wisp(mesh, {place(kind, x, y, z, a)}, {place(kind, x, y, z, b)}, own.wide * old * (0.8 + 0.4 * chance(index + seed, 33)), index + piece, not thinner)
                end
            end
        end
    end
    return mesh
end

-- The trace of a rocket one unit long up the X axis and one wide at the bottom, with a puff at the tube.
function wake_part(part)
    local mesh = builder()
    local a, b = (part - 1) / fume.STEPS, part / fume.STEPS
    for piece = 0, 1 do
        local from, to = a + (b - a) * piece / 2, a + (b - a) * (piece + 1) / 2
        wisp(mesh, {from, 0, 0}, {to, 0, 0}, 1 - 0.6 * (from + to) / 2, part * 2 + piece, true)
    end
    if part == 1 then wisp(mesh, {0, 0, 0}, {0.012, 0, 0}, 1.7, 1, true) end
    return mesh
end

-- A large cloud: a few pictures of smoke over each other, wider than high, none of them level.
function bank_part(seed)
    local mesh, many = builder(), easy.any() and fume.BANK.fewer or fume.BANK.pieces
    for number = 1, many do
        local turn = 2 * math.pi * (number + chance(seed + number, 41)) / many
        local far, size = 0.42 + 0.12 * chance(seed + number, 42), 0.62 + 0.16 * chance(seed + number, 43)
        local roll = (chance(seed + number, 44) - 0.5) * 1.6 + math.pi * (number % 2)
        local c, s = math.cos(roll), math.sin(roll)
        local picture = seed + number
        local a, b = picture % 2 / 2, picture // 2 % 2 / 2
        sheet(mesh, {0.05 * number, far * math.cos(turn), 0.6 * far * math.sin(turn)}, {0, size * c, 0.75 * size * s}, {0, -size * s, 0.75 * size * c},
            {a + 0.004, b + 0.004, a + 0.496, b + 0.496})
    end
    return mesh
end

-- The parts of a model by its name, for instance "peony trail".
local function parts_of(model)
    if model:find("^mist") then return fume.SECTIONS end
    local name, what = model:match("^(%S+) ?(%S*)$")
    if name == "comet" then return COMET_SLOTS end
    if name == "tip" or name == "glow" or name == "smoke" or name == "crack" then return 1 end
    if name == "bank" then return 1 end
    if name == "wake" then return fume.STEPS end
    return what == "trail" and KINDS[name].slots or what == "pops" and POPS or HEADS
end

function sky.shape(model, part, seed)
    if model:find("^mist") then return mist_part(model:match("^mist (%S+)"), part, seed) end
    if model == "wake" then return wake_part(part) end
    if model == "bank" then return bank_part(seed) end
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
    local list = {{"glow", show.GLOWS or 7}, {"crack", 3}}
    for _, entry in ipairs(leaves) do list[#list + 1] = entry end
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

local STOCK
local queue, queued = nil, 0     -- what is still to be made, and for which second of the show
-- What smoke the shots leave and how many of the models are needed for it.
function sky.plan()
    planned = easy.any()
    local counts, course_ = {}, show.COURSES[1]
    leaves = {}
    for _, entry in ipairs(stock_list()) do counts[entry[1]] = entry[2] end
    left, leaves = fume.plan(course_, planned and fume.LIGHT or fume.FULL, sky.rise, function(kind) return ends(KINDS[kind]) end,
        function(kind) return counts[kind .. " heads"] or 1 end, function(kind) return KINDS[kind].flat ~= nil end)
    bank = fume.bank(course_, planned, show.LENGTH_S or 215)
    leaves[#leaves + 1] = {"bank", planned and fume.BANK.light or fume.BANK.full}
    STOCK, queue = stock_list(), nil
    return left
end
sky.plan()

-- In which order the stock is made: first what the shots after ``t`` need, one after another
-- as they come, so that whoever arrives just before the show or in the middle of it sees the
-- next shots at once and does not wait for thousands of parts of all the others.
local function queue_from(t, made)
    local list, most, wanted, uses = {}, {}, {}, {}
    for _, entry in ipairs(STOCK) do most[entry[1]], wanted[entry[1]] = entry[2], made[entry[1]] or 0 end
    for number, shot in ipairs(shots) do
        local kind, rise = KINDS[shot.kind], sky.rise(shot)
        local function use(model, from, to, count)
            -- Of what is on already the newest comes first, then the next shots, its old smoke last.
            if to > t + 0.3 and most[model] then
                local wait = from >= t and from or t + ((model == "smoke" or model == "wake" or model == "bank" or model:find("^mist")) and 4 or 0.2 * (t - from))
                for _ = 1, count or 1 do uses[#uses + 1] = {wait, to, model} end
            end
        end
        if kind then
            use(shot.kind .. " heads", shot.at, shot.at + ends(kind))
            -- The stars are quickly made and most of the light, their long trails take longer.
            use(shot.kind .. " trail", shot.at + 0.2, shot.at + ends(kind))
            if kind.pops then use(shot.kind .. " pops", shot.at, shot.at + ends(kind)) end
            use("glow", shot.at, shot.at + 3, 2)
        else use("crack", shot.at, shot.at + 1.5, 3) end
        if rise > 0 then use("comet", shot.at - rise, shot.at + 1) use("tip", shot.at - rise, shot.at) end
        local one = left[number]
        if one then
            if one.pattern then use(one.model, shot.at, shot.at + fume.GONE * one.pattern) end
            if one.trace then use("wake", shot.at - rise, shot.at + fume.GONE * one.trace) end
            for _, cloud in pairs(one.clouds) do use("smoke", shot.at + cloud.comes, shot.at + cloud.stays) end
        end
    end
    for number, one in ipairs(uses) do one[4] = number end
    table.sort(uses, function(a, b) if a[1] ~= b[1] then return a[1] < b[1] end return a[4] < b[4] end)
    local on = {}
    for _, one in ipairs(uses) do
        local mine, count = on[one[3]] or {}, 0
        on[one[3]] = mine
        for n = #mine, 1, -1 do if mine[n] <= one[1] then table.remove(mine, n) end end
        mine[#mine + 1] = one[2]
        count = math.min(#mine, most[one[3]])
        while wanted[one[3]] < count do wanted[one[3]] = wanted[one[3]] + 1 list[#list + 1] = one[3] end
    end
    for _, entry in ipairs(STOCK) do for _ = wanted[entry[1]] + 1, entry[2] do list[#list + 1] = entry[1] end end
    return list
end

local stock, lights, pictures, retry
local owned = {}                 -- model, then owner: what he has
local alike = {}                 -- model: everything of it in the stock
local spent = {}                 -- models with nothing left in this frame
local haze, thick, dome, next_look = 0.4, 0.5, nil, 0
local dark = 0                   -- 1 at night, when the eyes are used to the dark

function sky.reset()
    stock, lights, pictures, retry = {}, {}, {}, 0
    owned, alike, spent = {}, {}, {}
    dome, next_look, queue = nil, 0, nil
end

function sky.release()
    for _, item in ipairs(stock) do ue.destroy(item.actor) end
    for _, item in ipairs(lights) do ue.destroy(item.actor) end
    sky.reset()
end

local small = {}
-- Another show: what was prepared for the last one is given back.
function sky.use(other)
    if other == show then return end
    show = other
    -- Larger shells throw their stars further and burn longer.
    for name, kind in pairs(KINDS) do
        local first = small[name] or {far = kind.far, life = kind.life}
        small[name] = first
        kind.far, kind.life = first.far * (show.WIDER or 1), first.life * (show.LONGER or 1)
    end
    cuts = {}
    began, seconds, WIND = nil, {}, other.WIND or STILL
    sky.plan()
    sky.release()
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

-- The name and the table are made once: the engine only reads them, and in the finale this is
-- said hundreds of times in a frame.
local TINT, tint = nil, {R = 0, G = 0, B = 0, A = 0}
function sky.color(material, r, g, b, a)
    TINT = TINT or FName("TintColorAndOpacity")
    tint.R, tint.G, tint.B, tint.A = r, g, b, a
    ue.call(material, "SetVectorParameterValue", TINT, tint)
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
-- answer says that it makes no sense to go on now. ``t`` is the second of the show it is made for.
function sky.prepare(world, look, base, now, t)
    t = math.max(0, t or 0)
    if now < retry then return false, true end
    local item = stock[#stock]
    if item and not ue.valid(item.actor) then sky.release() return false end
    if item and #item.materials < item.parts then
        local material = sky.material()
        local picture = material and sky.picture(world, look, (item.model == "smoke" or item.model == "wake" or item.model == "bank" or item.model:find("^mist")) and "smoke" or "sparks")
        local section = #item.materials
        local mesh = sky.shape(item.model, section + 1, item.seed)
        -- An empty part would shift the others.
        if #mesh.vertices == 0 then sheet(mesh, {0, 0, 0}, {1e-4, 0, 0}, {0, 0, 1e-4}, STAR) end
        local shining = picture and sky.draw(item.component, section, mesh) and sky.shine(item.component, section, material, picture)
        if not shining then
            retry = now + 2000
            if not material and LoadAsset then pcall(LoadAsset, SHINING) end
            return false
        end
        sky.color(shining, 0, 0, 0, 0)
        item.materials[section + 1] = shining
        return false
    end
    if #lights >= LIGHTS then
        -- The clock was set, or the show has gone on for a while: other shots are next.
        if not queue or #queue > 0 and math.abs(t - queued) > 10 then
            local made = {}
            for model, list in pairs(alike) do made[model] = #list end
            queue, queued = queue_from(t, made), t
            local back = {}
            for n = #queue, 1, -1 do back[#back + 1] = queue[n] end
            queue = back                -- the next one is the last, so it is taken away for nothing
        end
        local model = queue[#queue]
        if model then
            local actor, component = mushroom.empty(world, {point = base, rotation = {pitch = 0, yaw = 0, roll = 0}})
            if not actor then retry = now + 2000 return false end
            queue[#queue] = nil
            ue.call(component, "SetCastShadow", false)
            if model == "bank" then ue.call(component, "SetTranslucentSortPriority", -1) end      -- always behind the stars
            alike[model] = alike[model] or {}
            -- The stars and the trail of the same number belong together.
            item = {actor = actor, component = component, model = model, parts = parts_of(model), seed = 17 * (tonumber(model:match("^mist %S+ (%d+)$")) or #alike[model] + 1), materials = {}, last = {}, seen = {}}
            hide(item)
            stock[#stock + 1] = item
            table.insert(alike[model], item)
            return false
        end
    else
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
        ue.call(component, "SetAttenuationRadius", show.LIGHT_REACH or LIGHT_REACH)
        lights[#lights + 1] = {actor = actor, component = component, power = 0}
        return false
    end
    return true
end

-- Something from the stock for one thing of the show, the same one while it lasts;
-- ``seed`` asks for the one that belongs to another.
local function take(model, owner, seed, any)
    local mine = owned[model]
    local known = mine and mine[owner]
    if known and known.owner == owner then
        known.taken = true
        return known
    end
    -- In the finale many ask in vain, and looking through everything for each of them
    -- took two thirds of the time.
    if spent[model] then return nil end
    local free, all, left = nil, any and {}, false
    for _, item in ipairs(alike[model] or {}) do
        if #item.materials == item.parts then
            if item.owner == owner then
                item.taken = true
                return item
            end
            left = left or not item.owner
            if not item.owner and (not seed or item.seed == seed) then
                free = free or item
                if all then all[#all + 1] = item end
            end
        end
    end
    spent[model] = not left or nil
    if all and #all > 0 then free = all[any % #all + 1] end   -- not always the same picture
    if free then
        free.owner, free.taken = owner, true
        if not mine then mine = {} owned[model] = mine end
        mine[owner] = free
    end
    return free
end

-- One point of a picture 3840 wide, to the distance it is seen from.
local POINT = 4.5e-4
local watcher = {x = 0, y = 0, z = 0}
local spot, wide = {X = 0, Y = 0, Z = 0}, {X = 1, Y = 1, Z = 1}
local function turned(a, b) return math.abs((a - b + 180) % 360 - 180) end

-- Moves, turns and scales only what would be seen: by more than ``loose`` points (1).
local function put(item, x, y, z, size, rotation, still, loose, girth)
    local fresh = item.at ~= item.owner or item.shown ~= true
    if not still or fresh then
        item.at = item.owner
        local far = math.sqrt((x - watcher.x) ^ 2 + (y - watcher.y) ^ 2 + (z - watcher.z) ^ 2) * POINT * (loose or 1)
        if fresh or math.abs(x - item.x) + math.abs(y - item.y) + math.abs(z - item.z) > far
            or turned(rotation.Pitch, item.pitch) + turned(rotation.Yaw, item.yaw) + turned(rotation.Roll, item.roll) > 0.5 then
            item.x, item.y, item.z, item.pitch, item.yaw, item.roll = x, y, z, rotation.Pitch, rotation.Yaw, rotation.Roll
            spot.X, spot.Y, spot.Z = x, y, z
            ue.call(item.actor, "K2_TeleportTo", spot, rotation)
        end
        if not item.size or fresh and item.size ~= size or math.abs(size - item.size) > far or girth and math.abs(girth - (item.girth or 0)) > 0.03 * girth then
            item.size, item.girth = size, girth
            wide.X, wide.Y, wide.Z = size, girth or size, girth or size
            ue.call(item.actor, "SetActorScale3D", wide)
        end
    end
    if item.shown ~= true then
        item.shown = true
        ue.call(item.actor, "SetActorHiddenInGame", false)
    end
end

-- In the light variant less is drawn over each other: see brno_smoke.lua, and one light for all.
local thin = false
-- A color with its strength; one that hardly changed is left as it is.
local function light_up(item, part, color, power, much)
    local last, sum = item.last[part], much <= 0.004 and 0 or much * 1000 + (color[1] + color[2] + color[3]) * power * 100
    if last and (sum == 0 and last == 0 or sum ~= 0 and last ~= 0 and math.abs(sum - last) < 0.05 * last) then return end
    item.last[part] = sum
    local out = sum == 0           -- what does not shine is not drawn at all
    item.out = item.out or {}
    if (item.out[part] or false) ~= out then
        item.out[part] = out
        ue.call(item.component, "SetMeshSectionVisible", part - 1, not out)
    end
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
local shone = {}                -- what burnt in the last frame
local candela = LIGHT_POWER      -- how strong a burst of the power 1 is just now
local tick_number = 0
-- By night more light than this makes white fog of it, which hides the stars.
local GLEAM, GLEAM_MOST = 0.22, 0.25
local SOFT = 4                  -- points smoke can be off, it has no edge
-- The clouds of this and of the last frame as they are seen, and the steps of the traces.
local veils, veiled, lines, lined = {}, {}, {}, {}
for step = 1, fume.STEPS do lines[step], lined[step] = {}, {} end
local function tone(lit, power)
    local r, g, b = haze + around[1], haze * 1.02 + around[2], haze * 1.08 + around[3]
    if lit then
        local gleam = math.min(GLEAM_MOST, GLEAM * power)
        r, g, b = r + lit[1] * gleam, g + lit[2] * gleam, b + lit[3] * gleam
    end
    return {r, g, b}
end
-- By day it is thinner than at night (0.85), for which the numbers are.
local function dense(much) return math.min(1, much * thick / 0.85) end

-- Smoke changes slowly and there is much of it, so each is touched only in every fifth frame.
local function rests(item, owner) return item.shown == true and item.at == owner and (tick_number + item.seed) % 5 ~= 0 end

-- How much of it is left after what else is in the same line of sight.
local function through(item, x, y, z, size, much, eye, step)
    local list = step and lines[step] or veils
    local dx, dy, dz = x - eye.x, y - eye.y, z - eye.z
    local far = math.max(1, math.sqrt(dx * dx + dy * dy + dz * dz))
    local one = {x = dx / far, y = dy / far, z = dz / far, wide = 0.7 * size / far, much = much}
    list[#list + 1], item.seen[step or 1] = one, one
    return one
end
-- One which rests in this frame is where it was.
local function stays(item, list, step)
    if item.seen[step or 1] then list[#list + 1] = item.seen[step or 1] end
end

-- The large clouds high up. What burns near them lights them softly.
local high_up, high_before = {}, {}
local function large(t, boxes, aside, ahead, eye)
    high_before, high_up = high_up, {}
    for number, cloud in ipairs(bank) do
        local size, much = fume.large(cloud, t)
        local item = size and take("bank", tag("b", number))
        if item and rests(item, item.owner) then
            if item.seen[1] then high_up[#high_up + 1] = item.seen[1] end
        elseif item then
            local shot, age = shots[cloud.shot], t - cloud.from
            local from, wind = boxes[shot.box], fume.WIND
            local dx, dy = fume.drift(t - shot.at, shot.high, WIND)
            local x = from.x + 100 * (aside.x * shot.aside + ahead.x * shot.ahead + cloud.x) + dx
            local y = from.y + 100 * (aside.y * shot.aside + ahead.y * shot.ahead + cloud.y) + dy
            local z = from.z + 100 * (shot.high + fume.BANK.above * shot.size) + fume.BANK.lifts * age
            local ex, ey, ez = x - eye.x, y - eye.y, z - eye.z
            local far = math.sqrt(ex * ex + ey * ey + ez * ez)
            local seen = {x = ex / far, y = ey / far, z = ez / far, wide = 0.6 * size / far, much = 1.6 * dense(much)}
            high_up[#high_up + 1], item.seen[1] = seen, seen
            local lit, power = {0, 0, 0}, 0
            for _, one in ipairs(shone) do
                local part = one.power / (1 + ((one.x - x) ^ 2 + (one.y - y) ^ 2 + (one.z - z) ^ 2) / (size * size))
                for n = 1, 3 do lit[n] = lit[n] + one.color[n] * part end
                power = power + part
            end
            if power > 0 then for n = 1, 3 do lit[n] = lit[n] / power end end
            local face = towards(x, y, z, eye)
            face.Roll = (item.seed % 2 * 2 - 1) * (8 + 0.5 * age)
            put(item, x, y, z, size, face, false, SOFT)
            light_up(item, 1, tone(lit, 0.5 * power), 1, dense(much) * fume.share(high_before, seen, fume.BANK.veil))
        end
    end
end

local function clouds(index, shot, one, x, y, z, age, eye, lit, power)
    for number in pairs(one.clouds) do
        local size, much = fume.cloud(one, number, shot.kind, shot.size, age)
        local owner = size and tag(number == 1 and "a" or "e", index)
        local item = size and take("smoke", owner)
        if item and rests(item, owner) then
            stays(item, veils)
        elseif item then
            local dx, dy, dz = fume.drift(age, shot.high, {x = WIND.x, y = WIND.y, z = -45})
            local turn, aside = index * 2.4, one.clouds[2] and (number * 2 - 3) * 32 * shot.size or 0
            local px, py, pz = x + dx + aside * math.cos(turn), y + dy + aside * math.sin(turn), z + dz - (KINDS[shot.kind].far > 24 and 15 or 5) * shot.size
            local seen = through(item, px, py, pz, size, dense(much), eye)
            local face = towards(px, py, pz, eye)
            face.Roll = item.seed * 40 + (item.seed % 2 * 2 - 1) * age
            put(item, px, py, pz, size, face, false, SOFT)
            light_up(item, 1, tone(lit, power), 1, seen.much * fume.share(veiled, seen))
        end
    end
end

-- The smoke along the ways of the stars, on the very place of their trail.
local function pattern(index, shot, one, x, y, z, age, stance, eye, lit, power)
    if not one.pattern or age > fume.GONE * one.pattern then return end
    local owner = tag("w", index)
    -- The smoke of the very same stars, if there is any left.
    local seed, item = used[index], nil
    if not smoking[index] and seed and seed ~= 17 * one.number then
        local other = "mist " .. shot.kind .. " " .. seed // 17
        item = take(other, owner)
        smoking[index] = item and other or one.model
    end
    item = item or take(smoking[index] or one.model, owner)
    if not item then return end
    if rests(item, owner) then return stays(item, veils) end
    local dx, dy, dz = fume.drift(age, shot.high, {x = WIND.x, y = WIND.y, z = -45})
    local size = shot.size * 100 * fume.grown(age)
    -- Between its traces is nothing, so it covers a third of its circle.
    local seen = through(item, x + dx, y + dy, z + dz, size, dense(fume.pattern(one, age, 0, 0.5)) / 3, eye)
    put(item, x + dx, y + dy, z + dz, size, stance, false, SOFT)
    local color, share = tone(lit, power), fume.share(veiled, seen)
    for part = 1, fume.SECTIONS do light_up(item, part, color, 1, dense(fume.pattern(one, age, mist_times(shot.kind, part))) * share) end
end

-- The trace of the rocket from the mouth of its tube into the middle of the pattern.
local function wake(index, shot, one, from, x, y, z, age, rise, lit, power)
    if not one.trace or age > fume.GONE * one.trace then return end
    local owner, since = tag("k", index), age + rise
    local item = take("wake", owner)
    if not item then return end
    if rests(item, owner) then
        for step = 1, fume.STEPS do stays(item, lines[step], step) end
        return
    end
    local lx, ly, lz = fume.drift(since, 0)
    local hx, hy, hz = fume.drift(age, shot.high, {x = WIND.x, y = WIND.y, z = -45})
    local bx, by, bz = from.x + lx, from.y + ly, from.z + lz
    local dx, dy, dz = x + hx - bx, y + hy - by, z + hz - bz
    local long = math.sqrt(dx * dx + dy * dy + dz * dz)
    put(item, bx, by, bz, long, {Pitch = math.deg(math.asin(dz / long)), Yaw = math.deg(math.atan(dy, dx)), Roll = 0}, false, SOFT, fume.girth(shot.size, since))
    -- All of them come out of one small place, so near the ground they share even more.
    local color, girth = tone(lit, power), fume.girth(shot.size, since)
    for step = 1, fume.STEPS do
        local much, at = dense(fume.trace(one, step, since, rise)), (step - 0.5) / fume.STEPS
        local seen = through(item, bx + dx * at, by + dy * at, bz + dz * at, girth + 0.2 * long / fume.STEPS, much, watcher, step)
        light_up(item, step, color, 1, much * fume.share(lined[step], seen))
    end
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
end

-- The way up, ``p`` from 0 to 1 and then on while its sparks go out.
local function rising(index, from, x, y, z, age, rise, eye)
    local p = 1 + age / rise
    local function height(part) return 1 - (1 - part) ^ 1.8 end
    local dx, dy, dz = x - from.x, y - from.y, z - from.z
    local long = math.sqrt(dx * dx + dy * dy + dz * dz)
    local turn = {Pitch = math.deg(math.asin(dz / long)), Yaw = math.deg(math.atan(dy, dx)), Roll = 0}
    local item = take("comet", tag("c", index))
    if item then
        local fresh = item.at ~= item.owner
        put(item, from.x, from.y, from.z, long, turn, true)
        for slot = 1, COMET_SLOTS do
            local passed = 1 - (1 - slot / COMET_SLOTS) ^ (1 / 1.8)
            local entered = 1 - (1 - (slot - 1) / COMET_SLOTS) ^ (1 / 1.8)
            local much = 0
            if not fresh and (p <= entered and item.last[slot] == 0 or p > passed + 0.08 / rise and (tick_number + slot) % 3 ~= 0) then goto next_slot end
            if p > entered then
                local since = math.max(0, p - passed) * rise
                much = math.min(1, (p - entered) / math.max(1e-3, passed - entered)) * math.exp(-since / 0.24) * math.max(0, 1 - math.max(0, age)) * (1 - 0.45 * slot / COMET_SLOTS)
            end
            light_up(item, slot, mix(COLORS.gold, EMBER, much < 0.4 and 0.6 or 0), 3.2, 0.75 * much)
            ::next_slot::
        end
    end
    if p < 1 then
        item = take("tip", tag("t", index))
        if item then
            local up = height(p)
            put(item, from.x + dx * up, from.y + dy * up, from.z + dz * up, long, turn)
            light_up(item, 1, WHITE, 3.5, 0.9 - 0.45 * p)
        end
    end
    local left = rise + age
    if left < 0.14 then
        glow(tag("m", index), from.x, from.y, from.z + 15, 130, COLORS.gold, 4, 1 - left / 0.14, eye)
        flash_low(from.x, from.y, from.z + 50, COLORS.gold, 0.015)
    end
end

-- A picture must not turn when the player walks, so it remembers where it was seen from.
local function eye_at(shot, eye)
    seen_from[shot] = seen_from[shot] or {x = eye.x, y = eye.y, z = eye.z}
    return seen_from[shot]
end

-- How a flat picture is turned: mostly seen well, sometimes askew and now and then from the edge.
local function stands(index, shot, x, y, z, eye)
    local askew = 2 * chance(index, 28) - 1
    local stance = towards(x, y, z, eye_at(shot, eye))
    stance.Pitch, stance.Yaw = 0.85 * stance.Pitch + 16 * (2 * chance(index, 31) - 1), stance.Yaw + (chance(index, 29) < 0.14 and 70 or 40) * askew
    return stance
end

local function burst(index, shot, kind, x, y, z, age, now, eye)
    local size, color, into = shot.size * 100, COLORS[shot.color], COLORS[shot.into]
    -- Everything sinks and drifts a little with the air.
    local px, py = x + WIND.x * age, y + WIND.y * age
    -- The one the smoke is planned for, or any that is free.
    local model, planned_ = tag(shot.kind, " heads"), left[index] and 17 * left[index].number
    local heads = planned_ and take(model, tag("h", index), planned_) or take(model, tag("h", index), nil, kind.flat and index * 5)
    if heads then used[index] = heads.seed end
    if not heads then return end
    local stance = kind.flat and stands(index, shot, x, y, z, eye) or LEVEL
    local old = age / kind.life
    -- First white with heat, then the color of the first and of the second salt.
    local star = mix(mix(WHITE, color, (age - 0.06) / 0.22), into, (old - 0.48) / 0.14)
    if old < 1.05 then
        local open = opened(kind, age)
        put(heads, px, py, z - size * fallen(kind, age), math.max(1, size * open), stance)
        for group = 1, HEADS do
            local out = 0.70 + 0.10 * (group - 1)
            -- They do not go out at once: a star dims, reddens and glitters.
            local much = math.max(0, math.min(1, (out - old) / 0.34))
            much = much * much * (3 - 2 * much)
            if kind.flat then much = much * math.max(0, math.min(1, (age - 0.28 * chance(group + index, 30) ^ 2) / 0.05)) end   -- some light late
            if old > out - (kind.flat and 0.45 or 0.30) then much = much * (0.55 + 0.45 * chance(math.floor(now * 26) + group * 7 + index, 16)) end
            light_up(heads, group, mix(EMBER, star, much * 2.2), kind.shine * (1 + 1.2 * math.exp(-age * 9)), much)
        end
    else
        for group = 1, HEADS do light_up(heads, group, star, 0, 0) end
    end
    local trail = take(tag(shot.kind, " trail"), tag("t", index), heads.seed)
    if trail then
        local fresh = trail.at ~= trail.owner
        put(trail, px, py, z - 45 * age, size, stance)
        local list = times(shot.kind)
        for slot = 1, kind.slots do
            local from, to = list[slot], list[slot + 1]
            local much, glowing = 0, color
            -- Where the stars have not been yet is nothing to work out. What only cools down is
            -- told in every other frame, half of the pieces in one and half in the other.
            if not fresh and (age <= from and trail.last[slot] == 0 or age > to + 0.08 and (tick_number + slot) % 2 == 0) then goto next_slot end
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
            ::next_slot::
        end
    end
    if kind.pops then
        local pops = take(tag(shot.kind, " pops"), tag("p", index), heads.seed)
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
    local loud = shot.kind == "salute" or shot.kind == "giant"
    if age < 0.16 then glow(tag("f", index), x, y, z, size * (shot.kind == "giant" and 0.5 or loud and 1.1 or 0.36) * (0.6 + age * 4), WHITE, loud and 1.5 or 3, (shot.kind == "giant" and 0.5 or loud and 0.07 or 1) * (1 - age / 0.16) ^ 1.5, eye) end
    glow(tag("a", index), px, py, z - size * fallen(kind, age), size * (0.5 + 0.9 * opened(kind, age)), star, 1.3, 0.08 * math.exp(-age * 1.9), eye)
    local shining = (shot.kind == "giant" and 7 or loud and 1.2 or shot.size / 20) * (math.exp(-age * 7) + 0.35 * math.exp(-age * 1.6)) * (old < 1 and 1 or 0)
    if shot.high > 0 then flash(px, py, z, star, shining) else flash_low(px, py, z, star, 0.03 * shining) end
    return star, shining, stance
end

-- One shot ``t`` seconds after the first one; ``from`` is where it leaves, in the world.
local function show_shot(index, shot, t, from, aside, ahead, eye)
    local age, rise = t - shot.at, sky.rise(shot)
    if age < -rise then return end
    if shot.kind == "bangers" then return firecrackers(index, from, age, eye) end
    local x = from.x + 100 * (aside.x * shot.aside + ahead.x * shot.ahead)
    local y = from.y + 100 * (aside.y * shot.aside + ahead.y * shot.ahead)
    local z = from.z + 100 * shot.high
    if rise > 0 and age < 1 then rising(index, from, x, y, z, age, rise, eye) end
    local one, kind = left[index], KINDS[shot.kind]
    local star, shining, stance
    if age >= 0 and age < ends(kind) then star, shining, stance = burst(index, shot, kind, x, y, z, age, t, eye) end
    if not one then return end
    shining = shining or 0
    if rise > 0 then wake(index, shot, one, from, x, y, z, age, rise, star, 0.4 * shining) end
    if age < 0 then return end
    pattern(index, shot, one, x, y, z, age, stance or kind.flat and stands(index, shot, x, y, z, eye) or LEVEL, eye, star, 0.5 * shining)
    clouds(index, shot, one, x, y, z, age, eye, star, 0.5 * shining)
end

-- The whole sky at ``t`` seconds after the first shot. ``boxes`` are the places in
-- the world the shots leave from, ``aside`` and ``ahead`` directions of the set.
function sky.tick(t, boxes, aside, ahead, eye, now)
    candela = show.light and show.light(t) or show.LIGHT_POWER or LIGHT_POWER
    tick_number = tick_number + 1
    thin = easy.any()
    shone, bright, spent = bright or {}, {}, {}
    veiled, veils, lined, lines = veils, {}, lines, {}
    for step = 1, fume.STEPS do lines[step] = {} end
    look_at_sky(now)
    for _, item in ipairs(stock) do item.taken = false end
    watcher = eye
    for _, index in ipairs(seconds[math.floor(t)] or {}) do
        local shot = shots[index]
        show_shot(index, shot, t, boxes[shot.box], aside, ahead, eye)
    end
    large(t, boxes, aside, ahead, eye)
    for _, item in ipairs(stock) do
        if not item.taken then
            item.owner = nil
            hide(item)
        end
    end
    around = {0, 0, 0}
    for _, lit in ipairs(bright) do
        for part = 1, 3 do around[part] = math.min(0.05, around[part] + 0.006 * lit.color[part] * lit.power) end
    end
    table.sort(bright, function(a, b) return a.power > b.power end)
    if thin and #bright > 1 then
        -- One light as strong as all of them, where the strongest is.
        local all, sum = {0, 0, 0}, 0
        for index = 1, math.min(#lights, #bright) do
            sum = sum + bright[index].power
            for part = 1, 3 do all[part] = all[part] + bright[index].color[part] * bright[index].power end
        end
        for part = 1, 3 do all[part] = all[part] / sum end
        bright = {{x = bright[1].x, y = bright[1].y, z = bright[1].z, color = all, power = sum}}
    end
    for index, light in ipairs(lights) do
        local lit = bright[index]
        local shaded = lit ~= nil and index <= (show.LIGHT_SHADOWS or 0) and not easy.any()
        if (light.shaded or false) ~= shaded then
            light.shaded = shaded
            ue.call(light.component, "SetCastShadows", shaded)
        end
        if lit then
            -- One with a shadow stays where it is while the burst falls: its shadows are kept only
            -- so long, and from this high nobody sees the difference.
            local function near(value) return shaded and math.floor(value / 2000 + 0.5) * 2000 or value end
            ue.call(light.actor, "K2_TeleportTo", {X = near(lit.x), Y = near(lit.y), Z = near(lit.z)}, LEVEL)
            ue.call(light.component, "SetLightColor", {R = lit.color[1], G = lit.color[2], B = lit.color[3], A = 1}, true)
            ue.call(light.component, "SetIntensity", candela * lit.power)
            light.power, light.at = lit.power, lit
        elseif light.power ~= 0 then
            light.power = 0
            ue.call(light.component, "SetIntensity", 0)
        end
    end
end

-- The lights as they shine just now, from the middle of the square, and how far they reach:
-- for what takes no light by itself (brno_burst.lua).
function sky.lit(base)
    local list = {}
    for _, light in ipairs(lights or {}) do
        local at = light.at
        if at and light.power ~= 0 then
            list[#list + 1] = {x = at.x - base.x, y = at.y - base.y, z = at.z - base.z, color = at.color, power = candela * light.power}
        end
    end
    return list, show.LIGHT_REACH or LIGHT_REACH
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

-- How many things of the stock there are.
function sky.made() return #stock end

sky.reset()
return sky
