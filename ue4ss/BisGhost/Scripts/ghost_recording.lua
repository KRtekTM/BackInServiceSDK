local ue = require("ghost_unreal")
local recording = {}

-- Sounds from the files of the SDK, read by a plugin the game has. It answers later
-- and the new wave is known only by its length, which is exact to a sample. The game
-- reads its station announcements the same way and plays copies of them; one is only
-- 5 ms shorter than a line of Hóstibař.
local SAME_S = 0.001
local TRIES, IMPORTS, AGAIN_MS = 25, 4, 60000
local IDENTITY = {Rotation = {X = 0, Y = 0, Z = 0, W = 1}, Translation = {X = 0, Y = 0, Z = 0}, Scale3D = {X = 1, Y = 1, Z = 1}}

function recording.usable(spec)
    return type(spec) == "table" and type(spec.file) == "string" and type(spec.seconds) == "number"
end

local function import(item, spec, now)
    local importers = ue.object("/Script/RuntimeAudioImporter.Default__RuntimeAudioImporterLibrary")
    item.importer = importers and ue.result(importers, "CreateRuntimeAudioImporter")
    item.imports, item.tries, item.retry = (item.imports or 0) + 1, 0, now + 200
    if item.importer then ue.call(item.importer, "ImportAudioFromFile", spec.file, 2) end
end

-- Every recording has its own component on ``actor``, which also keeps the wave alive.
-- A wave sounds only in one place at a time.
function recording.load(actor, spec, now)
    local item = {seconds = spec.seconds}
    local class = ue.object("/Script/Engine.AudioComponent")
    item.component = class and ue.result(actor, "AddComponentByClass", class, false, IDENTITY, false)
    if not ue.valid(item.component) then
        item.failed = math.huge
        return item
    end
    item.old = {}
    for _, wave in ipairs(ue.find_all("ImportedSoundWave")) do item.old[ue.key(wave)] = true end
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
        if not item.old[ue.key(wave)] and math.abs((ue.get(wave, "Duration") or 0) - spec.seconds) < SAME_S then
            item.wave, item.old, item.importer = wave, nil, nil
            ue.call(item.component, "SetSound", wave)
            pcall(function()
                item.component.bOverrideAttenuation = true
                item.component.AttenuationOverrides.bAttenuate = false
                item.component.AttenuationOverrides.bSpatialize = true
            end)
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
