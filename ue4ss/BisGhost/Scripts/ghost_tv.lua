local motion = require("ghost_motion")
local ue = require("ghost_unreal")
local can = require("ghost_can")
local widget = require("ghost_widget")
local vlak = require("ghost_vlak")
local levels = require("ghost_vlak_levels")
local tv = {}

-- The old television behind the ticket office of Dejvicka plays Vlak. Who stands
-- at it on foot drives with the numeric keyboard, which the game itself uses
-- only in the cab. The whole room sees one game: the SDK passes on its level and
-- moves, see tv_room.py.
local MAP = "Metromap_03_23"
local ACTOR = "/Game/GEN3/MAP/Metromap_03_23.Metromap_03_23:PersistentLevel.StaticMeshActor_83103"
local MESH = "SM_Television"
-- The tube in the axes of the television, whose front is +X. The outline goes from
-- the top down: height and half of the width there, measured from a picture.
local OUTLINE = {{39.9, 0}, {39.8, 3.7}, {39.4, 9.6}, {39.0, 12.0}, {38.5, 13.0}, {38.0, 13.65}, {37.0, 14.25}, {35.6, 14.7},
    {33.2, 15.3}, {29.0, 15.5}, {26.3, 15.3}, {24.4, 14.9}, {22.9, 14.45}, {22.0, 13.75}, {21.0, 12.9}, {20.0, 10.8}, {19.0, 6.5}, {18.1, 0}}
