-- Fanóš and Lojzek, the two pyrotechnicians. They look after the launching place, and when
-- the guitarist sleeps for long they run to the stage, play one of two sketches into his two
-- microphones and run back as soon as he wakes. Fanóš bends down to the one of the guitar,
-- Lojzek turns the arm of the other to himself and before he runs away back again. When and which one says brno_evening.lua, which
-- also plays the recording; the ways and the sentences are in brno_act_plan.lua. Everything
-- follows from the clock of the game, so everybody in a room sees the same.
local ue = require("ghost_unreal")
local lang = require("ghost_lang")
local widget = require("ghost_widget")
local motion = require("ghost_motion")
local people = require("brno_people")
local paint = require("brno_paint")
local plan = require("brno_act_plan")
local bend = require("brno_bend")
local typing = require("brno_typing")
local assets = require("brno_asset")
local easy = require("brno_easy")
local sing = require("brno_sing")
local act = {}

-- Set in the game by the look of them: who they are, how fast the legs of each run by
-- themselves (cm/s), and where on the bones the vest and the
-- helmet sit (cm; x up, y ahead, z to the right hand), how they lean and how wide they are.
act.MEN = {
    {way = "fanos", name = "Fanóš", who = "F", shape = "casual_m_006/casual-m-0006", behind = 0, run = 415, startled = 0.5},
    {way = "lojzek", name = "Lojzek", who = "L", shape = "casual_m_0127/casual-m-0127", up = 1.2, behind = 0.6, run = 549, startled = 1.05},
}
act.vest = {bone = "spine_03", x = 2, y = 1, z = 0, lean = 0, wide = 1}
act.helmet = {bone = "head", x = 11.5, y = 1.5, z = 0, lean = -4, wide = 1}
act.RUN = {speed = 400, pace = 430}      -- what the animation is told, and how fast he is (cm/s)
local PACE, HASTE = 140, 1.33            -- nobody hurries his legs more than a third
local TOP_S = 6                          -- so long before it begins the first is up the steps
local BEND_S, SOON_S, HALF = 0.55, 1.6, 0.3      -- to a microphone; who speaks again soon stays there; how he listens
local REACH_S, TAP_S, TAPPING = 0.6, 0.13, 0.8     -- the hand to the microphone, one tap, and how far down he is for it
local TURN = {reach = 1.3, from = 1.9, to = 3.1, let = 3.6, back_reach = -0.5, back = 0, back_to = 0.75, back_let = 1.0}   -- since the beginning, since the end
local GRIP = 48                          -- cm from the pole, where his hand holds the arm
local HEAD_MOST, HEAD_DEG_S = 55, 150
local FAR_MS = 120
-- The sentences in the plan are what is heard; the subtitles are the same in the language of the player.
for sketch, key in pairs({A = "a", B = "b"}) do
    for index, line in ipairs(plan[sketch].lines) do line.key = "brno.act." .. key .. index end
end
local STEP_CM = 25                       -- between two points of a way
local TURN_DEG_S, MESH_TURN = 240, -90
local NEAR_CM, TAG_UP, HEAR_CM = 2500, 204, 4500
local RETRY_MS = 400
local FAR_CM, LOOK_MS = 4000, 500                -- the microphones are not seen from farther, and how often that is looked at
local men, clothes, retry, caption, said, boom, turned, mics, hidden, looked, tilted

function act.reset()
    widget.remove(caption)
    men, clothes, retry, caption, said, boom, turned = {}, nil, 0, nil, nil, nil, nil
    mics, hidden, looked, tilted = nil, false, 0, false
    sing.reset()
end

local function smooth(k) k = math.max(0, math.min(1, k)) return k * k * (3 - 2 * k) end

-- True while they are heard, so that others are quiet.
function act.speaks(name, since) return name ~= nil and since > -2 and since < plan[name].ends + 2 end

