-- Whose train vanishes, and how the people get out of it first.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path

local function object(name, fields)
    local item = fields or {}
    function item:IsValid() return not self.dead end
    function item:GetAddress() return tostring(self) end
    function item:GetFName() return {ToString = function() return name end} end
    return item
end

-- A map with platforms 260 cm wide, a track 150 cm lower beside them and a bench.
local FLOOR = {dejvicka = {123500, -149235, 7665}, hradcanska = {74635, -58930, 4670}}
local streamed = {}
local function ground(x, y)
    for id, at in pairs(FLOOR) do
        local dx, dy = x - at[1], y - at[2]
        if streamed[id] and math.abs(dx) < 3000 and math.abs(dy) < 600 then
            if math.abs(dy) > 260 then return at[3] - 150 end
            if math.abs(dx) < 50 and math.abs(dy) < 50 then return at[3] + 45 end
            return at[3]
        end
    end
end
local system = object("system")
function system:LineTraceSingle(_, from, to)
    local floor = ground(from.X, from.Y)
    return floor ~= nil and from.Z >= floor and to.Z <= floor
end
StaticFindObject = function(path) return path:find("KismetSystemLibrary", 1, true) and system or nil end
local cars = {}
FindAllOf = function(name) return name == "BP_train_master_BASE_C" and cars or {} end
FindFirstOf = function() return nil end
local covers, opened = 0, nil
package.preload.ghost_crouch = function() return {standing = function(_, point) return point end} end
package.preload.ghost_curtain = function() return {
    open = function(_, _, now, _, loose) covers, opened = covers + 1, {since = now, loose = loose} end,
    keep = function() end, close = function() opened = nil end,
    covered = function(now) return opened ~= nil and now - opened.since >= 100 end} end
local vanish, ride, own = require("ghost_vanish"), require("ghost_ride"), require("ghost_own")

