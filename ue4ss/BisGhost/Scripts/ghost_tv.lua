local motion = require("ghost_motion")
local ue = require("ghost_unreal")
local can = require("ghost_can")
local widget = require("ghost_widget")
local vlak = require("ghost_vlak")
local levels = require("ghost_vlak_levels")
local tv = {}

-- Televisions that play Vlak: the old wooden one behind the ticket office of
-- Dejvicka, which is otherwise off, and the WESLA monitors on the platforms, which
-- can be switched from the camera to the game and back. Who stands at one on foot
-- drives with the numeric keyboard, which the game itself uses only in the cab.
-- Everybody in the room sees the same: the SDK passes on the level and moves of
-- every television, see tv_room.py.
local MAP = "Metromap_03_23"
local MESH, MONITOR = "SM_Television", "MALO_props_V2_CCTV"
-- What a monitor shows by itself: all of them one picture, of the camera nearest to the player.
local CAMERA = "/Game/GEN2/stanice/malo_props/NewTextureRenderTarget2D_Mat.NewTextureRenderTarget2D_Mat"
local LEVEL = "/Temp/Game/GEN3/MAP/levels/%s_LevelInstance_%s_1.%s:PersistentLevel.StaticMeshActor_"
local SETS = {{id = "dejvicka", path = "/Game/GEN3/MAP/Metromap_03_23.Metromap_03_23:PersistentLevel.StaticMeshActor_83103",
    point = {x = 122031, y = -154842, z = 8396}}}
