local ue = require("ghost_unreal")
local motion = require("ghost_motion")
local events = require("ghost_events")
local crash = require("ghost_crash")
local ride = require("ghost_ride")
local notices = require("ghost_notices")
local radio = require("ghost_radio")
local spray = require("ghost_spray")
local handset = require("ghost_handset")
local forager = require("ghost_forager")
local tv = require("ghost_tv")
local fireworks = require("ghost_fireworks")
local passengers = require("ghost_passengers")
local crowd = require("ghost_crowd")
local traffic = require("ghost_traffic")
local sync = {}
local SIGNAL_CLASS = "BP_svetelna_navestidlo_A_Navestidlo_C"
local GATE_CLASS = "BP_hermetic_gate_Blueprint1_C"
-- Every control the player can open or close by hand, and how its Blueprint
-- exposes it. The kind is part of the shared id, so keep it stable.
local CONTROLS = {
    {class = GATE_CLASS, kind = "gate"},
    {class = "BP_vrata_C", kind = "depot", timeline = "DoorTimeline", state = "IsOpen"},
    {class = "BP_PadlockWithDoor_C", kind = "door", timeline = "OpenDoor", state = "IsDoorOpen?", set_state = true},
    {class = "BASE_DOOR_BLUEPRINT_C", kind = "base", timeline = "Timeline", state = "Door Is Open",
        open = "Open Door", close = "Close Door"},
    {class = "vratka_malo_FIX_C", kind = "wicket", timeline = "Timeline", state = "Door Is Open",
        open = "Open Door", close = "Close Door", sound = "door sound"},
    {class = "vratka_branka_DEJV_FIX1_C", kind = "wicket", timeline = "Timeline", state = "Door Is Open",
        open = "Open Door", close = "Close Door", sound = "door sound"},
}
-- The sound of the wickets has no range in the game: when somebody else opened one,
-- it was heard all over the map. Now it fades out like that of the depot gates.
local SOUND_FALLOFF_CM = 1600
local SHARED_KEY = "BIS_SDK_MULTIPLAYER_WORLD"
-- How long a change made by this game stays before the room's state returns.
local LOCAL_SIGNAL_MS = 1500
local REQUEST_MS = 4000
-- After the state of the room was applied, a control that is different again was not
-- moved by the player: a map that is just being loaded puts it back, for example.
local SETTLE_MS, FIRST_SETTLE_MS, APPLY_TRIES, GIVE_UP_MS = 1000, 5000, 3, 10000
-- How much of the animation is left when a control is put in its place at once.
local SNAP_S, SNAP_FRAMES = 0.05, 3
local world_since = 0
local clock, level, world_key, next_discovery, next_controls, next_signals, next_export
local signals, gates, signal_values, gate_values, changes, scan_index, sublevels
local signal_requests, applied_requests, in_room
local event_version = os.time() * 1000
local last_export

local function share(text)
    if ModRef and text ~= last_export then
        ue.call(ModRef, "SetSharedVariable", SHARED_KEY, text)
        last_export = text
    end
end

function sync.reset()
    clock, level, world_key = nil, nil, nil
    next_discovery, next_controls, next_signals, next_export, scan_index = 0, 0, 0, 0, 1
    signals, gates, signal_values, gate_values, changes = {}, {}, {}, {}, {}
    sublevels = {}
    signal_requests, applied_requests = {}, nil
    events.reset()
    traffic.reset()
    share("")
end

local function belongs(actor)
    return ue.valid(actor) and ue.key(ue.world(actor)) == world_key
end

local function location_id(actor, kind)
    local point = motion.point(ue.result(actor, "K2_GetActorLocation"))
    if not point then return nil end
    -- Fixed map placement, independent of blueprint instance suffixes and
    -- streaming/load order. The animated mesh moves under this actor root.
    return string.format("%s:%d:%d:%d", kind, math.floor(point.x / 10 + 0.5),
        math.floor(point.y / 10 + 0.5), math.floor(point.z / 10 + 0.5))
end

