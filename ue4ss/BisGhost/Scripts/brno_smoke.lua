-- The smoke of the fireworks over náměstí Svobody: how much of it, what shape, how long. As much
-- as is shot: every rocket leaves a trace from its tube to the burst, every burst smoke along the
-- ways of its stars, and that goes over to one or two large thin clouds which spread and are gone.
-- All numbers are here; brno_sky.lua only shows it. Everything follows from the time of the show.
local smoke = {}

-- How much smoke a kind leaves (``much``), for how many of its stars a trace is made (``ways``; without
-- it there is no pattern, only a cloud ``cloud`` times as large as the burst) and how wide it is.
smoke.KINDS = {
    peony = {much = 0.8, ways = 26, wide = 0.045}, chrysanthemum = {much = 1.0, ways = 32, wide = 0.045}, dahlia = {much = 0.9, ways = 26, wide = 0.051},
    willow = {much = 1.0, ways = 32, wide = 0.039}, brocade = {much = 1.0, ways = 32, wide = 0.036}, giant = {much = 1.1, ways = 40, wide = 0.030},
    palm = {much = 1.1, ways = 17, wide = 0.078}, ring = {much = 0.8, ways = 36, wide = 0.045},
    star = {much = 0.8, ways = 36, wide = 0.039}, flake = {much = 0.8, ways = 36, wide = 0.036}, tree = {much = 0.8, ways = 36, wide = 0.039},
    mine = {much = 0.5, ways = 18, wide = 0.039},
    crackle = {much = 0.35, cloud = 0.45}, twinkle = {much = 0.15, cloud = 0.45}, salute = {much = 0.9, cloud = 0.45},
}
smoke.USUAL_M, smoke.POWER, smoke.LEAST, smoke.MOST = 60, 1.3, 0.08, 1.4     -- a burst of this radius leaves 1
-- The most opaque at the beginning: the pattern, the trace of the rocket, a cloud after a pattern, one alone.
smoke.PATTERN, smoke.TRACE, smoke.CLOUD, smoke.BANG = 0.34, 0.30, 0.17, 0.20
-- Along any line of sight all of it together covers no more than this.
smoke.VEIL = 0.45
-- What is seen at once at most, in the full and in the light variant.
smoke.FULL = {patterns = 40, traces = 36, clouds = 44}
smoke.LIGHT = {patterns = 18, traces = 14, clouds = 22}
-- Seconds since the burst: the pattern goes out and the cloud comes in, both are gone.
smoke.FADES, smoke.GONE, smoke.COMES, smoke.FULL_S = 6, 10, 5, 9
smoke.STAYS = {12, 20}                   -- a small and a large one
smoke.LAST_S, smoke.LAST_FROM = 40, 210  -- the largest ones at the end of the show stay longest
smoke.SHORTER = {1, 0.75, 0.55, 0.4}     -- when there is much in the air, a new one is shorter
-- The wind goes away from the square along Masarykova (cm/s), near the ground less than high up (m).
smoke.WIND = {x = 0.218, y = 0.976, low = 60, high = 210, at = 250}
smoke.RISES, smoke.SLOWS_S = 12, 1.2     -- the smoke first moves as the stars do
smoke.SECTIONS, smoke.PIECES = 3, 2      -- of a pattern in time; how many pieces each has
smoke.SURELY = 0.2                       -- a burst is free again so long after its end, whatever the frames are
smoke.STEPS = 6                          -- of a trace of a rocket
smoke.FROM = 0.14                        -- no trace in the very middle, where all would be over each other

-- What is left of the bursts high up: large soft clouds behind the stars, more and more of them as the
-- show goes on. Each takes over the smoke of one burst and goes with the wind until it is gone.
smoke.BANK = {
    full = 12, light = 7,        -- at once
    pieces = 3, fewer = 2,       -- pictures in each, in the full and the light variant
    lives = 46, comes = 10,      -- seconds; how long it takes to come
    after = {4, 16},             -- it comes out of a burst so many seconds after it
    much = 0.20, veil = 1.00,    -- of one picture in the finale; of all of them in one line of sight
    least = 0.12,                -- how much of the finale has to be in the air before there is any
    memory = 40,                 -- what was shot so many seconds ago counts for a third
    wide = {85, 0.60}, most = 160, grows = 1.6,    -- m: radius, more with the size of the burst; at the end times
    along = {-105, 25}, across = 75,    -- m: where it begins from the burst, along the wind and across it
    above = 0.80, lifts = 90,    -- over the middle of the burst by a part of its size; cm/s
}

local function limit(value, low, high) return math.max(low, math.min(high, value)) end
function smoke.ease(value) value = limit(value, 0, 1) return value * value * (3 - 2 * value) end

-- How much a burst of ``size`` m leaves.
function smoke.much(kind, size)
    local own = smoke.KINDS[kind]
    return own and limit(own.much * (size / smoke.USUAL_M) ^ smoke.POWER, smoke.LEAST, smoke.MOST) or 0
end

