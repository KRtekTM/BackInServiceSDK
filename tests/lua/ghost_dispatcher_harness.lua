-- The voice of the dispatcher in the conversations of the game itself.
local script_path = assert(arg[1])
local folder = script_path:match("^(.*[/\\])")
package.path = folder .. "?.lua;" .. package.path

local seconds, now, objects, calls = 0, 0, {}, 0
local function named(name) return {ToString = function() return name end} end
local function object(name, class, fields)
    local item = fields or {}
    item.IsValid = function(self) return not self.gone end
    item.GetFName = function() return named(name) end
    item.GetFullName = function() return (class or "Object") .. " /Game/Map." .. name end
    item.GetClass = function() return object(class or "Object") end
    objects["/Game/Map." .. name] = item
    return item
end
StaticFindObject = function(path)
    if path == "/Script/Engine.Default__GameplayStatics" then
        return {IsValid = function() return true end, GetTimeSeconds = function() return seconds end}
    end
    local item = objects[path]
    return item and not item.gone and item or {IsValid = function() return false end}
end

-- As the component of the engine: its two functions change the sound that plays (``heard``)
-- and leave the properties alone.
local function speaker(name, enabled, frequency)
    local values = {bEnableLowPassFilter = enabled or false, LowPassFilterFrequency = frequency or 20000}
    local item = object(name, "AudioComponent", {heard = {bEnableLowPassFilter = values.bEnableLowPassFilter, LowPassFilterFrequency = values.LowPassFilterFrequency}})
    item.IsPlaying = function(self) return self.on == true end
    item.SetLowPassFilterEnabled = function(self, value)
        assert(not self.gone, "called on a radio that is gone")
        calls = calls + 1 if self.deaf then error("no such function") end item.heard.bEnableLowPassFilter = value
    end
    item.SetLowPassFilterFrequency = function(self, value) assert(not self.gone) calls = calls + 1 item.heard.LowPassFilterFrequency = value end
    return setmetatable(item, {__index = values, __newindex = function(self, key, value)
        assert(values[key] == nil, "written past the functions of the engine") rawset(self, key, value)
    end})
end
local function phone(name, class, voice)
    local item = object(name, class, {hovor = voice})
    return object(name .. "_ball", "SphereComponent", {GetOwner = function() return item end})
end

local dispatcher = require("ghost_dispatcher")
local first, second, other, pawn, context
local function begin(enabled, frequency)
    dispatcher.reset()
    calls = 0
    first, second, other = speaker("hovor1", enabled, frequency), speaker("hovor2"), speaker("own_voice")
    pawn = object("train", "BP_Train_C", {Loco = object("loco"), AC_Interact_Basic_CAB = {comp_able = phone("phone1", "BP_ECS_PART_Phone_C", first)}})
    context = {Pawn = pawn}
end
local function wait(time, still, step)
    for _ = 1, math.floor(time / 0.02 + 0.5) do
        now = now + 20
        if not still then seconds = seconds + 0.02 end
        dispatcher.tick({}, context, now)
    end
end
local function play(item, name) item.Sound, item.on = object(name, "SoundWave"), true end
local function stop(item) item.on = false end
local function cut(item) return item.heard.bEnableLowPassFilter == true and item.heard.LowPassFilterFrequency == 2000 end
local function plain(item, enabled, frequency)
    return item.heard.bEnableLowPassFilter == (enabled or false) and item.heard.LowPassFilterFrequency == (frequency or 20000)
end

-- He answers, then the driver confirms.
begin() wait(1) assert(calls == 0)
play(first, "S_odpoved_OK") wait(0.3) assert(cut(first))
wait(6) assert(cut(first) and calls == 2, "set once, not again and again")
wait(0.8) assert(plain(first), "the driver keeps his voice")
wait(5) assert(plain(first) and calls == 4)
stop(first) wait(1) assert(plain(first))

-- The driver asks: tones first, then the dispatcher answers.
play(first, "S_zadost_cesta") wait(3.3) assert(plain(first))
wait(0.5) assert(cut(first)) wait(1.5) assert(cut(first)) wait(0.4) assert(plain(first))
stop(first) wait(0.2)
-- The same recording once more counts from its new start.
play(first, "S_zadost_cesta") wait(3.3) assert(plain(first)) wait(0.5) assert(cut(first))
-- Cut off in the middle.
stop(first) wait(0.2) assert(plain(first))

