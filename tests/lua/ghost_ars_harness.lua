-- "Limity ARS": the driven train has no speed limit while the room says so.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path

local function object(fields)
    local item = fields or {}
    function item:IsValid() return not self.dead end
    function item:GetAddress() return tostring(self) end
    return item
end
local ars = require("ghost_ars")
local walker, first, second = object(), object({speedLIMIT = 40}), object({speedLIMIT = 60})
local player, now = object({Pawn = first}), 100000
local function tick(config, ms)
    now = now + (ms or 16)
    ars.tick(player, config, now)
end
local OFF, ON = {ars_limits = false}, {ars_limits = true}
local function free(train) return train.speedLIMIT > 998 end

-- Everybody else keeps the limits: a room with them, an older relay, no room.
for _, config in ipairs({ON, {}, false}) do
    tick(config or nil)
    assert(first.speedLIMIT == 40)
end

tick(OFF)
assert(free(first) and second.speedLIMIT == 60, "only the driven train")
-- The next signal has its own limit.
first.speedLIMIT = 0
tick(OFF)
assert(free(first))
-- A short pause of the feed does not bring the limit back, leaving the room does.
tick(nil, 3000)
assert(free(first))
tick(OFF)
tick(nil, 6000)
assert(first.speedLIMIT == 0, "the limit of the last signal is back")
tick(OFF)
tick(ON)
assert(first.speedLIMIT == 0, "switched on again")

-- It stays without limits when the driver walks away or takes the cab at the other
-- end: the cab they left brakes the whole train by its own limit.
tick(OFF)
player.Pawn = walker
first.speedLIMIT = 20
tick(OFF)
assert(free(first))
player.Pawn = second
tick(OFF)
assert(free(first) and free(second), "both cabs of the train")
first.speedLIMIT = 0
tick(OFF)
assert(free(first), "a signal passed by the cab that was left")
tick(ON)
assert(first.speedLIMIT == 0 and second.speedLIMIT == 60, "each gets its own limit back")
tick(OFF)

-- The game itself has no limit in the depot, that must not turn into an older one.
second.speedLIMIT = 999
tick(OFF)
tick(ON)
assert(second.speedLIMIT == 999)

tick(OFF)
second.dead = true
tick(OFF)
ars.release()
player.Pawn = first
tick(OFF)
ars.release()
assert(first.speedLIMIT == 0, "unloading the mod")
print("BisGhost ars harness passed")
