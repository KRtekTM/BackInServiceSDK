-- The barrel organ by the wall at the beginning of Masarykova. Whoever holds E turns its
-- crank and the music goes on from where it stopped; when he lets go, the bellows run out
-- of air. As long as nobody is there, the organ grinder plays; he makes room for whoever
-- comes and goes on when they have left, or when they only stand there and nobody turns for
-- a minute. The room has one organ, see brno_organ.py.
--
-- The sound is composed from the notes (flasinet.py): the whole music in one recording, and
-- for every beat how it begins there and how it dies away there. They are joined here.
local ue = require("ghost_unreal")
local lang = require("ghost_lang")
local widget = require("ghost_widget")
local mushroom = require("ghost_mushroom")
local recording = require("ghost_recording")
local motion = require("ghost_motion")
local organ = {}

organ.loud, organ.near, organ.far = 0.75, 250, 2200     -- the guitarist is heard over it
organ.TURN_S = 1.35                      -- one turn of the crank
organ.SAID = {
    "brno.organ.line1", "brno.organ.line2", "brno.organ.line3",
}
local HOLD, BUSY = "brno.organ.hold", "brno.organ.busy"
local REACH, LEAVE = 130, 190            -- cm from the place where the turner stands
local COME, GONE, GONE_MS, WALK_MS = 380, 600, 7000, 3500      -- GONE also in brno_organ.py
local PATIENCE_S, SPOT_CM = 60, 90       -- how long he waits for somebody to turn; nobody may stand so near to his place. Also there.
local NEW_MS = 500
local TAIL = 2                           -- beats that are still heard after the crank is let go
local FADE_MS, STOP_S = 55, 1.5
local LEAD_S = 0.12                      -- every recording starts this much earlier, silent, to get to its place
local BEHIND_S, AHEAD_S, SEEK_MS = 0.04, 0.25, 1500      -- a wave is ahead by what it has already given to the speakers
local ENDING_S = 2                       -- music that came late does not begin for so little before its end
local ASTRAY_S = 0.4                     -- music so far from its place is moved back
local PLAY_SILENT = 1                    -- EVirtualizationMode; otherwise what is silent does not play, and once heard starts from the beginning
local TELL_MS, OWN_MS = 20000, 2500
local HOLD_MS = 120000                   -- how long the last known state is true without any message, about as long as a part of the radio
local SOON_S = 2.5                       -- a change this old is still acted out, not only taken over
local LINE_LATE_S, LINE_PAUSE_S, SILENT_S = 4, 0.5, 4
local SOUNDS = {"music", "stop", "start"}
local KEY

local score, plan, crank, mouth, sounds, voices, who, spoken
local own, last_id, phase, angle, speed, hint, caption, away, wait_ms, asked, acted, retry, line_ends
local heard                              -- what the room said last, see hear()
local near_since, knows, last_line       -- since when the player is here, whether he has let the grinder wait, what was said last

function organ.reset()
    widget.remove(hint and hint.label)
    widget.remove(caption)
    score, plan, crank, mouth, sounds, voices = nil, nil, nil, nil, {}, {}
    near_since, knows, last_line, wait_ms, heard = nil, false, 0, GONE_MS, nil
    phase, angle, speed, hint, caption, away, asked, acted, retry, line_ends = {name = "still", beat = 1}, 0, 0, nil, nil, nil, nil, nil, 0, nil
end

-- The music ---------------------------------------------------------------

local function wrap(beat) return (beat - 1) % #score.beats + 1 end

-- The first beat that comes after ``at`` seconds of the music, and in how many seconds.
function organ.next_beat(at)
    at = at % score.long
    for index, beat in ipairs(score.beats) do
        if beat >= at then return index, beat - at end
    end
    return 1, score.long - at
end

-- Where the music is ``since`` seconds after somebody began to turn at ``beat``.
function organ.place(beat, since)
    return (score.beats[wrap(beat + 1)] + since - score.run[wrap(beat)]) % score.long
end

