-- The guards of the fireworks: they have a name, and to who asks they say something about the
-- fireworks, by day, during them and after them, each his own words.
package.path = assert(arg[1]):match("^(.*[/\\])") .. "?.lua;" .. package.path
local function object(fields)
    local item = fields or {}
    function item:IsValid() return not self.dead end
    function item:GetAddress() return tostring(self) end
    return item
end
StaticFindObject = function() return nil end
FName, FText = function(name) return name end, function(text) return text end
local ue, assets, widget, lang = require("ghost_unreal"), require("brno_asset"), require("ghost_widget"), require("ghost_lang")
local mushroom, recording = require("ghost_mushroom"), require("ghost_recording")
local now, shown, actors = 0, {}, {}
assets.get = function(path) return object({path = path}) end
ue.spawn = function() return nil end
ue.components = function() return {} end
ue.destroy = function(actor) if actor then actor.dead = true end end
mushroom.empty = function(_, pose) return object({at = pose.point, K2_SetActorLocation = function(self, p) self.at = {x = p.X, y = p.Y} end}) end
local loaded = {}
recording.load = function(mouth, spec) loaded[spec.name] = mouth return {seconds = 1, component = object()} end
recording.usable, recording.waiting, recording.again = function() return true end, function() return false end, function() return false end
widget.create = function(_, text) shown[#shown + 1] = text return {} end
widget.remove = function() end
local world = object({SpawnActor = function(_, class, at)
    -- The game pushes a new one out of the ground.
    local actor = object({class = class.path, at = {X = at.X, Y = at.Y, Z = at.Z + 3}, Mesh = object({K2_SetRelativeLocation = function() end}), CharacterMovement = object()})
    function actor:K2_GetActorLocation() return self.at end
    function actor:K2_SetActorLocation(p) self.at = {X = p.X, Y = p.Y, Z = p.Z} end
    actors[#actors + 1] = actor
    return actor
end})
local crew, talk, guards, evening, show = require("brno_crew"), require("brno_talk"), require("brno_crew_talk"), require("brno_evening"), require("brno_show")
local places = require("brno_crew_places").people
local base = {x = 950000, y = -950000, z = 10000}

crew.hurry = true
for _ = 1, 40 do now = now + 300 crew.tick(world, base, now) end
assert(#actors == #places)
for index, spec in ipairs(places) do
    assert(actors[index].Name == lang.text(spec.who == "guard" and "brno.crew.guard" or "brno.crew.worker"), tostring(actors[index].Name))
end
-- They stand exactly where the plan says, also when the game puts them elsewhere later.
local function stands(index) return math.abs(actors[index].at.Z - base.z - places[index].z - 95 - (places[index].does == "idle2" and 11.9 or 0)) < 1e-6 and actors[index].at.X == base.x + places[index].x end
for index in ipairs(places) do assert(stands(index), "pushed away at the beginning") end
for index in ipairs(places) do actors[index].at.Z = actors[index].at.Z + (index % 2 == 0 and 3 or -5) end
for _ = 1, #places do now = now + 300 crew.tick(world, base, now) end
for index in ipairs(places) do assert(stands(index), "sunk later") end
lang.hear("en")
now = now + 300
crew.tick(world, base, now)
assert(actors[5].Name == lang.text("brno.crew.guard") and actors[5].Name ~= "Hlídač", "the name follows the language")
lang.hear("cs")
now = now + 300
crew.tick(world, base, now)

local pressed, mouse = false, false
local context = object({WasInputKeyJustPressed = function() return pressed end})
local sounds = {bells = {seconds = 60}, fanfare = {seconds = 32}}
local specs = {}
for name in pairs(talk.LINES) do specs[name] = {name = name, file = name .. ".wav", seconds = 1} end
local at
-- He stands ``away`` cm in front of the person and looks at him, or away from him.
local function stand(spec, seconds, away, back)
    local r = math.rad(spec.yaw)
    at = {world = world, context = context, base = base, seconds = seconds, sounds = sounds,
        player = {x = base.x + spec.x + math.cos(r) * away, y = base.y + spec.y + math.sin(r) * away, z = base.z + spec.z},
        ahead = {x = -math.cos(r) * (back and -1 or 1), y = -math.sin(r) * (back and -1 or 1), z = 0}}
end
local function run(ms, quiet)
    for _ = 1, ms // 20 do
        now = now + 20
        at.now = now
        context.bShowMouseCursor = mouse
        guards.tick(at, quiet)
        talk.tick(world, context, base, at.player, specs, nil, false, true, now)
    end
end
local function ask(quiet)
    shown, pressed = {}, true
    run(20, quiet)
    pressed = false
    local said = shown[1]
    run(5000)
    assert(#shown <= 1, "one press, one line")
    return said
end
local function text(name) return lang.text("game.said", {text = lang.text(talk.LINES[name])}) end

local begins = 20 * 3600 + evening.plan(sounds).show
local DAY, SHOW, NIGHT, MORNING = 15 * 3600, begins + 60, begins + show.LENGTH_S + 60, 5 * 3600 + 60
assert(guards.part(begins - 1, sounds) == "day" and guards.part(begins + 1, sounds) == "show")
assert(guards.part(begins + show.LENGTH_S + 1, sounds) == "night" and guards.part(3600, sounds) == "night" and guards.part(MORNING, sounds) == "day")
local number, heard = 0, {}
for _, spec in ipairs(places) do
    local voice = "pyrotechnik"
    if spec.who == "guard" then number = number + 1 voice = "hlidac" .. ("abcd"):sub(number, number) end
    local wanted = spec.who == "guard" and {{DAY, "1"}, {DAY, "2"}, {DAY, "1"}, {SHOW, "3"}, {NIGHT, "4"}} or {{DAY, "1"}, {SHOW, "2"}, {NIGHT, "3"}}
    for _, one in ipairs(wanted) do
        stand(spec, one[1], 120)
        local said = ask()
        assert(said == text(voice .. one[2]), voice .. one[2] .. ": " .. tostring(said))
        heard[said] = true
    end
end
assert(number == 4)
local count = 0
for _ in pairs(heard) do count = count + 1 end
assert(count == 19, "nobody says what another says")

-- Who is far, looks elsewhere, has a menu open or listens to somebody gets nothing.
local guard = places[5]
stand(guard, DAY, 400) assert(ask() == nil)
stand(guard, DAY, 120, true) assert(ask() == nil)
stand(guard, DAY, 120) assert(ask(true) == nil)
mouse = true assert(ask() == nil) mouse = false
assert(ask() ~= nil)
-- Pressed again in the middle of a line, nothing starts over it.
shown, pressed = {}, true
run(600)
pressed = false
assert(#shown == 1)
run(5000)
-- Every guard's voice comes from his own place.
number = 0
for _, spec in ipairs(places) do
    if spec.who == "guard" then
        number = number + 1
        local mouth = loaded["hlidac" .. ("abcd"):sub(number, number) .. "1"]
        assert(mouth and math.abs(mouth.at.x - base.x - spec.x) < 1 and math.abs(mouth.at.y - base.y - spec.y) < 1)
    end
end
crew.release()
assert(#crew.people(base) == 0)
print("BisGhost Brno crew talk harness passed")
