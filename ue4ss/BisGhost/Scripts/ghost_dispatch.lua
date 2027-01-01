-- The dispatcher's hall: the way there and back under the loading screen, the pictures on the
-- monitors, pointing at them and the work of the desk. Without ``payload.dispatch`` (see
-- dispatch_room.py), which is off for everybody, nothing of this is ever loaded or made.
local motion = require("ghost_motion")
local ue = require("ghost_unreal")
local places = require("ghost_places")
local veil = require("ghost_veil")
local landing = require("ghost_landing")
local curtain = require("ghost_curtain")
local moving = require("ghost_map_trains")
local scheme = require("ghost_dispatch_scheme")
local watch = require("ghost_dispatch_watch")
local desk = require("ghost_dispatch_desk")
local screens = require("ghost_dispatch_screens")
local paint = require("ghost_dispatch_paint")
local hall = require("ghost_dispatch_hall")
local house = require("ghost_dispatch_house")
local come = require("ghost_dispatch_come")
local hold = require("ghost_dispatch_hold")
local stop = require("ghost_dispatch_stop")
local plan = require("ghost_dispatch_plan")
local window = require("ghost_dispatch_window")
local cameras = require("ghost_dispatch_cameras")
local widget = require("ghost_widget")
local keys = require("ghost_map_keys")
local radio = require("ghost_radio")
local can = require("ghost_can")
local lang = require("ghost_lang")
local dispatch = {}

dispatch.TUNE = {
    look_ms = 500,                      -- how often the trains are looked at
    size = {1600, 1200}, clock_size = {320, 96},
    every_ms = {main = 1000, station = 1000, dejvicka = 1500, trains = 2000, graph = 5000, clock = 1000},
    sit_ms = 450,                       -- how long sitting down takes
    cameras = true,                     -- live pictures on the televisions
}
local LONGEST_MS, STEADY, SETTLE_MS = 60000, 3, 1500
-- So long after the last word of the SDK nobody is sent home and a train is held. It is counted from
-- the moment the SDK wrote it, for main.lua itself goes on with an old one for some seconds. A game
-- that stood still has read nothing, so it must also have waited while it ran.
local GONE_MS, WAITED_MS, LONGEST_WAIT_MS = 10000, 2000, 12000
local GO, SIT, CLICK, CLOSE, LEAVE = "Multiply", "E", "LeftMouseButton", "RightMouseButton", "Escape"
local KEYS = {}
local function key(name)
    KEYS[name] = KEYS[name] or {KeyName = FName(name)}
    return KEYS[name]
end
local FADE_MS, DARK_MS, STUCK_MS = 250, 350, 6000      -- at a door: until it is dark, how long at least, and at most
local BLACK = {R = 0, G = 0, B = 0, A = 1}

local LEVEL, CHOSEN_MS = "Metromap_03_23", 30000       -- so long after the start of the map he is still taken inside

local offered       -- the signal of the button for the chosen train
local came          -- since when he is in the map after he has chosen the hall in the menu
local step          -- on the way through a door
local trip, home, monitors, next_look, clock, sections, seated, hint
local last, made, waited, seen  -- the last word of the SDK about the hall, when it was written, and how long the game has run since
local words = {}    -- what the dispatcher still has to say into the radio
local taken         -- the game does not get Escape: while a monitor is open and until the key is up again

function dispatch.reset()
    step, offered, came = nil, nil, nil
    trip, home, monitors, next_look, clock, sections, seated, hint, taken = nil, nil, nil, 0, nil, {}, nil, nil, nil
    words, last, made, waited, seen = {}, nil, nil, 0, nil
    dispatch.state = nil
    window.reset()
    cameras.reset()
    hall.reset()
    house.reset()
    come.reset()
    hold.reset()
    stop.reset()
    paint.reset()
    desk.reset()
    watch.reset()
end
dispatch.reset()
paint.hold = hall.hold

-- Whether he is inside: on the stairs or in the hall, not on the terrace.
function dispatch.here() return home ~= nil and house.where() ~= "out" end
function dispatch.waiting() return trip ~= nil or step ~= nil end
-- Where a player is put who falls again and again.
function dispatch.safe()
    if not home or house.where() == "out" then return nil end
    return house.where() == "hall" and hall.arrival().point or house.SPOTS.stairs.out.point
