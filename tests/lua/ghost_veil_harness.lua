-- The loading screen that stays until the parts of the map around the player are there.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path
local time, now = 100, 1000
os.clock = function() return time end
local said = {}
print = function(text) said[#said + 1] = text end

local function object(name, fields)
    local item = fields or {}
    item.alive = true
    function item:IsValid() return self.alive end
    function item:GetFName() return {ToString = function() return name end} end
    function item:GetClass() return object(name) end
    return item
end
local screens, picture, floor, frozen, deaf, falls = 0, true, true, false, 0, 0
local any = setmetatable({}, {__index = function(self, key) local child = setmetatable({}, getmetatable(self)) rawset(self, key, child) return child end})
StaticConstructObject = function(kind)
    local item = object(kind.name, {Image = any, Font = {}})
    for _, name in ipairs({"SetColorAndOpacity", "SetBrushResourceObject", "SetFont", "SetText"}) do item[name] = function() end end
    function item:AddChildToCanvas() return object("slot", {SetAnchors = function() end, SetAlignment = function() end, SetOffsets = function() end, SetPosition = function() end, SetAutoSize = function() end}) end
    function item:AddToViewport() screens = screens + 1 end
    function item:RemoveFromParent() screens = screens - 1 end
    return item
end
FName = function(value) return value end
FText = function(value) return value end
LoadAsset = function() end
local statics = {
    GameplayStatics = object("statics", {GetGameInstance = function() return object("game") end}),
    WidgetLayoutLibrary = object("layout", {GetViewportSize = function() return {X = 1920, Y = 1080} end, GetViewportScale = function() return 1 end}),
    KismetSystemLibrary = object("system", {LineTraceSingle = function() return floor end}),
}
StaticFindObject = function(path)
    if path:find("BIS_81", 1, true) and not picture then return nil end
    local name = path:match("%.([^%.]+)$")
    return statics[name:gsub("^Default__", "")] or object(name, {name = name})
end
FindAllOf = function() return {} end
FindFirstOf = function() end

local movement = object("movement", {DisableMovement = function() frozen = true end, SetMovementMode = function() frozen = false falls = falls + (floor and 0 or 1) end,
    StopMovementImmediately = function() end, IsFalling = function() return false end})
local walker = object("BP_FirstPersonCharacter_C", {CharacterMovement = movement, K2_GetActorLocation = function() return {X = 0, Y = 0, Z = 90} end, K2_TeleportTo = function() return true end})
local world = object("world")
local context = object("playerController_C", {Pawn = walker, GetWorld = function() return world end,
    SetIgnoreMoveInput = function(_, on) deaf = deaf + (on and 1 or -1) end, SetIgnoreLookInput = function() end})
local parts
local function part(name, fields)
    local item = object("part", fields)
    function item:GetWorldAssetPackageFName() return {ToString = function() return name end} end
    function item:IsLevelVisible() return self.visible == true end
    return item
end
local veil, curtain, landing = require("ghost_veil"), require("ghost_curtain"), require("ghost_landing")

local function frame(ms, off)
    ms = ms or 20
    now, time = now + ms, time + ms / 1000
    veil.guard()
    veil.tick(world, context, "Metromap_03_23", off, now)
    curtain.tick(now)
    landing.tick(context, nil, false, now, veil.up())
end
local function arrive(list)
    parts = list
    world.StreamingLevels = parts
    said = {}
    veil.reset() landing.reset() curtain.reset()
    veil.arm()
end
local function run(seconds, ms) for _ = 1, math.ceil(seconds * 1000 / (ms or 20)) do frame(ms) end end
local function open() return not veil.up() and not curtain.up() and screens == 0 and deaf == 0 and not frozen end
local function told(text) return #said == 1 and said[1]:find(text, 1, true) ~= nil end

-- Not in a map that was there before the mod.
veil.reset()
frame()
assert(open())

-- Everything is there: seen after a second.
arrive({part("a", {visible = true, bShouldBeVisible = true}), part("far", {bShouldBeVisible = false})})
frame()
assert(veil.up() and screens == 1 and deaf == 1, "from the first frame")
run(0.5)
assert(veil.up())
run(0.7)
assert(open() and told("(ready), parts of the map: 1 there, 0 missing"), said[1])
run(3)
assert(open() and #said == 1, "only once in a map")

-- A part is on its way, then it is there.
local late = part("b", {bShouldBeVisible = true, bShouldBeLoaded = true})
arrive({part("a", {visible = true, bShouldBeVisible = true}), late})
run(3)
assert(veil.up())
late.visible = true
run(0.6)
assert(veil.up(), "more may come")
run(0.8)
assert(open() and told("ready"))

-- One the game never brings does not hold him to the limit.
arrive({part("a", {visible = true}), part("never", {bShouldBeVisible = true})})
run(3.5)
assert(veil.up())
run(1.5)
assert(open() and told("nothing more comes"))
arrive({part("off", {bShouldBeVisible = true, bShouldBeLoaded = false})})
run(1.5)
assert(open() and told("ready"), "the game does not want that one")

-- A slow computer never runs smoothly, and one long stop does not take the screen away.
arrive({part("a", {visible = true})})
frame()
frame(5000)
assert(veil.up() and screens == 1)
run(2, 80)
assert(veil.up())
run(3, 80)
assert(open() and told("ready"))

-- Without a floor he is held to the limit and not let fall behind the screen.
floor, falls = false, 0
arrive({part("a", {visible = true})})
run(14.5)
assert(veil.up() and frozen and falls == 0)
run(1)
assert(open() and told("limit"))
floor = true

-- In a train there is no floor to look for and nobody touches how it stands.
context.Pawn = object("BP_Train_8171_C")
arrive({part("a", {visible = true})})
run(1.5)
assert(open() and told("ready"))
context.Pawn = nil
arrive({part("a", {visible = true})})
run(5)
assert(veil.up(), "nobody to look through yet")
context.Pawn = walker
run(1)
assert(open())

-- The limit holds although nothing else runs any more, and after an error.
arrive({part("b", {bShouldBeVisible = true})})
frame()
time = time + veil.LIMIT_S
veil.guard()
assert(screens == 0 and deaf == 0 and told("limit"))
arrive({})
frame()
veil.fail()
assert(screens == 0 and deaf == 0 and told("error"))

-- Another map in the middle of it.
arrive({part("b", {bShouldBeVisible = true})})
frame()
deaf = 0                          -- the player of the old map is gone
arrive({part("a", {visible = true})})
frame()
assert(veil.up() and screens == 1)
run(1.5)
assert(open())

-- Turned off, in the menu, without its picture, or when he has already looked around.
arrive({})
frame(20, true)
assert(open() and #said == 0)
arrive({})
frame()
frame(20, true)
assert(open() and told("off"))
arrive({})
veil.tick(world, context, "StartMenu", false, now)
assert(open())
picture = false
arrive({})
frame()
assert(screens == 0 and deaf == 0 and not veil.up() and said[#said]:find("no picture", 1, true))
picture = true
arrive({})
assert(veil.seek(0.5) == 0.1)
time = time + 0.7
assert(veil.seek(0.5) == 0.5)
frame()
assert(open() and #said == 0)
io.write("BisGhost veil harness passed\n")
