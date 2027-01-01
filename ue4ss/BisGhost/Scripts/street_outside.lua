-- What changes around a player who came up from the metro to the street: the sky of the game goes
-- on, as at the depot, with the hour of its clock, and Prague behind the houses is not drawn.
-- Everything comes back as it was. The square in Brno does the same in its own files.
local ue = require("ghost_unreal")
local outside = {}

-- The light of the game at the depot Hostivař.
local OPEN = {["Sun Light Intensity"] = 2, ["Moon Light Intensity"] = 0.05, ["Sky Light Intensity"] = 0.5}
local HOUR, HOUR_STEP, LOOK_MS = "Time of Day", 0.5, 500        -- 1200 is noon
local FAR_CM = 100000
outside.SUNRISE, outside.SUNSET = 6.75 * 3600, 17.25 * 3600
local SLICE_S, HASTE_S = 0.004, 0.02     -- of a frame for hiding, or for showing when it is dark anyway
local sky, before, due, clock, part
local seen, hidden, at, wanted           -- seen: what may be hidden; hidden: what is; at: how far in the list

function outside.reset()
    sky, before, due, clock, part = nil, nil, 0, nil, 1
    seen, hidden, at, wanted = nil, {}, 1, false
end
outside.reset()

-- Seconds since midnight in the game.
function outside.seconds()
    if not ue.valid(clock) then clock = ue.find_first("GLOBAL_TIME_C") end
    local ticks = ue.get(ue.get(clock, "Current Time"), "Ticks")
    return type(ticks) == "number" and ticks / 1e7 % 86400 or nil
end
function outside.dark(seconds) return seconds ~= nil and (seconds < outside.SUNRISE or seconds > outside.SUNSET) end

-- ``open`` says how much of the light of the open sky there is: 1 in the street, 0 deep in the passage,
-- where everything is as in the station, so nothing changes for the eye in the bend.
function outside.light(seconds, now, open)
    open = open or 1
    if not seconds or now < due and math.abs(open - part) < 0.02 then return end
    due, part = now + LOOK_MS, open
    if not ue.valid(sky) then sky = ue.find_first("Ultra_Dynamic_Sky_C") end
    if not sky then return end
    if not before then
        before = {hidden = ue.get(sky, "bHidden") == true, [HOUR] = ue.get(sky, HOUR)}
        for name in pairs(OPEN) do before[name] = ue.get(sky, name) end
    end
    local hour = seconds / 36
    if math.abs((ue.get(sky, HOUR) or 0) - hour) > HOUR_STEP then pcall(function() sky[HOUR] = hour end) end
    local hide = open == 0 and before.hidden
    if (ue.get(sky, "bHidden") == true) ~= hide then ue.call(sky, "SetActorHiddenInGame", hide) end
    for name, value in pairs(OPEN) do
        local from = before[name] or 0
        value = from + (value - from) * open
        if ue.get(sky, name) ~= value then pcall(function() sky[name] = value end) end
    end
end

-- What there is in Prague, asked once in the dark when he comes.
function outside.gather() seen, at = ue.find_all("Actor"), 1 end

local function hideable(actor, origin, own)
    if not ue.valid(actor) or ue.get(actor, "bHidden") ~= false or ue.key(actor) == own or not ue.valid(ue.get(actor, "RootComponent")) then return false end
    local kind = ue.class_name(actor) or ""
    -- The figures of other players come and go by themselves.
    if kind == "SkeletalMeshActor" or kind:find("Sky") or kind:find("Weather") or kind:lower():find("player") then return false end
    local p = ue.xyz_of(actor)
    return math.abs(p.x - origin.x) > FAR_CM or math.abs(p.y - origin.y) > FAR_CM
end

-- Hides Prague or shows it again, a little in every frame: all at once stopped the game for half a second.
-- Only what was seen is hidden, and only that is shown again. True when there is nothing left to do.
function outside.prague(away, origin, pawn, haste)
    if away ~= wanted then wanted, at = away, 1 end
    local ends = os.clock() + (haste and HASTE_S or SLICE_S)
    if away then
        local own = ue.valid(pawn) and ue.key(pawn)
        while seen and at <= #seen do
            local actor = seen[at]
            at = at + 1
            if hideable(actor, origin, own) then
                ue.call(actor, "SetActorHiddenInGame", true)
                hidden[#hidden + 1] = actor
            end
            if os.clock() >= ends then return false end
        end
        return true
    end
    while #hidden > 0 do
        local actor = table.remove(hidden)
        if ue.valid(actor) then ue.call(actor, "SetActorHiddenInGame", false) end
        if os.clock() >= ends then return #hidden == 0 end
    end
    return true
end

-- With ``little`` what is still hidden is shown bit by bit by outside.rest.
function outside.back(little)
    if not little then
        for _, actor in ipairs(hidden) do if ue.valid(actor) then ue.call(actor, "SetActorHiddenInGame", false) end end
        hidden = {}
    end
    seen, at, wanted = nil, 1, false
    if before and ue.valid(sky) then
        for name in pairs(OPEN) do if before[name] then pcall(function() sky[name] = before[name] end) end end
        if before[HOUR] then pcall(function() sky[HOUR] = before[HOUR] end) end
        if before.hidden then ue.call(sky, "SetActorHiddenInGame", true) end
    end
    sky, before, due, part = nil, nil, 0, 1
end
function outside.rest() if #hidden > 0 then outside.prague(false) end end

return outside
