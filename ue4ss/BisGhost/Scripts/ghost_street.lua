-- The way out of Staroměstská to Kaprova street. Behind the hall above the escalators a corridor
-- goes straight on and turns left to the stairs, as they lie under the real street. It stands
-- twice, in the station and under the street far away. In the bend the player is moved from one to
-- the other to the same place with the same look, and as it is lit the same in both he only goes on
-- walking. If he is faster than the street is made, it goes dark until there is a floor. On the way
-- back the station is read from the disk while he goes down the corridor. Every player makes the
-- street alone; the others are seen in it as anywhere.
local place, build, outside = require("street_place"), require("street_build"), require("street_outside")
local ue, motion, landing = require("ghost_unreal"), require("ghost_motion"), require("ghost_landing")
local easy, leave_metro = require("brno_easy"), require("street_leave")
local hall = require("street_hall")
local crowd = require("ghost_crowd")
local mushroom, recording = require("ghost_mushroom"), require("ghost_recording")
local street = {}

street.NEAR_CM, street.AWAY_CM, street.CLEAR_MS = 25000, 40000, 30000     -- from the door: when it is made and thrown away
street.HALL_CM = 1500                           -- so near the street is no longer hidden
local DARK_MS, HOLD_MS, LIGHT_MS = 300, 400, 500
local LONGEST_MS, FLOORS = 60000, 3
local VISIT_MS = 2000                           -- after the station is there again
local STATION_MS = 15000                        -- for the station to be read from the disk on the way back
local HASTE_S = 0.08                            -- of a frame for the work when it is dark anyway
local WORK_S, SOON_S = 0.004, 0.012             -- the same while he sees, and when he is already in the corridor
local OPEN_CM, DEEP_CM = 2500, 3300             -- along the stairs: from here to there the light of the sky fades away
local STAIRS_CM, STAIRS_FAR_CM = 3000, 3300     -- from the foot of the stairs: nearer the corridor may be seen
local MIDDLE_CM, ASIDE_CM, ASIDE_MORE_CM, PAST_CM = 440, 400, 100, 2700     -- from the middle of the stairs, and how far along them
local END_CM = 1400                             -- across the stairs: so far he may go before the station is there
local LOST_CM = 60000
local TRIES = 3
local OUT_CM, IN_CM = -200, -250                -- on the stairs: above it he may see the sky, below it only the passage
local BLACK = {R = 0, G = 0, B = 0, A = 1}
local STATION = "stanice"
local files, home, trip, away_at, tries, inside, reading, visit
local noise, outdoors

function street.reset()
    files, home, trip, away_at, tries, inside, reading, visit = nil, nil, nil, nil, 0, false, nil, nil
    noise, outdoors = nil, false
    outside.reset()
    leave_metro.reset()
    hall.reset()
    build.reset()
end
street.reset()

function street.here() return home ~= nil end
function street.waiting() return trip ~= nil end
-- Where a player is put who falls again and again.
function street.safe() return home and build.places and build.world(build.places.vstup.point) or nil end

-- The same rule as for the square, but its own decision stays as it is.
local function light()
    if type(files.easy) == "boolean" then return files.easy end
    if files.weak == true then return true end
    local ok, settings = pcall(easy.settings)
    return ok and easy.low(settings)
end

-- Whether somebody has gone round the bend: ``way`` is a rectangle along the stairs and across them.
-- The bend itself belongs to neither, so nobody is moved there and back.
local function laid(at)
    local bend = build.places.ohyb
    local x, y = at.x - bend.x, at.y - bend.y
    return x * bend.ux + y * bend.uy, x * bend.vx + y * bend.vy
end
local function gone(way, at)
    local bend, along, across = build.places.ohyb, laid(at)
    return along > way[1] and along < way[2] and across > way[3] and across < way[4] and at.z > bend.low and at.z < bend.high
end

