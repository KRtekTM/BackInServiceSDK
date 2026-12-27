-- What flies out of the boxes. There are a few courses of the show; the rest is
-- drawn by lot from the moment of the launch, which the whole room knows, so every
-- show is another one and all players see the same.
local show = {}

-- Seconds from the first shot and metres. _analysis/build_fireworks.py makes a sound
-- for every course from these lines, so it has to be run again after a change here.
-- ``at`` is the moment of the burst; ``box`` is the one it is shot from, ``aside``
-- and ``ahead`` move the burst away from the place straight above, ``size`` is its
-- radius. Shots with the same ``tone`` have the same colors, ``loose`` ones may
-- become another kind that sounds alike.
show.COURSES = {
    -- Course 1
    {
        {kind = "mine", at = 0.05, box = 1, high = 0, aside = 0, ahead = 0, size = 17, tone = "gold"},
        {kind = "mine", at = 0.35, box = 4, high = 0, aside = 0, ahead = 0, size = 17, tone = "gold"},
        {kind = "chrysanthemum", at = 1.50, box = 1, high = 60, aside = -3, ahead = 0, size = 22, tone = "a"},
        {kind = "peony", at = 2.50, box = 4, high = 66, aside = 13, ahead = 3, size = 19, tone = "b", loose = 1},
        {kind = "peony", at = 3.05, box = 2, high = 60, aside = -14, ahead = 0, size = 18, tone = "c", loose = 1},
        {kind = "palm", at = 4.00, box = 5, high = 70, aside = 0, ahead = 0, size = 25, tone = "gold"},
        {kind = "ring", at = 5.00, box = 3, high = 60, aside = -14, ahead = 4, size = 17, tone = "d", loose = 1},
        {kind = "ring", at = 5.35, box = 3, high = 64, aside = 14, ahead = -4, size = 17, tone = "c", loose = 1},
        {kind = "crackle", at = 6.15, box = 2, high = 54, aside = -9, ahead = 0, size = 17, tone = "gold"},
        {kind = "crackle", at = 6.50, box = 2, high = 58, aside = 9, ahead = 0, size = 17, tone = "white"},
        {kind = "peony", at = 7.60, box = 1, high = 40, aside = -18, ahead = 0, size = 11, tone = "a"},
        {kind = "peony", at = 7.75, box = 1, high = 46, aside = -9, ahead = 0, size = 11, tone = "e"},
        {kind = "peony", at = 7.90, box = 1, high = 49, aside = 0, ahead = 0, size = 11, tone = "b"},
        {kind = "peony", at = 8.05, box = 1, high = 46, aside = 9, ahead = 0, size = 11, tone = "e"},
        {kind = "peony", at = 8.20, box = 1, high = 40, aside = 18, ahead = 0, size = 11, tone = "a"},
        {kind = "bangers", at = 8.70, box = 6, high = 0, aside = 0, ahead = 0, size = 2, tone = "white"},
        {kind = "chrysanthemum", at = 9.10, box = 5, high = 76, aside = 0, ahead = 0, size = 25, tone = "d"},
        {kind = "peony", at = 10.20, box = 4, high = 52, aside = -16, ahead = 0, size = 15, tone = "a"},
        {kind = "peony", at = 10.45, box = 4, high = 54, aside = 16, ahead = 0, size = 15, tone = "e"},
        {kind = "crackle", at = 10.75, box = 2, high = 58, aside = 0, ahead = 3, size = 17, tone = "gold"},
        {kind = "salute", at = 11.05, box = 5, high = 30, aside = -9, ahead = 0, size = 8, tone = "white"},
        {kind = "salute", at = 11.20, box = 5, high = 32, aside = 9, ahead = 0, size = 8, tone = "white"},
        {kind = "willow", at = 11.45, box = 5, high = 78, aside = -13, ahead = 0, size = 28, tone = "gold"},
        {kind = "willow", at = 11.70, box = 5, high = 84, aside = 13, ahead = 0, size = 30, tone = "gold"},
    },
    -- Course 2
    {
        {kind = "mine", at = 0.05, box = 4, high = 0, aside = 0, ahead = 0, size = 17, tone = "a"},
        {kind = "mine", at = 0.30, box = 1, high = 0, aside = 0, ahead = 0, size = 17, tone = "gold"},
        {kind = "mine", at = 0.55, box = 2, high = 0, aside = 0, ahead = 0, size = 17, tone = "a"},
        {kind = "peony", at = 1.60, box = 2, high = 56, aside = -12, ahead = 0, size = 18, tone = "a", loose = 1},
        {kind = "peony", at = 1.95, box = 2, high = 60, aside = 12, ahead = 0, size = 18, tone = "b", loose = 1},
        {kind = "chrysanthemum", at = 2.95, box = 5, high = 74, aside = 0, ahead = 0, size = 24, tone = "c"},
        {kind = "ring", at = 3.95, box = 3, high = 58, aside = -5, ahead = 0, size = 16, tone = "d"},
        {kind = "ring", at = 4.10, box = 3, high = 62, aside = 5, ahead = 0, size = 18, tone = "e"},
        {kind = "crackle", at = 4.95, box = 2, high = 54, aside = 10, ahead = 0, size = 17, tone = "gold"},
        {kind = "crackle", at = 5.25, box = 2, high = 58, aside = -10, ahead = 0, size = 17, tone = "gold"},
        {kind = "peony", at = 6.30, box = 4, high = 40, aside = -18, ahead = 0, size = 11, tone = "b"},
        {kind = "peony", at = 6.40, box = 4, high = 40, aside = 18, ahead = 0, size = 11, tone = "b"},
        {kind = "peony", at = 6.65, box = 4, high = 46, aside = -9, ahead = 0, size = 11, tone = "d"},
        {kind = "peony", at = 6.75, box = 4, high = 46, aside = 9, ahead = 0, size = 11, tone = "d"},
        {kind = "peony", at = 7.05, box = 4, high = 50, aside = 0, ahead = 0, size = 13, tone = "a"},
        {kind = "bangers", at = 7.30, box = 6, high = 0, aside = 0, ahead = 0, size = 2, tone = "white"},
        {kind = "palm", at = 8.10, box = 5, high = 68, aside = -14, ahead = 0, size = 23, tone = "gold"},
        {kind = "palm", at = 8.50, box = 5, high = 70, aside = 14, ahead = 0, size = 23, tone = "gold"},
        {kind = "chrysanthemum", at = 9.60, box = 1, high = 72, aside = 0, ahead = 0, size = 23, tone = "e"},
        {kind = "peony", at = 10.25, box = 1, high = 50, aside = -17, ahead = 0, size = 15, tone = "b"},
        {kind = "peony", at = 10.45, box = 1, high = 52, aside = 17, ahead = 0, size = 15, tone = "d"},
        {kind = "crackle", at = 10.80, box = 2, high = 56, aside = 0, ahead = 3, size = 17, tone = "white"},
        {kind = "salute", at = 11.00, box = 5, high = 30, aside = -9, ahead = 0, size = 8, tone = "white"},
        {kind = "salute", at = 11.12, box = 5, high = 33, aside = 0, ahead = 0, size = 8, tone = "white"},
        {kind = "salute", at = 11.24, box = 5, high = 30, aside = 9, ahead = 0, size = 8, tone = "white"},
        {kind = "willow", at = 11.50, box = 5, high = 86, aside = 0, ahead = 0, size = 31, tone = "gold"},
        {kind = "chrysanthemum", at = 11.75, box = 4, high = 58, aside = -16, ahead = 0, size = 18, tone = "a"},
        {kind = "chrysanthemum", at = 11.90, box = 4, high = 58, aside = 16, ahead = 0, size = 18, tone = "a"},
    },
    -- Course 3
    {
        {kind = "mine", at = 0.05, box = 2, high = 0, aside = 0, ahead = 0, size = 17, tone = "gold"},
        {kind = "mine", at = 0.80, box = 4, high = 0, aside = 0, ahead = 0, size = 17, tone = "b"},
        {kind = "palm", at = 1.55, box = 5, high = 66, aside = 0, ahead = 0, size = 24, tone = "gold"},
        {kind = "peony", at = 2.60, box = 3, high = 62, aside = 14, ahead = 0, size = 18, tone = "a", loose = 1},
        {kind = "peony", at = 3.00, box = 3, high = 60, aside = -14, ahead = 0, size = 18, tone = "b", loose = 1},
        {kind = "peony", at = 3.60, box = 3, high = 70, aside = 0, ahead = 0, size = 20, tone = "c", loose = 1},
        {kind = "willow", at = 4.60, box = 5, high = 80, aside = 0, ahead = 0, size = 28, tone = "gold"},
        {kind = "peony", at = 6.00, box = 1, high = 40, aside = 18, ahead = 0, size = 11, tone = "d"},
        {kind = "peony", at = 6.15, box = 1, high = 46, aside = 9, ahead = 0, size = 11, tone = "e"},
        {kind = "peony", at = 6.30, box = 1, high = 49, aside = 0, ahead = 0, size = 11, tone = "a"},
        {kind = "peony", at = 6.45, box = 1, high = 46, aside = -9, ahead = 0, size = 11, tone = "e"},
        {kind = "peony", at = 6.60, box = 1, high = 40, aside = -18, ahead = 0, size = 11, tone = "d"},
        {kind = "ring", at = 7.50, box = 4, high = 62, aside = -13, ahead = 0, size = 17, tone = "c", loose = 1},
        {kind = "ring", at = 7.75, box = 4, high = 62, aside = 13, ahead = 0, size = 17, tone = "b", loose = 1},
        {kind = "crackle", at = 8.35, box = 2, high = 54, aside = -11, ahead = 0, size = 16, tone = "gold"},
        {kind = "crackle", at = 8.70, box = 2, high = 56, aside = 11, ahead = 0, size = 16, tone = "white"},
        {kind = "bangers", at = 9.10, box = 6, high = 0, aside = 0, ahead = 0, size = 2, tone = "white"},
        {kind = "chrysanthemum", at = 9.70, box = 5, high = 72, aside = -12, ahead = 0, size = 21, tone = "a"},
        {kind = "chrysanthemum", at = 9.95, box = 5, high = 72, aside = 12, ahead = 0, size = 21, tone = "d"},
        {kind = "peony", at = 10.60, box = 4, high = 52, aside = 0, ahead = 0, size = 16, tone = "e"},
        {kind = "salute", at = 11.00, box = 5, high = 31, aside = -8, ahead = 0, size = 8, tone = "white"},
        {kind = "salute", at = 11.12, box = 5, high = 31, aside = 8, ahead = 0, size = 8, tone = "white"},
        {kind = "willow", at = 11.40, box = 5, high = 80, aside = -14, ahead = 0, size = 28, tone = "gold"},
        {kind = "willow", at = 11.60, box = 5, high = 82, aside = 14, ahead = 0, size = 28, tone = "gold"},
        {kind = "palm", at = 11.85, box = 5, high = 62, aside = 0, ahead = 0, size = 21, tone = "gold"},
    },
}
show.LOOSE = {peony = true, ring = true, dahlia = true}
local LOOSE = {"peony", "ring", "dahlia"}

