-- Everything that lives on the square, in one place: the evening with its fireworks,
-- people, crew, lights, sounds, the wheel and the clock, the joke at the fountain and
-- KRtekTM with his laptop in the trolleybus. Whoever owns the square calls ``tick`` in every frame.
local evening = require("brno_evening")
local people = require("brno_people")
local crew = require("brno_crew")
local guards = require("brno_crew_talk")
local lights = require("brno_lights")
local sounds = require("brno_sounds")
local talk = require("brno_talk")
local moving = require("brno_moving")
local krtek = require("brno_krtek")
local laptop = require("brno_laptop")
local note = require("brno_note")
local panel = require("brno_panel")
local organ = require("brno_organ")
local grinder = require("brno_grinder")
local radio = require("brno_radio")
local police = require("brno_police")
local act = require("brno_act")
local sing = require("brno_sing")
local clap = require("brno_clap")
local space = require("brno_space")
local birds = require("brno_birds")
local watch = require("brno_watch")
local lamps = require("brno_lamps")
local chore = require("brno_chore")
local life = {}

-- For trials a part can be switched off: life.on.people = false.
life.on = {evening = true, people = true, crew = true, guards = true, lights = true, sounds = true, talk = true, chore = true, moving = true, krtek = true, watch = true, laptop = true, note = true, panel = true, billboard = true, organ = true, grinder = true, police = true, act = true, clap = true, space = true, birds = true, radio = true}
life.ms, life.longest, life.problems = {}, 0, {}
local KRTEK_READY_MS = 1500      -- his head is where it belongs only when he sits
local focal, look_at = nil, 0          -- how fine his screen is (brno_panel.lua), asked once a second
local last, seat, seated, dressed, desk, game

function life.reset() lamps.dim, focal, look_at = 1, nil, 0 last, seat, seated, dressed, desk, life.ms, life.longest, life.problems = nil, nil, nil, false, nil, {}, 0, {} end

-- One part that fails must not stop the others; it is not tried again.
local function run(name, action)
    if not life.on[name] or life.problems[name] then return end
    local began = os.clock()
    local ok, problem = xpcall(action, debug.traceback)
    if not ok then
        life.problems[name] = tostring(problem)
        -- Nobody may keep the bucket for ever.
        if name == "chore" then pcall(chore.release) end
    end
    local spent = (os.clock() - began) * 1000
    life.ms[name] = (life.ms[name] or spent) * 0.98 + spent * 0.02
    life.longest = math.max(life.longest, spent)
end