-- The same place and look on the other side.
local function other_side(player, context, from, to)
    local turn = motion.rotation(ue.result(context, "GetControlRotation")) or {pitch = 0, yaw = 0}
    return {point = build.world(build.back(player, from), to), yaw = (turn.yaw - build.yaw(from) + build.yaw(to)) % 360, pitch = turn.pitch}
end
-- On the floor of the game in the hall, facing the escalators: where he is put when something goes
-- wrong, as the corridor may be gone.
local function refuge() local d = files.door return {point = {x = d.x, y = d.y, z = d.z}, yaw = d.yaw} end

-- A fade is never told to hold: whatever happens to us, the picture comes back by itself.
local function fade(context, from, to, ms)
    ue.call(ue.get(context, "PlayerCameraManager"), "StartCameraFade", from, to, ms / 1000, BLACK, false, false)
end

local function still(context, on)
    ue.call(context, "SetIgnoreMoveInput", on)
end

local function put(context, pawn, to)
    ue.call(ue.get(pawn, "CharacterMovement"), "StopMovementImmediately")
    local ok, moved = ue.call(pawn, "K2_TeleportTo", ue.xyz(to.point), {Pitch = 0, Yaw = to.yaw, Roll = 0})
    if not ok or moved == false then return false end
    ue.call(context, "SetControlRotation", {Pitch = to.pitch or 0, Yaw = to.yaw, Roll = 0})
    return true
end

local function begin(context, to, now)
    trip = {to = to, context = context, began = now, held = now, floors = 0}
    still(context, true)
    fade(context, 0, 1, DARK_MS)
end

local function leave(little)
    home, outdoors = nil, false
    build.show(false)
    build.close(true)
    outside.back(little)
    if noise then ue.destroy(noise.actor) noise = nil end
end

-- Round the bend without a stop, when everything is ready on the other side. True when he is there.
local function cross(context, pawn, player, to, now)
    if build.changing() or to == "up" and not build.done then return false end
    local arrival = to == "up" and other_side(player, context, STATION) or other_side(player, context, nil, STATION)
    if not landing.floor(context, arrival.point, 300) then return false end
    ue.call(ue.get(context, "PlayerCameraManager"), "SetGameCameraCutThisFrame")
    local ok, moved = ue.call(pawn, "K2_TeleportTo", ue.xyz(arrival.point), {Pitch = 0, Yaw = arrival.yaw, Roll = 0})
    if not ok or moved == false then return false end
    local began = os.clock()
    ue.call(context, "SetControlRotation", {Pitch = arrival.pitch, Yaw = arrival.yaw, Roll = 0})
    if to == "up" then
        home = refuge()
        build.show(true)
        outside.light(outside.seconds(), now, 0)
    else
        reading = now
        leave_metro.quiet(files.door, now, true)
        build.stand(not hall.open(leave_metro.question(), files.door, now, true))
        leave(true)
    end
    print(string.format("[BisGhost] Kaprova: %s, %.0f ms", to, (os.clock() - began) * 1000))
    return true
end

local function finish(context, pawn, now)
    landing.free(pawn)
    still(context, false)
    fade(context, 1, 0, LIGHT_MS)
    print(string.format("[BisGhost] Kaprova: %s after %.1f s", trip.to, (now - trip.began) / 1000))
    trip = nil
end

-- Back to where he came from, whatever has gone wrong.
local function give_up(context, pawn, now)
    print("[BisGhost] Kaprova: the way " .. trip.to .. " was not finished")
    if trip.to == "up" then
        put(context, pawn, refuge())
        leave()
    end
    finish(context, pawn, now)
end

