-- Runs BisTelemetry once per case with a fake train and checks next_speed_limit.
local path = assert(arg[1])
local blinking = { playing = false }
function blinking:IsValid() return true end
function blinking:IsPlaying() return self.playing end

local function name(text) return { ToString = function() return text end } end
local train = { ["isPossess?"] = true, speedLIMIT = 80.0, last_blink_speed = 40, ARS_blinking = blinking }
function train:IsValid() return true end
function train:GetFName() return name("BP_Train_8171_C_1") end
function train:GetClass() return { GetFName = function() return name("BP_Train_8171_C") end } end
function train:GetFullName() return "BP_Train_8171_C BP_Train_8171_C_1" end
function train:GetAddress() return 1 end

local controller = { Pawn = train }
function controller:IsValid() return true end
function FindAllOf(class) return class == "BP_Train_8171_C" and { train } or nil end
function FindFirstOf(class) return class == "playerController_C" and controller or nil end

local tick, written
function LoopInGameThreadWithDelay(_, fn) tick = fn end
io.open = function() return { write = function(_, text) written = text end, close = function() end } end
dofile(path)

local function sent()
    tick()
    assert(written:find('"speed_limit":80.0', 1, true), written)
    return written:match('"next_speed_limit":([%d%.]+)')
end

assert(sent() == nil, "a finished blinking must not leave its speed behind")
blinking.playing = true
assert(tonumber(sent()) == 40)
train.last_blink_speed = 0
assert(tonumber(sent()) == 0, "the panel can blink zero")
train.ARS_blinking = nil
assert(sent() == nil)
print("BisTelemetry next speed harness passed")
