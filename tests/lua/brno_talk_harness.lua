-- The player answers the police: one voice after another, the words as long as the voice,
-- and without a recording as if the player said nothing.
package.path = assert(arg[1]):match("^(.*[/\\])") .. "?.lua;" .. package.path
local function object(fields)
    local item = fields or {}
    function item:IsValid() return not self.dead end
    function item:GetAddress() return tostring(self) end
    return item
end
StaticFindObject = function() return nil end
FName, FText = function(name) return name end, function(text) return text end
local ue, mushroom, recording, widget = require("ghost_unreal"), require("ghost_mushroom"), require("ghost_recording"), require("ghost_widget")
local now, played, shown, mouths = 0, {}, {}, {}
mushroom.empty = function(_, pose)
    local mouth = object({at = pose.point})
    function mouth:K2_SetActorLocation(p) self.at = {x = p.X, y = p.Y, z = p.Z} end
    mouths[#mouths + 1] = mouth
    return mouth
end
ue.destroy = function(actor) if actor then actor.dead = true end end
recording.usable, recording.waiting, recording.again = function() return true end, function() return false end, function() return false end
recording.load = function(mouth, spec)
    local item = {seconds = spec.seconds, wave = not spec.broken and {} or nil, component = object()}
    function item.component:SetVolumeMultiplier(loud) self.loud = loud end
    function item.component:Play() played[#played + 1] = {name = spec.name, from = now, to = now + spec.seconds * 1000, loud = self.loud, mouth = mouth} end
    return item
end
widget.create = function(_, text) local one = {text = text, from = now} shown[#shown + 1] = one return one end
widget.remove = function(one) if one and not one.to then one.to = now end end
local talk = require("brno_talk")

local base, player = {x = 0, y = 0, z = 0}, {x = 2300, y = 9000, z = 190}
local context, specs = object({WasInputKeyJustPressed = function() return false end}), {}
local function run(ms)
    for _ = 1, ms // 20 do
        now = now + 20
        talk.tick(object(), context, base, player, specs, nil, false, false, now)
    end
end
local function begin(without)
    talk.release()
    played, shown, specs = {}, {}, {}
    for name in pairs(talk.LINES) do specs[name] = {name = name, file = name .. ".wav", seconds = 1 + #name / 10} end
    for name, how in pairs(without or {}) do if how == "missing" then specs[name] = nil else specs[name].broken = true end end
    talk.places.policajt, talk.places.policajtka = {x = 2300, y = 9200, z = 100}, {x = 2300, y = 9200, z = 100}
    run(2000)
end
local function names() local list = {} for _, one in ipairs(played) do list[#list + 1] = one.name end return table.concat(list, " ") end

local ASKED = {"hrac_priznani", "policajtka1", "policajt1"}
begin()
talk.perform(object(), ASKED, 200, now)
player = {x = 2350, y = 9000, z = 190}
run(400)
local mouth = played[1].mouth.at
assert(mouth.x == 2350 and mouth.z == 220, "the voice goes with the player")
assert(talk.busy())
run(15000)
assert(names() == table.concat(ASKED, " ") and not talk.busy(), names())
for index, one in ipairs(played) do
    assert(one.loud == 1, one.name .. " is heard like somebody at two metres")
    assert(shown[index].text == "„" .. require("ghost_lang").text(talk.LINES[one.name]) .. "“")
    assert(shown[index].to >= one.to, "the words are gone before the voice")
    assert(index == 1 or one.from >= played[index - 1].to, "two voices at once")
end
player = {x = 2300, y = 9000, z = 190}
-- Missing or broken: nothing of it is seen either and the police speak at once.
for _, how in ipairs({"missing", "broken"}) do
    begin({hrac_priznani = how})
    local at = now
    talk.perform(object(), ASKED, 200, now)
    run(15000)
    assert(names() == "policajtka1 policajt1" and #shown == 2 and played[1].from == at, names())
    assert(talk.answer(object(), "hrac_priznani", now) == 0)
end
-- To Hóstibař: he learns how long to wait, and nothing is said into the words of another.
begin()
local seconds = talk.answer(object(), "hrac_gampl", now)
assert(played[1].name == "hrac_gampl" and now + seconds * 1000 >= played[1].to)
assert(talk.answer(object(), "hrac_nechci", now) == 0 and #played == 1)
run(8000)
assert(not talk.busy())
-- KRtekTM never begins by himself, whatever is going on around him; he answers only key E.
begin()
do
    local krtek, asleep, quiet, key, cursor = {x = -1000, y = -4750, z = 213}, false, false, false, false
    local asks = object({WasInputKeyJustPressed = function() return key end})
    asks.bShowMouseCursor = false
    local at, ahead = {x = -900, y = -4900, z = 150}, {x = -0.5, y = 0.8, z = 0}
    local function stay(ms, sitting)
        for _ = 1, ms // 20 do
            now = now + 20
            talk.tick(object(), asks, base, at, specs, sitting ~= false and krtek or nil, asleep, quiet, now, ahead)
        end
    end
    local function press() key = true stay(20) key = false end
    local function offered()
        for _, one in ipairs(shown) do if not one.to and one.text:find("KRtekTM", 1, true) and one.text:find("[E]", 1, true) then return true end end
        return false
    end
    -- He comes, waits, goes far away and back, the guitarist falls asleep and wakes: silence.
    for _, y in ipairs({-9000, -5100, -4900, -4900, -9000, -4900}) do
        at.y = y
        for _, sleeps in ipairs({false, true, false}) do asleep = sleeps stay(20000) end
    end
    assert(#played == 0 and not talk.speaker(), "he speaks by himself: " .. names())
    assert(offered())
    press()
    assert(talk.speaker() == "krtek" and names() == "krtek1")
    stay(100)
    assert(not offered(), "nothing is offered while he speaks")
    press()
    assert(#played == 1, "a second press starts nothing")
    at.y = -9000                                   -- he goes away in the middle
    stay(20000)
    assert(not talk.busy() and not talk.speaker() and #played == 1 and not offered())
    at.y = -4900
    stay(100) press() stay(20000) press() stay(20000)
    assert(names() == "krtek1 krtek2 krtek1", names())
    asleep = true
    press() stay(20000) press() stay(20000)
    assert(names() == "krtek1 krtek2 krtek1 krtek2 krtek2", names())
    -- Not while the fireworks are on, not from behind, not from afar, not with a window open, not before he sits.
    local before = #played
    quiet = true stay(100) assert(not offered()) press() quiet = false
    ahead = {x = 0.5, y = -0.8, z = 0} stay(100) assert(not offered()) press() ahead = {x = -0.5, y = 0.8, z = 0}
    at.y = -5100 stay(100) assert(not offered()) press() at.y = -4900
    asks.bShowMouseCursor = true press() asks.bShowMouseCursor = false
    key = true stay(20, false) key = false
    assert(#played == before, "he spoke when nobody could ask")
    stay(100) assert(offered())
    talk.hush()
    assert(not offered(), "back in Prague nothing of it is seen")
end
-- While he speaks, his game waits; out of sight it is back on the clock of the room.
do
    local laptop = require("brno_laptop")
    assert(laptop.pause(1000, false, false) == 1000 and laptop.pause(1001, true, false) == 1001 and laptop.pause(1010, true, false) == 1001)
    assert(laptop.pause(1010.5, false, false) == 1001 and laptop.pause(1012.5, false, false) == 1003, "it goes on where it stopped")
    assert(laptop.pause(1020, true, false) == 1010.5 and laptop.pause(1030, false, true) == 1030 and laptop.pause(1031, false, false) == 1031)
end
talk.release()
for _, one in ipairs(mouths) do assert(one.dead) end
print("BisGhost Brno talk harness passed")