end

local function put(context, pawn, place)
    local ok, moved = ue.call(pawn, "K2_TeleportTo", ue.xyz(place.point), {Pitch = 0, Yaw = place.yaw, Roll = 0})
    if not ok or moved == false then return false end
    ue.call(context, "SetControlRotation", {Pitch = 0, Yaw = place.yaw, Roll = 0})
    return true
end

local function say(world, text)
    if hint and not widget.valid(hint) then hint = nil end
    if not text then
        if hint then widget.show(hint, false) end
    elseif hint then
        widget.set_text(hint, text)
        widget.show(hint, true)
    else
        hint = widget.create(world, text, {size = 12, order = 5, alignment = {X = 0.5, Y = 1}, anchor = {X = 0.5, Y = 0.97}, centered = true})
    end
end

-- The camera of the game stays in the middle of the body, so it is lowered to the eyes of who sits.
-- The game's own word for sitting is told too: then he neither jumps nor crouches, and the others
-- in the room see him sitting.
local function lower(part)
    if not seated or not ue.valid(seated.camera) then return end
    local place = seated.place
    ue.call(seated.camera, "K2_SetRelativeLocation", {X = place.x, Y = place.y, Z = place.z + (seated.low - place.z) * part}, false, {}, true)
end

local function sit(context, pawn, me, time, now)
    local camera, at = ue.get(pawn, "FirstPersonCamera"), motion.point(ue.result(pawn, "K2_GetActorLocation"))
    local place = ue.valid(camera) and motion.point(ue.get(camera, "RelativeLocation"))
    if not at or not place or not desk.sit(me, time) then return false end
    local seat = hall.seat()
    if not put(context, pawn, {point = {x = seat.x, y = seat.y, z = at.z}, yaw = hall.POSE.yaw - 90}) then
        desk.leave(time)
        return false
    end
    landing.freeze(pawn)
    seated = {pawn = pawn, camera = camera, place = place, low = seat.z + hall.EYE_CM - at.z, since = now}
    pcall(function() pawn.IsSitting = true end)
    return true
end

local function get_up(time)
    window.close()
    if taken then
        keys.give_back()
        taken = nil
    end
    if not seated then return end
    lower(0)
    if ue.valid(seated.pawn) then
        pcall(function() seated.pawn.IsSitting = false end)
        landing.free(seated.pawn)
    end
    seated = nil
    desk.leave(time or 0)
end

-- Everything of the hall goes; the desk goes back to the automatic mode.
local function close(now)
    get_up(watch.clock())
    if hint then widget.remove(hint) end
    hint = nil
    cameras.release()
    dispatch.carry(desk.take_orders())
    words = {}
    for _, monitor in ipairs(monitors or {}) do paint.free(monitor.picture) end
    monitors, dispatch.state = nil, nil
    paint.release()
    hall.release()
    house.leave_stairs()
end

-- ``place``: "hall", or "stairs" for who comes by the door from the yard.
function dispatch.enter(look, now, place)
    if trip or step or home or type(look) ~= "table" or type(look.folder) ~= "string" then return false end
    trip = {to = "hall", place = place or "hall", look = look, alive = now, steady = 0}
    return true
end

function dispatch.back(now)
    if trip or step or not home then return false end
    get_up(watch.clock())
    trip = {to = "prague", alive = now, steady = 0}
    return true
end

-- A prepared message of the dispatcher in the language of this game. Everybody else reads it in theirs
-- by its mark ``hall``; ``who`` is the name of a player, or ``train`` the number of a train.
local function worded(item)
    return lang.text("game.hall.say." .. item.hall, {who = item.train and lang.text("game.hall.train", {number = string.format("%02d", item.train)}) or item.who})
end

local TO_ALL = {"all_where", "all_stay", "all_delay", "all_resumed", "all_thanks"}
local function to_all()
    local presets = {}
    for index, name in ipairs(TO_ALL) do presets[index] = worded({hall = name}) end
    return {title = lang.text("game.hall.to_all"), presets = presets, marks = TO_ALL, alive = function() return seated ~= nil and not window.opened() end}