-- Which sentence is said ``since`` seconds after the beginning.
function act.line(name, since)
    for _, line in ipairs(name and plan[name].lines or {}) do
        if since >= line[1] and since < line[2] + 0.4 then return line end
    end
end

-- How far on his way (cm) a man is and how fast he goes there; back is below zero. Both run
-- side by side, one behind the other up the steps, and walk only on the stage.
function act.along(man, pace, name, since)
    local way = plan.ways[man.way]
    if not name then return 0, 0 end
    if name == "S" then return sing.along(man, pace, since) end
    local away = since - plan[name].ends - man.startled
    if away > 0 then
        local at = way.long - away * act.RUN.pace
        return math.max(0, at), at > 0 and -act.RUN.pace or 0
    end
    local up = since + TOP_S - man.behind
    local at = way.top + up * (up < 0 and act.RUN.pace or pace)
    if at <= 0 then return 0, 0 end
    if at >= way.long then return way.long, 0 end
    return at, up < 0 and act.RUN.pace or pace
end

-- How far down to his microphone he wants to be: 1 to speak, less to listen. Fanóš squats
-- down once and stays there until they leave.
function act.down(man, name, since)
    if not name or name == "S" or since < -2 * REACH_S or since > plan[name].ends + (man.who == "L" and TURN.back_let or 0) then return 0 end
    if man.who == plan[name].lines[1][3] and since < plan.knocks[#plan.knocks] + TAP_S then return TAPPING end
    if man.who == "F" then return 1 end
    for _, line in ipairs(plan[name].lines) do
        if line[3] == man.who and since > line[1] - SOON_S and since < line[2] + 0.3 then return 1 end
    end
    return HALF
end

-- Before the first word he taps the microphone, just when it is heard: how far his hand has
-- gone there, and how high it is above it.
function act.tap(man, name, since)
    local first, last = plan.knocks[1], plan.knocks[#plan.knocks]
    if not name or name == "S" or man.who ~= plan[name].lines[1][3] or since < first - 2 * REACH_S or since > last + REACH_S + TAP_S then return 0, 1 end
    local share = math.min(1, (since - first) / REACH_S + 2, (last + TAP_S + REACH_S - since) / REACH_S)
    local lift = 1
    for _, at in ipairs(plan.knocks) do lift = math.min(lift, math.abs(since - at) / TAP_S) end
    return math.max(0, share), lift * lift
end

-- How far the arm of the microphone is turned to Lojzek and how far his hand has gone to it.
function act.arm(name, since)
    if not name or name == "S" then return 0, 0 end
    local after = since - plan[name].ends
    if after > TURN.back_reach then
        return 1 - smooth((after - TURN.back) / (TURN.back_to - TURN.back)),
            math.max(0, math.min(1, (after - TURN.back_reach) / (TURN.back - TURN.back_reach), (TURN.back_let - after) / (TURN.back_let - TURN.back_to)))
    end
    return smooth((since - TURN.from) / (TURN.to - TURN.from)),
        math.max(0, math.min(1, (since - TURN.reach) / (TURN.from - TURN.reach), (TURN.let - since) / (TURN.let - TURN.to)))
end

-- Where he holds it.
function act.grip(open)
    local boom = plan.boom
    local yaw = math.rad(boom.rest + motion.angle_delta(boom.open, boom.rest) * open)
    return {boom.x + GRIP * math.cos(yaw), boom.y + GRIP * math.sin(yaw), boom.z + 3.5}, math.deg(yaw)
end

function act.place(way, at)
    local p = way.p
    local last = #p // 3 - 1
    local index = math.max(0, math.min(last, at / way.long * last))
    local i = math.min(math.floor(index), last - 1)
    local part, a = index - i, i * 3
    return {x = p[a + 1] + (p[a + 4] - p[a + 1]) * part, y = p[a + 2] + (p[a + 5] - p[a + 2]) * part, z = p[a + 3] + (p[a + 6] - p[a + 3]) * part}
end

local function toward(from, to) return math.deg(math.atan(to.y - from.y, to.x - from.x)) end

-- Where he looks: ahead when he goes, at home to the rockets, on the stage to his microphone.
local function look(man, one, point, speed, name, since)
    local way = plan.ways[man.way]
    if speed ~= 0 then return toward(point, act.place(way, one.at + (speed > 0 and 2 or -2) * STEP_CM)) end
    if name == "S" and one.at > way.top then return toward(point, sing.look(man, one.pace, point, since)) end
    return toward(point, one.at < way.long / 2 and plan.launch or way.mic)
end

-- Who does not speak turns his head to the one who does.
local function aside(man, point, yaw, line)
    if not line or line[3] == man.who then return 0 end
    local to = plan.guitarist
    for _, other in ipairs(act.MEN) do
        if other.who == line[3] then to = act.place(plan.ways[other.way], plan.ways[other.way].long) end
    end
    return math.max(-HEAD_MOST, math.min(HEAD_MOST, motion.angle_delta(toward(point, to), yaw)))
end

local function gait(figure, speed, run)
    local kind = speed == 0 and "stand" or math.abs(speed) >= act.RUN.pace and "run" or "walk"
    if figure.gait == kind then return end
    figure.gait = kind
    people.field(figure, "Speed", kind == "walk" and figure.model.walk + 0.0 or kind == "run" and act.RUN.speed + 0.0 or 0.0)
    pcall(function() figure.component.GlobalAnimRateScale = kind == "walk" and math.abs(speed) / (figure.model.stride * people.HURRY) or kind == "run" and act.RUN.pace / run or 1 end)
end

-- A second figure copies the first in every frame, only its bones can be turned one by one.
local function twin(one, now)
    local mesh = assets.get(one.figure.model[1], now)
    local component = one.figure.component
    local double = mesh and ue.result(one.figure.actor, "AddComponentByClass", ue.object("/Script/Engine.PoseableMeshComponent"), false, ue.IDENTITY, false)
    if not ue.valid(double) or not ue.call(double, "SetSkinnedAssetAndUpdate", mesh, true) then return end
    ue.call(double, "SetCollisionEnabled", 0)
    ue.call(component, "SetVisibility", false, false)
    -- He is never drawn himself, so he must be told to move all the same.
    pcall(function() component.VisibilityBasedAnimTickOption = 0 end)
    one.double, one.names = double, {}
    for _, bone in ipairs(bend.BONES) do one.names[bone] = FName(bone) end
end

local function bones(base, one)
    local source = {}
    for _, bone in ipairs(bend.BONES) do
        local p, q = ue.result(one.figure.component, "GetSocketLocation", one.names[bone]), ue.result(one.figure.component, "GetSocketQuaternion", one.names[bone])
        if not p or not q then return nil end
        source[bone] = {p = {p.X - base.x, p.Y - base.y, p.Z - base.z}, q = {q.X, q.Y, q.Z, q.W}}
    end
    return source
end

-- With his own microphone in the hand, see brno_sing.lua.
local function sings(base, man, one, since, standing)
    one.bent, one.head, one.lower, one.set = 0, 0, 0, nil
    local list, mic
    if standing and one.at > plan.ways[man.way].top and (man.who == "L" or sing.near(since)) then
        local source = bones(base, one)
        if source then list, mic = sing.pose(man.who, one.yaw, source, since, one.pace) end
    end
    for _, item in ipairs(list or {}) do ue.call(one.double, "SetBoneRotationByName", one.names[item[1]], typing.rotator(item[2]), 0) end
    if not one.mic then return end
    if mic then
        ue.call(one.mic, "K2_SetActorLocation", {X = mic.head[1] + base.x, Y = mic.head[2] + base.y, Z = mic.head[3] + base.z}, false, {}, true)
        ue.call(one.mic, "K2_SetActorRotation", ue.pyr(sing.turn(mic.along)), true)
    end
    local seen = mic ~= nil
    if seen ~= one.shown then one.shown = seen ue.call(one.mic, "SetActorHiddenInGame", not seen) end
end

-- He bends down, speaks, and listens a little higher with his head turned.
local function pose(base, man, one, name, since, line, point, standing, dt)
    ue.call(one.double, "CopyPoseFromSkeletalComponent", one.figure.component)
    if name == "S" then return sings(base, man, one, since, standing) end
    local stage = standing and one.at > plan.ways[man.way].top
    local wanted, head = stage and act.down(man, name, since) or 0, stage and aside(man, point, one.yaw, line) or 0
    one.bent = one.bent + math.max(-dt / BEND_S, math.min(dt / BEND_S, wanted - one.bent))
    one.head = one.head + math.max(-HEAD_DEG_S * dt, math.min(HEAD_DEG_S * dt, head - one.head))
    one.lower = 0
    local open, holds = act.arm(name, since)
    if man.who ~= "L" or not stage then holds = 0 end
    if one.bent <= 0 and holds <= 0 and math.abs(one.head) < 0.5 then one.set = nil return end
    local source = bones(base, one)
    if not source then return end
    local mic = plan.ways[man.way].mic
    mic = {mic.x, mic.y, mic.z}
    one.set = one.set or bend.solve(source, toward(point, plan.ways[man.way].mic), mic)
    local reach, lift = act.tap(man, name, since)
    local tap = reach > 0 and {mic = mic, share = reach, lift = lift} or nil
    if holds > 0 then tap = {mic = (act.grip(open)), share = holds, lift = 0} end
    local list, hips, at = bend.pose(source, one.set, one.bent, one.head, tap)
    for index, item in ipairs(list) do
        ue.call(one.double, "SetBoneRotationByName", one.names[item[1]], typing.rotator(item[2]), 0)
        if index == 1 and hips then ue.call(one.double, "SetBoneLocationByName", one.names.pelvis, {X = hips[1] + base.x, Y = hips[2] + base.y, Z = hips[3] + base.z}, 0) end
    end
    one.lower = source.head.p[3] - at.head[3]
end

local function put_on(model, one, kind, part)
    local spec, actor = act[kind], model("pyro", part)
    if not actor then return end
    one[kind] = actor
    ue.call(actor, "K2_AttachToComponent", one.double, FName(spec.bone), 0, 0, 0, false)
    ue.call(actor, "K2_SetActorRelativeLocation", {X = spec.x, Y = spec.y, Z = spec.z}, false, {}, true)
    ue.call(actor, "K2_SetActorRelativeRotation", {Pitch = 0, Yaw = spec.lean, Roll = 0}, false, {}, true)
    if spec.wide ~= 1 then ue.call(actor, "SetActorRelativeScale3D", {X = spec.wide, Y = spec.wide, Z = spec.wide}) end
end

local function strip(one)
    for _, actor in pairs({one.vest, one.helmet, one.mic, one.figure and one.figure.actor}) do ue.destroy(actor) end
    widget.remove(one.tag)
end

-- One new thing at a time, so nothing is felt.
local function make(world, base, folder, model, index, man, name, since, now)
    if now < retry then return end
    retry = now + RETRY_MS
    local one = men[index]
    if not one then
        local shape = people.model(man.shape)
        if not shape then return end
        local pace = math.min(PACE, shape.stride * people.HURRY * HASTE)
        local at = act.along(man, pace, name, since)
        local point = act.place(plan.ways[man.way], at)
        local figure = people.figure(world, base, shape, point, 0, now)
        if figure then men[index] = {figure = figure, pace = pace, at = at, still = false, bent = 0, head = 0, lower = 0, due = 0, worn = 0} end
    elseif not one.double then twin(one, now)
    elseif one.painted == nil then one.painted = paint.on(world, folder, one.figure.actor, one.double, man.shape, now)
    elseif not one.painted and not one.vest then put_on(model, one, "vest", clothes.vest)
    elseif not one.helmet then put_on(model, one, "helmet", clothes[man.way])
    else one.ready = true end
end

-- His own microphone is there only for the songs.
local function own_mic(model, one, man, name, since)
    if one.mic and not ue.valid(one.mic) then one.mic, one.shown = nil, nil end
    local wanted = name == "S" and sing.near(since)
    if wanted and not one.mic and clothes.own and clothes.own[man.who] then
        one.mic = model("pyro", clothes.own[man.who])
        if one.mic then one.shown = false ue.call(one.mic, "SetActorHiddenInGame", true) end
    elseif not wanted and one.mic then
        ue.destroy(one.mic)
        one.mic, one.shown = nil, nil
    end
end

local function move(world, camera, base, man, one, name, since, line, eye, now, dt)
    -- Far from everybody and with nothing to do he is looked after only now and then.
    if not name and one.ready and (eye.x - one.point.x) ^ 2 + (eye.y - one.point.y) ^ 2 > NEAR_CM * NEAR_CM then
        if now < one.due then one.worn = one.worn + dt return end
        one.due = now + FAR_MS
    end
    dt, one.worn = dt + one.worn, 0
    local wanted, speed = act.along(man, one.pace, name, since)
    -- After a jump of the clock he simply is elsewhere, else he never jerks.
    if math.abs(wanted - one.at) > 400 then one.at = wanted
    else
        one.at = one.at + speed * dt
        one.at = one.at + (wanted - one.at) * math.min(1, dt * 3)
    end
    gait(one.figure, speed, man.run)
    local point = act.place(plan.ways[man.way], one.at)
    local yaw = look(man, one, point, speed, name, since)
    one.yaw = one.yaw or yaw
    local turn = motion.angle_delta(yaw, one.yaw)
    one.yaw = one.yaw + math.max(-TURN_DEG_S * dt, math.min(TURN_DEG_S * dt, turn))
    local still = speed == 0 and math.abs(turn) < 0.5 and math.abs(wanted - one.at) < 0.5
    local at = {x = base.x + point.x, y = base.y + point.y, z = base.z + point.z + (man.up or 0)}
    one.point = at
    if one.double then pose(base, man, one, name, since, line, point, speed == 0, dt) end
    if not (still and one.still) or one.lower ~= one.lowered then
        ue.move(one.figure, {point = at, rotation = {pitch = 0, yaw = one.yaw + MESH_TURN, roll = 0}})
        one.lowered = one.lower
    end
    one.still = still and one.ready == true
    one.tag = widget.name_over(one.tag, world, camera, man.name, {x = at.x, y = at.y, z = at.z + TAG_UP - one.lower}, motion.distance_squared(eye, at), widget.IN_BRNO_CM)
end

local function name_of(who)
    for _, man in ipairs(act.MEN) do if man.who == who then return man.name end end
    return lang.text("brno.act.guitarist")
end

local function subtitle(world, base, line, eye)
    local g = plan.guitarist
    if line and (eye.x - base.x - g.x) ^ 2 + (eye.y - base.y - g.y) ^ 2 > HEAR_CM * HEAR_CM then line = nil end
    if line == said then return end
    said = line
    widget.remove(caption)
    caption = line and widget.create(world, lang.text("game.said_by", {name = name_of(line[3]), text = lang.text(line.key)}), {size = 24, order = 90, centered = true, front = true, wrap = true,
        anchor = {X = 0.5, Y = 0.78}, alignment = {X = 0.5, Y = 0.5}}) or nil
end

-- One of the two models of the microphones: the arm that turns, or the rest that stands still.
local function stand(base, model, part)
    local actor, component = model("pyro", part)
    if not actor then return end
    ue.call(actor, "K2_SetActorLocation", {X = base.x + plan.boom.x, Y = base.y + plan.boom.y, Z = base.z + plan.boom.z}, false, {}, true)
    if component and easy.on.shadows then ue.call(component, "SetCastShadow", false) end
    if hidden then ue.call(actor, "SetActorHiddenInGame", true) end
    return actor
end

-- ``name`` and ``since`` are what evening.act says, ``model`` is namesti.model.
function act.tick(world, camera, base, folder, model, eye, name, since, now, dt, face)
    clothes = clothes or dofile(folder .. "pyro.lua")
    local line = name ~= "S" and act.line(name, since) or nil
    for index, man in ipairs(act.MEN) do
        local one = men[index]
        if one and not ue.valid(one.figure.actor) then
            strip(one)
            men[index], one = nil, nil
        end
        if not one or not one.ready then make(world, base, folder, model, index, man, name, since, now) end
        if men[index] and men[index].ready then own_mic(model, men[index], man, name, since) end
        if men[index] then move(world, camera, base, man, men[index], name, since, line, eye, now, dt) end
    end
    if boom and not ue.valid(boom) then boom = nil end
    if mics and not ue.valid(mics) then mics = nil end
    if not boom then
        boom, turned = stand(base, model, clothes.boom), nil
    elseif not mics then        -- not both in one frame
        mics = stand(base, model, clothes.mics)
    end
    if now >= looked then
        looked = now + LOOK_MS
        local far = (eye.x - base.x - plan.boom.x) ^ 2 + (eye.y - base.y - plan.boom.y) ^ 2 > FAR_CM * FAR_CM
        if far ~= hidden then
            hidden = far
            for _, actor in pairs({boom, mics}) do ue.call(actor, "SetActorHiddenInGame", far) end
        end
    end
    if boom and name == "S" and men[2] then
        local yaw, pitch = sing.boom(men[2].pace, since, sing.asks() and face and face(base) or nil)
        if turned ~= yaw then
            local p = sing.boom_place(yaw, pitch)
            ue.call(boom, "K2_SetActorLocation", {X = base.x + p[1], Y = base.y + p[2], Z = base.z + p[3]}, false, {}, true)
            ue.call(boom, "K2_SetActorRotation", ue.pyr({pitch = pitch, yaw = yaw, roll = 0}), true)
            turned, tilted = yaw, true
        end
        sing.subtitle(world, base, name, since, eye)
        return
    end
    sing.subtitle(world, base, nil, 0, eye)
    if tilted then
        tilted, turned = false, nil
        if boom then ue.call(boom, "K2_SetActorLocation", {X = base.x + plan.boom.x, Y = base.y + plan.boom.y, Z = base.z + plan.boom.z}, false, {}, true) end
    end
    local open = act.arm(name, since)
    if boom and open ~= turned then
        turned = open
        local _, yaw = act.grip(open)
        ue.call(boom, "K2_SetActorRotation", ue.pyr({pitch = 0, yaw = yaw, roll = 0}), true)
    end
    subtitle(world, base, line, eye)
end

-- For brno_space.lua.
function act.crowd(list)
    for _, one in pairs(men) do
        local p = one.point
        if p and ue.valid(one.figure.actor) then
            local on = {}
            on[#on + 1] = one.vest
            on[#on + 1] = one.helmet
            if one.shown then on[#on + 1] = one.mic end
            list[#list + 1] = {actor = one.figure.actor, x = p.x, y = p.y, z = p.z, worn = on}
        end
    end
end

function act.state()
    local list = {}
    for index, man in ipairs(act.MEN) do
        local one = men[index]
        list[index] = one and string.format("%s at %.0f %s %.0f%%", man.way, one.at, tostring(one.figure.gait), one.bent * 100) or man.way .. " missing"
    end
    return "act " .. table.concat(list, ", ")
end

function act.release()
    for _, one in pairs(men) do strip(one) end
    if boom then ue.destroy(boom) end
    if mics then ue.destroy(mics) end
    act.reset()
end

act.reset()
return act