-- Colors that go together, as pairs: the stars begin in the first and go out in the
-- second one.
local HARMONIES = {
    {{"red", "gold"}, {"teal", "silver"}, {"violet", "pink"}, {"blue", "silver"}, {"green", "lemon"}},
    {{"violet", "silver"}, {"pink", "gold"}, {"blue", "teal"}, {"red", "amber"}, {"lemon", "silver"}},
    {{"green", "silver"}, {"red", "pink"}, {"amber", "gold"}, {"teal", "blue"}, {"pink", "silver"}},
    {{"blue", "pink"}, {"silver", "blue"}, {"violet", "pink"}, {"teal", "silver"}, {"lemon", "amber"}},
    {{"amber", "silver"}, {"red", "gold"}, {"green", "lemon"}, {"blue", "silver"}, {"pink", "violet"}},
    {{"red", "silver"}, {"silver", "red"}, {"blue", "silver"}, {"red", "gold"}, {"blue", "violet"}},
}
local GOLD = {{"gold", "amber"}, {"gold", "amber"}, {"lemon", "amber"}, {"silver", "gold"}, {"amber", "red"}}

-- The same numbers in every game: whole numbers only until the last division.
local function lot(seed)
    local state = math.floor(seed) % 2147483647
    if state == 0 then state = 1 end
    local function draw()
        state = state * 48271 % 2147483647
        return state / 2147483647
    end
    for _ = 1, 8 do draw() end
    return draw, function(count) return math.min(count, 1 + math.floor(draw() * count)) end
