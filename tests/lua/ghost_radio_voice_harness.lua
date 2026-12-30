-- The spoken messages: from which radio they are heard, how loud, and one after another.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path
FName = function(name) return name end

local function object(name, fields)
    local item = fields or {}
    function item:IsValid() return not self.dead end
    function item:GetAddress() return tostring(self) end
    function item:GetFName() return {ToString = function() return name end} end
    return item
end

local waves, components, asked, mouths, phones, broken = {}, {}, 0, {}, {}, false
package.preload.ghost_mushroom = function() return {empty = function()
    local actor = object("mouth")
    function actor:AddComponentByClass()
        local item = object("component", {AttenuationOverrides = {}, plays = 0})
        function item:SetSound(wave) self.wave = wave end
        function item:SetVolumeMultiplier(loud) self.loud = loud end
        function item:Play() self.plays = self.plays + 1 end
        components[#components + 1] = item
        return item
    end
    function actor:K2_TeleportTo(point) self.point = point return true end
    function actor:K2_DestroyActor() self.dead = true end
    mouths[#mouths + 1] = actor
    return actor
end} end
local ready = false
package.preload.ghost_handset = function() return {ready = function() return ready end} end
StaticFindObject = function(path)
    return object(path, {CreateRuntimeAudioImporter = function() return object("importer", {ImportAudioFromFile = function(_, file)
        asked = asked + 1
        if not broken then waves[#waves + 1] = object("wave", {Duration = ({["a.wav"] = 2.0, ["s.wav"] = 0.1, ["f.wav"] = 0.2, ["long.wav"] = 18.0})[file] or 3.0, file = file}) end
    end}) end})
end
FindAllOf = function(class) return class == "BP_phone_MASTER_C" and phones or class == "ImportedSoundWave" and waves or {} end

local voice = require("ghost_radio_voice")
local A, B = {file = "a.wav", seconds = 2.0}, {file = "b.wav", seconds = 3.0}
local pawn = object("pawn", {Loco = nil})
local context = object("controller", {Pawn = pawn, PlayerCameraManager = object("camera", {GetCameraRotation = function() return {Pitch = 0, Yaw = 0, Roll = 0} end})})
local now, eyes, ghosts = 0, {x = 0, y = 0, z = 170}, {}
local function tick(ms) for _ = 1, math.ceil(ms / 20) do now = now + 20 voice.tick(object("world"), context, ghosts, eyes, now) end end
local function say(spec) return voice.say(spec, context, ghosts, eyes, now) end
local function plays() local count = 0 for _, item in ipairs(components) do count = count + item.plays end return count end

assert(not say(nil), "an own message is only written")
assert(not say(A), "without any radio around there is only the text")
tick(500)
assert(#mouths == 0 and asked == 0)

-- The own one only in the hand; loaded only once.
assert(not voice.listening(context))
ready = true
assert(voice.listening(context) and say(A))
tick(1000)
assert(plays() == 1 and asked == 1 and components[1].loud > 0 and mouths[1].point.X > 0 and mouths[1].point.Y > 0, "in the right hand")
ready = false
tick(40)
assert(components[1].loud == 0, "put away in the middle of it")
ready = true
tick(40)
assert(components[1].loud > 0)

-- One after another, and not without end.
assert(say(B) and say(A) and say(B) and not say(A))
tick(200)
assert(plays() == 1)
tick(1500)
assert(components[2] and asked == 2)
tick(1500)
assert(plays() == 2 and components[2].plays == 1)
tick(9000)
assert(plays() == 4 and asked == 2 and #components == 2)

-- In the cab it comes from its radio.
ready, pawn.Loco = false, object("train")
assert(voice.listening(context))
local function phone(x) return object("phone", {K2_GetActorLocation = function() return {X = x, Y = 0, Z = 100} end}) end
phones = {phone(5000), phone(90)}
assert(say(A))
tick(500)
assert(plays() == 5 and mouths[1].point.X == 90 and mouths[1].point.Z == 100)
tick(3000)
phones = {}
assert(say(A))
tick(500)
assert(plays() == 6 and mouths[1].point.X > 0 and mouths[1].point.X < 100, "a cab whose radio was not found")
tick(3000)

-- Somebody else's nearby, quieter with the distance.
pawn.Loco = nil
local eva = {on_foot = true, peer = {}, world_place = {point = {x = 600, y = 0, z = 100}}}
ghosts = {eva = eva}
assert(not say(A), "she has none in her hand")
eva.peer.handset = {0, 0, 0}
assert(say(A))
tick(500)
local loud = components[1].loud
assert(plays() == 7 and mouths[1].point.X == 600 and loud > 0 and loud < 0.5)
eva.world_place = {point = {x = 1500, y = 0, z = 100}}
tick(40)
assert(components[1].loud > 0 and components[1].loud < loud)
ghosts = {}
tick(40)
assert(components[1].loud == 0, "she left")
tick(3000)
ghosts = {eva = {in_cab = true, anchor = {point = {x = 300, y = 0, z = 0}}}}
assert(say(B))
tick(500)
assert(mouths[1].point.X == 300 and mouths[1].point.Z == 150)
ghosts.eva.anchor.point.x = 1900
tick(4000)
assert(not say(B), "too far")

-- The key of the radio beeps before the words and after them, and a written message has
-- only the beeps. Nothing starts before all of it is loaded.
tick(5000)
ready, ghosts = true, {}
local tones = {start = {file = "s.wav", seconds = 0.1}, finish = {file = "f.wav", seconds = 0.2}}
local first, order = #components, plays()
assert(voice.say(A, context, ghosts, eyes, now, tones))
tick(200)
assert(plays() == order, "not all of it is here")
tick(500)
local start, finish = components[first + 1], components[first + 2]
assert(start.plays == 1 and finish.plays == 0 and components[1].loud > 0)
tick(2400)
assert(finish.plays == 1 and plays() == order + 3)
tick(1000)
assert(voice.say(nil, context, ghosts, eyes, now, tones))
tick(200)
assert(start.plays == 2 and finish.plays == 1)
tick(900)
assert(finish.plays == 2 and plays() == order + 5)
tick(1000)
ready = false
assert(not voice.say(nil, context, ghosts, eyes, now, tones), "without any radio around no beeps")

-- A message for one cab only: no other radio plays it, not even the one in the hand.
tick(3000)
ready, pawn.Loco = true, nil
ghosts = {eva = {in_cab = true, anchor = {point = {x = 300, y = 0, z = 0}}}}
assert(not voice.say(A, context, ghosts, eyes, now, nil, voice.own_cab), "he does not sit in it")
pawn.Loco = object("train")
assert(voice.say(A, context, ghosts, eyes, now, nil, voice.own_cab))
tick(500)
assert(components[1].loud > 0.8)
pawn.Loco = nil
tick(40)
assert(components[1].loud == 0, "he left the cab, and the radios around do not take over")
tick(3000)
local with_her = true
local function hers(_, all) if with_her then return voice.their_cab(all.eva) end end
assert(voice.say(A, context, ghosts, eyes, now, nil, hers))
tick(500)
assert(mouths[1].point.X == 300 and mouths[1].point.Z == 150 and components[1].loud > 0.8, "as loud as for the driver")
with_her = false
tick(40)
assert(components[1].loud == 0, "she drives on alone")
-- An answer waits as long as the message before it takes, and only then may it give up.
tick(3000)
with_her = true
local long = {file = "long.wav", seconds = 18.0}
assert(voice.say(long, context, ghosts, eyes, now, nil, hers) and voice.say(A, context, ghosts, eyes, now, nil, hers, 20000))
local before = components[1].plays
tick(17000)
assert(components[1].plays == before, "not into her words")
tick(3000)
assert(components[1].plays == before + 1)

-- A recording that does not come holds nothing up for long.
voice.release()
assert(mouths[1].dead)
ready, broken, waves = true, true, {}
assert(say(A))
tick(16000)
broken = false
assert(say(B))
local before = plays()
tick(1000)
assert(plays() == before + 1)
io.write("BisGhost radio voice harness passed\n")