local function known(now)
    local room = heard.room
    return room and {id = room.id, who = room.who, turn = room.turn, beat = room.beat, line = room.line, age = room.age + (now - heard.at) / 1000} or nil
end

-- What the room says: whether there is one, how its organ stands, and true while no message
-- comes at all. A message can be late; as the radio, the organ then goes on with what is known.
-- A message that says something else, also that there is no room, counts at once.
local function hear(payload, now)
    if next(payload) == nil then
        if heard and now - heard.last >= HOLD_MS then heard = nil end
        if not heard then return false, nil, false end
        heard.lost = true
    else
        local files = type(payload.forager) == "table" and payload.forager.brno
        -- ``files.organ`` are the recordings, how the crank stands in the room comes beside them.
        local room = type(files) == "table" and files.organ_room
        if type(room) ~= "table" or type(room.id) ~= "number" or type(room.beat) ~= "number" or type(room.age) ~= "number" then room = nil end
        local before, stamp = heard, payload.generated_ms
        local multiplayer = type(payload.modes) == "table" and payload.modes.multiplayer == true
        local older = before and before.multiplayer and multiplayer and room and before.room and room.id < before.room.id
        -- Another room can count from less, so an older state is not refused for long.
        local since = older and (before.older or now) or nil
        if older and now - since < OWN_MS then
            before.older, before.last = since, now
        else
            local same = before and stamp ~= nil and before.stamp == stamp
            heard = {multiplayer = multiplayer, room = room, stamp = stamp, at = same and before.at or now, last = now, back = before and before.back}
        end
        if before and before.lost then
            before.lost, heard.back = nil, now
            if own then own.told = os.clock() * 1000 end        -- what was done meanwhile is told again
        end
    end
    return heard.multiplayer, known(now), heard.lost == true
end

-- Who turns, whether he does, from which beat and since when, for everybody the same.
-- Nobody has touched it yet: the grinder has been playing since midnight.
-- ``lost`` while no messages come: what was done here since the last one is then true.
function organ.current(room, multiplayer, seconds, now, lost)
    -- The grinder waits for the room: somebody whom only another computer sees may stand there.
    if own and not (multiplayer and own.who == "grinder" and own.turn) and (not multiplayer or lost or now - math.max(own.at, heard and heard.back or own.at) < OWN_MS) and not (room and room.id >= own.id) then
        return {id = own.id, who = own.who, turn = own.turn, beat = own.beat, line = own.line, mine = true, since = (now - own.at) / 1000}
    end
    if multiplayer and type(room) == "table" and type(room.id) == "number" and type(room.beat) == "number" and type(room.age) == "number" then
        return {id = room.id, who = room.who, turn = room.turn == true, beat = room.beat, line = room.line, mine = own ~= nil and own.id == room.id, since = room.age}
    end
    return {id = 0, who = "grinder", turn = true, beat = 1, line = 0, since = seconds % score.long}
end

function organ.export()
    if not own or not (own.who == "player" and own.turn) and os.clock() * 1000 - own.told > TELL_MS then return "" end
    return string.format(',"brno_organ":{"id":%d,"who":"%s","turn":%s,"beat":%d,"line":%d}', own.id, own.who, tostring(own.turn), own.beat, own.line)
end

local function tell(who, turn, beat, line, before, now)
    last_id = math.max(last_id + 1, before.id + 1, os.time() * 1000)
    own = {id = last_id, who = who, turn = turn, beat = beat, line = line or 0, at = now, told = os.clock() * 1000}
end

-- What sounds -------------------------------------------------------------

local function loudness(name, value)
    local item = sounds[name]
    if item and item.level ~= value and ue.valid(item.component) then
        item.level = value
        ue.call(item.component, "SetVolumeMultiplier", math.max(0.0001, value))
    end
end

-- The recording ``name`` is to be ``at`` seconds from its beginning at the time ``due`` and
-- is heard from then on. Play always begins at zero, also for a wave that was moved before
-- it, so it is moved once it really plays, see seek().
local function cue(name, at, due)
    local item = sounds[name]
    if not item or not item.wave or not ue.valid(item.component) then return end
    loudness(name, 0)
    item.on, item.fade, item.seek = true, nil, {at = at, due = due, seen = ue.result(item.wave, "GetPlaybackTime") or 0}
    ue.call(item.wave, "SetVirtualizationMode", PLAY_SILENT)
    ue.call(item.component, "Play", 0)
