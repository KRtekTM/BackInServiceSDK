-- The letters BRNO: red and white stay equally long, the way between them is even, both in time
-- and on the screen, and red is red. What is seen is worked out with the film curve of the engine
-- (its default numbers); in the game it gave the right colours for eight pictures at EXPOSURE.
local scripts = assert(arg[1]):match("^(.*[/\\])")
package.path = scripts .. "?.lua;" .. package.path
StaticFindObject = function() return nil end
FName = function(name) return name end
local ue = require("ghost_unreal")
ue.valid = function(one) return type(one) == "table" end
local letters = require("brno_letters")

-- The parts of twelve hours: how long each stays or takes.
local STEP = 0.02
local kinds, longs = {red = {}, white = {}, up = {}, down = {}}, {}
local before, slope, kind, from = letters.whiteness(0), nil, "red", 0
for n = 1, 43200 / STEP do
    local value = letters.whiteness(n * STEP)
    local change = (value - before) / STEP
    assert(value >= 0 and value <= 1 and math.abs(change) <= 1 / 2.95, "a jump")
    local now = value == 0 and "red" or value == 1 and "white" or change > 0 and "up" or "down"
    if now ~= kind then
        table.insert(kinds[kind], n * STEP - from)
        kind, from, slope = now, n * STEP, nil
    elseif now == "up" or now == "down" then
        assert(not slope or math.abs(change - slope) < 1e-6, "the pace changes on the way")
        slope = change
    end
    before = value
