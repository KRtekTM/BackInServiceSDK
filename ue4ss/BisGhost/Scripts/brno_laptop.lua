-- The black laptop on the knees of KRtekTM in the trolleybus. He plays Vlak on it, in
-- color and by himself: the levels and the solutions are by Miroslav Nemecek, the
-- author of the game. The place in the game follows from the clock of the room, so
-- everybody sees the same.
local ue = require("ghost_unreal")
local can = require("ghost_can")
local vlak = require("ghost_vlak")
local levels = require("ghost_vlak_levels")
local solutions = require("brno_vlak_solutions")
local laptop = {}

local TILES = "vlak-barevny.png"    -- the original colors, four times larger
laptop.light = 0.55
local MATERIAL = "/Engine/EngineMaterials/Widget3DPassThrough_Opaque.Widget3DPassThrough_Opaque"
local TILE, COLUMNS, LETTERS_ROW = 64, 20, 11
local WIDTH, HEIGHT = 1280, 832
local ATLAS_W, ATLAS_H = 1280, 768
local STEP_S = vlak.TICK_MS * vlak.TICKS_PER_STEP / 1000
local START_S, DONE_S = 2.5, 3.5                 -- he looks at the level first, then the gate opens
local SEEN_CM, EVERY_MS, RETRY_MS = 900, 100, 3000
local FONT = {}
for index, letter in ipairs({"0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "Ú", "R", "O", "V", "E", "Ň", "Z", "B", "Ý", "Á"}) do FONT[letter] = index - 1 end
local actor, screen, drawn, game, number, due, retry, whole

function laptop.reset() actor, screen, drawn, game, number, due, retry = nil, nil, {}, nil, nil, 0, 0 end

local function length(index) return START_S + #solutions[index] * STEP_S + DONE_S end

-- The level, how many moves are done in it and for how long it has been solved.
function laptop.at(seconds)
    if not whole then
        whole = 0
        for index = 1, #solutions do whole = whole + length(index) end
    end
    local t = seconds % whole
    for index = 1, #solutions do
        local long = length(index)
        if t < long then
            local moves = math.max(0, math.min(#solutions[index], math.floor((t - START_S) / STEP_S)))
            return index, moves, t - START_S - #solutions[index] * STEP_S
        end
        t = t - long
    end
    return 1, 0, -1
end

-- While he talks the game waits for him; who has not asked him still sees the clock of the room. Out
-- of sight it goes back to that clock. Returns the seconds of the game he sees.
local late, waits = 0, nil
function laptop.pause(seconds, asked, far)
    if far then late, waits = 0, nil
    elseif asked then waits = waits or seconds - late
    elseif waits then late, waits = seconds - waits, nil end
    return waits or seconds - late
end

-- What he plays: the solution, the seconds since the gate opened and the length of a move.
function laptop.play(seconds)
    local level, _, over = laptop.at(seconds)
    return solutions[level], over + #solutions[level] * STEP_S, STEP_S
end

local function text(cells, x, words)
    for letter in words:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        if FONT[letter] then cells[x] = FONT[letter] end
        x = x + 1
    end
end

local function make(world, folder, model)
    local library, parent = ue.object("/Script/Engine.Default__KismetRenderingLibrary"), ue.object(MATERIAL)
    local atlas = can.picture(world, folder .. TILES)
    if not library or not parent or not atlas then return false end
    local plan = dofile(folder .. "notebook.lua")
    local made, component = model("notebook", plan.parts)
    if not made then return false end
    local target = ue.result(library, "CreateRenderTarget2D", world, WIDTH, HEIGHT, 3, {R = 0, G = 0, B = 0, A = 1}, false, false)
    if not ue.valid(target) then ue.destroy(made) return false end
    local vertices, normals = {}, {}
    for index, p in ipairs(plan.screen) do vertices[index], normals[index] = {X = p[1], Y = p[2], Z = p[3]}, {X = -1, Y = 0, Z = 0} end
    local section = #plan.parts
    ue.call(component, "CreateMeshSection_LinearColor", section, vertices, {0, 1, 2, 0, 2, 3, 0, 2, 1, 0, 3, 2}, normals,
        {{X = 0, Y = 0}, {X = 1, Y = 0}, {X = 1, Y = 1}, {X = 0, Y = 1}}, {}, {}, {}, {}, {}, false, false)
    local look = ue.result(component, "CreateDynamicMaterialInstance", section, parent, FName("None"))
    if not ue.valid(look) then ue.destroy(made) return false end
    ue.call(look, "SetTextureParameterValue", FName("SlateUI"), target)
    local l = laptop.light
    ue.call(look, "SetVectorParameterValue", FName("TintColorAndOpacity"), {R = l, G = l, B = l, A = 1})
    -- Held by something, or the engine throws it away.
    ue.call(look, "SetTextureParameterValue", FName("BisAtlas"), atlas)
    actor, screen, drawn = made, {library = library, target = target, atlas = atlas}, {}
    return true
end

-- Only what differs from the last picture is drawn.
local function draw(world, shown, level, left)
    local cells, list = {}, {}
    text(cells, 6, "ÚROVEŇ " .. level)
    text(cells, 24, "ZBÝVÁ " .. left)
    for index = 1, #shown do
        if drawn[index] ~= shown[index] then
            drawn[index] = shown[index]
            local at, from = index - 1, shown[index]
            list[#list + 1] = {at % COLUMNS * TILE, at // COLUMNS * TILE, TILE, from % COLUMNS * TILE, from // COLUMNS * TILE}
        end
    end
    for x = 0, WIDTH // 32 - 1 do
        local letter = cells[x] or -1
        if drawn["t" .. x] ~= letter then
            drawn["t" .. x] = letter
            list[#list + 1] = {x * 32, HEIGHT - TILE, 32, letter >= 0 and letter * 32 or 1248, letter >= 0 and LETTERS_ROW * TILE or 448}
        end
    end
    if #list == 0 then return end
    local canvas, size, back = {}, {}, {}
    if not ue.call(screen.library, "BeginDrawCanvasToRenderTarget", world, screen.target, canvas, size, back) then return end
    local surface = canvas.Canvas or canvas
    for _, item in ipairs(list) do
        ue.call(surface, "K2_DrawTexture", screen.atlas, {X = item[1], Y = item[2]}, {X = item[3], Y = TILE},
            {X = item[4] / ATLAS_W, Y = item[5] / ATLAS_H}, {X = item[3] / ATLAS_W, Y = TILE / ATLAS_H}, {R = 1, G = 1, B = 1, A = 1}, 0, 0, {X = 0, Y = 0})
    end
    ue.call(screen.library, "EndDrawCanvasToRenderTarget", world, back.Context or back)
end

-- ``desk`` is {point, rotation}: where it lies on his thighs.
function laptop.tick(world, folder, model, desk, eye, seconds, now)
    if now < due or not desk then return end
    due = now + EVERY_MS
    if actor and not ue.valid(actor) then laptop.reset() end
    if not actor then
        if now < retry then return end
        retry = now + RETRY_MS
        if not make(world, folder, model) then return end
        ue.call(actor, "K2_SetActorLocationAndRotation", {X = desk.point.x, Y = desk.point.y, Z = desk.point.z}, desk.rotation, false, {}, true)
    end
    local dx, dy = eye.x - desk.point.x, eye.y - desk.point.y
    if dx * dx + dy * dy > SEEN_CM * SEEN_CM then return end
    local level, moves, solved = laptop.at(seconds)
    if level ~= number then game, number = nil, level end
    game = vlak.follow(game, levels[level], solutions[level]:sub(1, moves))
    local ticks = math.floor(seconds * 1000 / vlak.TICK_MS)
    -- The gate opens when the last thing is loaded.
    if game.left == 0 and not game.opened then game.opened = ticks end
    draw(world, vlak.picture(game, ticks, game.opened or ticks), level, game.left)
end

function laptop.state() return string.format("laptop %s level %s", tostring(actor ~= nil), tostring(number)) end

-- The pieces belong to the square, which clears them itself.
function laptop.release() laptop.reset() end

laptop.reset()
return laptop
