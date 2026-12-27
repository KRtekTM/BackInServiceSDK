-- The player's own hand-held radio: what F does, the busy hand of the game, the
-- way to the mouth and what the SDK is told.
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
    return item
end
StaticFindObject = function(path) return object(path) end

local shape, handset = require("ghost_handset_shape"), require("ghost_handset")
local made, speaking = {}, nil
function shape.create(_, look)
    local item = object("radio", {RootComponent = object("root"), look = look})
    function item.RootComponent:SetMobility() end
    function item.RootComponent:K2_SetRelativeLocationAndRotation() end
    function item:K2_AttachToComponent() return true end
    function item:K2_SetActorRelativeLocation(at) self.at = at end
    function item:K2_SetActorRelativeRotation(turned) self.turned = turned end
    function item:K2_DestroyActor() self.dead = true end
    made[#made + 1] = item
    return item, item
end
function shape.speak(_, on) speaking = on end

local camera = object("camera")
function camera:K2_GetComponentLocation() return {X = 0, Y = 0, Z = 0} end
function camera:K2_GetComponentRotation() return {Pitch = 10, Yaw = 30, Roll = 0} end
local torch, equip = object("FLASHLIGHT_IITEM_BP_C"), object("equip")
local pawn = object("pawn", {equip_busy = false, equipped = false, FirstPersonCamera = camera, Equip = equip})
local owned, bought, told = true, false, 0
pawn.AC_Inventory = object("inventory")
function pawn.AC_Inventory:InventoryContainsItem(id, _, found)
    assert(id == "1" or id == "BisRadio")
    if id == "1" then found.ContainsNumber = owned else found.ContainsNumber = bought end
end
function pawn:GetVelocity() return {X = self.speed or 0, Y = 0, Z = 0} end
function pawn:K2_GetActorRotation() return {Pitch = 0, Yaw = 10, Roll = 0} end
local held, struck, game = {}, false, nil
local context = object("context", {Pawn = pawn, bShowMouseCursor = false})
function context:IsInputKeyDown(key) return held[key.KeyName] == true end
function context:WasInputKeyJustPressed() return struck end

local payload, now, aside, writing = {room = {radio = {handset = {base = "a.png"}}}}, 1000, 0, false
local function run(ms)
    for _ = 1, math.ceil(ms / 16) do
        now = now + 16
        -- The game: one second of moving the torch, meanwhile its key does nothing.
        if struck and not owned and not pawn.equip_busy then told = told + 1 end
        if struck and owned and not pawn.equip_busy then
            pawn.equipped, pawn.equip_busy, game = not pawn.equipped, true, now + 1000
            if pawn.equipped then equip.ChildActor = torch end
        end
        if game and now >= game then
            pawn.equip_busy, game = false, nil
            if not pawn.equipped then equip.ChildActor = nil end
        end
        handset.tick(object("world"), context, payload, aside, writing, now, 16)
        struck = false
    end
end
local function press(ms) struck = true run(ms or 2000) end
local function state() return tonumber(handset.export():match('^,"handset":%[10%.0,20%.0,(%d)%]$')) end
local function current() return made[#made] end

-- Torch, radio, nothing.
run(100)
press()
assert(pawn.equipped and #made == 0 and not handset.held() and handset.export() == "")
press(300)
assert(not pawn.equipped and handset.held() and #made == 0, "the torch goes down first")
run(2000)
assert(#made == 1 and current().look.base == "a.png" and handset.ready() and handset.fresh(now) and state() == 0)
assert(pawn.equip_busy == true, "the game does not take the torch out meanwhile")
assert(current().at.Y > 0 and speaking == false)
run(8000)
assert(handset.ready() and not handset.fresh(now), "the hint is only for the beginning")
press()
assert(current().dead and not handset.held() and not pawn.equipped and pawn.equip_busy == false and handset.export() == "")
press()
assert(pawn.equipped and #made == 1, "and again from the torch")

-- Writing brings it to the mouth, for a while also after the message.
press()
local calm = current().at
writing = true
run(500)
assert(state() == 1 and speaking and current().at.X < calm.X and current().at.Z > calm.Z)
writing = false
run(500)
assert(state() == 1 and speaking)
run(2000)
assert(state() == 0 and not speaking and math.abs(current().at.X - calm.X) < 1e-6)

-- With the marker in the right hand it is in the left one.
aside = 1
run(50)
assert(math.abs(current().at.Y + calm.Y) < 1e-6 and current().turned.Yaw == 190)
aside = 0
held.LeftShift = true
press()
assert(handset.ready(), "Shift+F is for the marker")
held.LeftShift = nil

-- The inventory: the hand is free for the game, and what it takes wins.
context.bShowMouseCursor = true
run(50)
assert(pawn.equip_busy == false)
press(50)
pawn.equipped, equip.ChildActor = true, object("OTHER_ITEM_C")
run(1500)
assert(not handset.held() and current().dead)
context.bShowMouseCursor, pawn.equipped, equip.ChildActor, pawn.equip_busy, game = false, false, nil, false, nil

-- Who has no torch goes straight to the radio.
owned = false
run(1100)
press()
assert(handset.ready() and state() == 0)
press()
assert(not handset.held() and handset.export() == "")
press()
assert(handset.ready() and told == 0, "the game does not say that there is no torch")
press()
context.bShowMouseCursor = true
run(50)
assert(pawn.equip_busy == false, "from the inventory something else can be taken")
context.bShowMouseCursor, owned = false, true
run(1100)
assert(pawn.equip_busy == false)
press()
assert(pawn.equipped and not handset.held(), "a torch bought meanwhile works")
press()
press()
owned = false
run(1100)
press()

-- In a cab and without the chat of the room everything is as the game had it.
pawn.Loco = object("train")
run(16)
assert(current().dead and pawn.equip_busy == false and handset.export() == "")
pawn.Loco = nil
run(50)
press()
assert(handset.ready())
-- A room where it has to be bought: only the torch until then.
payload.config = {buy_equipment = true}
run(1100)
assert(not handset.held() and pawn.equip_busy == false)
press()
assert(not handset.held() and handset.export() == "")
bought = true
run(1100)
owned = false
run(1100)
press()
assert(handset.ready())
payload.room.radio = nil
run(16)
assert(current().dead and pawn.equip_busy == false and not handset.held())
press()
assert(not handset.held())
io.write("BisGhost handset harness passed\n")