-- Parts of the map come and go. The engine frees their actors right after
-- hiding them, and touching a freed actor crashes the game, so forget them in
-- the very frame in which their part disappears.
local function forget_hidden()
    for package, sublevel in pairs(sublevels) do
        if not ue.valid(sublevel) or ue.result(sublevel, "IsLevelVisible") ~= true then
            sublevels[package] = nil
            local kept = {}
            for _, item in ipairs(signals) do if item.package ~= package then kept[#kept + 1] = item end end
            signals, scan_index = kept, 1
            for id, item in pairs(gates) do if item.package == package then gates[id] = nil end end
        end
    end
end

-- Whether the actor can be kept, and the part of the map it belongs to.
local function residence(actor, levels)
    local package = (ue.result(actor, "GetFullName") or ""):match("^%S+ ([^.]+)%.")
    local sublevel = package and levels[package]
    if not sublevel then return true end
    if ue.result(sublevel, "IsLevelVisible") ~= true then return false end
    sublevels[package] = sublevel
    return true, package
end

-- The other controls have a range of their own.
local function limit_sound(actor, name)
    local sound = name and ue.get(actor, name)
    if not ue.valid(sound) then return end
    pcall(function()
        sound.AttenuationOverrides.bAttenuate = true
        sound.AttenuationOverrides.bSpatialize = true
        sound.AttenuationOverrides.FalloffDistance = SOUND_FALLOFF_CM
        sound.bOverrideAttenuation = true
    end)
end

local function discover(world)
    local levels = ue.sublevels(world)
    sublevels = {}
    local statics = ue.object("/Script/Engine.Default__GameplayStatics")
    local name = ue.result(statics, "GetCurrentLevelName", world, true)
    name = type(name) == "string" and name or ue.result(name, "ToString") or ue.name(world)
    if type(name) == "string" and #name <= 100 and name:match("^[%w_./-]+$") then level = name end
    if not belongs(clock) then clock = ue.find_first("GLOBAL_TIME_C") end
    local signal_ids, placements = {}, {}
    local known, values = {}, {}
    for _, item in ipairs(signals) do known[item.key] = item end
    signals, scan_index = {}, 1
    for _, actor in ipairs(ue.find_all(SIGNAL_CLASS)) do
        local usable, package = false, nil
        if belongs(actor) then usable, package = residence(actor, levels) end
        if usable then
            local id = ue.get(actor, "ID")
            if type(id) == "number" and id > 0 then signal_ids[id] = (signal_ids[id] or 0) + 1 end
            placements[#placements + 1] = {id = id, actor = actor, package = package}
        end
    end
    local seen = {}
    for _, item in ipairs(placements) do
        -- Most signals have a unique Blueprint ID. Some map placements share
        -- that ID, so use each actor's fixed location in those cases.
        item.key = signal_ids[item.id] == 1 and tostring(item.id) or location_id(item.actor, "signal")
        if item.key and not seen[item.key] then
            local previous = known[item.key]
            if previous and ue.key(previous.actor) == ue.key(item.actor) then
                previous.package, item = item.package, previous
            end
            signals[#signals + 1], seen[item.key] = item, true
            -- Keep what is known: the others must not see signals vanish.
            values[item.key] = signal_values[item.key]
        end
    end
    signal_values = values
    local found, gate_ids = {}, {}
    for _, definition in ipairs(CONTROLS) do
        for _, actor in ipairs(ue.find_all(definition.class)) do
            local usable, package = false, nil
            if belongs(actor) then usable, package = residence(actor, levels) end
            local id = usable and location_id(actor, definition.kind)
            if id then
                if gate_ids[id] then found[id] = nil -- ambiguous placement
                else
                    gate_ids[id] = true
                    local previous = gates[id]
                    if previous and ue.key(previous.actor) == ue.key(actor) then found[id] = previous
                    else
                        found[id] = {actor = actor, control = definition}
                        limit_sound(actor, definition.sound)
                    end
                    found[id].package = package
                end
            end
        end
    end
    gates = found
    for id in pairs(gate_values) do if not gates[id] then gate_values[id] = nil end end
end

local function find_signal(id)
    for _, item in ipairs(signals) do
        if item.id == id and ue.valid(item.actor) then return item.actor end
    end
end

local function set_signal(item, state)
    -- The game event remote_navest_set goes through the local signal manager
    -- and can ignore a remote state. Set the aspect and let the Blueprint
    -- update its own lamps.
    if pcall(function() item.actor.State = state end) then
        item.seen = state
        signal_values[item.key] = state
        ue.call(item.actor, "set_state_to_lights")
    end
end

local function aspect(value)
    return type(value) == "number" and value % 1 == 0 and value >= 0 and value <= 31
end

local function update_signals(desired, now)
    -- Spread sampling and Blueprint calls across frames in the subway world.
    for _ = 1, math.min(#signals, 24) do
        local item = signals[scan_index]
        scan_index = scan_index % #signals + 1
        local state = ue.valid(item.actor) and ue.get(item.actor, "State")
        if type(state) == "number" then
            local remote = desired and desired[item.key]
            if item.seen ~= nil and state ~= item.seen then item.closed_at = (state == 5 or state == 6) and now or nil end
            if desired and item.seen ~= nil and state ~= item.seen then
                -- This game changed the signal: its train passed, or its
                -- dispatcher answered. The administrator's game follows in a
                -- moment, so don't return the old aspect meanwhile.
                item.local_until = now + LOCAL_SIGNAL_MS
                if item.granted or traffic.routing() and ue.get(item.actor, "obratove_navestidlo") == true then
                    item.granted = state ~= 5 and state ~= 6 or nil
                    event_version = event_version + 1
                    signal_requests[item.key] = {event_version, state, now + REQUEST_MS}
                    item.local_until = now + REQUEST_MS
                end
            end
            if item.closed_at and (now - item.closed_at > 1000 or traffic.passed(item.id, item.actor, now)) then item.closed_at = nil end
            item.seen, signal_values[item.key] = state, state
            if aspect(remote) then
                if remote == state then item.local_until = nil
                elseif traffic.at_head(item.id) and (remote == 5 or remote == 6)
                    or now >= (item.local_until or 0) and not traffic.at_head(item.id) then
                    item.granted = nil
                    set_signal(item, remote)
                end
            end
        end
    end
end

-- Routes the dispatcher set in the games of the others. The administrator's
-- game shows them and publishes them with all its other signals.
local function apply_requests(requests)
    local first = applied_requests == nil
    applied_requests = applied_requests or {}
    for key, request in pairs(type(requests) == "table" and requests or {}) do
        local revision, state = request[1], request[2]
        if type(revision) == "number" and revision ~= applied_requests[key] and aspect(state) then
            applied_requests[key] = revision
            if not first then
                for _, item in ipairs(signals) do
                    if item.key == key and ue.valid(item.actor) and ue.get(item.actor, "State") ~= state then
                        set_signal(item, state)
                    end
                end
            end
        end
    end
end

local function control_target(item)
    local actor, control = item.actor, item.control
    if control.timeline then
        -- The state flag flips only when the animation ends (21 s for a depot
        -- gate), so a running animation already tells where it is heading.
        local timeline = ue.get(actor, control.timeline)
        if ue.valid(timeline) and ue.result(timeline, "IsPlaying") == true then
            return ue.result(timeline, "IsReversing") == false
        end
        return ue.get(actor, control.state)
    end
    local closed = ue.get(actor, "gate_closed")
    if type(closed) == "boolean" then return not closed end
end

-- ``at_once`` skips the animation: whoever comes later finds the gate open already
-- and does not watch it opening for 21 s.
local function apply_control(item, target, at_once)
    local actor, control = item.actor, item.control
    if control.timeline then
        local timeline = ue.get(actor, control.timeline)
        if not ue.valid(timeline) then return false end
        if at_once then
            local length = ue.result(timeline, "GetTimelineLength")
            if type(length) == "number" and length > 2 * SNAP_S then
                ue.call(timeline, "SetPlaybackPosition", target and length - SNAP_S or SNAP_S, false, true)
            end
        elseif control.open then
            -- With the sound of the door. But the wickets have it the other way round:
            -- "Open Door" closes them, so the timeline has the last word.
            ue.call(actor, target and control.open or control.close)
        end
        if not ue.call(timeline, target and "Play" or "Reverse") then return false end
        return not control.set_state or pcall(function() actor[control.state] = target end)
    end
    if not ue.call(actor, target and "open_gate_1" or "close_gate_1") then return false end
    if at_once then
        -- A flood gate closes by a sequence and opens by the same one backwards.
        local player = ue.get(ue.get(actor, "ActorSequence"), "SequencePlayer")
        local last = ue.valid(player) and ue.get(ue.get(ue.get(ue.result(player, "GetEndTime"), "Time"), "FrameNumber"), "Value")
        if type(last) == "number" and last > 2 * SNAP_FRAMES then
            ue.call(player, "SetPlaybackPosition", {Frame = {FrameNumber = {Value = target and SNAP_FRAMES or last - SNAP_FRAMES}, SubFrame = 0},
                Time = 0, MarkedFrame = "", PositionType = 0, UpdateMethod = 1})
        end
    end
    return true
end

local function update_gate(id, item, remote, revision, now, active)
    if not ue.valid(item.actor) then return end
    local target = control_target(item)
    if type(target) ~= "boolean" then return end
    local undone = item.applied ~= nil and target ~= item.applied and now < item.settle
    if item.applied ~= nil and now >= item.settle then item.applied, item.tries = nil, 0 end
    if undone then
        if item.tries >= APPLY_TRIES then item.retry_at, item.applied, item.tries = now + GIVE_UP_MS, nil, 0 end
    elseif active and item.target ~= nil and target ~= item.target then
        event_version = event_version + 1
        changes[id] = {event_version, target}
        item.local_until = now + 1000
        item.local_revision = revision
    end
    item.target = target
    gate_values[id] = target
    if remote == target or (revision ~= nil and revision ~= item.local_revision) then item.local_until = nil end
    if type(remote) == "boolean" and target ~= remote and now >= (item.local_until or 0)
        and now >= (item.retry_at or 0) then
        if not item.synced then item.fresh_until = now + FIRST_SETTLE_MS end
        local fresh = now < (item.fresh_until or 0)
        if apply_control(item, remote, fresh) then
            item.applied, item.tries = remote, (item.tries or 0) + 1
            item.settle = math.max(item.settle or 0, fresh and item.fresh_until or now + SETTLE_MS)
            -- Both verified gate actions set the target flag immediately.
            -- Record the applied target here so the next poll won't echo it.
            item.target, gate_values[id] = remote, remote
        else
            item.retry_at = now + 1000
        end
    end
    if type(remote) == "boolean" then item.synced = true end
end

local function update_clock(state, now_wall, own_time)
    if not belongs(clock) or type(state.game_time_sec) ~= "number" or type(state.received_ms) ~= "number" then return end
    -- The time of the room runs on while nothing new comes, but an older SDK
    -- does not tell when it received it.
    local at = state.clock_received_ms
    if type(at) ~= "number" then
        at = state.received_ms
        if now_wall - at > 2500 then return end
    end
    local span = ue.get(clock, "Current Time")
    local ticks = ue.get(span, "Ticks")
    if type(ticks) ~= "number" then return end
    -- The wall clock here has whole seconds only.
    local seconds = state.game_time_sec + math.max(0, (now_wall - at) / 1000 + 0.5)
    local target = math.floor(seconds % 86400 * 1e7)
    if math.abs((target - ticks + 43200 * 1e7) % (86400 * 1e7) - 43200 * 1e7) >= 2.5 * 1e7 then
        pcall(function() span.Ticks = target end)
        ue.call(clock, "denni_doba_to_skyboxes")
    end
    if own_time then return end
    if type(state.metro_open) == "boolean" and ue.get(clock, "isMetroOpen?") ~= state.metro_open then
        pcall(function() clock["isMetroOpen?"] = state.metro_open end)
    end
end

local function fields(values, format)
    local parts = {}
    for key, value in pairs(values) do parts[#parts + 1] = string.format('"%s":%s', key, format(value)) end
    table.sort(parts)
    return "{" .. table.concat(parts, ",") .. "}"
end

function sync.tick(world, payload, now, now_wall, context, viewer)
    local key = ue.key(world)
    if key ~= world_key then sync.reset(); world_key, world_since = key, now_wall end
    local authority = payload.world_authority == true
    local state = type(payload.world) == "table" and payload.world or {}
    -- In a room this game reports itself even while the administrator is still
    -- in the menu and there is no world to share yet.
    if not authority and type(state.world_id) ~= "string" and type(payload.room) ~= "table" then
        if in_room then traffic.release(); sync.reset(); world_key, in_room = key, false end
        -- Without a room only the map of the dashboard needs the signals.
        forget_hidden()
        if now >= next_discovery then discover(world); next_discovery = now + 4000 end
        if level and now >= next_signals then
            next_signals = now + 100
            update_signals(nil, now)
        end
        if level and #signals > 0 and now >= next_export then
            next_export = now + 250
            share('"signals":' .. fields(signal_values, tostring))
        end
        return
    end
    if not in_room then sync.reset(); world_key, in_room = key, true end
    forget_hidden()
    if now >= next_discovery then discover(world); next_discovery = now + 4000 end
    if not level then return end
    local matching = state.world_id == level
    traffic.tick(world_key, payload.peers, level, now, find_signal, context)
    if authority then apply_requests(matching and state.signal_requests) end
    if (authority or matching) and now >= next_signals then
        next_signals = now + 25
        -- Without a fresh state (its owner is in the menu or just left) the
        -- signals of the local game stay in charge.
        local fresh = type(state.received_ms) ~= "number" or now_wall - state.received_ms < 5000
        update_signals(not authority and matching and fresh and type(state.signals) == "table" and state.signals or nil, now)
    end
    if now >= next_controls then
        next_controls = now + 75
        local desired = matching and type(state.gates) == "table" and state.gates or {}
        local revisions = matching and type(state.gate_revisions) == "table" and state.gate_revisions or {}
        for id, item in pairs(gates) do update_gate(id, item, desired[id], revisions[id], now, authority or matching) end
        if matching and not authority then
            update_clock(state, now_wall)
        elseif matching and state.clock_behind == true and type(state.received_ms) == "number"
            and state.received_ms > world_since + 2000 then
            -- The administrator's game was paused and the room went on. What
            -- the room said before this map began is not about this map.
            update_clock(state, now_wall, true)
        end
    end
    if not authority and matching then events.tick(world, context, state, viewer, now) end
    if now >= next_export then
        local seat, can = ride.export(), spray.export() .. handset.export()
        next_export = now + ((seat ~= "" or can ~= "") and 50 or passengers.moving() and 100 or 125)
        passengers.scan(context, now, crowd.tells)
        local active = events.read(world)
        for id, request in pairs(signal_requests) do if now > request[3] then signal_requests[id] = nil end end
        local list = active and ',"events":[' .. (#active > 0 and '"' .. table.concat(active, '","') .. '"' or "") .. "]" or ""
        share('"world_id":"' .. level .. '"' .. list .. crash.export() .. notices.export() .. radio.export() .. forager.export() .. fireworks.export() .. seat .. can .. tv.export() .. passengers.export() .. crowd.export() .. traffic.export() .. ',"signals":' .. fields(signal_values, tostring)
            .. ',"gates":' .. fields(gate_values, tostring)
            .. ',"signal_changes":' .. fields(signal_requests, function(value) return string.format("[%d,%d]", value[1], value[2]) end)
            .. ',"gate_changes":' .. fields(changes, function(value) return string.format("[%d,%s]", value[1], tostring(value[2])) end))
    end
end

-- The states of the signals by their keys, for the map.
function sync.signals() return signal_values end

sync.reset()
return sync