local function travel(context, pawn, player, now)
    if now - trip.began < DARK_MS - 40 then return end
    if now >= trip.held then
        fade(context, 1, 1, HOLD_MS)
        trip.held = now + HOLD_MS - 100
    end
    if not trip.moved then
        if trip.to == "up" then
            build.frame_s = HASTE_S
            if build.failed or now - trip.began > LONGEST_MS then return give_up(context, pawn, now) end
            if not build.done then return end
            local arrival = other_side(player, context, STATION)
            build.show(true)
            if not landing.floor(context, arrival.point, 300) then return end
            if not put(context, pawn, arrival) then return end
            home, trip.target = refuge(), arrival.point
            outside.gather()
        else
            -- Usually shown already while he went down the stairs.
            if not outside.prague(false, place.origin, pawn, true) and now - trip.began < LONGEST_MS then return end
            local to = other_side(player, context, nil, STATION)
            if not put(context, pawn, to) then return end
            trip.target = to.point
            leave()
        end
        trip.moved = now
    end
    landing.freeze(pawn)
    if trip.to == "up" then outside.light(outside.seconds(), now, 0) end
    if trip.to == "down" and now - trip.moved < STATION_MS then
        -- Its wall is there again when it was read anew, and it must not be seen.
        leave_metro.quiet(files.door, now, true)
        if not hall.open(leave_metro.question(), files.door, now, true) then return end
    end
    if trip.to == "down" then build.stand(false) reading, visit = nil, now + VISIT_MS end
    trip.floors = landing.floor(context, trip.target, 300) and trip.floors + 1 or 0
    if trip.floors >= FLOORS and not build.changing() then return finish(context, pawn, now) end
    if now - trip.moved > LONGEST_MS then give_up(context, pawn, now) end
end

-- The street is heard all around, quieter by night.
street.LOUD, street.NIGHT = 0.35, 0.4
function street.loudness(seconds)
    local hour = seconds / 3600
    local day = math.max(0, math.min(1, (hour - 5) / 3, (24.5 - hour) / 4))
    return street.LOUD * (street.NIGHT + (1 - street.NIGHT) * day)
end
local function sound(world, seconds, now)
    local spec = files and files.city
    if not recording.usable(spec) then return end
    if not noise or not ue.valid(noise.actor) then
        local o = place.origin
        local actor = mushroom.empty(world, {point = {x = o.x, y = o.y, z = o.z + 300}, rotation = {pitch = 0, yaw = 0, roll = 0}})
        noise = actor and {actor = actor, sound = recording.load(actor, spec, now), loud = 0.001} or nil
        return
    end
    local item = noise.sound
    if recording.waiting(item, spec, now) then return end
    if not (item.wave and ue.valid(item.component)) then recording.again(item, spec, now) return end
    if not noise.ready then
        noise.ready = true
        pcall(function() item.component.AttenuationOverrides.bSpatialize = false end)
        pcall(function() item.wave.bLooping = true end)
        ue.call(item.component, "SetVolumeMultiplier", noise.loud)
        ue.call(item.component, "Play", 0)
    elseif ue.result(item.component, "IsPlaying") == false then ue.call(item.component, "Play", 0) end
    local wanted = street.loudness(seconds)
    if math.abs(wanted - noise.loud) > 0.002 then
        noise.loud = noise.loud + math.max(-0.003, math.min(0.003, wanted - noise.loud))
        ue.call(item.component, "SetVolumeMultiplier", noise.loud)
    end
end

