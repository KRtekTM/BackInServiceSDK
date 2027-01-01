-- KRtekTM on the seat behind the basket in the trolleybus: a passenger of the game in a
-- repainted jacket, sitting, with narrow glasses made of small boxes and a name above him.
-- The painted picture (krtek.png) is made from one of the game, see LICENCE.md beside it.
local brno = require("brno_place")
local typing = require("brno_typing")
local widget = require("ghost_widget")
local krtek = {actors = {}, name = "KRtekTM",
    -- lower and back against the seat (cm), turn against the way of the seat
    lower = 0, back = 0, turn = 0, tag_up = 28,
    glasses = {up = 7.9, ahead = 10.8, side = 0.3, w = 5.5, h = 2.8, gap = 1.9, ear = {up = 7.9, ahead = 0.5, side = 8.5}, sign = 1}}
local BODY = "/Game/GEN3/NPC_models/business_m_056/business-m-0056"
local SITS = "/Game/GEN3/NPC_models/male_anims/carriage-sitting-m"
local SEEN_CM = 900
local body, head, label
local double, posture, names, sent     -- the figure whose bones are turned, and what it was told
local TURN_S = 0.7                     -- how long he turns away from the game and back to it
local aside = {side = 0, up = 0, share = 0}

local function find(path)
    if not path:find(".", 1, true) then path = path .. "." .. path:match("[^/]+$") end
    local object = StaticFindObject(path)
    if not brno.valid(object) then
        LoadAsset(path)
        object = StaticFindObject(path)
    end
    assert(brno.valid(object), "missing " .. path)
    return object
