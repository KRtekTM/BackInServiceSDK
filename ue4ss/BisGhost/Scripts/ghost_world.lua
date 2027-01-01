local ue = require("ghost_unreal")
local motion = require("ghost_motion")
local own = require("ghost_own")
local events = require("ghost_events")
local lang = require("ghost_lang")
local crash = require("ghost_crash")
local ride = require("ghost_ride")
local notices = require("ghost_notices")
local radio = require("ghost_radio")
local spray = require("ghost_spray")
local handset = require("ghost_handset")
local forager = require("ghost_forager")
local tv = require("ghost_tv")
local dispatch = require("ghost_dispatch")
local brno_note = require("brno_note")
local brno_organ = require("brno_organ")
local brno_chore = require("brno_chore")
local fireworks = require("ghost_fireworks")
local passengers = require("ghost_passengers")
local crowd = require("ghost_crowd")
local traffic = require("ghost_traffic")
local depot = require("ghost_depot")
local lease = require("ghost_lease")
local queue = require("ghost_queue")
local vanish = require("ghost_vanish")
local bar = require("ghost_bar")
local ROUTES = require("ghost_dispatch_desk").ROUTES
local sync = {}
local SIGNAL_CLASS = "BP_svetelna_navestidlo_A_Navestidlo_C"
local GATE_CLASS = "BP_hermetic_gate_Blueprint1_C"
-- Every control the player can open or close by hand, and how its Blueprint
-- exposes it. The kind is part of the shared id, so keep it stable.
local CONTROLS = {
    {class = GATE_CLASS, kind = "gate"},
    {class = "BP_vrata_C", kind = "depot", timeline = "DoorTimeline", state = "IsOpen", noise = "s_vrata_open"},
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
local APPROACH_CM = 40000
-- So long a train of the computer may stand before a signal that is open for it.
local COMPUTER_MS, BACK_CM = 20000, 100
local LEAVES_MS = 60000                 -- at a turnback it turns its cabs first and goes about 35 s after the signal has opened
-- After the state of the room was applied, a control that is different again was not
-- moved by the player: a map that is just being loaded puts it back, for example.
local SETTLE_MS, FIRST_SETTLE_MS, APPLY_TRIES, GIVE_UP_MS = 1000, 5000, 3, 10000
-- How much of the animation is left when a control is put in its place at once.
local SNAP_S, SNAP_FRAMES = 0.05, 3
local world_since = 0
local clock, level, world_key, next_discovery, next_controls, next_signals, next_export
local signals, gates, signal_values, gate_values, changes, scan_index, sublevels
local signal_requests, applied_requests, applied_refusals, own_at, in_room, lent, held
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
    signal_requests, applied_requests, applied_refusals, own_at, lent, held = {}, nil, {}, nil, {}, {}
    events.reset()
    traffic.reset()
    lease.reset()
    queue.reset()
    bar.forget()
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
            for _, item in ipairs(signals) do if item.package == package then bar.drop(item.address) end end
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
            item.address = ue.key(item.actor)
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

local function set_signal(item, state, now)
    -- The game event remote_navest_set goes through the local signal manager
    -- and can ignore a remote state. Set the aspect and let the Blueprint
    -- update its own lamps.
    if pcall(function() item.actor.State = state end) then
        item.seen = state
        signal_values[item.key] = state
        bar.lights(item.actor, state == 5 or state == 6)
        if state == 5 or state == 6 then lease.look_later(item, now) end
    end
end

local function aspect(value)
    return type(value) == "number" and value % 1 == 0 and value >= 0 and value <= 31
end

local function stops(state) return state == 5 or state == 6 end

-- The turnbacks on the line, by the signals of their routes.
local TURNBACK_OF = {}
for id, routes in pairs(ROUTES) do for _, route in ipairs(routes) do TURNBACK_OF[route.from], TURNBACK_OF[route.to] = id, id end end
local function turnback_of(id) return TURNBACK_OF[id] or type(id) == "number" and id > 8100 and id < 8500 and tostring(id // 100) or nil end

-- Whether this signal is now only a matter of the trains driven by the computer. Every game runs its own
-- ones and its dispatcher opens and closes the signals of a turnback for them, so there the state of
-- another game is about a train that is not here. It is different as soon as the room has lent the
-- turnback to a player, or the train of a player is there or on the way.
local function for_computers(item, now)
    local turnback = turnback_of(item.id)
    if not turnback or lent[turnback] or item.blocked or ue.get(item.actor, "obratove_navestidlo") ~= true
        or traffic.player_in({[item.id] = true}) then return false end
    local at = motion.point(ue.result(item.actor, "K2_GetActorLocation"))
    for _, car in ipairs(at and own.cars(now) or {}) do
        local pose = own.pose(car)
        if pose and (pose.point.x - at.x) ^ 2 + (pose.point.y - at.y) ^ 2 < APPROACH_CM ^ 2 then return false end
    end
    return true
end

-- Whether the Stop of another game has to wait, because a train of the computer is just coming to this
-- open signal. The game closes it itself behind that train.
local function waits_for_computer(item, now)
    local along, train = nil, nil
    local turnback = turnback_of(item.id)
    if not item.blocked and (turnback and (item.for_computer or not lent[turnback]) or not turnback and ue.get(item.actor, "obratove_navestidlo") ~= true) and not held[item.id] and not traffic.player_in({[item.id] = true}) then
        along, train = traffic.computer_before(item.actor, now)
    end
    if not along then item.coming = nil return false end
    local coming = item.coming
    if not coming or coming.train ~= train then
        coming = {train = train, since = now, nearest = along}
        item.coming = coming
    end
    coming.nearest = math.max(coming.nearest, along)
    return along > coming.nearest - BACK_CM and (now - coming.since < (turnback and LEAVES_MS or COMPUTER_MS) or traffic.computer_behind(item.id, item.actor, now))
end

-- The room learns of a route, or of its end, from the game it was set in.
local function ask_for(item, state, now)
    event_version = event_version + 1
    signal_requests[item.key] = {event_version, state, now + REQUEST_MS}
    item.local_until = now + REQUEST_MS
end

-- A route of this game that nobody will use any more.
-- Lent to somebody else already, the room has closed it itself.
local function give_up(item, now, guest)
    set_signal(item, 5, now)
    item.granted, item.ended, item.local_until, signal_requests[item.key] = nil, guest or nil, nil, nil
    if guest then ask_for(item, 5, now) end
end

local function update_signals(desired, now, guest)
    -- Spread sampling and Blueprint calls across frames in the subway world.
    for _ = 1, math.min(#signals, 24) do
        local item = signals[scan_index]
        scan_index = scan_index % #signals + 1
        local state = ue.valid(item.actor) and ue.get(item.actor, "State")
        if type(state) == "number" then
            local remote = desired and not item.blocked and desired[item.key]
            if item.ended and lease.foreign(item.id) then item.ended, signal_requests[item.key] = nil, nil end
            if item.seen ~= nil and state ~= item.seen then item.closed_at = (state == 5 or state == 6) and now or nil end
            local routed = item.seen ~= nil and state ~= item.seen
                and (item.granted or traffic.routing() and ue.get(item.actor, "obratove_navestidlo") == true)
                and not (not item.granted and for_computers(item, now))
            -- Opened by the dispatcher here for a train of the computer, which has to get away then.
            if stops(state) then item.for_computer = nil
            elseif item.seen ~= nil and state ~= item.seen and not routed and for_computers(item, now) then item.for_computer = true end
            -- Whoever is the administrator now: the route belongs to this game
            -- until a train passes the signal or this game cancels it.
            if routed then
                item.granted = state ~= 5 and state ~= 6 or nil
                item.opened_at = item.granted and now or nil
                item.ended = guest and not item.granted or nil
            end
            if desired and item.seen ~= nil and state ~= item.seen then
                -- This game changed the signal: its train passed, or its
                -- dispatcher answered. The administrator's game follows in a
                -- moment, so don't return the old aspect meanwhile.
                -- But only the dispatcher may open what the room has closed.
                item.local_until = (stops(state) or not stops(remote) or ue.get(item.actor, "obratove_navestidlo") == true)
                    and now + LOCAL_SIGNAL_MS or nil
                if routed then ask_for(item, state, now) end
            end
            if item.seen ~= nil and state ~= item.seen or stops(state) then item.coming = nil end
            if item.closed_at and (now - item.closed_at > 1000 or traffic.passed(item.id, item.actor, now)) then item.closed_at = nil end
            item.seen, signal_values[item.key] = state, state
            if stops(remote) and stops(state) then bar.put(item.actor, "room") elseif not stops(remote) then bar.take(item.actor, "room") end
            if aspect(remote) then
                if remote == state then
                    item.local_until, item.ended = nil, nil
                    if item.granted then signal_requests[item.key] = nil end
                elseif item.granted and (remote == 5 or remote == 6) then
                    -- The administrator's game knows nothing of the route yet: it
                    -- is paused, or its map has just begun. Its Stop is no reason
                    -- to take the route from the driver, so tell it again.
                    if now >= (item.local_until or 0) then ask_for(item, state, now) end
                elseif item.ended and (state == 5 or state == 6) then
                    -- Neither does it know that the route is over.
                    if now >= (item.local_until or 0) then ask_for(item, state, now) end
                elseif stops(remote) and not stops(state) and waits_for_computer(item, now)
                    or stops(state) and not stops(remote) and (traffic.computer_behind(item.id, item.actor, now)
                        or turnback_of(item.id) and traffic.computer_in(bar.besides(item.actor))) then
                    -- It is about the trains of the other game: here one is coming, or has just passed.
                elseif traffic.at_head(item.id) and (remote == 5 or remote == 6)
                    or now >= (item.local_until or 0) and not traffic.at_head(item.id) then
                    set_signal(item, remote, now)
                    if stops(remote) then bar.put(item.actor, "room") end
                end
            end
        end
    end
end

-- The Stops of the other games that have waited. The room forgets the request itself after a while.
local function apply_later(now)
    for _, item in ipairs(signals) do
        if item.later then
            if not ue.valid(item.actor) or stops(ue.get(item.actor, "State")) then item.later = nil
            elseif not waits_for_computer(item, now) then
                set_signal(item, item.later, now)
                item.later = nil
            end
        end
    end
end

-- Whether a moving train may be on its way to this signal.
local function train_comes(item, peers, context, now)
    local at = motion.point(ue.result(item.actor, "K2_GetActorLocation"))
    if not at then return false end
    local function near(point) return point and (point.x - at.x) ^ 2 + (point.y - at.y) ^ 2 < APPROACH_CM ^ 2 end
    for _, peer in ipairs(type(peers) == "table" and peers or {}) do
        local train = type(peer.train) == "table" and peer.train or {}
        if type(train.speed_cm_s) == "number" and math.abs(train.speed_cm_s) > 30 and near(motion.point(train.world_position)) then return true end
    end
    local pose = own.pose(own.loco(context))
    local point = pose and pose.point
    if not near(point) then return false end
    if not own_at or now - own_at.time > 500 then
        local before = own_at and now - own_at.time < 2000 and own_at.point
        own_at = {point = point, time = now, still = before and (point.x - before.x) ^ 2 + (point.y - before.y) ^ 2 < 15 ^ 2}
    end
    return not own_at.still
end

-- Another train is already where the route of this game leads: the later one gets Stop.
local function apply_refusals(refusals, own_id, now)
    for key, refusal in pairs(type(refusals) == "table" and refusals or {}) do
        if type(refusal) == "table" and refusal[2] == own_id and applied_refusals[key] ~= refusal[1] then
            applied_refusals[key] = refusal[1]
            for _, item in ipairs(signals) do
                if item.key == key and item.granted and ue.valid(item.actor) then
                    item.granted, item.local_until, signal_requests[key] = nil, nil, nil
                    set_signal(item, 5, now)
                end
            end
        end
    end
end

-- Routes the dispatcher set in the games of the others. The administrator's
-- game shows them and publishes them with all its other signals.
local function apply_requests(requests, peers, context, now)
    local first = applied_requests == nil
    applied_requests = applied_requests or {}
    for key, request in pairs(type(requests) == "table" and requests or {}) do
        local revision, state = request[1], request[2]
        if type(revision) == "number" and revision ~= applied_requests[key] and aspect(state) then
            applied_requests[key] = revision
            if not first then
                for _, item in ipairs(signals) do
                    if item.key == key and ue.valid(item.actor) and ue.get(item.actor, "State") ~= state then
                        if request[3] and train_comes(item, peers, context, now) then
                            -- The route of somebody who left can wait until this train is gone.
                            applied_requests[key] = nil
                        elseif stops(state) and not stops(ue.get(item.actor, "State")) and waits_for_computer(item, now) then
                            item.later = state
                        else
                            item.later = nil
                            set_signal(item, state, now)
                        end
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
        elseif control.noise then
            -- The game starts it with the button, the same one for both directions.
            local noise = ue.get(actor, control.noise)
            if ue.valid(noise) then ue.call(noise, "Play", 0) end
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
    local wanted = type(remote) == "boolean" and target ~= remote and now >= (item.local_until or 0) and now >= (item.retry_at or 0)
    -- The function that closes a flood gate does not look for trains as its button does, and the game of
    -- the other player saw only its own. Here it closes when no train of this game is at it or comes to it.
    if wanted and not remote and not item.control.timeline then
        item.seen = item.seen or {}
        wanted = not traffic.comes_to(item.actor, now, item.seen)
    else item.seen = nil end
    if wanted then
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
    if not authority and type(state.world_id) ~= "string" and type(payload.room) ~= "table" and not (in_room and lease.remembers(payload.modes, now)) then
        if in_room then bar.release(); lease.reset(); traffic.release(); lease.release(signals); sync.reset(); world_key, in_room = key, false end
        -- Without a room only the map of the dashboard needs the signals.
        forget_hidden()
        if now >= next_discovery then discover(world); next_discovery = now + 4000 end
        if level and now >= next_signals then
            next_signals = now + 100
            update_signals(nil, now)
        end
        if level then queue.tick({}, now) end
        if level and #signals > 0 and now >= next_export then
            next_export = now + 250
            share('"signals":' .. fields(signal_values, tostring))
        end
        return
    end
    if not in_room then bar.release(); sync.reset(); world_key, in_room = key, true end
    forget_hidden()
    if now >= next_discovery then discover(world); next_discovery = now + 4000 end
    if not level then return end
    local matching = state.world_id == level
    lent = type(payload.routes) == "table" and payload.routes or {}
    local desk = type(payload.dispatch) == "table" and payload.dispatch.desk
    held = {}
    for _, id in ipairs(type(desk) == "table" and type(desk.holds) == "table" and desk.holds or {}) do held[tonumber(id) or 0] = true end
    traffic.tick(world_key, payload.peers, level, now, find_signal, context)
    lease.tick(payload.routes, payload.player_id, traffic.dispatchers(), traffic.within, signals, context, authority,
        function(item, lost) give_up(item, now, not authority and not lost) end, now, payload.modes, traffic.occupied, traffic.section, traffic.taken, traffic.own_in)
    queue.tick(lent, now)
    if authority then apply_requests(matching and state.signal_requests, payload.peers, context, now)
    elseif matching then
        apply_refusals(state.signal_refusals, payload.player_id, now)
        applied_requests = applied_requests or {}   -- once this one is the administrator, no request is old
    end
    apply_later(now)
    if (authority or matching or lease.lost()) and now >= next_signals then
        next_signals = now + 25
        -- Without a fresh state (its owner is in the menu or just left) the
        -- signals of the local game stay in charge.
        local fresh = type(state.received_ms) ~= "number" or now_wall - state.received_ms < 5000
        -- An administrator whose game has just begun takes over the routes of the room.
        local follows = not authority and fresh or authority and state.adopting == true
        update_signals(follows and matching and type(state.signals) == "table" and state.signals or nil, now, not authority)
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
    if not authority then events.follow(state) end
    -- The game draws its random events on its own, so the new administrator keeps to the room too.
    local decided = authority and events.inherited(level) or not authority and matching and state or nil
    if decided then events.tick(world, context, decided, viewer, now) end
    if now >= next_export then
        local seat, can = ride.export(), spray.export() .. handset.export()
        next_export = now + ((seat ~= "" or can ~= "") and 50 or passengers.moving() and 100 or 125)
        passengers.scan(context, now, crowd.tells)
        local active = events.read(world)
        for id, request in pairs(signal_requests) do if now > request[3] then signal_requests[id] = nil end end
        local list = active and ',"events":[' .. (#active > 0 and '"' .. table.concat(active, '","') .. '"' or "") .. "]" or ""
        share('"world_id":"' .. level .. '"' .. lang.export() .. list .. crash.export() .. notices.export() .. radio.export() .. forager.export() .. fireworks.export() .. seat .. can .. tv.export() .. dispatch.export() .. brno_note.export() .. brno_organ.export() .. brno_chore.export() .. passengers.export() .. crowd.export() .. traffic.export() .. lease.export(now) .. vanish.export(context) .. depot.export() .. ',"signals":' .. fields(signal_values, tostring)
            .. ',"gates":' .. fields(gate_values, tostring)
            .. ',"signal_changes":' .. fields(signal_requests, function(value) return string.format("[%d,%d]", value[1], value[2]) end)
            .. ',"gate_changes":' .. fields(changes, function(value) return string.format("[%d,%s]", value[1], tostring(value[2])) end))
    end
end

-- The signal of that number nearest to a place, and its key: some numbers are there twice.
function sync.signal_at(id, x, y)
    local found, nearest
    for _, item in ipairs(signals) do
        local at = item.id == id and ue.valid(item.actor) and motion.point(ue.result(item.actor, "K2_GetActorLocation"))
        local distance = at and (at.x - x) ^ 2 + (at.y - y) ^ 2
        if distance and (not nearest or distance < nearest) then found, nearest = item, distance end
    end
    if found then return found.actor, found.key end
end

-- The states of the signals by their keys, for the map.
function sync.signals() return signal_values end

-- The signals this game keeps at Stop for a turnback, by themselves: some numbers are there twice.
function sync.closed()
    local list = {}
    for _, item in ipairs(signals) do if item.blocked and ue.valid(item.actor) then list[#list + 1] = item.actor end end
    return list
end

-- The SDK goes: the game opens its signals itself again.
function sync.release() bar.release() queue.release() end

sync.reset()
return sync
