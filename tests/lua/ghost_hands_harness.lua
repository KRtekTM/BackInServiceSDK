-- With the bucket of the punishment in Brno: what was in the hand goes away, nothing can be
-- taken out by any key, and all of it is possible again the moment the bucket is gone.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path
FName = function(text) return text end

local function object(name, fields)
    local item = fields or {}
    item.name = name
    function item:IsValid() return not self.dead end
    function item:GetAddress() return tostring(self) end
    function item:GetFName() return {ToString = function() return name end} end
    function item:GetClass() return object(name) end
    function item:K2_SetActorRelativeLocation(at) self.at = at end
    function item:K2_SetActorRelativeRotation() end
    function item:K2_AttachToComponent() return true end
    function item:K2_DestroyActor() self.dead = true end
    return item
end
StaticFindObject = function(path) return object(path) end

local can, hiss, shape = require("ghost_can"), require("ghost_hiss"), require("ghost_handset_shape")
local chore, spray, handset, hands = require("brno_chore"), require("ghost_spray"), require("ghost_handset"), require("ghost_hands")
local bucket = false
assert(chore.holds() == false)
chore.holds = function() return bucket end
local things, hissing, written = {}, false, 0
local function thing(name)
    local item = object(name, {RootComponent = object("root")})
    function item.RootComponent:SetMobility() end
    function item.RootComponent:K2_SetRelativeLocationAndRotation() end
    things[#things + 1] = item
    return item, item
end
can.create = function() return thing("tool") end
shape.create = function() return thing("radio") end
shape.speak = function() end
hiss.rattle, hiss.still = function() end, function() end
hiss.write = function() written = written + 1 end
hiss.start = function() hissing = true return "playing" end
hiss.stop = function(playing) if playing then hissing = false end end
spray.aim = function() return {place = {point = {x = 50, y = 0, z = 0}, rotation = {pitch = 0, yaw = 0, roll = 90}}} end
spray.nothing = function() return false end

-- The player of the game with its torch, as BP_FirstPersonCharacter works.
local now, clocks = 1000, {}
local function player()
    local camera = object("camera")
    function camera:K2_GetComponentLocation() return {X = 0, Y = 0, Z = 0} end
    function camera:K2_GetComponentRotation() return {Pitch = 0, Yaw = 0, Roll = 0} end
    local pawn = object("pawn", {equip_busy = false, equipped = false, FirstPersonCamera = camera, Equip = object("equip"), Timeline = object("timeline")})
    function pawn:GetVelocity() return {X = 0, Y = 0, Z = 0} end
    function pawn:K2_GetActorRotation() return {Pitch = 0, Yaw = 0, Roll = 0} end
    pawn.AC_Inventory = object("inventory")
    function pawn.AC_Inventory:InventoryContainsItem(_, _, found) found.ContainsNumber = true end
    function pawn.Timeline:Stop() clocks.arm = nil end
    pawn["UnEquip FAST"] = function(self)
        self.equipped = false
        if self.Equip.ChildActor then self.Equip.ChildActor.light = 0 end
        clocks.gone = clocks.gone or now + 1000
    end
    return pawn
end
local pawn = player()
local held, struck = {}, {}
local context = object("context", {Pawn = pawn, bShowMouseCursor = false})
function context:IsInputKeyDown(key) return held[key.KeyName] == true end
function context:WasInputKeyJustPressed(key) return struck[key.KeyName] == true end
local function take_out()
    if pawn.equip_busy then return end
    pawn.equipped, pawn.equip_busy, clocks.arm = not pawn.equipped, true, now + 700
    if pawn.equipped then
        pawn.Equip.ChildActor = object("FLASHLIGHT_IITEM_BP_C", {light = 200})
    else clocks.gone = now + 1000 end
end
local payload = {player_id = "me", spray = {base = "can", marker = "marker", paint = "paint"}, room = {radio = {handset = {base = "a.png"}}}}
local function run(ms)
    for _ = 1, math.max(1, ms // 20) do
        now = now + 20
        -- The keys of the game come before the script.
        if struck.F then take_out() end
        if clocks.arm and now >= clocks.arm then clocks.arm, pawn.equip_busy = nil, false end
        if clocks.gone and now >= clocks.gone then clocks.gone = nil if not pawn.equipped then pawn.Equip.ChildActor = nil end end
        spray.tick(object("world"), context, payload, {}, true, now, 20)
        handset.tick(object("world"), context, payload, spray.passed(), false, now, 20)
        hands.tick(context)
        struck = {}
        if bucket then assert(pawn.equip_busy, "the hand is never free for the game") end
    end
end
local function press(key, ms) struck[key] = true run(ms or 1500) end
local function shifted(ms) held.LeftShift = true run(20) press("F", 20) held.LeftShift = nil run(ms or 1500) end
local function out() local n = 0 for _, one in ipairs(things) do if not one.dead then n = n + 1 end end return n end
local function nothing(why)
    assert(out() == 0 and not pawn.equipped and not pawn.Equip.ChildActor and spray.export() == "" and handset.export() == ""
        and not handset.held() and not handset.ready() and not hissing, why)
end
local function every_way()
    press("F") nothing("F") shifted() nothing("Shift+F")
    press("MouseScrollUp") press("MouseScrollDown") press("Enter") nothing("the wheel and the menu")
    take_out() run(1500) nothing("from the inventory")
    held.RightMouseButton = true press("RightMouseButton") held.RightMouseButton = nil nothing("painting")
end
local function give() bucket = true run(60) end
local function taken() bucket = false run(20) assert(pawn.equip_busy == false, "free in the same moment") nothing("nothing comes back by itself") end
local function works()
    press("F") assert(pawn.equipped and pawn.Equip.ChildActor.light == 200, "the torch")
    press("F", 3000) assert(handset.ready(), "the radio") press("F") assert(not handset.held())
    shifted() assert(spray.export():find('"spray"'), "the marker") shifted() shifted() run(1500) nothing("and all away")
end

-- Without the bucket nothing is different.
works()
-- An empty hand.
give() every_way() taken() works()
-- The torch, shining: dark at once, and gone within a second.
press("F") give() assert(pawn.Equip.ChildActor.light == 0 and not pawn.equipped) run(1200) nothing("the torch") every_way() taken() works()
-- F at the last moment before, on the way out and on the way back.
for _, ms in ipairs({20, 300, 680}) do
    press("F", ms) give() assert(pawn.Equip.ChildActor.light == 0) run(1500) nothing("half out") taken() works()
    press("F") pawn.equip_busy = false take_out() run(ms) give() run(1500) nothing("half away") taken() works()
end
-- The radio, with the message just being said.
press("F") press("F", 3000) assert(handset.ready()) give() nothing("the radio") every_way() taken() works()
-- The marker in the middle of a stroke with the key held, and the torch in the other hand.
press("F") shifted(4000) held.RightMouseButton = true press("RightMouseButton", 200)
assert(spray.export():find('"paint"')) give() written = 0
assert(spray.export() == "" and out() == 0) run(1500) nothing("the marker") assert(written == 0)
taken() assert(spray.export() == "" and spray.passed() == 0) run(500) nothing("a key still held paints nothing") held.RightMouseButton = nil works()
-- The hissing can.
shifted() shifted(4000) held.RightMouseButton = true press("RightMouseButton", 200) assert(hissing)
give() assert(not hissing) nothing("the can") held.RightMouseButton = nil taken() works()
-- A lost room or a silent SDK while he has it, and the end of the mod.
give() local room, look = payload.room, payload.spray
payload.room, payload.spray = nil, nil run(500) every_way() payload.room, payload.spray = room, look run(100) nothing("the SDK is back")
taken() works()
give() spray.release() handset.release() hands.release() assert(pawn.equip_busy == false, "the mod ends") bucket = false run(20) works()
-- Another body of the player, and a body with no hands at all.
give() local before = pawn pawn, clocks = player(), {} context.Pawn = pawn run(20) assert(before.equip_busy == false and pawn.equip_busy)
context.Pawn = nil hands.tick(context) assert(pawn.equip_busy == false) context.Pawn = pawn bucket = false run(20) works()
give() hands.reset() bucket = false pawn, clocks = player(), {} context.Pawn = pawn run(20) works()
-- Every way out of Brno takes the bucket: the trip home (also after 30 s without the room), another
-- map or the menu, the end of the mod, and the punishment itself when it fails.
local square, life = require("ghost_brno_square"), require("brno_life")
local let_go = 0
chore.release, chore.reset = function() let_go = let_go + 1 end, function() let_go = let_go + 1 end
for _, way in ipairs({"left", "reset", "release"}) do let_go = 0 square[way]() assert(let_go > 0, way) end
for name in pairs(life.on) do life.on[name] = name == "chore" end
chore.tick = function() error("broken") end
let_go = 0 pcall(life.tick, {now = 1, seconds = 1, base = {x = 0, y = 0, z = 0}, sounds = {}, eye = {x = 0, y = 0, z = 0}})
assert(let_go == 1 and life.problems.chore)
io.write("BisGhost hands harness passed\n")