end

-- The orders of the desk. None is carried out yet: how the game takes them is to be proved in
-- the game first. Until then the desk only shows, see desk.able.
function dispatch.carry(orders)
    for _, item in ipairs(orders) do
        if item.kind == "say" then words[#words + 1] = item
        else print(string.format("[BisGhost] dispatcher: %s %s %s", item.kind, tostring(item.station or item.signal), tostring(item.code or item.mode or item.train or ""))) end
    end
    if words[1] and radio.send(worded(words[1]), words[1]) then table.remove(words, 1) end
end

local function game_time()
    if not ue.valid(clock) then clock = ue.find_first("GLOBAL_TIME_C") end
    local ticks = ue.get(ue.get(clock, "Current Time"), "Ticks")
    return type(ticks) == "number" and ticks / 1e7 or nil
end

-- True while the player is on the way.
local function travel(world, context, pawn, now)
    curtain.keep()
    local progress = hall.progress() .. house.progress()
    if progress ~= trip.progress then trip.progress, trip.alive = progress, now end
    if trip.broken or now - trip.alive > LONGEST_MS or hall.failed() or house.failed() then
        local failed = trip
        trip = nil
        if failed.to == "hall" then
            if failed.moved then house.enter(world, "out", failed.from.point, now) end
            if failed.moved and pawn then put(context, pawn, failed.from) end
            home = nil
            close(now)
        elseif failed.moved then
            home = nil
            close(now)
        end
        curtain.close()
        return
    end
    if not trip.dark then
        trip.dark = now
        curtain.open(world, context, now)
        return
    end
    -- The screen has been given up meanwhile, say after a long stop of the game: he must not stand in
    -- a hall that is half made, nor wait a minute until the way is given up.
    if not curtain.up() then curtain.open(world, context, now) end
    if not pawn or not curtain.covered(now) then return end
    if not trip.moved then
        if trip.to == "hall" then
            if trip.look then
                hall.prepare(trip.look.folder, trip.place ~= "hall")
                house.prepare(trip.look.folder)
                desk.routing = trip.look.routes == true
                desk.able, trip.folder, trip.look = trip.look.orders == true, trip.look.folder, nil
            end
            if not hall.ready() then hall.tick(world) return end
            if not house.ready() then house.build(world) return end
            local point, turn = motion.point(ue.result(pawn, "K2_GetActorLocation")), ue.result(context, "GetControlRotation")
            if not point then return end
            trip.from = {point = point, yaw = turn and turn.Yaw or 0}
            trip.target = hall.arrival()
            if trip.place == "stairs" then trip.from, trip.target = house.SPOTS.out.stairs, house.SPOTS.stairs.out end
            house.enter(world, trip.place, nil, now)
        else
            trip.target = home
            house.enter(world, "out", home.point, now)
        end
        trip.target = come.to(trip.target)
        if not put(context, pawn, trip.target) then return end
        trip.moved, trip.alive = now, now
        return
    end
    if trip.steady < STEADY then
        -- Behind the outside door there is a wall nearer than the player looks for the floor.
        local floor = trip.place == "stairs" and landing.floor(context, trip.target.point, 400) or trip.place ~= "stairs" and landing.solid(context, trip.target.point)
        trip.steady = floor and trip.steady + 1 or 0
        trip.floor = now
        return
    end
    if trip.to == "hall" and not monitors then
        monitors = {}
        for index, item in ipairs(plan.monitors) do
            local size = item.name == "clock" and dispatch.TUNE.clock_size or dispatch.TUNE.size
            local picture = paint.monitor(world, size[1], size[2])
            if picture then
                hall.screen(world, index, picture.front)
                monitors[#monitors + 1] = {index = index, name = item.name, picture = picture, due = 0}
            end
        end
        home, trip.floor = trip.from, now
        monitors.folder = trip.folder
        next_look = 0
        if dispatch.TUNE.cameras then
            local still = can.picture(world, trip.folder .. "televisions.jpg")
            if still and not cameras.start(world, still, hall.televise) then print("[BisGhost] dispatcher's hall: the televisions stay still") end
        end
        return
    end
    if trip.to == "hall" and not trip.filled then
        trip.filled = cameras.fill(world, context, monitors.folder, screens.clock_text(game_time()), now)
        trip.alive, trip.floor = now, now
        return
    end
    if now - trip.floor < SETTLE_MS then return end
    if trip.to == "prague" then home = nil close(now) end
    trip = nil
    curtain.close()
end

local function fade(context, from, to, ms, stay)
    local camera = ue.get(context, "PlayerCameraManager")
    return ue.valid(camera) and ue.call(camera, "StartCameraFade", from, to, ms / 1000, BLACK, false, stay)
end

local function go(context, pawn, to, target, now)
    if step or not target then return false end
    cameras.sky()
    get_up(watch.clock())
    say(nil, nil)
    step = {to = to, target = target, began = now, steady = 0, context = context, pawn = pawn}
    landing.freeze(pawn)
    fade(context, 0, 1, FADE_MS, true)
    return true
end

local function arrived()
    if ue.valid(step.pawn) then landing.free(step.pawn) end
    fade(step.context, 1, 0, FADE_MS, false)
    step = nil
end

-- Through a door: what is behind him goes and what is before him comes while it is dark.
local function pass(world, context, pawn, now)
    local gone = now - step.began
    if gone > STUCK_MS then
        if pawn and step.moved then
            house.enter(world, step.from, step.back.point, now)
            put(context, pawn, step.back)
        end
        return arrived()
    end
    if not pawn or gone < FADE_MS then return end
    landing.freeze(pawn)
    if not step.moved then
        local at, turn = motion.point(ue.result(pawn, "K2_GetActorLocation")), ue.result(context, "GetControlRotation")
        if not at then return end
        step.from, step.back, step.moved = house.where(), {point = at, yaw = turn and turn.Yaw or 0}, now
        house.enter(world, step.to, step.target.point, now)
        step.target = come.to(step.target)
        put(context, pawn, step.target)
        return
    end
    step.steady = landing.floor(context, step.target.point, 400) and step.steady + 1 or 0
    if step.steady >= STEADY and now - step.moved >= DARK_MS then arrived() end
end

-- What is behind the door he stands at, and where he then stands.
local function door(at, turn)
    local where = house.where()
    if where == "hall" then
        local to = hall.at_door(at)
        if to == "stairs" then return to, "stairs", house.SPOTS.stairs.hall end
        if to == "terrace" and house.outside() then return to, "out", house.SPOTS.out.hall end
        return nil
    end
    local to = house.door(at, turn and tonumber(ue.get(turn, "Yaw")))
    if to == "hall" then return to, to, where == "out" and hall.from_terrace() or hall.arrival() end
    if to == "out" and not house.outside() then return nil end
    return to, to, to and house.SPOTS[to][where]
end

local function door_text(to) return lang.text("game.hall." .. house.where() .. "_" .. to) end

-- At a door that is not in the hall. True when he goes through it.
local function doors(world, context, pawn, at, look, writing, turn, now)
    if ue.get(context, "bShowMouseCursor") == true or writing or not pawn or not at then return say(world, nil) end
    local to, place, target = door(at, turn)
    -- From outside the hall may still have to be made; the terrace is only for who came from it.
    if to and not home and to ~= "stairs" then to = nil end
    say(world, to and door_text(to) or nil)
    if not to or ue.result(context, "WasInputKeyJustPressed", key(SIT)) ~= true then return false end
    say(world, nil)
    if home then return go(context, pawn, place, target, now) end
    return dispatch.enter(look, now, "stairs")
end

-- What of ours holds a frame for long is written down, for the search after hitches.
local told_at = 0
local function timed(name, now, work, ...)
    local began = os.clock()
    local result = work(...)
    local took = os.clock() - began
    if took > 0.08 and now >= told_at then
        told_at = now + 10000
        print(string.format("[BisGhost] dispatcher's hall: %s took %.0f ms", name, took * 1000))
    end
    return result
end

-- The states of the signals by their numbers.
function dispatch.states(values)
    local states = {}
    for _, signal in ipairs(scheme.signals) do states[signal[1]] = values[signal[5]] end
    return states
end

local function due_list(world)
    return {main = screens.main, graph = screens.graph, trains = screens.trains, clock = screens.clock,
        station = function(w) return screens.station(w, desk.station) end, dejvicka = function(w) return screens.station(w, "DE") end}
end

-- One screen at a time: the one that has waited longest for its turn.
local function repaint(world, state, now)
    if paint.idle() then
        local chosen
        for _, monitor in ipairs(monitors) do
            -- Over the whole window only what is in it is worth painting.
            if now >= monitor.due and (not window.opened() or window.shows(monitor.name)) and (not chosen or monitor.due < chosen.due) then chosen = monitor end
        end
        if not chosen then return end
        local picture = due_list()[chosen.name](state)
        -- Until the new picture is seen, and for a moment after it, a click may still mean the old one.
        chosen.before, chosen.since = chosen.areas, now
        chosen.due, chosen.areas = now + dispatch.TUNE.every_ms[chosen.name], picture.areas
        paint.begin(chosen.picture, picture)
    end
    paint.tick(world, monitors.folder)
end

local function named(name) for _, item in ipairs(monitors) do if item.name == name then return item end end end

local function open(world, context, name)
    local pictures = {}
    for _, tab in ipairs(window.TABS) do pictures[tab] = named(tab) and named(tab).picture.front end
    window.open(world, context, name, pictures)
end

local OLD_MS = 1500
local function click(monitor, u, v, now)
    if not monitor or not monitor.areas then return end
    local function on(areas) return screens.click({areas = areas}, u * screens.WIDTH, v * screens.HEIGHT, watch.clock() or 0) end
    if on(monitor.areas) or monitor.before and now - monitor.since < OLD_MS and on(monitor.before) then
        for _, item in ipairs(monitors) do if item.name ~= "graph" and item.name ~= "clock" then item.due = 0 end end
    else
        print(string.format("[BisGhost] dispatcher: a click on %s at %.0f %.0f did nothing", monitor.name, u * screens.WIDTH, v * screens.HEIGHT))
    end
end

-- At the desk: E sits down and gets up, or opens the radio on it for who looks there; a click on a
-- monitor opens it over the whole window. ``set`` is the radio of the room.
local function work(world, context, pawn, at, eye, way, writing, me, time, now, set)
    local function pressed(name) return not writing and ue.result(context, "WasInputKeyJustPressed", key(name)) == true end
    if window.opened() then
        taken = true
        keys.take(now)
        if not window.alive(context) or pressed(SIT) or pressed(CLOSE) or pressed(LEAVE) then return window.close() end
        if pressed(CLICK) then
            local kind, name, u, v = window.under(world)
            if kind == "tab" then
                if name == "close" then window.close() else open(world, context, name) end
            elseif kind == "picture" then click(named(name), u, v, now) end
        end
        return
    end
    if taken and ue.result(context, "IsInputKeyDown", key(LEAVE)) ~= true then
        keys.give_back()
        taken = nil
    end
    -- In a menu of the game the keys belong to it.
    if ue.get(context, "bShowMouseCursor") == true then return say(world, nil) end
    if not seated then
        local near = at and hall.at_desk(at)
        local to, place, target
        if at and not near then to, place, target = door(at, nil) end
        say(world, near and (desk.other and lang.text("game.hall.taken", {name = desk.other}) or lang.text("game.hall.sit")) or to and door_text(to) or nil)
        if to and pressed(SIT) then return go(context, pawn, place, target, now) end
        if near and pressed(SIT) then sit(context, pawn, me, time or 0, now) end
        return
    end
    lower(math.min(1, (now - seated.since) / dispatch.TUNE.sit_ms))
    if writing then return say(world, nil) end
    if eye and way and hall.at_radio(eye, way) then
        -- Without a room nobody would hear him, and a room can have its chat switched off.
        local able = type(set) == "table" and set.chat ~= false
        say(world, lang.text(able and "game.hall.use_radio" or set ~= nil and "game.hall.silent" or "game.hall.alone"))
        if pressed(SIT) then
            if able and radio.desk(world, context, now, to_all()) then say(world, nil) end
            return
        end
    else
        say(world, lang.text("game.hall.get_up"))
    end
    if pressed(SIT) then return get_up(time) end
    if eye and way and pressed(CLICK) then
        local index = hall.pointed(eye, way)
        local monitor = index and plan.monitors[index].name
        if monitor and monitor ~= "clock" then
            say(world, nil)
            open(world, context, monitor)
        end
    end
end

-- Where somebody looks with this turn of the camera, as a vector.
function dispatch.way(turn)
    local yaw, pitch = tonumber(ue.get(turn, "Yaw")), tonumber(ue.get(turn, "Pitch"))
    if not yaw or not pitch then return nil end
    yaw, pitch = math.rad(yaw), math.rad(pitch)
    return {x = math.cos(pitch) * math.cos(yaw), y = math.cos(pitch) * math.sin(yaw), z = math.sin(pitch)}
end

-- Which signals hold a train now: what the room says, and alone what the own desk says.
local function wanted(payload, look)
    if type(payload.room) == "table" then return look and type(look.desk) == "table" and look.desk.holds or nil end
    local list = {}
    for signal in pairs(desk.held) do list[#list + 1] = signal end
    return list[1] and list or nil
end

-- The tile of the hall in the menu starts the game in the depot. The loading screen of the way to
-- the hall comes in the same frame in which the one of the map goes.
local function chosen(context, look, pawn, level, now)
    if level ~= LEVEL or not places.chosen() then return end
    came = came or now
    if now - came > CHOSEN_MS then
        print("[BisGhost] dispatcher's hall: chosen in the menu, but there was no way to it")
        return places.forget()
    end
    if veil.up() or not look or not pawn or not landing.settled(context) then return end
    if dispatch.enter(look, now) then print("[BisGhost] dispatcher's hall: chosen in the menu") end
    places.forget()
end

-- What the SDK says about the hall, or said a moment ago; nil once it is gone.
local function current(look, written, now)
    waited, seen = waited + math.min(250, math.max(0, now - (seen or now))), now
    if look and (not written or written ~= made) then last, made, waited = look, written or os.time() * 1000, 0 end
    if waited >= LONGEST_WAIT_MS or waited >= WAITED_MS and os.time() * 1000 - (made or 0) >= GONE_MS then return nil end
    return look or last
end

-- ``writing``: his keys belong to something else. ``eye`` and ``turn`` are the camera. ``closed`` tells
-- which signals are at Stop for a turnback.
function dispatch.tick(world, context, payload, ghosts, signals, eye, turn, writing, me, now, level, closed)
    local look = type(payload.dispatch) == "table" and payload.dispatch or nil
    look = current(look, tonumber(payload.generated_ms), now)
    come.hear(payload, now)
    local held = wanted(payload, look)
    hold.tick(held, type(payload.room) ~= "table" or payload.world_authority == true, now, function(id)
        return stop.comes(id, (moving.collect(world, context, ghosts, now)))
    end)
    stop.tick(context, held, now, closed)
    local pawn = ue.get(context, "Pawn")
    pawn = ue.valid(pawn) and not ue.valid(ue.get(pawn, "Loco")) and pawn or nil
    chosen(context, look, pawn, level, now)
    if trip then
        local fine, problem = pcall(travel, world, context, pawn, now)
        if fine then return end
        -- Otherwise it would go wrong in every frame, and he would stay there, without the sun.
        print("[BisGhost] dispatcher's hall: " .. tostring(problem))
        if trip then trip.broken = true end
        return
    end
    if step then return pass(world, context, pawn, now) end
    local at = pawn and motion.point(ue.result(pawn, "K2_GetActorLocation"))
    local where = house.where()
    if look or home or where ~= "out" then house.tick(world, look and look.folder, level, at or eye, now)
    else house.tick(world, nil, level, at or eye, now) end
    if not look and not home then return end
    if look and look.key == true and not writing and pawn and ue.result(context, "WasInputKeyJustPressed", key(GO)) == true then
        if not home then dispatch.enter(look, now)
        elseif where == "out" then
            -- He stands outside and the hall is ready: he goes in, and back to where he stands.
            local facing = ue.result(context, "GetControlRotation")
            home = {point = at, yaw = facing and facing.Yaw or 0}
            go(context, pawn, "hall", hall.arrival(), now)
        else dispatch.back(now) end
        return
    end
    if where == "out" then
        if home and (not look or at and house.far(at) > house.FAR_CM) then
            -- Down from the terrace there is no other way than through the hall.
            if at and house.on_terrace(at) then
                home = house.SPOTS.out.stairs
                return dispatch.back(now)
            end
            home = nil
            return close(now)
        end
        if look and level then doors(world, context, pawn, at, look, writing, turn, now) end
        return
    end
    -- The SDK does not run any more, or the hall is gone from it.
    if not look then return dispatch.back(now) end
    if at and not (where == "hall" and hall.inside(at) or where == "stairs" and house.on_stairs(at)) then
        -- The game itself took him elsewhere.
        house.enter(world, "out", at, now)
        home = nil
        return close(now)
    end
    if where == "stairs" then
        doors(world, context, pawn, at, look, writing, turn, now)
        return
    end
    local time = game_time()
    -- His body is another one, or the game has taken him from the chair.
    if seated and (not at or not hall.at_desk(at)) then get_up(time) end
    -- Two sat down at the same moment and the room knows the other one.
    if desk.room(look.desk, me) then get_up(time) end
    if now >= next_look and time then
        next_look = now + dispatch.TUNE.look_ms
        local list = timed("trains", now, moving.collect, world, context, ghosts, now)
        for _, item in ipairs(list) do item.waits = dispatch.waits(item.loco) end
        watch.look(list, time)
        dispatch.state = {clock = watch.clock(), trains = watch.trains(), sections = sections, signals = dispatch.states(signals)}
        local radio = type(payload.room) == "table" and type(payload.room.radio) == "table" and payload.room.radio or {}
        if radio.channel ~= "B" then desk.hear(radio.messages, dispatch.state.trains, watch.clock()) end
        desk.tick(dispatch.state.trains, dispatch.state.signals, watch.clock())
        dispatch.carry(desk.take_orders())
        -- The button is there as long as it works, not a second longer.
        local train = desk.train and watch.get(desk.train)
        local able = train and (desk.holds(train) or desk.can_hold(train)) or nil
        if able ~= offered then
            offered = able
            for _, item in ipairs(monitors) do if item.name == "main" then item.due = 0 end end
        end
    end
    if dispatch.state then timed("monitors", now, repaint, world, dispatch.state, now) end
    local way = turn and dispatch.way(turn)
    cameras.TUNE.live = look.televisions
    timed("televisions", now, cameras.tick, world, context, monitors.folder, screens.clock_text(time), now,
        eye and way and not window.opened() and hall.at_televisions(eye, way))
    work(world, context, pawn, at, eye, way, writing, me or "me", time, now, type(payload.room) == "table" and (payload.room.radio or false) or nil)
end

-- Whether a train of the computer has not looked at the signal before it yet. Nil for any other one.
function dispatch.waits(loco)
    if not ue.valid(loco) or ue.get(loco, "isNAI?") ~= true then return nil end
    local waits = ue.get(loco, "NAI_waiting_for_signal")
    if type(waits) == "boolean" then return waits end
end
desk.fresh = function(train) return dispatch.waits(train.loco) end

-- What the room is told: only while he sits at the desk.
function dispatch.export() return desk.export() end

-- The mod ends: nobody may stay in a hall that goes away.
function dispatch.release()
    local context = ue.find_first("playerController_C")
    local pawn = context and ue.get(context, "Pawn")
    get_up(0)
    local at = ue.valid(pawn) and motion.point(ue.result(pawn, "K2_GetActorLocation"))
    local out = house.where() == "out"
    local high = at and home and out and house.on_terrace(at)
    if step then arrived() end
    house.release(context and ue.result(context, "GetWorld"), home and home.point)
    if home and ue.valid(pawn) and (not out or high) then put(context, pawn, high and house.SPOTS.out.stairs or home) end
    if trip then curtain.close() end
    if home or trip then close(0) end
    stop.release()
    hold.release()
    dispatch.reset()
end

return dispatch
