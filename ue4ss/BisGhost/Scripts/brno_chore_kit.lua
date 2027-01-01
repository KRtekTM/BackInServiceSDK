-- What a player who washes his paintings off in Brno has with him (brno_chore.lua): an
-- orange vest, a bucket of water and a scrubbing brush. The bucket, its water and the
-- sounds are those of the game; it has no brush, so that is our own. He sees the bucket
-- and the brush in his hands, the others see all of it on his figure.
local ue = require("ghost_unreal")
local motion = require("ghost_motion")
local place = require("brno_place")
local assets = require("brno_asset")
local build = require("brno_build")
local kit = {}

local BUCKET = "/Game/StorePropsCollection/StaticMeshes/CleaningAssets/SM_Bucket"
local WATER, DISC = "/DatasmithContent/Materials/Water/MI_Pool_02", "/Engine/BasicShapes/Cylinder"
local GIVEN = "/Game/GEN3/ITEMS/sound/sound_bucket1"
local SCRUBS = {"/Game/Vehicle/Hydrodyne_III/sound/fx/Mopping_Floor_01", "/Game/Vehicle/Hydrodyne_III/sound/fx/Mopping_Floor_02"}
-- Set in the game by the look of them (cm and degrees). ``own`` from the eyes of the
-- player, the others from the bones of the figure. ``rest`` is the brush while he does not scrub.
kit.WATER = {up = 22.7, wide = 0.28}
kit.own = {bucket = {point = {x = 42, y = -30, z = -62}, rotation = {pitch = 0, yaw = 20, roll = 0}},
    brush = {point = {x = 46, y = 12, z = -12}, rotation = {pitch = 90, yaw = 0, roll = 0}, rest = {x = 44, y = 20, z = -23}}}
-- The handle of the game's bucket lies folded on its side +Y, 28 to 31 cm high, and the rim is 38 cm
-- high and 18.5 cm wide. The figure holds both there: ``palm`` is in the bones of his left hand,
-- ``edge`` in the bucket.
kit.worn = {bucket = {bone = "hand_l", point = {x = 8, y = 0, z = 0}, palm = {x = 3.2, y = -9.3, z = 1.5}, edge = {y = 17.5, z = 33}},
    -- As the vests of the police and the pyrotechnicians: x up, y ahead, z to his right hand.
    vest = {bone = "spine_03", point = {x = 2, y = 1, z = 0}}}
local RETRY_MS, HEARD_CM = 1000, 1500
local RAISE_MS, HANGING = 300, -75       -- the hand goes to the wall and back; degrees of a hanging one
local held, retry, dressed, vest, next_sound, raised

function kit.reset() held, retry, dressed, vest, next_sound, raised = {}, 0, {}, nil, {}, {} end

