-- The crew of the fireworks and its guards, all of them people of the game in overalls,
-- and the wicker bins. Where they stand is in brno_crew_places.lua.
local ue = require("ghost_unreal")
local assets = require("brno_asset")
local lang = require("ghost_lang")
local crew = {}

local FOLDER = "/Game/CitizenNPC/Character/Blueprints/"
crew.WHO = {
    worker = FOLDER .. "BP_ma_construction_worker_01_c", waste = FOLDER .. "BP_ma_waste_driver_02",
    grey = FOLDER .. "BP_ma_construction_worker_02", guard = FOLDER .. "BP_ma_construction_worker_03",
}
crew.DOES = {
    plans = "/Game/MC_FixBuild_Pack/Animations/Plans/am_TablePlans_01_LookAtPoint",
    wrench = "/Game/MC_FixBuild_Pack/Animations/Wrench/am_KneelWrench_02_LookAt",
    think = "/Game/GenericNPCAnimPack/Animations/Anim_Thinking",
    idle1 = "/Game/GenericNPCAnimPack/Animations/Anim_Idle_1", idle2 = "/Game/GenericNPCAnimPack/Animations/Anim_Idle_2",
    idle3 = "/Game/GenericNPCAnimPack/Animations/Anim_Idle_3",
}
local BIN = "/Game/MenuSystemPro/ExampleContent/Art/Models/Merged/sm_trashbin"
local BIN_LOOK = "/Game/Megascans/Surfaces/Parkerized_Steel_sglfedgc/MI_Parkerized_Steel_sglfedgc_2K"
local EVERY_MS = 250
-- From the floor to the middle of a person: what is seen of him (body, head, hat) hangs 95 cm under
-- it, the invisible one that leads their bones 97 cm. Should all of them stand too low or too high in
-- the game, FEET_CM is the one number to change: less of it lifts them.
local HALF_CM, FEET_CM = 97, 2
-- In this animation of the game the whole body is lower than in the others, with the shoes in the
-- ground (measured in the game at the ankles, 3 cm instead of 15).
crew.LOWER = {idle2 = 11.9}
-- The game moves a new person out of the ground by itself and after two seconds once more puts him
-- where he was born, so he is put back on his place when he is farther from it than this.
local OFF_CM = 0.2
local places, people, bins, due, named, name, look

function crew.reset() places, people, bins, due, named, look = nil, {}, {}, 0, {}, 0 end

local function asset(path, class, now) return assets.get(path, now, class) end

-- The game offers "Talk to" at everybody of these and shows this under it, without it "None".
function name(actor, spec)
    local wanted = lang.text(spec.who == "guard" and "brno.crew.guard" or "brno.crew.worker")
    if named[spec] == wanted then return end
    pcall(function() actor.Name = FName(wanted) end)
    named[spec] = wanted
end

local function middle(base, spec) return {X = base.x + spec.x, Y = base.y + spec.y, Z = base.z + spec.z + HALF_CM - FEET_CM + (crew.LOWER[spec.does] or 0)} end

local function keep(actor, base, spec)
    local at, wanted = ue.result(actor, "K2_GetActorLocation"), middle(base, spec)
    if not at or math.abs(at.X - wanted.X) + math.abs(at.Y - wanted.Y) + math.abs(at.Z - wanted.Z) <= OFF_CM then return end
    ue.call(actor, "K2_SetActorLocation", wanted, false, {}, true)
end

local function person(world, base, spec, now)
    local class, moves = asset(crew.WHO[spec.who], true, now), asset(crew.DOES[spec.does], false, now)
    if not class or not moves then return nil end
    local actor = ue.result(world, "SpawnActor", class, middle(base, spec), {Pitch = 0, Yaw = spec.yaw, Roll = 0})
    if not ue.valid(actor) then return nil end
    ue.call(ue.get(actor, "CharacterMovement"), "DisableMovement")
    name(actor, spec)
    local mesh = ue.get(actor, "Mesh")
    if not ue.valid(mesh) then ue.destroy(actor) return nil end
    ue.call(mesh, "K2_SetRelativeLocation", {X = 0, Y = 0, Z = -HALF_CM}, false, {}, true)
    ue.call(mesh, "K2_SetRelativeRotation", {Pitch = 0, Yaw = -90, Roll = 0}, false, {}, true)
    pcall(function() mesh.VisibilityBasedAnimTickOption = 0 end)
    ue.call(mesh, "PlayAnimation", moves, true)
    -- The head, the hands and the hat follow the body.
    for _, part in ipairs(ue.components(actor, "SkeletalMeshComponent")) do
        if ue.key(part) ~= ue.key(mesh) then ue.call(part, "SetLeaderPoseComponent", mesh, true, false) end
    end
    keep(actor, base, spec)
    return actor
end

local function bin(world, base, at, now)
    local mesh, look = asset(BIN, false, now), asset(BIN_LOOK, false, now)
    if not mesh then return nil end
    local actor = ue.spawn(world, "StaticMeshActor", {point = {x = base.x + at[1], y = base.y + at[2], z = base.z + at[3] + 0.8}, rotation = {pitch = 0, yaw = at[1] % 360, roll = 0}})
    local component = actor and ue.get(actor, "StaticMeshComponent")
    if not ue.valid(component) then ue.destroy(actor) return nil end
    ue.call(component, "SetMobility", 2)
    ue.call(component, "SetStaticMesh", mesh)
    if look then ue.call(component, "SetMaterial", 0, look) end
    ue.call(component, "SetCollisionProfileName", FName("BlockAll"), true)
    return actor
end

function crew.tick(world, base, now)
    if now < due then return end
    due = now + (crew.hurry and 0 or EVERY_MS)
    places = places or require("brno_crew_places")
    for index, spec in ipairs(places.people) do
        if not people[index] or not ue.valid(people[index]) then
            named[spec] = nil
            people[index] = person(world, base, spec, now)
            if people[index] then return end
        else
            name(people[index], spec)        -- the player may change his language
        end
    end
    -- One of them in every look.
    look = look % #places.people + 1
    if people[look] and ue.valid(people[look]) then keep(people[look], base, places.people[look]) end
    for index, at in ipairs(places.bins) do
        if not bins[index] or not ue.valid(bins[index]) then
            bins[index] = bin(world, base, at, now)
            if bins[index] then return end
        end
    end
end

-- Who is there: his feet in the world, and which of the guards he is. For brno_crew_talk.lua.
function crew.people(base)
    local list, guard = {}, 0
    for index, spec in ipairs(places and places.people or {}) do
        if spec.who == "guard" then guard = guard + 1 end
        if people[index] and ue.valid(people[index]) then
            list[#list + 1] = {x = base.x + spec.x, y = base.y + spec.y, z = base.z + spec.z, guard = spec.who == "guard" and guard or nil}
        end
    end
    return list
end

function crew.state()
    local a, b = 0, 0
    for _ in pairs(people) do a = a + 1 end
    for _ in pairs(bins) do b = b + 1 end
    return string.format("crew %d bins %d", a, b)
end

function crew.release()
    for _, list in ipairs({people, bins}) do for _, actor in pairs(list) do ue.destroy(actor) end end
    crew.reset()
end

crew.reset()
return crew