-- ``given`` is what the SDK says about the street (street.py): its folder, the door in the station and
-- the sound. Once known it is kept, so nobody loses the ground when the SDK ends. ``busy`` while
-- somebody else moves the player or he is in Brno.
function street.tick(world, context, given, busy, now)
    if type(given) == "table" and type(given.folder) == "string" and type(given.door) == "table" then
        files, place.folder = given, given.folder
    end
    if not files then return end
    local pawn = ue.get(context, "Pawn")
    local walking = ue.class_name(pawn) == "BP_FirstPersonCharacter_C"
    local player = ue.valid(pawn) and motion.point(ue.result(pawn, "K2_GetActorLocation"))
    if not player then return end
    local seconds = outside.seconds()
    if not trip then build.frame_s = inside and SOON_S or WORK_S end
    if build.working() or build.done then build.tick(world, outside.dark(seconds), now) end
    if trip then
        if walking then travel(context, pawn, player, now)
        elseif now - trip.began > LONGEST_MS then
            still(context, false)
            if trip.to == "up" then leave() end
            trip = nil
        end
        return
    end
    local door = files.door
    if home then
        local o = place.origin
        -- The game itself, a menu or another part of the SDK took him away.
        if math.abs(player.x - o.x) > LOST_CM or math.abs(player.y - o.y) > LOST_CM then leave() return end
        local height, at = player.z - o.z, build.back(player)
        local along, across = laid(at)
        outside.light(seconds, now, height > OUT_CM and 1 or math.max(0, math.min(1, (DEEP_CM - along) / (DEEP_CM - OPEN_CM))))
        local foot = build.places.vstup.point
        local way = math.sqrt((at.x - foot.x) ^ 2 + (at.y - foot.y) ^ 2)
        -- From the pavement one sees down only in front of the stairs or right beside them.
        local aside = height < OUT_CM and 0 or math.max(math.abs(across - MIDDLE_CM) - ASIDE_CM, along - PAST_CM)
        if way < STAIRS_CM and aside < 0 or height < OUT_CM then build.close(true) elseif way > STAIRS_FAR_CM or aside > ASIDE_MORE_CM then build.close(false) end
        if height > OUT_CM then outdoors = true elseif height < IN_CM then outdoors = false end
        build.deepen(not outdoors)
        outside.prague(outdoors, o, pawn, false)
        if seconds then sound(world, seconds, now) end
        if walking and not busy and gone(build.places.ohyb.down, at) and not cross(context, pawn, player, "down", now) then begin(context, "down", now) end
        return
    end
    outside.rest()
    local far = math.sqrt((player.x - door.x) ^ 2 + (player.y - door.y) ^ 2)
    if not busy and far < street.AWAY_CM and (build.done or build.working() or tries < TRIES) then leave_metro.quiet(door, now, reading ~= nil) else leave_metro.ask() end
    local free = build.passage and not busy and far < street.AWAY_CM and hall.open(leave_metro.question(), door, now, reading ~= nil)
    -- After the way down the station may still be read from the disk, meanwhile there is the copy of its hall.
    if reading and (free or busy or far > street.AWAY_CM) then
        build.stand(false)
        reading, visit = nil, now + VISIT_MS
    end
    if visit and now >= visit then
        visit = nil
        if far < street.AWAY_CM and not busy then crowd.visit(world, door, now) end
    end
    build.open(free or reading ~= nil)
    if not build.opened then hall.close() end
    build.expect(build.done and build.opened and far < (build.ahead and street.HALL_CM * 2 or street.HALL_CM), inside)
    if far > street.AWAY_CM or busy then
        away_at = away_at or now
        if (build.done or build.working()) and now - away_at > street.CLEAR_MS then build.clear() end
        if far > street.AWAY_CM then tries = 0 end
        return
    end
    away_at = nil
    -- Not for a driver who only goes through the station.
    if walking and far < street.NEAR_CM and not build.done and not build.working() and tries < TRIES then
        tries = tries + 1
        build.start(light(), outside.dark(seconds))
    end
    if not build.opened then
        -- The corridor went away under his feet.
        if inside and walking then put(context, pawn, refuge()) end
        inside = false
        return
    end
    local at, before = build.back(player, STATION), inside
    inside = gone(build.places.ohyb.inside, at)
    if inside and not before then outside.gather() end
    if not walking then return end
    local _, across = laid(at)
    if reading and across > END_CM then
        -- He is faster than the disk.
        begin(context, "down", now)
        trip.moved, trip.target = now, player
    elseif gone(build.places.ohyb.up, at) and not cross(context, pawn, player, "up", now) then begin(context, "up", now) end
end

-- The mod ends: the street goes away, so nobody may stay in it.
function street.release()
    local context = ue.find_first("playerController_C")
    local pawn = context and ue.get(context, "Pawn")
    if trip then still(context, false) landing.free(pawn) end
    if home and ue.valid(pawn) then put(context, pawn, home) end
    if home then leave() end
    if inside and ue.valid(pawn) then put(context, pawn, refuge()) end
    build.clear()
    hall.close()
    leave_metro.ask()
    street.reset()
end

return street