-- Where the wind has it after ``age`` s, ``high`` m above the ground; at first it goes as ``start`` (cm/s).
function smoke.drift(age, high, start)
    if age <= 0 then return 0, 0, 0 end
    local wind, slow = smoke.WIND, smoke.SLOWS_S * (1 - math.exp(-age / smoke.SLOWS_S))
    local speed = wind.low + (wind.high - wind.low) * limit(high / wind.at, 0, 1)
    local function way(x, first) return x * age + ((first or 0) - x) * slow end
    return way(wind.x * speed, start and start.x), way(wind.y * speed, start and start.y), way(smoke.RISES, start and start.z)
end

-- What every shot of ``list`` leaves. ``rise`` and ``ends`` tell how long a shot flies and how long its
-- stars are there, ``stock`` how many bursts of a kind there are, ``flat`` whether the kind picks any.
-- The largest come first; who finds no place even when shorter leaves no such part. Worked out from the
-- list alone, so it is the same for all. The second answer is how many models are needed.
function smoke.plan(list, caps, rise, ends, stock, flat)
    local STEP, used, plan, needs = 0.25, {patterns = {}, traces = {}, clouds = {}}, {}, {}
    local function fits(what, from, to)
        for n = math.floor(from / STEP), math.floor(to / STEP) do if (used[what][n] or 0) >= caps[what] then return false end end
        for n = math.floor(from / STEP), math.floor(to / STEP) do used[what][n] = (used[what][n] or 0) + 1 end
        return true
    end
    -- Which of the bursts in the stock it will be: their stars differ a little, and so does their smoke.
    local numbers, free = {}, {}
    for index, shot in ipairs(list) do
        if smoke.KINDS[shot.kind] then
            local mine = free[shot.kind] or {}
            free[shot.kind] = mine
            local open, oldest = {}, 1
            for number = 1, stock(shot.kind) do
                if (mine[number] or -1) < shot.at - smoke.SURELY then open[#open + 1] = number end
                if (mine[number] or -1) < (mine[oldest] or -1) then oldest = number end
            end
            local number = open[flat(shot.kind) and index * 5 % math.max(1, #open) + 1 or 1] or oldest
            mine[number], numbers[index] = shot.at + ends(shot.kind), number
        end
    end
    local order = {}
    for index, shot in ipairs(list) do if smoke.KINDS[shot.kind] then order[#order + 1] = index end end
    local function weight(index) return smoke.much(list[index].kind, list[index].size) * list[index].size end
    table.sort(order, function(a, b) local x, y = weight(a), weight(b) if x ~= y then return x > y end return a < b end)
    for _, index in ipairs(order) do
        local shot, one = list[index], {clouds = {}, number = numbers[index]}
        local own, large = smoke.KINDS[shot.kind], limit(shot.size / 90, 0, 1)
        one.much, one.ends = smoke.much(shot.kind, shot.size), 0
        for _, part in ipairs(smoke.SHORTER) do
            if own.ways and not one.pattern and fits("patterns", shot.at, shot.at + smoke.GONE * part) then
                one.pattern, one.model = part, "mist " .. shot.kind .. " " .. numbers[index]
            end
            if shot.high > 0 and not one.trace and fits("traces", shot.at - rise(shot), shot.at + smoke.GONE * part) then one.trace = part end
        end
        local stays = smoke.STAYS[1] + (smoke.STAYS[2] - smoke.STAYS[1]) * large
        if shot.kind == "giant" and shot.at >= smoke.LAST_FROM then stays = smoke.LAST_S end
        for number = 1, own.ways and shot.size > 50 and 2 or 1 do
            local comes = own.ways and smoke.COMES * (one.pattern or smoke.SHORTER[#smoke.SHORTER]) or 0
            for _, part in ipairs(smoke.SHORTER) do
                if not one.clouds[number] and stays * part > comes + 3 and fits("clouds", shot.at + comes, shot.at + stays * part) then
                    one.clouds[number] = {comes = comes, full = own.ways and comes * smoke.FULL_S / smoke.COMES or 0.6, stays = stays * part}
                    one.ends = math.max(one.ends, stays * part)
                end
            end
        end
        one.ends = math.max(one.ends, smoke.GONE * math.max(one.pattern or 0, one.trace or 0))
        plan[index] = one
    end
    -- How many of each are there at once.
    local function count(model, from, to)
        needs[model] = needs[model] or {}
        table.insert(needs[model], {from, to})
    end
    for index, one in pairs(plan) do
        local shot = list[index]
        if one.pattern then count(one.model, shot.at, shot.at + smoke.GONE * one.pattern) end
        if one.trace then count("wake", shot.at - rise(shot), shot.at + smoke.GONE * one.trace) end
        for _, cloud in pairs(one.clouds) do count("smoke", shot.at + cloud.comes, shot.at + cloud.stays) end
    end
    local models = {}
    for model, times in pairs(needs) do
        local most = 0
        for _, a in ipairs(times) do
            local together = 0
            for _, b in ipairs(times) do if b[1] <= a[1] + 0.3 and b[2] > a[1] - 0.3 then together = together + 1 end end
            most = math.max(most, together)
        end
        models[#models + 1] = {model, most}
    end
    table.sort(models, function(a, b) return a[1] < b[1] end)
    return plan, models
end

-- How opaque the section of the pattern is through which the stars flew from ``from`` to ``to`` (s), at ``age``.
function smoke.pattern(one, age, from, to)
    local ramp = smoke.ease((age - from) / (to - from + 0.5))
    return smoke.PATTERN * one.much * ramp / smoke.grown(age) ^ 2 * (1 - smoke.ease((age / one.pattern - smoke.FADES) / (smoke.GONE - smoke.FADES)))
end
-- The pattern spreads a little too.
function smoke.grown(age) return 1 + 0.022 * math.max(0, age - 1) end

-- The trace of a rocket: when it has passed the end of a step (part of its flight), and how it looks then.
function smoke.passed(step) return 1 - (1 - step / smoke.STEPS) ^ (1 / 1.8) end
function smoke.girth(size, left) return (50 + 1.7 * size) * (1 + 0.22 * left) end
function smoke.trace(one, step, left, rise)
    local since = left - smoke.passed(step) * rise
    if since <= 0 then return 0 end
    local age = left - rise
    return smoke.TRACE * math.min(1, one.much + 0.1) * smoke.ease(since / 0.3) / (1 + 0.22 * left)
        * (1 - smoke.ease((math.max(0, age) / one.trace - smoke.FADES * 0.6) / (smoke.GONE - smoke.FADES * 0.6)))
end

-- A cloud: its radius (cm) and how opaque it is.
function smoke.cloud(one, number, kind, size, age)
    local cloud, own = one.clouds[number], smoke.KINDS[kind]
    if not cloud or age < cloud.comes or age > cloud.stays then return nil end
    local spread = 1 + 1.1 * (1 - math.exp(-(age - cloud.comes) / 9))
    local first = size * 100 * (own.cloud or 0.62)
    local fades = 1 - smoke.ease((age - cloud.full) / (cloud.stays - cloud.full))
    return first * spread, (own.cloud and smoke.BANG or smoke.CLOUD) * math.min(1.2, one.much) * smoke.ease((age - cloud.comes) / (cloud.full - cloud.comes)) / spread ^ 2 * fades
end

-- How much smoke of the show is in the air at ``t``; the whole number is only compared.
local function air(list, t)
    local sum = 0
    for _, shot in ipairs(list) do
        local age = t - shot.at
        if age > 0 then sum = sum + smoke.much(shot.kind, shot.size) * math.exp(-age / smoke.BANK.memory) end
    end
    return sum
end

-- The large clouds of a show which is over at ``over`` (s): which burst each comes from, when and for how long.
function smoke.bank(list, light, over)
    local own, clouds, taken = smoke.BANK, {}, {}
    local many, most = light and own.light or own.full, 0
    for t = 0, over do most = math.max(most, air(list, t)) end
    local step = own.lives / many
    for number = 1, math.floor((over + own.after[2]) / step) do
        local t, best = number * step, nil
        for index, shot in ipairs(list) do
            local age = t - shot.at
            if age >= own.after[1] and age <= own.after[2] and shot.high > 0 and not taken[index] and smoke.much(shot.kind, shot.size) > 0 then
                if not best or shot.size > list[best].size then best = index end
            end
        end
        local level = air(list, math.min(t, over)) / most
        if best and level > own.least then
            taken[best] = true
            local along = own.along[1] + (own.along[2] - own.along[1]) * (number * 0.618 % 1)
            local across = own.across * (2 * (number * 0.382 % 1 + number * 0.5 % 1) % 2 - 1)
            clouds[#clouds + 1] = {x = smoke.WIND.x * along - smoke.WIND.y * across, y = smoke.WIND.y * along + smoke.WIND.x * across, shot = best, from = t, lives = math.min(own.lives, over + smoke.LAST_S - t), level = level,
                place = (number - 1) % many + 1, wide = math.min(own.most, own.wide[1] + own.wide[2] * list[best].size)}
        end
    end
    return clouds
end

-- A large cloud at ``t``: its radius (cm) and how opaque each of its pictures is.
function smoke.large(cloud, t)
    local own, age = smoke.BANK, t - cloud.from
    if age <= 0 or age >= cloud.lives then return nil end
    local part = age / cloud.lives
    local come = math.min(own.comes, cloud.lives / 3)
    return cloud.wide * 100 * (1 + (own.grows - 1) * part), own.much * cloud.level * smoke.ease(age / come) * (1 - smoke.ease((age - come) / (cloud.lives - come)))
end

-- Directions and widths in which clouds are seen; how much one has to give up so that nowhere is more
-- than VEIL: all that touch it are taken together.
function smoke.share(list, one, veil)
    veil = veil or smoke.VEIL
    local all = 0
    for _, other in ipairs(list) do
        local near = one.wide + other.wide
        if (one.x - other.x) ^ 2 + (one.y - other.y) ^ 2 + (one.z - other.z) ^ 2 < near * near then all = all + other.much end
    end
    return all > veil and veil / all or 1
end

return smoke