end

local function seek(now)
    for _, name in ipairs(SOUNDS) do
        local item = sounds[name]
        local to = item and item.seek
        if to and ue.valid(item.component) then
            local wanted = to.at + (now - to.due) / 1000
            if name == "music" then wanted = wanted % score.long end
            local at = ue.result(item.wave, "GetPlaybackTime") or 0
            -- Only what goes on by itself plays already.
            if not to.found and wanted >= 0 and at ~= to.seen then
                to.found = at > wanted - BEHIND_S and at < wanted + AHEAD_S
                if not to.found then
                    ue.call(item.wave, "RewindPlaybackTime", wanted)
                    at = ue.result(item.wave, "GetPlaybackTime") or wanted
                end
                to.seen = at
            end
            if now >= to.due and (to.found or now - to.due > SEEK_MS) then
                item.seek = nil
                -- The game may be without sound, then the music is watched below; a beat at a wrong place is better not heard.
                if to.found or name == "music" then loudness(name, organ.loud) end
            end
        elseif item and name == "music" and phase.name == "turning" and not item.fade and item.level and item.level > 0 and ue.valid(item.component) then
            -- The game starts all sounds anew when its window comes back to the front.
            local at = ue.result(item.wave, "GetPlaybackTime") or 0
            local off = (at - organ.at(now) + score.long / 2) % score.long - score.long / 2
            if at ~= item.was and math.abs(off) > ASTRAY_S then
                ue.call(item.wave, "RewindPlaybackTime", organ.at(now))
                at = ue.result(item.wave, "GetPlaybackTime") or at
            end
            item.was = at
        end
    end
end

local function fade(name, now)
    local item = sounds[name]
    if not item then return end
    if item.seek or item.level and item.level > 0 and not item.fade then item.fade, item.seek = now, nil end
end

local function silence(name)
    local item = sounds[name]
    if not item then return end
    if item.wave and ue.valid(item.component) then ue.call(item.component, "Stop") end
    loudness(name, 0)
    item.on, item.fade, item.seek = nil, nil, nil
end

local function fades(now)
    for _, name in ipairs(SOUNDS) do
        local item = sounds[name]
        if item and item.fade then
            local left = 1 - (now - item.fade) / FADE_MS
            if left <= 0 then silence(name) elseif item.level > 0 then loudness(name, organ.loud * left) end
        end
    end
end

local function begin(beat, now)
    phase = {name = "starting", beat = wrap(beat), at = now + LEAD_S * 1000}
    fade("stop", now)
    cue("start", (phase.beat - 1) * score.start, phase.at)
    cue("music", score.beats[wrap(phase.beat + 1)], phase.at + score.run[phase.beat] * 1000)
end

function organ.at(now) return (phase.from + (now - phase.at) / 1000) % score.long end

-- The recording came when the crank was already turning: the music joins at the place where it
-- is for everybody. It is played once, and not when the air is about to run out.
local function join(now)
    local item = sounds.music
    if not item or not item.wave or item.on or phase.name ~= "turning" or phase.stop then return end
    local at = organ.at(now) + LEAD_S
    if at > score.long - ENDING_S and at < score.long then return end
    cue("music", at % score.long, now + LEAD_S * 1000)
end

-- The crank is let go: the music goes to the next beat and there the air runs out.
local function let_go(beat, now)
    if phase.name == "starting" then
        phase.leaving = true
    elseif phase.name == "turning" then
        local at = organ.at(now)
        local index, wait = organ.next_beat(at + LEAD_S)
        wait = wait + LEAD_S
        if beat > 0 then
            local ahead = (score.beats[wrap(beat)] - at) % score.long
            if ahead >= LEAD_S / 2 and ahead < SOON_S then index, wait = wrap(beat), ahead end
        end
        phase.stop, phase.stop_at = index, now + wait * 1000
        cue("stop", (index - 1) * score.stop, phase.stop_at)
    end