-- ``at``: world, context (the player's controller), camera (his), base, folder of the pieces, eye,
-- ahead (which way he looks), player (where he stands), pawn (his), seconds and day of the room, dark, model (namesti.model),
-- look, sounds, lines (recordings), bell (its sound), around (sounds of the city), organ (its recordings), quiet (somebody else talks), payload (from the SDK), now in ms.
function life.tick(at)
    local dt = last and math.min(0.25, (at.now - last) / 1000) or 0
    last = at.now
    local show = life.on.evening and evening.interrupts(at.seconds, at.sounds)
    -- The barrel organ and the radio wait until the songs and the applause are over too.
    local rested = life.on.evening and evening.over(at.seconds, at.sounds, at.now) or nil
    local programme = show or rested == 0
    lamps.dim = life.on.evening and evening.dims(at.seconds, at.sounds, lamps.DIM) or 1
    local asleep = evening.asleep(at.seconds)
    local sketch, since = evening.act(at.seconds)
    if not sketch and life.on.evening then sketch, since = evening.sing(at.seconds, at.sounds) end
    local playing = act.speaks(sketch, since)
    run("evening", function() evening.tick(at.world, at.look, at.sounds, at.base, at.eye, {seconds = at.seconds, day = at.day}, at.now) end)
    run("watch", function() watch.begin(evening.shots, at.sounds) end)
    run("people", function() people.tick(at.world, at.base, at.eye, at.seconds, show or life.on.clap and clap.on(sketch, since), asleep, at.now, dt, at.ahead, sketch == "S" and sing.sounds(since) and evening.sings(at.now)) end)
    run("clap", function() clap.tick(select(2, people.all()), at.eye, sketch, since, at.now) end)
    run("police", function() police.tick(at.world, at.base, at.folder, at.model, at.dark, at.seconds, at.now) end)
    run("crew", function() crew.tick(at.world, at.base, at.now) end)
    run("act", function() act.tick(at.world, at.camera, at.base, at.folder, at.model, at.eye, sketch, since, at.now, dt, people.face) end)
    run("lights", function() lights.tick(at.world, at.base, at.folder, at.dark, at.now) end)
    run("sounds", function() sounds.tick(at.world, at.base, at.around, at.seconds, show or playing or talk.busy() or at.quiet, at.now) end)
    run("moving", function() moving.tick(at.world, at.base, at.folder, at.model, at.seconds, at.now) end)
    run("krtek", function()
        if not seat then
            local p = dofile(at.folder .. "mista.lua").ondrej.point
            seat = {x = at.base.x + p.x, y = at.base.y + p.y, z = at.base.z + p.z + 60}
            krtek.start()
            seated = at.now
        elseif not dressed and at.now - seated > KRTEK_READY_MS then
            dressed = true
            krtek.finish()
            desk = krtek.desk()
        elseif dressed then
            krtek.tick(at.camera, at.eye)
            local asked = talk.speaker() == "krtek"
            game = laptop.pause(at.seconds, asked, (at.eye.x - seat.x) ^ 2 + (at.eye.y - seat.y) ^ 2 > 900 ^ 2)
            local solution, elapsed, step = laptop.play(game)
            krtek.play(at.eye, solution, elapsed, step, at.seconds, asked, dt)
        end
    end)
    run("laptop", function() laptop.tick(at.world, at.folder, at.model, desk, at.eye, game or at.seconds, at.now) end)
    run("talk", function() talk.tick(at.world, at.context, at.base, at.player, at.lines, dressed and seat or nil, asleep, at.quiet or show or playing or note.writing() or organ.busy() or chore.message() ~= nil, at.now, at.ahead) end)
    run("chore", function() chore.tick(at, police.places(at.base), dt) end)
    run("guards", function() guards.tick(at, at.quiet or note.writing() or organ.busy()) end)
    run("note", function() note.tick(at.world, at.context, at.base, at.folder, at.eye, at.player, at.bell, at.payload, at.dark, at.quiet or talk.busy(), at.now) end)
    run("panel", function() panel.tick(at.world, at.base, at.folder, at.eye, at.dark, at.now) end)
    run("billboard", function()
        if at.now >= look_at then focal, look_at = panel.shared.focal(at.context, at.camera), at.now + 1000 end
        panel.billboard.tick(at.world, at.base, at.folder, at.eye, at.dark, at.now, focal)
    end)
    run("organ", function() organ.tick(at.world, at.context, at.base, at.folder, at.model, at.player, at.organ, at.payload, at.seconds, programme, at.quiet or talk.busy() or note.writing(), at.now, dt, rested) end)
    run("grinder", function() grinder.tick(at.world, at.base, at.model, organ.plan(), at.eye, at.player, organ.grinder(at.now), at.now, dt) end)
    run("radio", function() radio.tick(at.world, at.base, at.folder, at.model, at.payload, at.eye, programme, at.quiet or talk.busy(), at.now) end)
    run("birds", function()
        local since, over = evening.shots(at.seconds, at.sounds)
        birds.tick(at.world, at.base, at.eye, at.seconds, since, over, at.now)
    end)
    run("space", function()
        local crowd = {}
        for _, part in ipairs({people, police, act, grinder}) do part.crowd(crowd) end
        space.tick(at.pawn, at.eye, at.player, crowd, organ.held(), at.now, dt)
    end)
end

function life.state()
    local list = {string.format("longest %.1f ms", life.longest)}
    for name, ms in pairs(life.ms) do list[#list + 1] = string.format("%s %.2f ms", name, ms) end
    for name, problem in pairs(life.problems) do list[#list + 1] = "ERROR " .. name .. " " .. problem end
    for _, part in ipairs({clap, evening, people, crew, lights, moving, laptop, note, panel, panel.billboard, organ, grinder, police, act, space, birds, radio}) do list[#list + 1] = part.state() end
    life.longest = 0
    return table.concat(list, "\n")
end

-- As long as nobody sees it, all of them come at once and not one after another.
function life.hurry(on) people.hurry, crew.hurry, evening.hidden = on, on, on end
function life.waits(now) return life.on.evening and evening.waits(now) end
function life.count() return people.state() .. crew.state() .. lights.state() .. moving.state() end

-- He has just left: nothing written may hang there until the square is cleared.
function life.hush() for _, part in ipairs({krtek, talk}) do pcall(part.hush) end end

function life.release()
    for _, part in ipairs({clap, evening, people, crew, lights, sounds, talk, moving, laptop, note, panel, panel.billboard, organ, grinder, police, act, space, birds, radio, chore, guards, watch}) do pcall(part.release) end
    pcall(krtek.stop)
    life.reset()
end

life.reset()
return life