end
local function sum(list) local all, low, high = 0, 1e9, 0 for _, v in ipairs(list) do all, low, high = all + v, math.min(low, v), math.max(high, v) end return all, low, high end
for name, range in pairs({red = {6, 12}, white = {6, 12}, up = {3, 7}, down = {3, 7}}) do
    local all, low, high = sum(kinds[name])
    longs[name] = all
    assert(low >= range[1] - 0.05 and high <= range[2] + 0.05, name .. " " .. low .. " to " .. high)
    assert(high - low > (range[2] - range[1]) * 0.9, "not always the same: " .. name)
    print(string.format("%-5s %.1f %% of the time, %.1f to %.1f s, %.1f on average", name, all / 432, low, high, all / #kinds[name]))
end
assert(math.abs(longs.red / longs.white - 1) < 0.05, "one colour stays longer")
assert(letters.whiteness(0) == 0 and letters.whiteness(86399.99) < 0.01 and letters.whiteness(500.5) == letters.whiteness(500.5), "midnight, and the same for all")

-- Uneven frames and a clock that is set now and then: never quicker than half the way in a second.
math.randomseed(7)
local now, clock, last = 0, 5000, letters.follow(5000, 0)
while now < 7200 do
    local dt = math.random() < 0.02 and 0.2 or 0.016 + math.random() * 0.03
    now, clock = now + dt, clock + dt
    if math.random() < 0.001 then clock = clock + math.random(-300, 300) / 10 end
    local value = letters.follow(clock, now)
    assert(math.abs(value - last) <= 0.45 * math.min(0.1, dt) + 1e-9, "a jump")
    last = value
end

-- The film curve.
local function times(m, v)
    return {m[1] * v[1] + m[2] * v[2] + m[3] * v[3], m[4] * v[1] + m[5] * v[2] + m[6] * v[3], m[7] * v[1] + m[8] * v[2] + m[9] * v[3]}
end
local function over(m)
    local a, b, c, d, e, f, g, h, i = table.unpack(m)
    local k = a * (e * i - f * h) - b * (d * i - f * g) + c * (d * h - e * g)
    return {(e * i - f * h) / k, (c * h - b * i) / k, (b * f - c * e) / k, (f * g - d * i) / k, (a * i - c * g) / k, (c * d - a * f) / k, (d * h - e * g) / k, (b * g - a * h) / k, (a * e - b * d) / k}
end
local function chain(a, b)
    local out = {}
    for r = 0, 2 do for c = 1, 3 do out[r * 3 + c] = a[r * 3 + 1] * b[c] + a[r * 3 + 2] * b[3 + c] + a[r * 3 + 3] * b[6 + c] end end
    return out
end
local TO_AP1 = {1.6410233797, -0.3248032942, -0.2364246952, -0.6636628587, 1.6153315917, 0.0167563477, 0.0117218943, -0.0082844420, 0.9883948585}
local TO_AP0 = {1.0498110175, 0, -0.0000974845, -0.4959030231, 1.3733130458, 0.0982400361, 0, 0, 0.9912520182}
local WHITE = {1.01303, 0.00610531, -0.014971, 0.00769823, 0.998165, -0.00503203, -0.00284131, 0.00468516, 0.924507}
local SCREEN = {0.4123908, 0.3575843, 0.1804808, 0.2126390, 0.7151687, 0.0721923, 0.0193308, 0.1191948, 0.9505322}
local WIDE = {0.5441691, 0.2395926, 0.1666943, 0.2394656, 0.7021530, 0.0583814, -0.0023439, 0.0361834, 1.0552183}
local BLUE = {0.9404372683, -0.0183068787, 0.0778696104, 0.0083786969, 0.8286599939, 0.1629613092, 0.0005471261, -0.0008833746, 1.0003362486}
local S1 = chain(TO_AP1, chain(WHITE, SCREEN))
local BACK, A10, A01 = over(S1), chain(TO_AP0, over(TO_AP1)), chain(TO_AP1, over(TO_AP0))
local EXPAND, DO, UNDO = chain(chain(TO_AP1, WIDE), BACK), chain(A01, chain(BLUE, A10)), chain(A01, chain(over(BLUE), A10))
local function light(c) return 0.2722287168 * c[1] + 0.6740817658 * c[2] + 0.0536895174 * c[3] end
local function mix(a, b, part) return {a[1] + (b[1] - a[1]) * part, a[2] + (b[2] - a[2]) * part, a[3] + (b[3] - a[3]) * part} end
local function gray(c, part) local l = light(c) return mix({l, l, l}, c, part) end
local function film(x)
    local ts, ss = 0.45, 0.78
    local bt = 0.18 / ts - 1
    local log10 = function(v) return math.log(v) / math.log(10) end
    local toe = log10(0.18) - 0.5 * math.log((1 + bt) / (1 - bt)) * ts / 0.88
    local straight = 0.45 / 0.88 - toe
    local top, l = 0.26 / 0.88 - straight, log10(math.max(x, 1e-10))
    local low, high, line = 2 * ts / (1 + math.exp(-2 * 0.88 / ts * (l - toe))), 1.04 - 2 * ss / (1 + math.exp(2 * 0.88 / ss * (l - top))), 0.88 * (l + straight)
    low, high = l < toe and low or line, l > top and high or line
    local t = math.max(0, math.min(1, (l - toe) / (top - toe)))
    if top < toe then t = 1 - t end
    return low + (high - low) * (3 - 2 * t) * t * t
end
local function screen(color, exposure)
    local c = times(S1, {color[1] * exposure, color[2] * exposure, color[3] * exposure})
    local l = light(c)
    local far = (c[1] / l - 1) ^ 2 + (c[2] / l - 1) ^ 2 + (c[3] / l - 1) ^ 2
    c = mix(c, times(EXPAND, c), (1 - 2 ^ (-4 * far)) * (1 - 2 ^ (-4 * l * l)))
    c = mix(c, times(DO, c), 0.6)
    local a = times(A10, c)
    for n = 1, 3 do a[n] = math.max(0, a[n]) end
    local r, g, b = a[1], a[2], a[3]
    local most, least = math.max(r, g, b), math.min(r, g, b)
    local full = (most - least) / math.max(most, 1e-2)
    local yc = (r + g + b + 1.75 * math.sqrt(math.max(0, b * (b - g) + g * (g - r) + r * (r - b)))) / 3
    local x = (full - 0.4) / 0.2
    local t = math.max(0, 1 - math.abs(x / 2))
    local gain = 0.05 * (1 + (x > 0 and 1 or x < 0 and -1 or 0) * (1 - t * t)) / 2
    gain = yc <= 2 / 3 * 0.08 and gain or yc >= 0.16 and 0 or gain * (0.08 / yc - 0.5)
    r, g, b = r * (1 + gain), g * (1 + gain), b * (1 + gain)
    local hue = most == least and 0 or math.deg(math.atan(math.sqrt(3) * (g - b), 2 * r - g - b))
    local h = math.max(0, 1 - math.abs(2 * hue / 135))
    h = (h * h * (3 - 2 * h)) ^ 2
    r = r + h * full * (0.03 - r) * 0.18
    c = times(A01, {r, g, b})
    for n = 1, 3 do c[n] = math.max(0, c[n]) end
    c = gray(c, 0.96)
    c = gray({film(c[1]), film(c[2]), film(c[3])}, 0.93)
    for n = 1, 3 do c[n] = math.max(0, c[n]) end
    c = times(BACK, mix(c, times(UNDO, c), 0.6))
    for n = 1, 3 do
        local v = math.max(0, math.min(1, c[n]))
        c[n] = 255 * (v <= 0.0031308 and v * 12.92 or 1.055 * v ^ (1 / 2.4) - 0.055)
    end
    return c
end
local EXPOSURE = {day = 9, night = 8.2}
-- Measured in the game: the old red and white by night.
for _, one in ipairs({{{0.448, 0.014, 0.0084}, {255, 136, 79}}, {{0.406, 0.364, 0.315}, {246, 245, 243}}}) do
    local c = screen(one[1], EXPOSURE.night)
    for n = 1, 3 do assert(math.abs(c[n] - one[2][n]) < 3, "the curve is not that of the game: " .. c[n]) end
end

-- As far apart as the eye sees it (Oklab).
local function lab(c)
    local v = {}
    for n = 1, 3 do local s = c[n] / 255 v[n] = s <= 0.04045 and s / 12.92 or ((s + 0.055) / 1.055) ^ 2.4 end
    local a = times({0.4122214708, 0.5363325363, 0.0514459929, 0.2119034982, 0.6806995451, 0.1073969566, 0.0883024619, 0.2817188376, 0.6299787005}, v)
    return times({0.2104542553, 0.7936177850, -0.0040720468, 1.9779984951, -2.4285922050, 0.4505937099, 0.0259040371, 0.4072426305, -0.4331475}, {a[1] ^ (1 / 3), a[2] ^ (1 / 3), a[3] ^ (1 / 3)})
end
local function apart(a, b) a, b = lab(a), lab(b) return math.sqrt((a[1] - b[1]) ^ 2 + (a[2] - b[2]) ^ 2 + (a[3] - b[3]) ^ 2) end
-- ``sun`` is how much of the light of the day falls on the letters.
local function seen(part, night, sun, exposure)
    local c, cover = letters.skin(part, night)
    local surface, all = letters.surface(part), {}
    for n = 1, 3 do all[n] = c[n] * cover + (1 - cover) * sun * (surface[n] * letters.SUN + letters.SKY) end
    return screen(all, exposure)
end
for _, one in ipairs({{"day", 0, 1}, {"night", 1, 0}}) do
    local name, night, sun = table.unpack(one)
    local list, row = {}, {}
    for step = 0, 10 do
        list[step] = seen(step / 10, night, sun, EXPOSURE[name])
        row[#row + 1] = string.format("%.0f,%.0f,%.0f", table.unpack(list[step]))
    end
    print(name .. " " .. table.concat(row, "  "))
    local all = 0
    for step = 1, 10 do all = all + apart(list[step], list[step - 1]) / 10 end
    for step = 1, 10 do local one_step = apart(list[step], list[step - 1]) / all assert(one_step > 0.8 and one_step < 1.2, "not even on the screen: " .. one_step) end
    -- Still red when the game shows everything by a third brighter, or in the shade.
    for _, more in ipairs({0.75, 1, 1.33}) do
        for _, part in ipairs({sun, sun * 0.5}) do
            local c = seen(0, night, part, EXPOSURE[name] * more)
            assert(c[1] > 190 and c[2] < 60 and c[3] < 60, string.format("%s red is %.0f %.0f %.0f", name, c[1], c[2], c[3]))
        end
    end
    local white = list[10]
    assert(white[1] > white[2] and white[2] > white[3] and white[1] < 245 and white[3] > 195, "a warm white, not of snow")
end
print("BisGhost Brno letters harness passed")
