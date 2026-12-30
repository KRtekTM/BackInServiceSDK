local ue = require("ghost_unreal")
local recording = {}

-- Sounds from the files of the SDK, read by a plugin the game has. It answers later
-- and the new wave is known only by its length, which is exact to a sample. The game
-- reads its station announcements the same way and plays copies of them; one is only
-- 5 ms shorter than a line of Hóstibař.
local SAME_S = 0.001
local WAV, OGG = 2, 4       -- ERuntimeAudioFormat
local TRIES, IMPORTS, AGAIN_MS = 25, 4, 60000
local IDENTITY = {Rotation = {X = 0, Y = 0, Z = 0, W = 1}, Translation = {X = 0, Y = 0, Z = 0}, Scale3D = {X = 1, Y = 1, Z = 1}}

function recording.usable(spec)
    return type(spec) == "table" and type(spec.file) == "string" and type(spec.seconds) == "number"
end

local function import(item, spec, now)
    local importers = ue.object("/Script/RuntimeAudioImporter.Default__RuntimeAudioImporterLibrary")
    item.importer = importers and ue.result(importers, "CreateRuntimeAudioImporter")
    item.imports, item.tries, item.retry = (item.imports or 0) + 1, 0, now + 200
    if item.importer then ue.call(item.importer, "ImportAudioFromFile", spec.file, spec.file:find("%.ogg$") and OGG or WAV) end
end

-- How a component is heard: full up to ``near`` cm and silent from ``far`` on, or the same
-- everywhere, when its volume is up to the script. A sound takes this over when it begins to
-- play and keeps it until it ends, so it has to be set before.
local function spread(item)
    pcall(function()
        item.component.bOverrideAttenuation = true
        local a = item.component.AttenuationOverrides
        a.bAttenuate, a.bSpatialize = item.near ~= nil, true
        if item.near then
            a.AttenuationShapeExtents = {X = item.near, Y = 0, Z = 0}
            a.FalloffDistance = item.far - item.near
        end
    end)
end

-- Every recording has its own component on ``actor``, which also keeps the wave alive.
-- A wave sounds only in one place at a time. For ``near`` and ``far`` see above.
function recording.load(actor, spec, now, near, far)
    local item = {seconds = spec.seconds, near = near, far = far}
    local class = ue.object("/Script/Engine.AudioComponent")
    item.component = class and ue.result(actor, "AddComponentByClass", class, false, IDENTITY, false)
    if not ue.valid(item.component) then
        item.failed = math.huge
        return item
    end
    spread(item)
    item.old = {}
    for _, wave in ipairs(ue.find_all("ImportedSoundWave")) do item.old[ue.key(wave)] = ue.get(wave, "Duration") or 0 end
    import(item, spec, now)
    return item
end

-- Looks for the wave of ``item``. True as long as nothing else should be loaded: only
-- then a new wave can be the one that is awaited.
function recording.waiting(item, spec, now)
    if item.wave or item.failed then return false end
    if now < item.retry then return true end
    item.retry, item.tries = now + 200, item.tries + 1
    for _, wave in ipairs(ue.find_all("ImportedSoundWave")) do
        -- A wave thrown away meanwhile leaves its address to a new one, so an old one is known by both.
        local seconds = ue.get(wave, "Duration") or 0
        if item.old[ue.key(wave)] ~= seconds and math.abs(seconds - spec.seconds) < SAME_S then
            item.wave, item.old, item.importer = wave, nil, nil
            ue.call(item.component, "SetSound", wave)
            return true
        end
    end
    if item.tries < TRIES then return true end
    -- An import can get lost while the map is still being loaded.
    if item.imports < IMPORTS then import(item, spec, now) else item.failed, item.importer, item.imports = now + AGAIN_MS, nil, 0 end
    return true
end

-- What did not come is asked for again later, when the game has less to load.
function recording.again(item, spec, now)
    if not item.failed or now < item.failed then return false end
    item.failed = nil
    import(item, spec, now)
    return true
end

return recording