local function monitors(id, start, list)
    for index, item in ipairs(list) do
        SETS[#SETS + 1] = {id = id .. "_" .. index, monitor = true, path = (item[5] or start) .. item[1], point = {x = item[2], y = item[3], z = item[4]}}
    end
end
local function station(name, code, list) monitors(name:lower(), LEVEL:format(name, code, name), list) end
monitors("dejv", "/Game/GEN3/MAP/Metromap_03_23.Metromap_03_23:PersistentLevel.StaticMeshActor_", {{"42", 122428, -143822, 7963},
    {"259", 123662, -154610, 7982, "/Game/GEN3/MAP/levels/DEJV_OBRATISTE.DEJV_OBRATISTE:PersistentLevel.StaticMeshActor_"}})
monitors("malo", "/Temp/Game/GEN3/STANICE/MALO/MALO_LevelInstance_1393b2d3e191d524_1.MALO:PersistentLevel.StaticMeshActor_UAID_244BFE80535D612802_",
    {{"1318147842", 13603, -21114, 2534}, {"1318207925", 2764, -19905, 2534}})
station("STARO", "b1fee3d76761224f", {{"15", -51458, 49384, 2539}, {"97", -57971, 58236, 2539}})
station("MUSTEK", "1c794d068cd6e7b8", {{"15", -126737, 111499, 3468}, {"97", -117280, 106020, 3468}, {"163", -121941, 108805, 3356}})
station("MUZEUM", "43397dc414e39afa", {{"15", -165850, 156109, 4809}, {"97", -175876, 160665, 4809}})
station("NAM_MIRU", "4b4cd40ad1be5329", {{"15", -236048, 222800, 6969}, {"97", -238194, 233578, 6969}})
station("JZP2", "19f4f9c9b52a8d51", {{"15", -211726, 330033, 9308}, {"97", -212864, 319102, 9308}})
station("FLORA", "cd34a82c94e0fc43", {{"15", -209623, 436564, 12444}, {"97", -208959, 425595, 12444}})
station("ZELIVSKEHO", "5275eb10fb3b4846", {{"15", -223325, 545781, 10597}, {"97", -216825, 536897, 10597}})
station("STRASNICKA", "cf0e8735eaa6800f", {{"UAID_244BFE80535DA18D02_1406169314", -297008, 665140, 9318},
    {"UAID_244BFE80535DAD8D02_1947231873", -289188, 656984, 9413}})
station("SKALKA", "54b5894c99cda146", {{"UAID_244BFE80535D388F02_1436223401", -366147, 806572, 9329},
    {"UAID_244BFE80535D388F02_1436231408", -366633, 817715, 9233}})
tv.sets = SETS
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
local MONITOR_LIGHT = {R = 0.11, G = 0.123, B = 0.14, A = 1}
-- A monitor hangs above the platform. Nobody is told about it before looking at it.
local NEAR_CM, MONITOR_CM, DRAW_CM, EYES_CM, LOOKING = 260, 330, 3000, 77, 0.85
-- The weak signal: the picture waves and hops, the grain moves a little slower.
-- Only for those who can see it.
local SNOW_CM, SNOW_MS, WAVE_MS = 800, 70, 30
local STRIP = 24                     -- so many points of the screen move together
local TILE, COLUMNS, ATLAS_W, ATLAS_H = 16, 20, 320, 192
local WIDTH, HEIGHT = 320, 208       -- the board and one line of text below it
-- The same under the glass: larger, with a dark margin around.
local SCREEN_W, SCREEN_H, MARGIN_X, MARGIN_Y, RIM = 1104, 720, 72, 48, 24
local FONT = {}
for index, letter in ipairs({"0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "Ú", "R", "O", "V", "E", "Ň", "Z", "B", "Ý", "Á"}) do
    FONT[letter] = index - 1
end
local WAYS = {NumPadEight = "U", NumPadFour = "L", NumPadSix = "R", NumPadTwo = "D"}
local OTHERS = {"NumPadFive", "NumPadNine", "NumPadThree", "NumPadZero"}
local HINT = "Vlak: 8 4 6 2 řídí, 5 znovu, 9 a 3 mění úroveň, 0 "
local OFFER = "Numerická 5 přepne televizi na jiný kanál"
local DONE_TICKS, TOLD_MS, YIELD_MS = 12, 12000, 1500
local TUNING_MS = 450                -- only grain before another channel comes in
local KEYS = {}
-- Every television has its own game. ``mine`` says that this player drives, ``taken``
-- since when and ``changed`` when anything last moved, ``tuned`` when it came on.
local states, set, state, playing, last_level
local actor, next_find, next_make, screen, drawn, hint, said, told_since

local function darken()
    if not screen then return end
    if screen.monitor then
        -- Back to the camera, unless the station has been unloaded meanwhile.
        local camera = ue.object(CAMERA)
        if ue.valid(screen.component) and camera then ue.call(screen.component, "SetMaterial", 0, camera) end
    else
        ue.destroy(screen.actor)
    end
    screen, drawn = nil, {}
end

function tv.reset()
    widget.remove(hint)
    states, set, state, playing = {}, nil, nil, nil
    actor, next_find, next_make, screen, drawn, hint = nil, 0, 0, nil, {}, nil
    said, told_since, tv.hint_retry = nil, nil, 0
    last_level = last_level or 1
end

function tv.release()
    darken()
    tv.reset()
end

local function pressed(context, name)
    KEYS[name] = KEYS[name] or {KeyName = FName(name)}
    return ue.result(context, "WasInputKeyJustPressed", KEYS[name]) == true
end

-- Only the nearest one matters, the others are too far to be seen or driven.
local function choose(point)
    local best, distance
    for _, item in ipairs(SETS) do
        local far = motion.distance_squared(item.point, point)
        if not best or far < distance then best, distance = item, far end
    end
    if best ~= set then
        darken()
        set, actor, next_find, next_make, said, told_since = best, nil, 0, 0, nil, nil
        states[set.id] = states[set.id] or {id = set.id, level = 0, run = 0, mine = false, taken = 0, changed = 0, ticks = 0, since = 0, next_tick = 0, tuned = 0, queue = {}}
        state = states[set.id]
    end
    return distance
end

local function find(now)
    if ue.valid(actor) then return actor end
    actor = nil
    if now < next_find then return nil end
    next_find = now + 5000
    local found = ue.object(set.path)
    -- Another version of the game can have something else under the name.
    local mesh = found and ue.name(ue.get(ue.get(found, "StaticMeshComponent"), "StaticMesh"))
    if mesh and mesh == (set.monitor and MONITOR or MESH) then actor = found end
    return actor
end

local function take(now)
    if not state.mine then state.taken = now end
    state.mine, state.changed, playing = true, now, state
end

local function start(number, now)
    take(now)
    state.level, state.run = number, math.max(state.run + 1, os.time() * 1000)
    state.game = number > 0 and vlak.start(levels[number]) or nil
    if number > 0 then last_level = number end
    state.since, state.queue = state.ticks, {}
end

local function drive(context, now)
    local way
    for name, letter in pairs(WAYS) do if pressed(context, name) then way = letter end end
    local other
    for _, name in ipairs(OTHERS) do if pressed(context, name) then other = name end end
    if not way and not other then return end
    if not state.game then
        -- A monitor is in the way of those who only pass by, so it has one key.
        if other == "NumPadFive" or not set.monitor and other ~= "NumPadZero" then start(last_level, now) end
        return
    end
    if other == "NumPadZero" then
        start(0, now)
    elseif other then
        local by = other == "NumPadNine" and 1 or other == "NumPadThree" and -1 or 0
        start((state.level - 1 + by) % #levels + 1, now)
    elseif state.game.state == "crash" then
        if state.ticks - state.since > 2 then start(state.level, now) end
    elseif state.game.state == "done" then
        -- Who drove has gone, otherwise the next level would start by itself.
        if not state.mine then start(state.level % #levels + 1, now) end
    else
        take(now)
        -- Two turns ahead, the newer ones win.
        if #state.queue == 2 then table.remove(state.queue, 1) end
        state.queue[#state.queue + 1] = way
    end
end

-- What the others play, unless this player has just taken over.
local function follow(told, player_id, now)
    if type(told) ~= "table" then
        -- An idle television goes off for everybody.
        if not state.mine or now - state.changed > 180000 then state.game, state.level, state.mine = nil, 0, false end
        return
    end
    if told.by == player_id and state.mine then return end
    if state.mine and now - state.taken < YIELD_MS then return end
    state.mine, state.queue = false, {}
    local map = levels[told.level]
    if not map or type(told.moves) ~= "string" then state.game, state.level, state.run = nil, 0, told.run or state.run return end
    if state.run ~= told.run or state.level ~= told.level then state.game = nil end
    local before = state.game and state.game.state .. (state.game.left > 0 and "+" or "")
    state.game = vlak.follow(state.game, map, told.moves)
    state.level, state.run = told.level, told.run
    if before ~= state.game.state .. (state.game.left > 0 and "+" or "") then state.since = state.ticks end
end

local function advance(now)
    if now < state.next_tick then return end
    state.next_tick = now - state.next_tick > 1000 and now + vlak.TICK_MS or state.next_tick + vlak.TICK_MS
    state.ticks = state.ticks + 1
    if not state.game or not state.mine then return end
    if state.game.state == "done" then
        if state.ticks - state.since >= DONE_TICKS then start(state.level % #levels + 1, now) end
        return
    end
    if state.ticks % vlak.TICKS_PER_STEP ~= 0 or state.game.state == "crash" then return end
    local way = table.remove(state.queue, 1) or state.game.state == "go" and state.game.facing
    if not way then return end
    local left, before = state.game.left, state.game.state
    vlak.step(state.game, way)
    state.changed = now
    if state.game.left == 0 and left > 0 or state.game.state ~= before and state.game.state ~= "go" then state.since = state.ticks end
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
    if not ue.valid(board) or not ue.valid(target) then return end
    local made, component
    if set.monitor then
        component = ue.get(body, "StaticMeshComponent")
        if not ue.valid(component) then return end
    else
        local place = {point = motion.point(ue.result(body, "K2_GetActorLocation")), rotation = motion.rotation(ue.result(body, "K2_GetActorRotation"))}
        made = place.point and place.rotation and ue.spawn(world, "StaticMeshActor", place)
        if not made then return end
        component = ue.result(made, "AddComponentByClass", kind, false, ue.IDENTITY, false)
        local vertices, triangles, normals, uvs = tv.face()
        if not ue.valid(component) or not ue.call(component, "CreateMeshSection_LinearColor", 0, vertices, triangles,
            normals, uvs, {}, {}, {}, {}, {}, false, false) then
            ue.destroy(made)
            return
        end
        ue.call(component, "SetCollisionEnabled", 0)
        ue.call(component, "SetCastShadow", false)
    end
    -- The first material of a monitor is its screen.
    local paint = ue.result(component, "CreateDynamicMaterialInstance", 0, parent, FName("None"))
    ue.call(paint, "SetTextureParameterValue", FName("SlateUI"), target)
    ue.call(paint, "SetVectorParameterValue", FName("TintColorAndOpacity"), set.monitor and MONITOR_LIGHT or LIGHT)
    -- The rest has to be held by something, or the engine throws it away.
    for name, texture in pairs({BisAtlas = atlas, BisGlass = glass, BisSnow = snow, BisBoard = board}) do
        ue.call(paint, "SetTextureParameterValue", FName(name), texture)
    end
    screen, drawn = {actor = made, component = component, monitor = set.monitor, target = target, board = board, atlas = atlas, glass = glass, snow = snow,
        next_snow = 0, next_wave = 0, library = library}, {}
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
    local shown = vlak.picture(state.game, state.ticks, state.since)
    local cells = {}
    text(cells, 11, "ÚROVEŇ " .. state.level)
    text(cells, 21, "ZBÝVÁ " .. state.game.left)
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
    local whole = {X = 1, Y = 1}
    -- The screen of a monitor shows everything from the right to the left.
    local left, across = screen.monitor and 1 or 0, screen.monitor and -1 or 1
    local margin = screen.monitor and 44 or MARGIN_X
    local wide, high = SCREEN_W - 2 * margin, SCREEN_H - 2 * MARGIN_Y
    -- A band wanders down the picture where the lines do not hold their place.
    local band = 60
    local top, hop = now // 9 % (high * 2), tv.hop(now)
    ue.call(screen.library, "ClearRenderTarget2D", world, screen.target, {R = 0, G = 0, B = 0, A = 1})
    paint(world, screen.target, function(put)
        if now - state.tuned < TUNING_MS then
            for _ = 1, 8 do put(screen.snow, 0, 0, SCREEN_W, SCREEN_H, {X = math.random(), Y = math.random(0, 239) / 240}, whole, TRANSLUCENT) end
            put(screen.glass, 0, 0, SCREEN_W, SCREEN_H, {X = left, Y = 0}, {X = across, Y = 1}, TRANSLUCENT)
            return
        end
        for y = 0, high - STRIP, STRIP do
            local slip = tv.sway(y / high, now) + (y >= top and y < top + band and screen.slip or 0)
            put(screen.board, margin + slip, MARGIN_Y + y + hop, wide, STRIP, {X = left, Y = y / high}, {X = across, Y = STRIP / high}, OPAQUE)
        end
        if top + band <= high then
            put(screen.snow, 0, MARGIN_Y + top, SCREEN_W, band, screen.snows[1], {X = 1, Y = band / SCREEN_H}, TRANSLUCENT)
        end
        -- Not in the corner, which colors the rim of the tube.
        put(screen.snow, RIM, RIM, SCREEN_W - 2 * RIM, SCREEN_H - 2 * RIM, screen.snows[2],
            {X = 1 - 2 * RIM / SCREEN_W, Y = 1 - 2 * RIM / SCREEN_H}, TRANSLUCENT)
        put(screen.glass, 0, 0, SCREEN_W, SCREEN_H, {X = left, Y = 0}, {X = across, Y = 1}, TRANSLUCENT)
    end)
    for index = 1, #shown do drawn[index] = shown[index] end
    for x = 0, WIDTH // 8 - 1 do drawn["t" .. x] = cells[x] or -1 end
end

local function advise(world, near, looking, now)
    if hint and not widget.valid(hint) then hint = nil end
    local text = near and (state.game and HINT .. (set.monitor and "přepne zpátky na kameru" or "vypne") or set.monitor and OFFER) or nil
    -- The keys are told to everybody who comes, then the text does not disturb.
    if text ~= said and (text ~= OFFER or looking) then said, told_since = text, now end
    if not text or text ~= said or now - told_since > TOLD_MS or text == OFFER and not looking then
        if hint then widget.show(hint, false) end
    elseif hint then
        widget.set_text(hint, text)
        widget.show(hint, true)
    elseif now >= tv.hint_retry then
        tv.hint_retry = now + 1000
        hint = widget.create(world, text, {size = 12, order = 5, alignment = {X = 0.5, Y = 1}, anchor = {X = 0.5, Y = 0.97}, centered = true})
    end
end

-- Whether the player's eyes are turned to the television.
local function looks(context, point)
    local rotation = motion.rotation(ue.result(context, "GetControlRotation"))
    if not rotation then return false end
    local pitch, yaw = math.rad(rotation.pitch), math.rad(rotation.yaw)
    local x, y, z = set.point.x - point.x, set.point.y - point.y, set.point.z - point.z - EYES_CM
    local along = x * math.cos(pitch) * math.cos(yaw) + y * math.cos(pitch) * math.sin(yaw) + z * math.sin(pitch)
    return along > LOOKING * math.sqrt(x * x + y * y + z * z)
end

-- ``busy`` says that the numeric keyboard belongs to the map just now.
function tv.tick(world, map, context, payload, point, now, busy)
    if map ~= MAP or type(payload.tv_tiles) ~= "string" then
        if state then tv.release() end
        return
    end
    local distance = choose(point)
    local told
    for _, item in ipairs(type(payload.tv) == "table" and payload.tv or {}) do
        if item.set == set.id and item.world_id == map then told = item end
    end
    follow(told, payload.player_id, now)
    if screen and not ue.valid(screen.component) then darken() end
    local body = distance < DRAW_CM ^ 2 and find(now)
    if not body then
        darken()
        advise(world, false, false, now)
        return
    end
    local pawn = ue.get(context, "Pawn")
    local near = distance < (set.monitor and MONITOR_CM or NEAR_CM) ^ 2 and ue.valid(pawn) and not ue.valid(ue.get(pawn, "Loco"))
        and ue.get(context, "bShowMouseCursor") ~= true
    -- Another player who is just driving is not disturbed.
    if near and not busy and (state.mine or not told or told.busy ~= true or told.level == 0) then drive(context, now) end
    advance(now)
    if state.game and not state.on then state.tuned = now end
    state.on = state.game ~= nil
    if state.game then
        if not screen then make(world, body, payload.tv_tiles, now) end
        if screen then draw(world, now, distance) end
    else
        darken()
    end
    advise(world, near, near and set.monitor and looks(context, point), now)
end

-- For the SDK: the game this player drives.
function tv.export()
    if not playing or not playing.mine or playing.run == 0 then return "" end
    return string.format(',"tv":{"set":"%s","level":%d,"run":%d,"moves":"%s"}', playing.id, playing.level, playing.run, playing.game and playing.game.moves or "")
end

tv.reset()
return tv