local log = {}
local function mark(what) log[#log + 1] = what end
local body = object("walker", {at = {X = 100000, Y = -100000, Z = 6000}, CharacterMovement = object("movement")})
function body.CharacterMovement:DisableMovement() end
function body.CharacterMovement:SetMovementMode() mark("free") end
function body.CharacterMovement:StopMovementImmediately() end
function body:K2_GetActorLocation() return self.at end
function body:K2_TeleportTo(to) self.at = to mark("put") return true end
function body:K2_DetachFromActor() mark("off") end
function body:EnableInput() mark("controls") end
local context = object("controller", {Pawn = body})
function context:GetWorld() return object("world") end
function context:GetControlRotation() return {Pitch = 0, Yaw = 30, Roll = 0} end
function context:Possess(pawn) self.Pawn = pawn mark("possess") end

local now, host = 1000, nil
ride.host = function() return host end
local ghosts = {}
local payload = {generated_ms = 1, player_id = "me", room = {}, vanish = {room = "Konec, vlak {name} zmizel: {station}.",
    stations = {dejvicka = "Dejvická", hradcanska = "Hradčanská"}}}
local said, busy
-- The loop of main.lua for one second.
local function run(seconds)
    for _ = 1, seconds * 50 do
        now = now + 20
        vanish.tick(object("world"), context, payload, ghosts, now, busy)
        said = vanish.news() or said
        for id, ghost in pairs(ghosts) do
            local unseen = now - ghost.seen
            if ghost.here then ghost.seen = now vanish.back(id)
            elseif unseen > (vanish.told(id) and 0 or 1250) and not vanish.holds(id, ghost, payload, unseen, ghost.elsewhere, now, busy) then
                mark("gone " .. id)
                ghosts[id] = nil
            end
        end
    end
end
local function has(what) for index, item in ipairs(log) do if item == what then return index end end end
local function fresh(...)
    log, said, host, covers = {}, nil, nil, 0
    body.at, context.Pawn = {X = 100000, Y = -100000, Z = 6000}, body
    ghosts, streamed = {}, {...}
    for _, id in ipairs({...}) do streamed[id] = true end
    payload.vanish.trains, payload.vanish.own, payload.room = nil, nil, {}
end
local function ghost(id, place) ghosts[id] = {id = id, name = "Karel", seen = now, here = true, world_place = place and {point = place}} end
local function on_platform(id)
    local at = FLOOR[id]
    return math.abs(body.at.Z - at[3] - 88) < 3 and math.abs(body.at.X - at[1]) < 700 and math.abs(body.at.Y - at[2]) <= 260
        and not (math.abs(body.at.X - at[1]) < 90 and math.abs(body.at.Y - at[2]) < 90)
end

-- Without a passenger the train goes at once.
fresh("dejvicka", "hradcanska")
ghost("p1")
run(1)
ghosts.p1.here = false
payload.vanish.trains = {p1 = {no = 1, text = "Řidič Karel odešel: {station}."}}
run(0.1)
assert(has("gone p1") and covers == 0 and not said and not has("put"))

-- The passenger is first at the station, on the platform and not on its bench or track.
fresh("dejvicka", "hradcanska")
ghost("p1")
run(1)
host, ghosts.p1.here = "p1", false
payload.vanish.trains = {p1 = {no = 2, text = "Řidič Karel odešel: {station}."}}
run(0.05)
assert(ghosts.p1 and not has("put"), "nothing moves before the screen is dark")
run(3)
assert(on_platform("dejvicka") or on_platform("hradcanska"))
assert(has("put") < has("gone p1") and covers == 1 and not opened and not vanish.waiting())
assert(said == "Řidič Karel odešel: Hradčanská." and on_platform("hradcanska"), "the nearest one")
host = nil

-- Nobody stands in anybody: two passengers choose different places, and one is taken already.
local places = {}
for _, me in ipairs({"a", "z"}) do
    fresh("hradcanska")
    payload.player_id = me
    ghost("m")
    ghost(me == "a" and "z" or "a", {x = 74635, y = -58930 + 120, z = 4758})
    run(1)
    host, ghosts.m.here = "m", false
    payload.vanish.trains = {m = {no = 3, text = "{station}"}}
    run(3)
    assert(on_platform("hradcanska"))
    places[#places + 1] = body.at
    assert(math.abs(body.at.X - 74635) > 80 or math.abs(body.at.Y + 58810) > 80, "somebody stands there")
end
assert((places[1].X - places[2].X) ^ 2 + (places[1].Y - places[2].Y) ^ 2 > 80 ^ 2)
payload.player_id = "me"

-- The station is read from the disk only then, and he waits for its floor.
fresh()
ghost("p1")
run(1)
host, ghosts.p1.here = "p1", false
payload.vanish.trains = {p1 = {no = 4, text = "{station}"}}
run(3)
assert(vanish.waiting() and ghosts.p1 and opened, "held under the screen")
streamed.hradcanska = true
run(3)
assert(not vanish.waiting() and on_platform("hradcanska") and not ghosts.p1)

-- One that cannot be read is given up for the next one.
fresh("dejvicka")
ghost("p1")
run(1)
host, ghosts.p1.here = "p1", false
payload.vanish.trains = {p1 = {no = 5, text = "{station}"}}
run(25)
assert(on_platform("dejvicka") and said == "Dejvická")

-- A driver who is only silent: the train waits, and his return changes nothing.
fresh("hradcanska")
ghost("p1")
run(1)
host, ghosts.p1.here = "p1", false
run(9)
assert(ghosts.p1 and covers == 0)
ghosts.p1.here = true
run(20)
assert(ghosts.p1 and covers == 0 and not has("put"))
-- The room itself has ended.
ghosts.p1.here, payload.room = false, nil
run(4)
assert(said == "Konec, vlak Karel zmizel: Hradčanská." and not ghosts.p1)

-- The own train ------------------------------------------------------------------
local function train(name)
    local loco = object(name, {train = object("body")})
    loco.Loco = loco
    function loco.train:K2_GetComponentLocation() return {X = 100000, Y = -100000, Z = 5800} end
    function loco.train:K2_GetComponentRotation() return {Pitch = 0, Yaw = 0, Roll = 0} end
    function loco:deleteTrain() mark("deleted") self.dead, self.train.dead = true, true end
    function loco:reset_camera() mark("camera") end
    function loco:move_camera() end
    cars = {loco}
    return loco
end
local function drives(loco) loco.AttachPawn, context.Pawn = body, loco own.loco(context) end
local LEAVE = "InpActEvt_IA_control_K2Node_EnhancedInputActionEvent_31"

fresh("hradcanska")
local loco = train("BP_Train_1")
loco[LEAVE] = function(self) mark("key") context.Pawn, self.AttachPawn = body, nil end
drives(loco)
local key = vanish.key(context)
assert(key and vanish.export(context) == ',"train_key":"' .. key .. '"')
payload.vanish.own = {no = 10, key = "other", text = "Tvůj: {station}.", short = "Tvůj."}
run(1)
assert(#log == 0, "another train stays")
payload.vanish.own = {no = 11, key = key, text = "Tvůj: {station}.", short = "Tvůj."}
busy = true
run(1)
assert(#log == 0, "not in the middle of another way")
busy = nil
run(5)
assert(has("key") < has("put") and has("put") < has("deleted") and not has("possess"), table.concat(log, " "))
assert(said == "Tvůj: Hradčanská." and on_platform("hradcanska") and vanish.export(context) == "")
log = {}
run(20)
assert(#log == 0, "once")

-- The key of the game does nothing: the same steps one by one.
fresh("hradcanska")
loco = train("BP_Train_2")
loco.HUDtrain = object("hud", {RemoveFromParent = function() mark("hud") end})
drives(loco)
payload.vanish.own = {no = 12, key = vanish.key(context), text = "{station}", short = "Tvůj."}
run(8)
assert(has("camera") < has("off") and has("off") < has("possess") and has("possess") < has("controls") and has("hud") and has("put") < has("deleted"))

-- He cannot get out at all: he keeps the train, and it has another name for the room.
fresh("hradcanska")
loco = train("BP_Train_3")
drives(loco)
loco.AttachPawn = nil
key = vanish.key(context)
payload.vanish.own = {no = 13, key = key, text = "{station}", short = "Tvůj."}
run(12)
assert(not has("deleted") and not opened and vanish.key(context) ~= key and context.Pawn == loco)

-- Beside the train nobody is moved.
fresh("hradcanska")
loco = train("BP_Train_4")
drives(loco)
context.Pawn = body
body.at = {X = 100000, Y = -99000, Z = 5900}
payload.vanish.own = {no = 14, key = vanish.key(context), text = "{station}", short = "Tvůj."}
run(1)
assert(has("deleted") and not has("put") and covers == 0 and said == "Tvůj.")
-- But who stands inside is.
fresh("hradcanska")
loco = train("BP_Train_5")
drives(loco)
context.Pawn = body
body.at = {X = 100300, Y = -100000, Z = 5990}
payload.vanish.own = {no = 15, key = vanish.key(context), text = "{station}", short = "Tvůj."}
run(4)
assert(has("put") < has("deleted") and said == "Hradčanská")
io.write("BisGhost vanish harness passed\n")
