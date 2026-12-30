-- The sounds of the city over the square in Brno: one loop, louder by day.
package.path = assert(arg[1]):match("^(.*[/\\])") .. "?.lua;" .. package.path
local function object(fields)
    local item = fields or {}
    function item:IsValid() return not self.dead end
    function item:GetAddress() return tostring(self) end
    return item
end
StaticFindObject = function() return nil end
local ue, mushroom, recording = require("ghost_unreal"), require("ghost_mushroom"), require("ghost_recording")
local loads, waits = {}, {}
mushroom.empty = function() return object() end
ue.destroy = function(actor) if actor then actor.dead = true end end
recording.load = function(_, spec)
    local sound = {spec = spec, component = object({AttenuationOverrides = {}})}
    function sound.component:SetVolumeMultiplier(loud) self.loud = loud end
    function sound.component:Play() self.playing = true end
    function sound.component:IsPlaying() return self.playing == true end
    loads[#loads + 1], waits[sound] = sound, 3
    return sound
end
recording.waiting = function(sound)
    if waits[sound] == 0 then return false end
    waits[sound] = waits[sound] - 1
    if waits[sound] == 0 then sound.wave = object({RewindPlaybackTime = function(self, at) self.at = at end}) end
    return true
end
local sounds = require("brno_sounds")
sounds.LOOPS = {}
local specs, now = {city = {file = "a.ogg", seconds = 60}}, 0
local function run(count, seconds, hush)
    for _ = 1, count do
        now = now + 200
        sounds.tick(object(), {x = 0, y = 0, z = 0}, specs, seconds, hush, now)
    end
end
run(60, 43200)
assert(#loads == 1)
local city = loads[1]
assert(city.component.playing and city.wave.bLooping)
assert(city.wave.at == 43200 % 60 and city.component.AttenuationOverrides.bSpatialize == false)
assert(math.abs(city.component.loud - 0.5) < 0.003)
run(60, 43200, true)
assert(math.abs(city.component.loud - 0.25) < 0.003, "it makes room for a talk")
run(60, 3 * 3600)
assert(city.component.loud > 0.19 and city.component.loud < 0.21, "at night it is quieter")
city.component.playing = false
run(1, 43200)
assert(city.component.playing, "it begins again")
sounds.release()
run(1, 43200)
assert(#loads == 2)
sounds.tick(object(), {x = 0, y = 0, z = 0}, nil, 43200, false, now + 1000)
print("BisGhost Brno sounds harness passed")