end

-- The shots of the show that was launched at ``start`` (ms in the time of the room)
-- and the number of its course.
function show.make(start)
    local draw, one_of = lot(start)
    local course = one_of(#show.COURSES)
    local tones, left = {}, {}
    for index, pair in ipairs(HARMONIES[one_of(#HARMONIES)]) do left[index] = pair end
    for _, tone in ipairs({"a", "b", "c", "d", "e"}) do tones[tone] = table.remove(left, one_of(#left)) end
    tones.white = {"silver", "silver"}
    local mirror = draw() < 0.5 and -1 or 1
    local shots = {}
    for index, plan in ipairs(show.COURSES[course]) do
        local pair = tones[plan.tone] or GOLD[one_of(#GOLD)]
        local kind, loose = plan.kind, one_of(#LOOSE)
        if plan.loose then kind = LOOSE[loose] end
        local high, aside, ahead, size = draw(), draw(), draw(), draw()
        if plan.high > 0 then
            high = plan.high + 5 * high - 2.5
            aside = mirror * plan.aside * (0.9 + 0.2 * aside) + 3 * ahead - 1.5
            ahead = plan.ahead + 6 * ahead - 3
            -- Trees and roofs: nothing flies too far from the boxes.
            local room = math.max(0, high * 0.5 - math.abs(ahead))
            aside = math.max(-room, math.min(room, aside))
        else
            high, aside, ahead = 0, 0, 0
        end
        shots[index] = {kind = kind, at = plan.at, box = plan.box, high = high, aside = aside, ahead = ahead,
            size = plan.size * (0.92 + 0.18 * size), color = pair[1], into = pair[2]}
    end
    return shots, course
end

return show