-- A brush: a wooden back and the bristles under it, as pieces for brno_build.model.
local function box(name, x0, y0, z0, x1, y1, z1)
    local v, t = {}, {}
    local function face(n, a, b, c, d)
        local first = #v // 8
        for index, p in ipairs({a, b, c, d}) do
            for _, value in ipairs({p[1], p[2], p[3], n[1], n[2], n[3], (index == 2 or index == 3) and 0.05 or 0, index > 2 and 0.05 or 0}) do v[#v + 1] = value end
        end
        for _, corner in ipairs({0, 2, 1, 0, 3, 2}) do t[#t + 1] = first + corner end
    end
    face({1, 0, 0}, {x1, y0, z0}, {x1, y1, z0}, {x1, y1, z1}, {x1, y0, z1})
    face({-1, 0, 0}, {x0, y1, z0}, {x0, y0, z0}, {x0, y0, z1}, {x0, y1, z1})
    face({0, 1, 0}, {x1, y1, z0}, {x0, y1, z0}, {x0, y1, z1}, {x1, y1, z1})
    face({0, -1, 0}, {x0, y0, z0}, {x1, y0, z0}, {x1, y0, z1}, {x0, y0, z1})
    face({0, 0, 1}, {x0, y0, z1}, {x1, y0, z1}, {x1, y1, z1}, {x0, y1, z1})
    face({0, 0, -1}, {x0, y1, z0}, {x1, y1, z0}, {x1, y0, z0}, {x0, y0, z0})
    return {m = name, v = v, t = t}
end
function kit.brush_shape() return {box("prkno", -8, -3.2, 0, 8, 3.2, 2), box("pyro_zluta", -7.4, -2.7, -3, 7.4, 2.7, 0)} end

local function mesh_actor(world, pose, mesh)
    local actor = mesh and ue.spawn(world, "StaticMeshActor", pose)
    if not actor then return nil end
    local component = ue.get(actor, "StaticMeshComponent")
    ue.call(ue.get(actor, "RootComponent"), "SetMobility", 2)
    if not ue.call(component, "SetStaticMesh", mesh) then ue.destroy(actor) return nil end
    ue.call(component, "SetCollisionEnabled", 0)
    return actor, component
end

-- The bucket with the water in it, or nil as long as the game has not read it.
function kit.bucket(world, now)
    local far = {point = {x = place.origin.x, y = place.origin.y, z = place.origin.z - 3000}, rotation = {pitch = 0, yaw = 0, roll = 0}}
    local actor = mesh_actor(world, far, assets.get(BUCKET, now))
    if not actor then return nil end
    local list = {actor}
    local water, surface = mesh_actor(world, far, assets.get(DISC, now))
    if water then
        list[2] = water
        local look = assets.get(WATER, now)
        if look then ue.call(surface, "SetMaterial", 0, look) end
        ue.call(water, "SetActorScale3D", {X = kit.WATER.wide, Y = kit.WATER.wide, Z = 0.005})
        ue.attach(water, actor, {point = {x = 0, y = 0, z = kit.WATER.up}})
    end
    return list
end

-- Reads what will be needed, so that it does not come late.
function kit.prepare(now)
    for _, path in ipairs({BUCKET, DISC, WATER}) do assets.get(path, now) end
end

function kit.brush() return build.model and build.done and build.model("chore", kit.brush_shape()) or nil end

local function drop(list)
    for index = #(list or {}), 1, -1 do ue.destroy(list[index]) end
end

local function sound(world, path, point, loud, now)
    local statics, wave = ue.object("/Script/Engine.Default__GameplayStatics"), assets.get(path, now)
    if not statics or not wave or not point then return 1 end
    ue.call(statics, "PlaySoundAtLocation", world, wave, ue.xyz(point), ue.pyr({pitch = 0, yaw = 0, roll = 0}), loud, 1, 0, nil, nil, nil, nil)
    return ue.get(wave, "Duration") or 1
end

-- The scrubbing of one player, again and again as long as it lasts.
local function rub(world, who, point, loud, now)
    local due = next_sound[who]
    if due and now < due.at then return end
    local number = due and due.number % #SCRUBS + 1 or 1
    next_sound[who] = {number = number, at = now + 1000 * math.max(0.4, math.min(6, sound(world, SCRUBS[number], point, loud, now)))}
end

-- How far the hand of a player is raised to the wall, from 0 to 1.
local function raise(who, busy, now)
    local hand = raised[who] or {part = busy == 2 and 1 or 0, at = now}
    raised[who] = hand
    local step = (now - hand.at) / RAISE_MS
    hand.part, hand.at = math.max(0, math.min(1, hand.part + (busy == 2 and step or -step))), now
    return hand.part * hand.part * (3 - 2 * hand.part)
end

-- The player's own hands: ``busy`` 1 with the bucket, 2 while he scrubs, or nil.
function kit.hold(world, context, eye, busy, now)
    if not busy then
        if next(held) then drop(held.bucket) ue.destroy(held.brush) held = {} end
        raised.me, retry = nil, 0
        return
    end
    local camera = ue.get(ue.get(context, "Pawn"), "FirstPersonCamera")
    if not ue.valid(camera) then return end
    if held.bucket and not ue.valid(held.bucket[1]) then held.bucket = nil end
    if held.brush and not ue.valid(held.brush) then held.brush = nil end
    if not (held.bucket and held.brush) and now >= retry then
        retry = now + RETRY_MS
        if not held.bucket then
            held.bucket = kit.bucket(world, now)
            if held.bucket then
                ue.attach(held.bucket[1], camera, kit.own.bucket, true)
                sound(world, GIVEN, eye, 0.7, now)
            end
        end
        if not held.brush then
            held.brush = kit.brush()
            if held.brush then ue.attach(held.brush, camera, {point = kit.own.brush.rest, rotation = kit.own.brush.rotation}, true) end
        end
    end
    local up = raise("me", busy, now)
    if held.brush and (up > 0 or held.up ~= up) then
        local p, r = kit.own.brush.point, kit.own.brush.rest
        ue.call(held.brush, "K2_SetActorRelativeLocation", {X = r.x + (p.x - r.x) * up, Y = r.y + (p.y + 7 * math.sin(now * 0.013) - r.y) * up,
            Z = r.z + (p.z + 3 * math.sin(now * 0.026) - r.z) * up}, false, {}, true)
    end
    held.up = up
    if busy == 2 then rub(world, "me", eye, 0.6, now) end
end

local AXES = {{x = 1, y = 0, z = 0}, {x = 0, y = 1, z = 0}, {x = 0, y = 0, z = 1}}
local function cross(a, b) return {x = a.y * b.z - a.z * b.y, y = a.z * b.x - a.x * b.z, z = a.x * b.y - a.y * b.x} end
local function dot(a, b) return a.x * b.x + a.y * b.y + a.z * b.z end

-- Which axes of a bone go up, ahead and to the right hand of the figure. The bones of the driver
-- are turned otherwise than those of the passengers, for whom the clothes are made. He may lean
-- or turn just now, so the nearest axis is taken and the clothes then lean with him.
function kit.axes(bone, body)
    local up, ahead = ue.rotate(ue.inverse(bone), {x = 0, y = 0, z = 1}), ue.rotate(ue.inverse(bone), ue.rotate(body, {x = 0, y = 1, z = 0}))
    local best, x, y = -math.huge, nil, nil
    for i, a in ipairs(AXES) do
        for j, b in ipairs(AXES) do
            for _, s in ipairs(i ~= j and {{1, 1}, {1, -1}, {-1, 1}, {-1, -1}} or {}) do
                local fits = s[1] * dot(a, up) + s[2] * dot(b, ahead)
                if fits > best then best, x, y = fits, {x = a.x * s[1], y = a.y * s[1], z = a.z * s[1]}, {x = b.x * s[2], y = b.y * s[2], z = b.z * s[2]} end
            end
        end
    end
    return x, y, cross(x, y)
end

-- Hangs a piece of clothing on a bone. It is put to its place in the world and the engine finds
-- the place on the bone, because the bones of the driver are also a hundred times larger.
local function wear(actor, body, spec)
    local name = FName(spec.bone)
    local at, turn = motion.point(ue.result(body, "GetSocketLocation", name)), motion.rotation(ue.result(body, "GetSocketRotation", name))
    local whole = motion.rotation(ue.result(body, "K2_GetComponentRotation"))
    if not at or not turn or not whole then return false end
    if not ue.attach(actor, body, {point = {x = 0, y = 0, z = 0}}, true, spec.bone) then return false end
    local bone = ue.quaternion(turn)
    local x, y, z = kit.axes(bone, ue.quaternion(whole))
    x, y, z = ue.rotate(bone, x), ue.rotate(bone, y), ue.rotate(bone, z)
    local p = spec.point
    -- The turn that brings the axes of the shape to these three.
    local first = ue.turn(AXES[1], x)
    local side = ue.rotate(first, AXES[2])
    local angle = math.atan(dot(cross(side, y), x), dot(side, y)) / 2
    local around = {x = x.x * math.sin(angle), y = x.y * math.sin(angle), z = x.z * math.sin(angle), w = math.cos(angle)}
    return ue.call(actor, "K2_SetActorLocationAndRotation", {X = at.x + x.x * p.x + y.x * p.y + z.x * p.z, Y = at.y + x.y * p.x + y.y * p.y + z.y * p.z,
        Z = at.z + x.z * p.x + y.z * p.y + z.z * p.z}, ue.pyr(ue.rotator(ue.multiply(around, first))), false, {}, true)
end

function kit.undress(id)
    local on = dressed[id]
    if not on then return end
    drop(on.bucket)
    ue.destroy(on.vest)
    dressed[id], raised[id] = nil, nil
end

-- What is left of those whose figure went away.
function kit.sweep()
    for id, on in pairs(dressed) do if not ue.valid(on.figure) then kit.undress(id) end end
end

-- One figure of another player; ``busy`` as above. The brush is in his hand by
-- ghost_torch.lua, which also lifts the arm.
function kit.dress(world, id, figure, busy, point, distance, now)
    local on = dressed[id]
    -- With something in his hand he is seen as a copy, which also crouches; it comes in this very frame.
    local body = figure and ((figure.torch or figure.can or figure.low) and ue.valid(figure.posed) and figure.posed or figure.component)
    if on and (not busy or not figure or on.of ~= ue.key(body)) then
        kit.undress(id)
        on = nil
    end
    if not busy or not figure or not place.folder or not build.done then return end
    if not on then
        on = {of = ue.key(body), figure = figure.actor, retry = 0}
        dressed[id] = on
    end
    if now >= on.retry and not (on.bucket and on.vest) then
        on.retry = now + RETRY_MS / 4
        if not on.bucket then
            on.bucket = kit.bucket(world, now)
            if on.bucket then ue.attach(on.bucket[1], body, kit.worn.bucket, true, kit.worn.bucket.bone) end
        else
            -- A shape of its own: the driver in his coat is larger than the pyrotechnicians.
            vest = vest or dofile(place.folder .. "vesta.lua").vest
            on.vest = build.model("chore", vest)
            if on.vest and not wear(on.vest, body, kit.worn.vest) then
                ue.destroy(on.vest)
                on.vest = nil
            end
        end
    end
    -- Whatever the hand does, the bucket hangs straight down from it, beside the leg and not in the ground.
    local hand = on.bucket and ue.result(body, "GetSocketLocation", FName(kit.worn.bucket.bone))
    local turn = hand and motion.rotation(ue.result(body, "GetSocketRotation", FName(kit.worn.bucket.bone)))
    local whole, feet = turn and motion.rotation(ue.result(body, "K2_GetComponentRotation")), turn and motion.point(ue.result(body, "K2_GetComponentLocation"))
    if whole and feet and ue.valid(on.bucket[1]) then
        local palm, edge = ue.rotate(ue.quaternion(turn), kit.worn.bucket.palm), kit.worn.bucket.edge
        local yaw = math.rad(whole.yaw)
        ue.call(on.bucket[1], "K2_SetActorLocationAndRotation", {X = hand.X + palm.x + edge.y * math.cos(yaw), Y = hand.Y + palm.y + edge.y * math.sin(yaw),
            Z = math.max(feet.z + 0.5, hand.Z + palm.z - edge.z)}, {Pitch = 0, Yaw = whole.yaw + 90, Roll = 0}, false, {}, true)
    end
    if busy == 2 and distance < HEARD_CM ^ 2 then rub(world, id, point, 0.6 * (1 - math.sqrt(distance) / HEARD_CM), now) end
end

-- What the arm of a figure with the brush does: it hangs, or it scrubs. See ghost_torch.lua.
function kit.arm(id, busy, now)
    local up = raise(id, busy, now)
    return {rotation = {pitch = HANGING * (1 - up) + 6 * up * math.sin(now * 0.026), yaw = 16 * up * math.sin(now * 0.013), roll = 0}}, {brush = kit.brush, marker = true} end

function kit.release()
    drop(held.bucket)
    ue.destroy(held.brush)
    for _, on in pairs(dressed) do drop(on.bucket) ue.destroy(on.vest) end
    kit.reset()
end

kit.reset()
return kit