end

local function play(now)
    fades(now)
    seek(now)
    phase.now = now
    join(now)
    if phase.name == "starting" then
        local late = (now - phase.at) / 1000 - score.run[phase.beat]
        if late >= 0 then
            local leaving = phase.leaving
            fade("start", now)
            phase = {name = "turning", from = (score.beats[wrap(phase.beat + 1)] + late) % score.long, at = now}
            if leaving then let_go(0, now) end
        end
    elseif phase.name == "turning" and phase.stop and now >= phase.stop_at then
        phase = {name = "stopping", beat = phase.stop, at = phase.stop_at}
        fade("music", now)
    elseif phase.name == "stopping" and now - phase.at > score.stopped * 1000 then
        silence("stop")
        phase = {name = "still", beat = wrap(phase.beat + TAIL)}
    end
end

-- From which beat it would go on now.
function organ.rest()
    if phase.name == "still" then return phase.beat end
    if phase.name == "stopping" then return wrap(phase.beat + TAIL) end
    return nil
end

-- Makes here what is true for the room.
local function follow(state, hush, now)
    if hush then
        if phase.name == "starting" or phase.name == "turning" and not phase.stop then let_go(0, now) end
        acted = nil
        return
    end
    if acted == state.id and (phase.name ~= "still") == state.turn then return end
    if state.turn then
        if phase.name == "turning" and not phase.stop and acted == state.id then return end
        if phase.name == "stopping" or phase.name == "turning" and phase.stop then return end   -- first it runs out
        if phase.name == "turning" then let_go(0, now) return end       -- somebody else began elsewhere
        if phase.name == "still" then
            acted = state.id
            if state.since < 0.5 and state.beat > 0 then begin(state.beat, now)
            else
                -- He came later: it begins at the next beat and is then where the others are.
                local at = organ.place(state.beat, state.since) + LEAD_S
                local index = organ.next_beat(at + 0.05)
                for beat = index - 2, index do
                    if (organ.place(beat, 0) - at + 0.02) % score.long < 0.04 then begin(beat, now) break end
                end
                if phase.name == "still" then acted = nil end
            end
        end
    elseif acted ~= state.id then
        acted = state.id
        if phase.name == "still" then phase.beat = state.beat > 0 and wrap(state.beat + TAIL) or phase.beat
        else let_go(state.beat, now) end
    end
end

-- What is seen --------------------------------------------------------------

local function turn(now, dt)
    local wanted = 0
    if phase.name == "turning" then wanted = 1
    elseif phase.name == "starting" then wanted = math.max(0, math.min(1, (now - phase.at) / 300))
    elseif phase.name == "stopping" then wanted = math.max(0, 1 - (now - phase.at) / 1000 / STOP_S) end
    speed = wanted
    if wanted == 0 or not crank or not ue.valid(crank) then return end
    angle = (angle + dt * wanted * 360 / organ.TURN_S) % 360
    ue.call(crank, "K2_SetActorRotation", ue.pyr({pitch = 0, yaw = plan.yaw, roll = angle}), true)
end

-- The angle of the crank in degrees and how fast it turns (0 to 1), for the hand that holds it.
function organ.crank() return angle, speed end