end
local function world() return assert(brno.player()):GetWorld() end
local function spawn(class, at, turn)
    local actor = world():SpawnActor(find("/Script/Engine." .. class), at, turn or {Pitch = 0, Yaw = 0, Roll = 0})
    assert(brno.valid(actor), "no " .. class)
    krtek.actors[#krtek.actors + 1] = actor
    return actor
end

function krtek.start()
    krtek.stop()
    local seat, o = brno.data("mista").ondrej, brno.origin
    local yaw = seat.yaw + krtek.turn
    local r = math.rad(yaw)
    local at = {X = o.x + seat.point.x - math.cos(r) * krtek.back, Y = o.y + seat.point.y - math.sin(r) * krtek.back, Z = o.z + seat.point.z - krtek.lower}
    local actor = spawn("SkeletalMeshActor", at, {Pitch = 0, Yaw = yaw - 90, Roll = 0})
    body = actor.SkeletalMeshComponent
    body:SetSkeletalMeshAsset(find(BODY))
    body:SetCollisionEnabled(0)
    body.VisibilityBasedAnimTickOption = 0
    body:PlayAnimation(find(SITS), true)
    local picture = find("/Script/Engine.Default__KismetRenderingLibrary"):ImportFileAsTexture2D(world(), brno.folder .. "krtek.png")
    if brno.valid(picture) then
        body:CreateDynamicMaterialInstance(0, body:GetMaterial(0), FName("None")):SetTextureParameterValue(FName("Base Color Map"), picture)
    end
    return "sits"
end

-- The animation of the game only sits with the hands on the knees and the game has none that
-- types. So a second figure takes over the way he sits once and its bones are turned by
-- brno_typing.lua. The legs stay still, so nothing can sink into the laptop on them.
local BONES = {"spine_01", "spine_03", "Head", "thigh_l", "thigh_r", "calf_l", "calf_r"}
for _, s in ipairs({"l", "r"}) do
    for _, bone in ipairs({"upperarm_", "lowerarm_", "hand_"}) do BONES[#BONES + 1] = bone .. s end
    for _, finger in ipairs({"index_0", "middle_0", "ring_0", "pinky_0"}) do
        for i = 1, 3 do BONES[#BONES + 1] = finger .. i .. "_" .. s end
    end
end
local REST = {L = 0, R = 0, V = 0, up = 0}

local function turn_bones(keys, seconds, aside)
    local list, about = typing.pose(posture, keys, seconds, aside)
    for _, item in ipairs(list) do
        local bone, q = item[1], item[2]
        local old = sent[bone]
        -- What hangs on a hand moves with it; it is told only when it bends.
        local finger = bone:find("_0%d_[lr]$") and not bone:find("^spine")
        if not (finger and old and math.abs(old[1] * q[1] + old[2] * q[2] + old[3] * q[3] + old[4] * q[4]) > 0.9999999) then
            sent[bone] = q
            double:SetBoneRotationByName(names[bone], typing.rotator(q), 0)
        end
    end
    return about
end

-- Returns where his head is, or nil when he stays as the animation has him.
local function sit_at_laptop()
    local source = {}
    names = {}
    for _, bone in ipairs(BONES) do
        names[bone] = FName(bone)
        if not body:DoesSocketExist(names[bone]) then return nil end
        local p, q = body:GetSocketLocation(names[bone]), body:GetSocketQuaternion(names[bone])
        source[bone] = {p = {p.X, p.Y, p.Z}, q = {q.X, q.Y, q.Z, q.W}}
    end
    posture, sent = typing.prepare(source, brno.data("mista").ondrej.yaw + krtek.turn), {}
    local one = body:GetOwner():AddComponentByClass(find("/Script/Engine.PoseableMeshComponent"), false,
        {Rotation = {X = 0, Y = 0, Z = 0, W = 1}, Translation = {X = 0, Y = 0, Z = 0}, Scale3D = {X = 1, Y = 1, Z = 1}}, false)
    if not brno.valid(one) then return nil end
    double = one
    double:SetSkinnedAssetAndUpdate(find(BODY), true)
    double:SetCollisionEnabled(0)
    for index = 0, body:GetNumMaterials() - 1 do double:SetMaterial(index, body:GetMaterial(index)) end
    double:CopyPoseFromSkeletalComponent(body)
    local about = turn_bones(REST, 0)
    body:SetVisibility(false, false)
    body:Stop()
    return {X = about.head[1], Y = about.head[2], Z = about.head[3]}
end

-- The laptop on his thighs: its place and turn in the world.
function krtek.desk()
    if not posture then return nil end
    local p, r = posture.desk.p, typing.rotator(posture.desk.q)
    return {point = {x = p[1], y = p[2], z = p[3]}, rotation = r}
end

-- ``solution`` is what he plays, ``elapsed`` the seconds since the gate opened. While he is
-- ``asked`` he looks at who asked and his fingers rest; then he goes back to the game.
function krtek.play(eye, solution, elapsed, step, seconds, asked, dt)
    if not brno.valid(double) then return end
    local p = posture.desk.p
    if (eye.x - p[1]) ^ 2 + (eye.y - p[2]) ^ 2 > SEEN_CM * SEEN_CM then
        aside.share = 0
        return
    end
    aside.along = math.max(0, math.min(1, (aside.along or 0) + (asked and 1 or -1) * (dt or 0) / TURN_S))
    if asked and head then
        local side, up = typing.toward(head, eye, brno.data("mista").ondrej.yaw + krtek.turn)
        local k = aside.share == 0 and 1 or 1 - math.exp(-5 * (dt or 0))
        aside.side, aside.up = aside.side + (side - aside.side) * k, aside.up + (up - aside.up) * k
    end
    aside.share = aside.along * aside.along * (3 - 2 * aside.along)
    turn_bones(asked and REST or typing.keys(solution, elapsed, step), seconds, aside)
end

-- Glasses hang on the bone of the head and are placed in its own axes (x up, y ahead, z to his
-- right hand), so they stay on the nose whatever the animation does with the head.
function krtek.finish()
    local h = sit_at_laptop() or body:GetSocketLocation(FName("head"))
    local wearer = brno.valid(double) and double or body
    local cube, black, dark = find("/Engine/BasicShapes/Cube"), find("/Engine/BasicShapes/BasicShapeMaterial"), nil
    local function box(up, ahead, side, height, depth, width, turn)
        local actor = spawn("StaticMeshActor", brno.origin and {X = brno.origin.x, Y = brno.origin.y, Z = brno.origin.z})
        local c = actor.StaticMeshComponent
        c:SetMobility(2)
        c:SetStaticMesh(cube)
        if not dark then
            dark = c:CreateDynamicMaterialInstance(0, black, FName("None"))
            dark:SetVectorParameterValue(FName("Color"), {R = 0.004, G = 0.004, B = 0.005, A = 1})
        end
        c:SetMaterial(0, dark)
        c:SetCastShadow(false)
        c:SetCollisionEnabled(0)
        actor:SetActorScale3D({X = height / 100, Y = depth / 100, Z = width / 100})
        actor:K2_AttachToComponent(wearer, FName("head"), 0, 0, 0, false)
        actor:K2_SetActorRelativeLocation({X = up, Y = ahead, Z = side}, false, {}, true)
        actor:K2_SetActorRelativeRotation({Pitch = 0, Yaw = 0, Roll = turn or 0}, false, {}, true)
    end
    local g = krtek.glasses
    for _, s in ipairs({-1, 1}) do
        local inner, outer = g.gap / 2, g.gap / 2 + g.w
        local middle = g.side + s * (inner + outer) / 2
        box(g.up, g.ahead, middle, 0.42, 0.3, g.w)
        box(g.up - g.h, g.ahead, middle, 0.12, 0.15, g.w - 0.2)
        box(g.up - g.h / 2, g.ahead, g.side + s * inner, g.h, 0.25, 0.2)
        box(g.up - g.h / 2, g.ahead, g.side + s * outer, g.h, 0.25, 0.2)
        -- The arm from the corner of the rim to the ear, wider at the ear.
        local dy, dz = g.ear.ahead - g.ahead, g.ear.side - outer
        box((g.up + g.ear.up) / 2, (g.ahead + g.ear.ahead) / 2, g.side + s * (outer + g.ear.side) / 2, 0.4, math.sqrt(dy * dy + dz * dz), 0.2, s * math.deg(math.atan(dz, -dy)) * g.sign)
    end
    box(g.up - 0.5, g.ahead, g.side, 0.3, 0.25, g.gap)
    head = {x = h.X, y = h.Y, z = h.Z}
    return string.format("head %.0f above the seat", h.Z - brno.origin.z)
end

-- His name, the same as Hóstibař has it.
function krtek.tick(camera, eye)
    if not head then return end
    label = widget.name_over(label, world(), camera, krtek.name, {x = head.x, y = head.y, z = head.z + krtek.tag_up},
        (eye.x - head.x) ^ 2 + (eye.y - head.y) ^ 2 + (eye.z - head.z) ^ 2, widget.IN_BRNO_CM)
end

-- Only the name, when the player is taken elsewhere and the square is cleared a while later.
function krtek.hush()
    widget.remove(label)
    label = nil
end

function krtek.stop()
    for _, actor in ipairs(krtek.actors) do if brno.valid(actor) then actor:K2_DestroyActor() end end
    widget.remove(label)
    krtek.actors, body, head, label, double, posture, sent = {}, nil, nil, nil, nil, nil, nil
    aside = {side = 0, up = 0, share = 0}
end

return krtek
