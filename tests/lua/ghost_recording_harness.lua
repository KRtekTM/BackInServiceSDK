-- A new wave is found even at the address of one that was thrown away meanwhile.
package.path = assert(arg[1]):match("^(.*[/\\])") .. "?.lua;" .. package.path
StaticFindObject = function() return nil end
FName = function(name) return name end
local ue = require("ghost_unreal")
local function wave(address, seconds)
    return {Duration = seconds, IsValid = function() return true end, GetAddress = function() return address end}
end
local waves = {wave(1, 70), wave(2, 60.5)}
ue.find_all = function() return waves end
ue.object = function() return {} end
local component = {IsValid = function() return true end, AttenuationOverrides = {}}
function component:SetSound(sound) self.sound = sound end
local actor = {AddComponentByClass = function() return component end, IsValid = function() return true end}
local recording = require("ghost_recording")

local spec = {file = "b.wav", seconds = 60.5}
local item = recording.load(actor, spec, 0)
assert(recording.waiting(item, spec, 200) and not item.wave, "an old wave as long as the new one is not it")
waves = {wave(1, 60.5), waves[2]}
assert(recording.waiting(item, spec, 400) and item.wave == waves[1] and component.sound == waves[1], "the new one is at an old address")
assert(not recording.waiting(item, spec, 600))
print("BisGhost recording harness passed")