-- Every recording: where he speaks alone it lasts to the end.
for name, last in pairs({S_odpoved_wait = 6.1, S_odpoved_wait_depo = 4.5, S_odpoved_waitOK = 8.8}) do
    begin() wait(0.5) play(first, name) wait(0.2) assert(cut(first)) wait(last - 0.2) assert(cut(first)) stop(first) wait(0.2) assert(plain(first))
end
for name, last in pairs({S_odpoved_OK_depo = 6.7, S_odpoved_waitOK_depo = 5.5, S_zadost_cesta_depo = 5.4}) do
    begin() wait(0.5) play(first, name) wait(last - 0.2) assert(cut(first), name) wait(0.4) assert(plain(first), name)
end

-- One recording right after another.
begin() wait(0.5) play(first, "S_odpoved_wait") wait(2) assert(cut(first)) play(first, "S_zadost_cesta") wait(0.3) assert(plain(first))

-- What the game had set is there again, and what is already muffled stays so.
begin(true, 9000) wait(0.5) play(first, "S_odpoved_wait") wait(1) assert(cut(first)) stop(first) wait(0.2) assert(plain(first, true, 9000))
begin(true, 1500) wait(0.5) play(first, "S_odpoved_wait") wait(1) assert(plain(first, true, 1500) and calls == 0)

-- While the game is paused, the recording stands too.
begin() wait(0.5) play(first, "S_odpoved_OK") wait(6) wait(30, true) assert(cut(first)) wait(0.4) assert(cut(first)) wait(0.8) assert(plain(first))

-- Other sounds of the same radio, and other speakers.
begin() wait(0.5) play(other, "S_odpoved_OK")
for _, name in ipairs({"S_radio_noise", "Phone_zvednout", "dejvicka", "ImportedSoundWave_1"}) do play(first, name) wait(1) stop(first) wait(0.2) end
assert(calls == 0 and plain(first) and plain(other))

-- He looks elsewhere while he waits for the answer.
begin() wait(0.5) pawn.AC_Interact_Basic_CAB.comp_able = object("lever", "SphereComponent", {GetOwner = function() return object("deck", "BP_deck_C") end})
play(first, "S_odpoved_OK") wait(1) assert(cut(first))
-- Then at another radio.
pawn.AC_Interact_Basic_CAB.comp_able = phone("phone2", "BP_8171_PART_Phone_C", second) wait(0.2) assert(plain(first))
play(second, "S_odpoved_wait") wait(0.3) assert(cut(second))
-- He leaves the cab, or the mod ends.
pawn.Loco = nil wait(0.2) assert(plain(second))
begin() wait(0.5) play(first, "S_odpoved_wait") wait(1) context.Pawn = nil wait(0.2) assert(plain(first))
begin() wait(0.5) play(first, "S_odpoved_wait") wait(1) dispatcher.release() assert(plain(first))

-- The train or the whole map disappears: nothing is called on it.
begin() wait(0.5) play(first, "S_odpoved_wait") wait(1) first.gone = true calls = 0 wait(1) assert(calls == 0)
begin() wait(0.5) play(first, "S_odpoved_wait") wait(1) calls = 0 dispatcher.reset() wait(0) assert(calls == 0)

-- A start nobody saw: at the first look, or in a frame that took too long.
begin() play(first, "S_odpoved_OK") wait(2) assert(calls == 0)
begin() wait(0.5) play(first, "S_odpoved_OK") seconds = seconds + 1 wait(2) assert(calls == 0)

-- When the engine does not obey, everything goes back and it is not tried again.
begin() wait(0.5) first.deaf = true play(first, "S_odpoved_wait") wait(0.3)
assert(first.heard.bEnableLowPassFilter == false and first.heard.LowPassFilterFrequency == 20000)
calls = 0 stop(first) wait(0.2) play(first, "S_odpoved_wait") wait(2) assert(calls == 0)

-- One word turns it off.
local file = assert(io.open(folder .. "ghost_dispatcher.lua", "rb"))
local source, changed = file:read("a"):gsub("local ON = true", "local ON = false")
file:close()
assert(changed == 1)
dispatcher = assert(load(source))()
begin() wait(0.5) play(first, "S_odpoved_wait") wait(1) assert(calls == 0 and plain(first))

print("BisGhost dispatcher harness passed")