local TUBE = {x = 14, bulge = 2.8, mask = 12.5, z = 28.97, width = 15.5, height = 10.9, larger = 1.015}
local RINGS = 8
-- The picture is bent like on a real tube, BARREL is also in build_vlak.py.
-- It sits a little higher, players look at the television from above.
local BARREL, BEND = 0.955, 0.11
local TALLER, HIGHER = 1.07, 0.06
local MATERIAL = "/Engine/EngineMaterials/Widget3DPassThrough.Widget3DPassThrough"
-- Full light would be glaring in the dim room. The phosphor of a black and white
-- tube shines a little blue, the pictures themselves are gray.
local LIGHT = {R = 0.13, G = 0.145, B = 0.165, A = 1}
local NEAR_CM, DRAW_CM = 260, 3000
-- The weak signal: the picture waves and hops, the grain moves a little slower.
-- Only for those who can see it.
local SNOW_CM, SNOW_MS, WAVE_MS = 800, 70, 30
local STRIP = 24                     -- so many points of the screen move together
local TILE, COLUMNS, ATLAS_W, ATLAS_H = 16, 20, 320, 192
local WIDTH, HEIGHT = 320, 208       -- the board and one line of text below it
-- The same under the glass: three times larger, with a dark margin around.
local SCREEN_W, SCREEN_H, MARGIN_X, MARGIN_Y, RIM = 1104, 720, 72, 48, 24
local FONT = {}
for index, letter in ipairs({"0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "Ú", "R", "O", "V", "E", "Ň", "Z", "B", "Ý", "Á"}) do
    FONT[letter] = index - 1
end
local WAYS = {NumPadEight = "U", NumPadFour = "L", NumPadSix = "R", NumPadTwo = "D"}
local OTHERS = {"NumPadFive", "NumPadNine", "NumPadThree", "NumPadZero"}
local HINT = "Vlak: 8 4 6 2 řídí, 5 znovu, 9 a 3 mění úroveň, 0 vypne"
local DONE_TICKS, TOLD_MS, YIELD_MS = 12, 12000, 1500
local KEYS = {}
-- ``mine`` says that this player drives, ``taken`` since when and ``changed``
-- when anything last moved.
local game, level, run, mine, taken, changed, ticks, since, next_tick, queue, last_level
local actor, place, next_find, next_make, screen, drawn, hint, told_since

function tv.reset()
    widget.remove(hint)
    game, level, run, mine, taken, changed, ticks, since, next_tick, queue = nil, 0, 0, false, 0, 0, 0, 0, 0, {}
    actor, place, next_find, next_make, screen, drawn, hint = nil, nil, 0, 0, nil, {}, nil
    told_since, tv.hint_retry = nil, 0
    last_level = last_level or 1
end

function tv.release()
    if screen then ue.destroy(screen.actor) end
    tv.reset()
end

local function pressed(context, name)
    KEYS[name] = KEYS[name] or {KeyName = FName(name)}
    return ue.result(context, "WasInputKeyJustPressed", KEYS[name]) == true
end

local function find(now)
    if ue.valid(actor) then return actor end
    actor = nil
    if now < next_find then return nil end
    next_find = now + 5000
    local found = ue.object(ACTOR)
    -- Another version of the game can have something else under the name.
    if found and ue.name(ue.get(ue.get(found, "StaticMeshComponent"), "StaticMesh")) == MESH then actor, place = found, ue.xyz_of(found) end
    return actor
end

local function take(now)
    if not mine then taken = now end
    mine, changed = true, now
end

local function start(number, now)
    take(now)
    level, run = number, math.max(run + 1, os.time() * 1000)
    game = number > 0 and vlak.start(levels[number]) or nil
    if number > 0 then last_level = number end
    since, queue = ticks, {}
end

local function drive(context, now)
    local way
    for name, letter in pairs(WAYS) do if pressed(context, name) then way = letter end end
    local other
    for _, name in ipairs(OTHERS) do if pressed(context, name) then other = name end end
    if not way and not other then return end
    if not game then
        if other ~= "NumPadZero" then start(last_level, now) end
        return
    end
    if other == "NumPadZero" then
        start(0, now)
    elseif other then
        local by = other == "NumPadNine" and 1 or other == "NumPadThree" and -1 or 0
        start((level - 1 + by) % #levels + 1, now)
    elseif game.state == "crash" then
        if ticks - since > 2 then start(level, now) end
    elseif game.state == "done" then
        -- Who drove has gone, otherwise the next level would start by itself.
        if not mine then start(level % #levels + 1, now) end
    else
        take(now)
        -- Two turns ahead, the newer ones win.
        if #queue == 2 then table.remove(queue, 1) end
        queue[#queue + 1] = way
    end
end

-- What the others play, unless this player has just taken over.
local function follow(told, player_id, now)
    if type(told) ~= "table" then
        -- An idle television goes off for everybody.
        if not mine or now - changed > 180000 then game, level, mine = nil, 0, false end
        return
    end
    if told.by == player_id and mine then return end
    if mine and now - taken < YIELD_MS then return end
    mine, queue = false, {}
    local map = levels[told.level]
    if not map or type(told.moves) ~= "string" then game, level, run = nil, 0, told.run or run return end
    if run ~= told.run or level ~= told.level then game = nil end
    local before = game and game.state .. (game.left > 0 and "+" or "")
    game = vlak.follow(game, map, told.moves)
    level, run = told.level, told.run
    if before ~= game.state .. (game.left > 0 and "+" or "") then since = ticks end
end

local function advance(now)
    if now < next_tick then return end
    next_tick = now - next_tick > 1000 and now + vlak.TICK_MS or next_tick + vlak.TICK_MS
    ticks = ticks + 1
    if not game or not mine then return end
    if game.state == "done" then
        if ticks - since >= DONE_TICKS then start(level % #levels + 1, now) end
        return
    end
    if ticks % vlak.TICKS_PER_STEP ~= 0 or game.state == "crash" then return end
    local way = table.remove(queue, 1) or game.state == "go" and game.facing
    if not way then return end
    local left, state = game.left, game.state
    vlak.step(game, way)
    changed = now
    if game.left == 0 and left > 0 or game.state ~= state and game.state ~= "go" then since = ticks end
end

-- The face of the tube: rings of its outline, bulged to stay just before the glass.
function tv.face()
    local around, middle = {}, TUBE.z
    for _, point in ipairs(OUTLINE) do around[#around + 1] = {-point[2], point[1]} end
    for index = #OUTLINE - 1, 2, -1 do around[#around + 1] = {OUTLINE[index][2], OUTLINE[index][1]} end
    local vertices, normals, uvs, triangles = {}, {}, {}, {}
    local function add(y, z, rim, x)
        local u, v = -y / TUBE.width, (middle - z) / TUBE.height
        local bend = BARREL + BEND * (u * u + v * v)
        vertices[#vertices + 1] = {X = x or TUBE.x + TUBE.bulge * math.max(0, 1 - u * u) * (1 - (v < 0 and 0.5 or 1) * math.min(1, v ^ 8)), Y = y, Z = z}
        normals[#normals + 1] = {X = 1, Y = 0, Z = 0}
        -- The rim is as dark as the corner of the margin.
        uvs[#uvs + 1] = rim and {X = 0.01, Y = 0.01} or {X = 0.5 + u * bend * (0.5 - MARGIN_X / SCREEN_W), 
            Y = math.max(0, math.min(1, 0.5 + (v * bend * TALLER + HIGHER) * (0.5 - MARGIN_Y / SCREEN_H)))}
    end
    local function both(a, b, c)
        for _, corner in ipairs({a, b, c, a, c, b}) do triangles[#triangles + 1] = corner end
    end
    add(0, middle)
    local count = #around
    -- The last two are the rim, which goes back to the mask, so the white tube is not seen from a side.
    for ring = 1, RINGS + 2 do
        local part = math.min(1, ring / RINGS) * TUBE.larger
        for index, point in ipairs(around) do
            add(point[1] * part, middle + (point[2] - middle) * part, ring > RINGS, ring > RINGS + 1 and TUBE.mask or nil)
            local here, following = (ring - 1) * count + index, (ring - 1) * count + index % count + 1
            if ring == 1 then
                both(0, here, following)
            else
                both(here - count, here, following)
                both(here - count, following, following - count)
            end
        end
    end
    return vertices, triangles, normals, uvs
end

local function make(world, body, tiles, now)
    if now < next_make then return end
    next_make = now + 2000
    local library = ue.object("/Script/Engine.Default__KismetRenderingLibrary")
    local kind = ue.object("/Script/ProceduralMeshComponent.ProceduralMeshComponent")
    local parent = ue.object(MATERIAL)
    local function picture(name) return can.picture(world, (tiles:gsub("[^/]+$", name))) end
    local atlas, glass, snow = can.picture(world, tiles), picture("glass.png"), picture("snow.png")
    if not library or not kind or not parent or not atlas or not glass or not snow then return end
    local black = {R = 0, G = 0, B = 0, A = 1}
    local board = ue.result(library, "CreateRenderTarget2D", world, WIDTH, HEIGHT, 3, black, false, false)
    local target = ue.result(library, "CreateRenderTarget2D", world, SCREEN_W, SCREEN_H, 3, black, false, false)
    local place = {point = motion.point(ue.result(body, "K2_GetActorLocation")), rotation = motion.rotation(ue.result(body, "K2_GetActorRotation"))}
    if not ue.valid(board) or not ue.valid(target) or not place.point or not place.rotation then return end
    local made = ue.spawn(world, "StaticMeshActor", place)
    if not made then return end
    local component = ue.result(made, "AddComponentByClass", kind, false, ue.IDENTITY, false)
    local vertices, triangles, normals, uvs = tv.face()
    if not ue.valid(component) or not ue.call(component, "CreateMeshSection_LinearColor", 0, vertices, triangles,
        normals, uvs, {}, {}, {}, {}, {}, false, false) then
        ue.destroy(made)
        return
    end
    ue.call(component, "SetCollisionEnabled", 0)
    ue.call(component, "SetCastShadow", false)
    local paint = ue.result(component, "CreateDynamicMaterialInstance", 0, parent, FName("None"))
    ue.call(paint, "SetTextureParameterValue", FName("SlateUI"), target)
    ue.call(paint, "SetVectorParameterValue", FName("TintColorAndOpacity"), LIGHT)
    -- The rest has to be held by something, or the engine throws it away.
    for name, texture in pairs({BisAtlas = atlas, BisGlass = glass, BisSnow = snow, BisBoard = board}) do
        ue.call(paint, "SetTextureParameterValue", FName(name), texture)
    end
    screen, drawn = {actor = made, target = target, board = board, atlas = atlas, glass = glass, snow = snow, next_snow = 0, next_wave = 0, library = library}, {}
end

local function text(cells, row_x, words)
    local x = row_x
    for letter in words:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        if FONT[letter] then cells[x] = FONT[letter] end
        x = x + 1
    end
end

local OPAQUE, TRANSLUCENT = 0, 2

local function paint(world, target, pictures)
    local canvas, size, back = {}, {}, {}
    if not ue.call(screen.library, "BeginDrawCanvasToRenderTarget", world, target, canvas, size, back) then return false end
    local surface = canvas.Canvas or canvas
    pictures(function(texture, x, y, width, height, from, part, blend)
        ue.call(surface, "K2_DrawTexture", texture, {X = x, Y = y}, {X = width, Y = height}, from, part,
            {R = 1, G = 1, B = 1, A = 1}, blend, 0, {X = 0, Y = 0})
    end)
    return ue.call(screen.library, "EndDrawCanvasToRenderTarget", world, back.Context or back)
end

-- How far the lines at ``y`` (0 to 1) are from their place, in points of the screen.
function tv.sway(y, now)
    local t = now / 1000
    -- Slow swelling, so it is not the same all the time.
    local strength = 0.65 + 0.35 * math.sin(t * 0.7)
    return strength * (3.5 * math.sin(y * 7 + t * 2.3) + 1.2 * math.sin(y * 23 - t * 5.9)) + math.sin(t * 1.3)
end

-- The whole picture trembles a little and now and then it hops up and settles.
function tv.hop(now)
    local t = now / 1000
    local since_hop = t % 19 % 11
    return math.sin(t * 5.3) + 0.6 * math.sin(t * 13.7) - 8 * math.exp(-since_hop * 7) * math.cos(since_hop * 16)
end

-- Only what differs from the last picture is drawn on the board.
local function draw(world, now, distance)
    local shown = vlak.picture(game, ticks, since)
    local cells = {}
    text(cells, 11, "ÚROVEŇ " .. level)
    text(cells, 21, "ZBÝVÁ " .. game.left)
    local list = {}
    for index = 1, #shown do
        if drawn[index] ~= shown[index] then
            local at = index - 1
            list[#list + 1] = {at % COLUMNS * TILE, at // COLUMNS * TILE, TILE, shown[index] % COLUMNS * TILE, shown[index] // COLUMNS * TILE}
        end
    end
    for x = 0, WIDTH // 8 - 1 do
        local letter = cells[x] or -1
        -- An empty place is the right half of the picture of nothing.
        if drawn["t" .. x] ~= letter then
            list[#list + 1] = {x * 8, HEIGHT - TILE, 8, letter >= 0 and letter * 8 or 312, letter >= 0 and 176 or 112}
        end
    end
    local snowing = distance < SNOW_CM ^ 2 and now >= screen.next_wave
    if #list == 0 and not snowing then return end
    if #list > 0 and not paint(world, screen.board, function(put)
        for _, item in ipairs(list) do
            put(screen.atlas, item[1], item[2], item[3], TILE,
                {X = item[4] / ATLAS_W, Y = item[5] / ATLAS_H}, {X = item[3] / ATLAS_W, Y = TILE / ATLAS_H}, OPAQUE)
        end
    end) then return end
    screen.next_wave = now + WAVE_MS
    if now >= screen.next_snow then
        screen.next_snow = now + SNOW_MS
        screen.snows = {{X = math.random(), Y = math.random(0, 239) / 240}, {X = math.random(), Y = math.random(0, 239) / 240}}
        screen.slip = math.random(-3, 3)
    end
    local from, whole = {X = 0, Y = 0}, {X = 1, Y = 1}
    local wide, high = SCREEN_W - 2 * MARGIN_X, SCREEN_H - 2 * MARGIN_Y
    -- A band wanders down the picture where the lines do not hold their place.
    local band = 60
    local top, hop = now // 9 % (high * 2), tv.hop(now)
    ue.call(screen.library, "ClearRenderTarget2D", world, screen.target, {R = 0, G = 0, B = 0, A = 1})
    paint(world, screen.target, function(put)
        for y = 0, high - STRIP, STRIP do
            local slip = tv.sway(y / high, now) + (y >= top and y < top + band and screen.slip or 0)
            put(screen.board, MARGIN_X + slip, MARGIN_Y + y + hop, wide, STRIP, {X = 0, Y = y / high}, {X = 1, Y = STRIP / high}, OPAQUE)
        end
        if top + band <= high then
            put(screen.snow, 0, MARGIN_Y + top, SCREEN_W, band, screen.snows[1], {X = 1, Y = band / SCREEN_H}, TRANSLUCENT)
        end
        -- Not in the corner, which colors the rim of the tube.
        put(screen.snow, RIM, RIM, SCREEN_W - 2 * RIM, SCREEN_H - 2 * RIM, screen.snows[2],
            {X = 1 - 2 * RIM / SCREEN_W, Y = 1 - 2 * RIM / SCREEN_H}, TRANSLUCENT)
        put(screen.glass, 0, 0, SCREEN_W, SCREEN_H, from, whole, TRANSLUCENT)
    end)
    for index = 1, #shown do drawn[index] = shown[index] end
    for x = 0, WIDTH // 8 - 1 do drawn["t" .. x] = cells[x] or -1 end
end

local function advise(world, near, now)
    if hint and not widget.valid(hint) then hint = nil end
    -- The keys are told to everybody who comes, then the text does not disturb.
    told_since = near and game and (told_since or now) or nil
    if not told_since or now - told_since > TOLD_MS then
        if hint then widget.show(hint, false) end
    elseif hint then
        widget.show(hint, true)
    elseif now >= tv.hint_retry then
        tv.hint_retry = now + 1000
        hint = widget.create(world, HINT, {size = 12, order = 5, alignment = {X = 0.5, Y = 1}, anchor = {X = 0.5, Y = 0.97}, centered = true})
    end
end

function tv.tick(world, map, context, payload, point, now)
    local body = map == MAP and type(payload.tv_tiles) == "string" and find(now)
    if not body then
        if screen or game or hint then tv.release() end
        return
    end
    local told = type(payload.tv) == "table" and payload.tv.world_id == map and payload.tv or nil
    if type(payload.room) == "table" then follow(told, payload.player_id, now) end
    local distance = motion.distance_squared(place, point)
    local pawn = ue.get(context, "Pawn")
    local near = distance < NEAR_CM ^ 2 and ue.valid(pawn) and not ue.valid(ue.get(pawn, "Loco"))
        and ue.get(context, "bShowMouseCursor") ~= true
    -- Another player who is just driving is not disturbed.
    if near and (mine or not told or told.busy ~= true or told.level == 0) then drive(context, now) end
    advance(now)
    if screen and not ue.valid(screen.actor) then screen = nil end
    if game and distance < DRAW_CM ^ 2 then
        if not screen then make(world, body, payload.tv_tiles, now) end
        if screen then draw(world, now, distance) end
    elseif screen then
        ue.destroy(screen.actor)
        screen, drawn = nil, {}
    end
    advise(world, near, now)
end

-- For the SDK: the game this player drives.
function tv.export()
    if not mine or run == 0 then return "" end
    return string.format(',"tv":{"level":%d,"run":%d,"moves":"%s"}', level, run, game and game.moves or "")
end

tv.reset()
return tv
