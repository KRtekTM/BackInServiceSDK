-- The sounds of the cans: files of the SDK, each wave in one place at a time.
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

local waves, components, asked, rubs = {object("music", {Duration = 6.0})}, {}, 0, 0
package.preload.ghost_mushroom = function() return {empty = function()
    local actor = object("speaker")
    function actor:AddComponentByClass()
        local item = object("component", {AttenuationOverrides = {}})
        function item:SetSound(wave) self.wave = wave end
        function item:SetVolumeMultiplier(loud) self.loud = loud end
        function item:Play()
            for _, other in ipairs(components) do assert(not other.playing or other.wave ~= self.wave, "a wave in two places") end
            self.playing = true
        end
        function item:FadeOut() self.playing = false end
        components[#components + 1] = item
        return item
    end
    function actor:K2_TeleportTo(point) self.point = point return true end
    function actor:K2_DestroyActor() self.dead = true end
    return actor
end} end
StaticFindObject = function(path)
    return object(path, {
        CreateRuntimeAudioImporter = function() return object("importer", {ImportAudioFromFile = function(_, file)
            asked = asked + 1
            local wave = object("wave", {Duration = file == "hiss.wav" and 6.0 or 2.5, file = file})
            function wave:SetLooping(on) self.loops = on end
            waves[#waves + 1] = wave
        end}) end,
        SpawnSoundAtLocation = function() rubs = rubs + 1 end,
    })
end
FindAllOf = function() return waves end

local hiss = require("ghost_hiss")
local look = {hiss = {file = "hiss.wav", seconds = 6.0}, shake = {file = "shake.wav", seconds = 2.5}}
local now, here = 0, {x = 0, y = 0, z = 0}
local function tick(ms, with)
    for _ = 1, math.ceil(ms / 20) do now = now + 20 hiss.tick(object("world"), with or look, now) end
end
local function sounding(file)
    local count, loud = 0, nil
    for _, item in ipairs(components) do if item.playing and item.wave.file == file then count, loud = count + 1, item.loud end end
    return count, loud
end

hiss.tick(object("world"), nil, now)
assert(#components == 0 and not hiss.start(here, nil), "without the files it is silent")
tick(3000)
assert(asked == 6 and #components == 6)
for _, item in ipairs(components) do
    assert(item.wave ~= waves[1] and (item.wave.loops == true) == (item.wave.file == "hiss.wav"), "the hiss goes round and round")
end

-- Three can spray at once, a fourth one waits for a free wave.
local own, near = hiss.start(here, nil), hiss.start({x = 1250, y = 0, z = 0}, 1250 ^ 2)
local count, loud = sounding("hiss.wav")
assert(own and near and count == 2 and near.actor.point.X == 1250 and math.abs(near.sound.component.loud / own.sound.component.loud - 0.25) < 1e-6)
assert(not hiss.start(here, 2600 ^ 2), "too far to hear")
assert(hiss.start(here, 100) and not hiss.start(here, 100))
tick(20000)
assert(sounding("hiss.wav") == 3, "as long as it is sprayed")
hiss.stop(own)
assert(sounding("hiss.wav") == 2 and not hiss.start(here, nil), "it still fades")
tick(400)
assert(hiss.start(here, nil))

-- The shaking sounds once from its beginning.
local state, began = {}, now
local function shake(ms) for _ = 1, ms / 20 do tick(20) hiss.rattle(state, here, nil, now - began) end end
shake(1000)
assert(sounding("shake.wav") == 1 and state.rattle)
hiss.still(state)
assert(sounding("shake.wav") == 0, "put away in the middle of it")
shake(200)
assert(sounding("shake.wav") == 0)
began = now
shake(100)
count, loud = sounding("shake.wav")
assert(count == 1 and loud > 0.3, "taken again")
local late = {}
hiss.rattle(late, here, nil, 1500)
assert(not late.rattle, "nobody hears the beginning in the middle")
assert(hiss.hand(0) == 1 and math.abs(hiss.hand(105) + 1) < 1e-9)

-- The marker rubs on the wall.
local writing = {}
for _ = 1, 100 do tick(20) hiss.write(object("world"), writing, here, nil, now) end
assert(rubs >= 3 and rubs <= 5)

-- Left room: nothing stays in the world.
hiss.tick(object("world"), nil, now)
assert(not hiss.start(here, nil))
hiss.stop(near)
tick(3000)
assert(asked == 12 and hiss.start(here, nil))
io.write("BisGhost hiss harness passed\n")