local function make(world, base, folder, model, specs, now)
    if not plan then
        plan, score = dofile(folder .. "flasinet.lua"), dofile(folder .. "flasinet-doby.lua")
        return false
    end
    local axle = {x = base.x + plan.axle.x, y = base.y + plan.axle.y, z = base.z + plan.axle.z}
    if not crank or not ue.valid(crank) then
        if now < retry then return false end
        retry = now + 3000
        crank = model("flasinet", plan.crank)
        if crank then ue.call(crank, "K2_SetActorLocationAndRotation", ue.xyz(axle), {Pitch = 0, Yaw = plan.yaw, Roll = angle}, false, {}, true) end
        return false
    end
    if not mouth or not ue.valid(mouth) then
        mouth = mushroom.empty(world, {point = {x = base.x + plan.middle.x, y = base.y + plan.middle.y, z = axle.z + 20}, rotation = {pitch = 0, yaw = 0, roll = 0}})
        sounds, voices = {}, {}
        return mouth ~= nil
    end
    -- One recording after another, see ghost_recording.lua.
    local function load(list, name, spec, near, far)
        if not recording.usable(spec) then return false end
        local item = list[name]
        if not item then list[name] = recording.load(mouth, spec, now, near, far) return true end
        local waiting = recording.waiting(item, spec, now)
        -- At once, for the grinder may begin to play in this very frame.
        if item.wave and not item.ready then
            item.ready = true
            if name == "music" then pcall(function() item.wave.bLooping = true end) end
        end
        if waiting then return true end
        if not item.wave then recording.again(item, spec, now) end
        return false
    end
    for _, name in ipairs(SOUNDS) do if load(sounds, name, specs[name], organ.near, organ.far) then return true end end
    for index = 1, #organ.SAID do if load(voices, index, specs["line" .. index], 300, 1800) then return true end end
    return true
end

local function say(world, line, distance, now)
    widget.remove(caption)
    caption = nil
    local item, seconds = voices[line], SILENT_S
    if item and item.wave and ue.valid(item.component) then
        seconds = item.seconds
        ue.call(item.component, "SetVolumeMultiplier", 1)
        ue.call(item.component, "Play", 0)
    end
    if distance < 1000 then
        caption = widget.create(world, lang.text("game.said", {text = lang.text(organ.SAID[line])}), {size = 24, order = 90, centered = true, front = true, wrap = true,
            anchor = {X = 0.5, Y = 0.78}, alignment = {X = 0.5, Y = 0.5}})
    end
    line_ends = now + (seconds + LINE_PAUSE_S) * 1000
end

local function offer(world, key)
    local text = key and lang.text(key)
    if hint and (not widget.valid(hint.label) or hint.text ~= text) then
        widget.remove(hint.label)
        hint = nil
    end
    if text and not hint then
        local label = widget.create(world, text, {size = 20, order = 80, centered = true, anchor = {X = 0.5, Y = 0.7}, alignment = {X = 0.5, Y = 0.5}})
        hint = label and {label = label, text = text}
    end
end

local function holding(context)
    KEY = KEY or {KeyName = FName("E")}
    return ue.result(context, "IsInputKeyDown", KEY) == true
end

-- Whether one of the other players is near the organ, and whether at the place of the grinder.
local function company(peers, base)
    local near, blocked = false, false
    for _, peer in ipairs(type(peers) == "table" and peers or {}) do
        -- As in main.lua: his place is among the numbers of the file, the pipe has it by name.
        local at = type(peer) == "table" and (motion.unpack(type(peer.motion) == "table" and peer.motion or nil, 0)
            or type(peer.player_avatar) == "table" and motion.point(peer.player_avatar.world_position))
        local function within(place, cm) return at and (at.x - base.x - place.x) ^ 2 + (at.y - base.y - place.y) ^ 2 < cm * cm end
        near, blocked = near or within(plan.middle, GONE) or false, blocked or within(plan.grinder, SPOT_CM) or false
    end
    return near, blocked
end

-- ``hush`` is true during the evening, ``quiet`` while somebody talks or writes elsewhere,
-- ``rested`` for how many seconds the evening has been over.
function organ.tick(world, context, base, folder, model, player, specs, payload, seconds, hush, quiet, now, dt, rested)
    if not make(world, base, folder, model, specs or {}, now) then return end
    local multiplayer, room, lost = hear(payload, now)
    local state = organ.current(room, multiplayer, seconds, now, lost)
    local function far(place) return math.sqrt((player.x - base.x - place.x) ^ 2 + (player.y - base.y - place.y) ^ 2) end
    local to_crank, distance = far(plan.turner), far(plan.middle)
    local mine = state.mine and state.who == "player" and state.turn
    if state.line and state.line > 0 then last_line = state.line end
    -- Who has been here all the time since nobody turns does not send the grinder away again only by standing here.
    near_since = distance <= GONE and (near_since or now) or nil
    if not near_since then knows = false
    elseif not state.turn then knows = near_since <= now - state.since * 1000 + NEW_MS end
    local plays = state.who == "grinder" and state.turn

    -- The player at the crank. It can be taken once it has run out.
    local free = not hush and not (state.who == "player" and state.turn and not mine)
    offer(world, not quiet and not hush and to_crank < REACH and not mine and (free and ((phase.name == "still" and not state.turn or plays and knows) and HOLD or nil) or not free and BUSY) or nil)
    if mine then
        if hush or to_crank > LEAVE or not holding(context) then
            local index = 0
            if phase.name == "turning" then index = organ.next_beat(organ.at(now) + LEAD_S) end
            tell("player", false, index, state.line, state, now)
        end
    elseif free and not quiet and to_crank < REACH and not state.turn and phase.name == "still" and holding(context) then
        tell("player", true, phase.beat, state.line, state, now)
    end

    -- The grinder steps aside for whoever comes and goes on some time after they have left.
    if hush then away = nil
    elseif plays then
        away = nil
        local wants = knows and not quiet and to_crank < REACH and holding(context)
        if phase.name == "turning" and (wants or distance < COME and not knows) then
            local index = organ.next_beat(organ.at(now) + LEAD_S)
            tell("grinder", false, index, wants and 0 or last_line % #organ.SAID + 1, state, now)
        end
    elseif not state.turn and not lost then       -- only the room can say that he may come back
        local near, blocked = company(payload.peers, base)
        local alone = distance > GONE and not near
        -- The evening does not count. He sets off so that he plays when the time is over.
        local patient = math.min(state.since, rested or math.huge) >= PATIENCE_S - WALK_MS / 1000 and not blocked and far(plan.grinder) >= SPOT_CM
        away = (alone or patient) and (away or now) or nil
        wait_ms = patient and WALK_MS or GONE_MS
        if asked and away and now - asked > OWN_MS then away, asked = now, nil end      -- the room says no
        if away and not asked and now - away > wait_ms and phase.name == "still" then
            asked = now
            tell("grinder", true, phase.beat, state.line or 0, state, now)
        end
    else away = nil end
    if not away then asked = nil end

    state = organ.current(room, multiplayer, seconds, now, lost)
    -- A line belongs to the change that made him stop and is said when the pipes are silent.
    if state.who == "grinder" and not state.turn and state.line > 0 and spoken ~= state.id and phase.name == "still" and acted == state.id then
        spoken = state.id
        if state.since < LINE_LATE_S and not quiet then say(world, state.line, distance, now) end
    end
    if line_ends and now >= line_ends then
        widget.remove(caption)
        caption, line_ends = nil, nil
    end
    follow(state, hush, now)
    if state.turn then who = state.who end
    play(now)
    turn(now, dt)
end

-- Whether this player holds the crank.
function organ.held() return own ~= nil and own.who == "player" and own.turn == true end
function organ.busy() return line_ends ~= nil end

-- Where the grinder is to be: at the crank, or aside looking at whoever turns it.
-- He sets off a little before he is to play.
function organ.grinder(now) return phase.name ~= "still" and who == "grinder" or away ~= nil and now - away >= wait_ms - WALK_MS end
function organ.plan() return plan end

function organ.state() return string.format("organ %s beat %s", phase.name, tostring(phase.beat or phase.stop or "-")) end

function organ.release()
    -- Who leaves the square with the crank in his hand leaves the music where it is.
    if own and own.who == "player" and own.turn then
        local beat = wrap((organ.rest() or own.beat) - TAIL)
        if phase.name == "turning" then beat = phase.stop or organ.next_beat(organ.at(phase.now or phase.at)) end
        own.turn, own.id, own.beat, own.told, last_id = false, own.id + 1, beat, os.clock() * 1000, own.id + 1
    end
    if mouth then ue.destroy(mouth) end
    organ.reset()
end

last_id = 0
organ.reset()
return organ
